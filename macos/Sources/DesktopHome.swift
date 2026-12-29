import SwiftUI
import ATCore

extension Workspace {
    var recentAssistant:Conversation? {
        let assistants = conversations.filter { $0.assistant && !isArchived($0.id) }
        let sent = assistants.compactMap { room -> (Conversation, Double)? in
            guard let message = feeds[room.id]?.bubbles.last(where:{$0.message.sender == user})?.message else { return nil }
            return (room,message.timestamp)
        }
        return sent.max { $0.1 < $1.1 }?.0 ?? assistants.first { $0.id == selections[.assistant] }
    }
    func pendingReviews(_ tasks:[WorkItemRecord],excluding pending:[InboxEntry]) -> [WorkItemRecord] {
        tasks.filter { task in
            task.stage == "待验收" && !pending.contains { if case .approval(let a) = $0.decision { return a.taskID == task.key }; return false }
        }
    }

    var homeTasks: [WorkItemRecord] {
        let visible = records.filter { !$0.projectSummary && !isArchived($0.room) }
        let ids = Set(visible.map(\.id))
        return visible.filter { $0.parent.isEmpty || !ids.contains($0.group + "/" + $0.parent) }
            .sorted { $0.homeDate > $1.homeDate }
    }

    func loadHomeAssets(_ login:LoginSession) async {
        let server = login.account.controller
        var counts:[String:Int] = [:]
        for (key,route) in [("models",["gateway","assets","models"]),("skills",["skills"]),("tools",["mcp-servers"])] {
            guard session?.id == login.account.id,!Task.isCancelled else { return }
            let listModels = key == "models"
            let url = server.url(["api","v1"] + route)
            guard let result = try? await CoreTransport.fetch(url,token:login.account.accessToken,
                    method:listModels ? "POST" : "GET", body:listModels ? Data(#"{"action":"list"}"#.utf8) : nil, timeout:8),
                  let data = try? JSONDecoder().decode(JSONValue.self,from:result.0) else { continue }
            if case .number(let total) = data.object?["total"] { counts[key] = Int(exactly:total) }
            if case .array(let values) = data { counts[key] = values.count }
        }
        if session?.id == login.account.id, !Task.isCancelled { homeCounts = counts }
    }
}

extension WorkItemRecord {
    var homeDate:Date { TaskEvent.date(raw["completed_at"]) ?? TaskEvent.date(raw["created_at"]) ?? .distantPast }
}

private extension View {
    func homePanel() -> some View {
        padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:16))
    }
}

struct DesktopHome: View {
    @Bindable var store:Workspace
    @State private var draft = ""
    @State private var approval:InboxEntry?
    @State private var allPending = false
    @State private var allMessages = false
    @State private var messagePage = 0
    private let green = Color(red:0,green:0.61,blue:0.32)
    private var rooms:[Conversation] { store.conversations }

    private var manager:String? {
        let candidates = store.managers.filter { manager in
            !store.teams.contains { $0.text("leaderName") == manager.text("name") }
        }
        guard let manager = candidates.first(where:{$0.text("name") == "default"}) ?? (candidates.count == 1 ? candidates.first : nil),
              store.profile?.isControllerAdmin == true else { return nil }
        let id = manager.text("roomID")
        guard store.canAccessRoom(id),store.matrix.rooms[id]?.encrypted == false,store.canPost(id),!store.isArchived(id) else { return nil }
        return id
    }

    var body: some View {
        let tasks = store.homeTasks
        let entries = rooms.flatMap { store.inbox($0.id) }.sorted { $0.message.timestamp > $1.message.timestamp }
        let pending = entries.filter(\.pending)
        let reviews = store.pendingReviews(tasks,excluding:pending)
        let messages = entries.filter { !$0.pending && $0.message.notice(for:store.user)?.reminder != nil }
        let unread = messages.filter(\.unread)
        let count = pending.count + reviews.count
        let teamRooms = count == 0 ? homeTeams(tasks) : []
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        greeting(tasks,count,unread.count) { withAnimation { proxy.scrollTo("attention",anchor:.top) } }
                        if let id = manager { composer(id,geo.size.width) }
                        if store.signed != nil { assets(geo.size.width) }
                        let wide = geo.size.width > 830
                        let side = count > 0 || !unread.isEmpty || !teamRooms.isEmpty
                        let taskLimit = wide ? min(12,max(5,Int((geo.size.height - 390) / 75))) : 5
                        let spacious = wide && taskLimit >= 7 && tasks.count >= 7 && !teamRooms.isEmpty
                        let layout = wide ? AnyLayout(HStackLayout(alignment:.top,spacing:18)) : AnyLayout(VStackLayout(spacing:18))
                        layout {
                            timeline(Array(tasks.prefix(taskLimit)),total:tasks.count)
                            if side {
                                VStack(spacing:18) {
                                    if count > 0 { attention(pending,reviews).id("attention") }
                                    if !unread.isEmpty { notices(unread,messages,spacious:spacious) }
                                    if !teamRooms.isEmpty { teamPanel(teamRooms,spacious:spacious) }
                                }.frame(width:wide ? (geo.size.width - 66)*0.42 : nil)
                            }
                        }
                    }.padding(24).padding(.trailing,16)
                }
            }
        }
        .buttonStyle(.plain).background(Color.canvas)
        .inspector(isPresented:Binding(get:{approval != nil},set:{ if !$0 { approval = nil } })) {
            if let item = approval,let decision = item.decision {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        HStack {
                            Text("处理审批").font(.title3)
                            Spacer()
                            Button("关闭") { approval = nil }
                        }
                        DecisionCard(store:store,decision:decision,message:item.message)
                        Button("查看原对话 ›") { store.openInbox(item) }
                    }.padding()
                }.inspectorColumnWidth(min:340,ideal:390,max:480)
            }
        }
        .task(id:store.session?.id) {
            guard let login = store.signed else { return }
            while !Task.isCancelled {
                await store.loadHomeAssets(login)
                do { try await Task.sleep(for:.seconds(30)) } catch { return }
            }
        }
    }

    func greeting(_ tasks:[WorkItemRecord],_ count:Int,_ unread:Int,show:@escaping ()->Void) -> some View {
        let hour = Calendar.current.component(.hour,from:Date())
        let name = store.profile?.name ?? store.user
        let done = tasks.filter { $0.stage == "已完成" && (store.previousVisit == nil || $0.homeDate > (store.previousVisit ?? .distantPast)) }.count
        return HStack {
            VStack(alignment:.leading,spacing:8) {
                Text((hour < 12 ? "早上好" : hour < 18 ? "下午好" : "晚上好") + "，" + name).font(.system(size:27))
                HStack(spacing:4) {
                    if done > 0 { Text((store.previousVisit == nil ? "" : "上次登录后，") + "助手们完成了 \(done) 个任务。") }
                    if count > 0 { Button("有 \(count) 件事等你确认 ›",action:show).foregroundStyle(green) }
                    else if unread > 0 { Text("有 \(unread) 条助手消息未读。") }
                    else { Text(store.resourcesReady ? "暂时没有需要你处理的事项。" : "正在同步…") }
                }
            }
            Spacer()
            if let recent = store.recentAssistant,let room = store.matrix.rooms[recent.id] {
                Button { store.openRoom(recent.id) } label: {
                    Avatar(store:store,name:recent.title,pictures:store.pictures(room),size:40)
                    VStack(alignment:.leading) { Text(recent.title); Text("继续对话 ›").foregroundStyle(.secondary) }
                }
            }
        }.padding(6)
    }

    func composer(_ id:String,_ width:CGFloat) -> some View {
        HStack(spacing:14) {
            Text("AgentTeams 助手")
            Divider().frame(height:20)
            TextField("想和助手聊什么？",text:$draft).textFieldStyle(.plain).onSubmit { send(id) }
            if width > 700 {
                ForEach(["今天先做什么","生成本周周报"],id:\.self) { text in
                    Button(text) {
                        if store.drafts[id]?.text.isEmpty != false { store.drafts[id,default:Draft()].text = text }
                        store.openRoom(id)
                    }.font(.system(size:13)).padding(.horizontal,12).padding(.vertical,5).background(green.opacity(0.07),in:Capsule())
                }
            }
            Button { send(id) } label: {
                Image(systemName:"paperplane").foregroundStyle(.white).padding(9).background(green,in:RoundedRectangle(cornerRadius:8))
            }.disabled(store.sending.contains(id) || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.padding(.vertical,-6).homePanel()
    }
    func send(_ id:String) {
        guard !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!store.sending.contains(id) else { return }
        var outgoing = Draft()
        outgoing.text = draft
        let session = store.session?.id
        Task {
            guard store.session?.id == session, manager == id else { return }
            await store.send(id,spoken:outgoing) {
                if draft == outgoing.text { draft = "" }
                if store.section == .home { store.openRoom(id) }
            }
        }
    }

    private struct Asset:Identifiable {
        let id:String
        let label:String
        let symbol:String
    }

    private let categories = [
        Asset(id:"models",label:"模型",symbol:"cube"),
        Asset(id:"skills",label:"技能",symbol:"square.3.layers.3d"),
        Asset(id:"tools",label:"MCP 工具",symbol:"network"),
        Asset(id:"knowledge",label:"知识库",symbol:"book"),
        Asset(id:"files",label:"文件",symbol:"doc")
    ]

    func assets(_ width:CGFloat) -> some View {
        HStack {
            if width > 750 { Text("工作区资产").font(.system(size:17)) }
            ForEach(categories) { asset in
                let key = asset.id
                if key != "files" || (store.profile?.permissionLevel ?? 3) <= 2 {
                    Spacer()
                    Divider().frame(height:20)
                    Spacer()
                    Button {
                        if key == "files" {
                            store.work.page = .files
                            store.switchSection(.work)
                            return
                        }
                        // Optional browser shortcut only. No session or credential is forwarded.
                        guard let server = store.session?.controller else { return }
                        if let url = URL(string:"#console/resources/"+key,relativeTo:server.url(["dashboard",""])) { NSWorkspace.shared.open(url.absoluteURL) }
                    } label: {
                        HStack(spacing:6) {
                            if width > 690 { Image(systemName:asset.symbol) }
                            Text(asset.label)
                            if key != "knowledge" && key != "files" { Text(store.homeCounts[key].map(String.init) ?? "—") }
                            Image(systemName:key == "files" ? "chevron.right" : "arrow.up.right.square").font(.caption)
                        }
                    }
                }
            }
        }.homePanel()
    }
    func timeline(_ tasks:[WorkItemRecord],total:Int) -> some View {
        let records = store.records
        return VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("任务动态").font(.system(size:19))
                Spacer()
                Button("任务 ›") { store.work.page = .tasks; store.switchSection(.work) }.foregroundStyle(.secondary)
            }.padding(.bottom,10)
            if tasks.isEmpty { Text(!store.resourcesReady ? "正在加载任务…" : store.resourceError == nil ? "暂无任务动态" : "任务暂时无法加载").foregroundStyle(.secondary).padding(.vertical) }
            ForEach(tasks) { item in
                let children = records.filter { $0.group == item.group && $0.root == item.key && $0.id != item.id }
                let done = children.filter { $0.stage == "已完成" }.count
                let team = store.teams.first { $0.text("name") == item.team }?.text("teamName")
                Button { store.openTask(item) } label: {
                    HStack(spacing:12) {
                        Image(systemName:item.stage == "已完成" ? "checkmark.circle.fill" : "circle").foregroundStyle(green).font(.system(size:20))
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.title).lineLimit(1)
                            Text(team ?? (item.team.isEmpty ? "协作任务" : item.team)).font(.system(size:13)).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        if item.stage == "进行中" && done < children.count {
                            ProgressView(value:Double(done),total:Double(children.count)).tint(green).frame(maxWidth:85)
                            Text("\(done)/\(children.count)").font(.system(size:13))
                        } else { Text(item.stage).fixedSize() }
                        if item.homeDate != .distantPast {
                            Text(item.homeDate,format:Calendar.current.isDateInToday(item.homeDate) ? .dateTime.hour().minute() : .dateTime.month(.defaultDigits).day()).foregroundStyle(.secondary).font(.system(size:13))
                        }
                        Image(systemName:"chevron.right").font(.caption)
                    }.padding(.vertical,17).contentShape(Rectangle())
                }.help(item.title)
                .background(alignment:.leading) {
                    if item.id != tasks.last?.id {
                        Rectangle().fill(Color.secondary.opacity(0.2)).frame(width:1,height:54).offset(x:10,y:37)
                    }
                }
                Divider().padding(.leading,32)
            }
            Label("\(store.teams.count) 个团队 · \(store.workers.count + store.managers.count) 个 Agent · \(total) 个任务",systemImage:"person.2")
                .font(.system(size:13)).foregroundStyle(.secondary).padding(.top,16)
        }.homePanel()
    }

    func attention(_ items:[InboxEntry],_ reviews:[WorkItemRecord]) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("需要你关注").font(.system(size:19))
                Spacer()
                if items.count + reviews.count > 3 { Button(allPending ? "收起" : "全部 ›") { allPending.toggle() } }
            }
            ForEach(items.prefix(allPending ? items.count : 3)) { item in
                if case .approval = item.decision { actionRow(item.title,item.message.sender,"待审批") { approval = item } }
                else { actionRow(item.detail,item.message.sender,"待回复") { store.openInbox(item) } }
            }
            ForEach(reviews.prefix(allPending ? reviews.count : max(0,3-items.count))) { item in
                actionRow(item.title,item.team,"待验收") { store.openTask(item) }
            }
        }.homePanel()
    }

    func actionRow(_ title:String,_ source:String,_ action:String,open:@escaping ()->Void) -> some View {
        Button(action:open) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text(title).lineLimit(2)
                    Text(source).font(.system(size:13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(action+" ›").font(.system(size:13)).foregroundStyle(.orange).padding(6).background(.orange.opacity(0.1),in:Capsule())
            }.padding(.vertical,6).contentShape(Rectangle())
        }
    }

    private struct HomeTeam:Identifiable {
        let id:String
        let name:String
        let active:Int
        let latest:Date
    }

    private func homeTeams(_ tasks:[WorkItemRecord]) -> [HomeTeam] {
        let grouped = Dictionary(grouping:tasks,by:\.team)
        let available = Set(rooms.map(\.id))
        return store.teams.compactMap { team -> HomeTeam? in
            let id = team.text("teamRoomID"), key = team.text("name")
            guard available.contains(id),!store.isArchived(id) else { return nil }
            let items = grouped[key] ?? []
            let name = team.text("teamName")
            return HomeTeam(id:id,name:name.isEmpty ? key : name,
                            active:items.filter { $0.stage == "进行中" }.count,
                            latest:items.first?.homeDate ?? .distantPast)
        }.sorted { $0.latest == $1.latest ? $0.name < $1.name : $0.latest > $1.latest }
    }

    private func teamPanel(_ teams:[HomeTeam],spacious:Bool) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("我的团队").font(.system(size:19))
                Spacer()
                Button("全部 ›") { store.switchSection(.teams) }.foregroundStyle(.secondary)
            }.padding(.bottom,8)
            ForEach(teams.prefix(3)) { team in
                if team.id != teams.first?.id { Divider() }
                Button { store.openRoom(team.id) } label: {
                    HStack(spacing:12) {
                        Image(systemName:"person.2").foregroundStyle(green)
                            .frame(width:34,height:34).background(green.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                        Text(team.name).lineLimit(1).help(team.name)
                        Spacer()
                        Text(team.active > 0 ? "\(team.active) 个任务进行中" : "进入群聊")
                            .foregroundStyle(.secondary).font(.system(size:13))
                        Image(systemName:"chevron.right").font(.caption)
                    }.padding(.vertical,spacious ? 20 : 14).contentShape(Rectangle())
                }
            }
        }.homePanel()
    }

    private func reminderPortrait(_ sender:String,_ room:ChatRoom) -> Portrait {
        let known = store.portrait(sender,in:room)
        if known.kind == "agent" { return known }
        return Portrait(kind:"agent",name:known.name,mxc:known.mxc)
    }

    func notices(_ unread:[InboxEntry],_ messages:[InboxEntry],spacious:Bool) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("助手主动消息").font(.system(size:19))
                Spacer()
                Button(allMessages ? "收起" : "全部 ›") { allMessages.toggle(); messagePage = 0 }
                    .foregroundStyle(.secondary)
            }
            let prefix = store.previousVisit.map { date in
                "上次登录后收到 \(messages.filter { $0.message.timestamp > date.timeIntervalSince1970 * 1000 }.count) 条，当前 "
            } ?? ""
            Text(prefix + "\(unread.count) 条未读").foregroundStyle(.secondary).font(.system(size:13))
            let entries = allMessages ? messages : unread
            let lastPage = max(0,entries.count-1)/3
            let page = min(messagePage,lastPage)
            let visible = entries.dropFirst(page*3).prefix(3)
            ForEach(visible) { item in
                Button { store.openInbox(item) } label: {
                    HStack(spacing:10) {
                        if let room = store.matrix.rooms[item.room] {
                            Avatar(store:store,name:item.title,pictures:[reminderPortrait(item.message.sender,room)],size:36)
                        }
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.title.replacingOccurrences(of:"主动提醒 · ",with:"")).lineLimit(1)
                            Text(item.detail).lineLimit(2).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary).font(.system(size:13))
                        }
                        Spacer()
                        Text(Date(timeIntervalSince1970:item.message.timestamp/1000),style:.time).foregroundStyle(.secondary).font(.system(size:13))
                    }.padding(.vertical,spacious ? 13 : 8).contentShape(Rectangle())
                }
                if item.id != visible.last?.id { Divider() }
            }
            if lastPage > 0 {
                HStack {
                    Button { messagePage = page - 1 } label: { Image(systemName:"chevron.left") }.disabled(page == 0).accessibilityLabel("上一页提醒")
                    Text("\(page + 1)/\(lastPage + 1)")
                    Button { messagePage = page + 1 } label: { Image(systemName:"chevron.right") }.disabled(page == lastPage).accessibilityLabel("下一页提醒")
                }.font(.system(size:13)).foregroundStyle(.secondary)
            }
        }.homePanel()
    }
}
