import SwiftUI
import ATCore

struct HomeDigest {
    struct Reminder: Identifiable {
        let id: String
        let name: String
        let message: ChatMessage
        let count: Int
    }

    var reminders: [Reminder] = []
    var recent: [RoomDestination] = []
    var tasks: [BoardTask] = []
    var dates: [String:Date] = [:]
    var received = 0
    var completed = 0
    var unread: Int { reminders.reduce(0) { $0 + $1.count } }

    init() {}

    @MainActor init(_ store: AppStore, since: Date?) {
        guard let user = store.session?.userID else { return }
        let assistants = store.assistantRooms.filter { !store.readOnly.contains($0.id) }
        var sent = [String:Double]()
        for room in store.rooms where !room.encrypted && !store.readOnly.contains(room.id) {
            if let last = room.messages.last(where: { $0.sender == user }) {
                sent[room.id] = last.timestamp
            }
            if let since {
                received += room.messages.filter {
                    $0.timestamp > since.timeIntervalSince1970 * 1000 && $0.isHomeReminder(for:user)
                }.count
            }
            let unread = room.reminders(for:user)
            if let message = unread.max(by: { $0.timestamp < $1.timestamp }) {
                let name = assistants.first { $0.id == room.id }?.name ?? room.name
                reminders.append(Reminder(id:room.id,name:name,message:message,count:unread.count))
            }
        }
        reminders.sort { $0.message.timestamp > $1.message.timestamp }
        recent = assistants.sorted { (sent[$0.id] ?? 0) > (sent[$1.id] ?? 0) }

        var finished = [String:Date]()
        for record in store.taskIndex {
            let id = "\(record.team_id ?? "")/\(record.project_id ?? "")/\(record.task_id)"
            let end = TaskEvent.date(record.completed_at)
            dates[id] = end ?? TaskEvent.date(record.created_at)
            finished[id] = end
        }
        tasks = store.tasks.filter { !store.readOnly.contains($0.roomID ?? "") && $0.stage != .cancelled }
        for task in tasks where task.stage == .completed {
            dates[task.id] = finished[task.id]
            if let since, let end = finished[task.id], end > since { completed += 1 }
        }
        let activity = dates
        tasks.sort { (activity[$0.id] ?? .distantPast) > (activity[$1.id] ?? .distantPast) }
    }
}

struct HomeView: View {
    let store: AppStore
    let showInbox: () -> Void

    // Leave the scrolling row actions clear of the movable 44 pt voice rail.
    private let rowTrailingInset: CGFloat = 44 - 15 + 4

    var body: some View {
        let items = store.profile == nil ? [] : store.inboxItems
        let digest = store.profile == nil ? HomeDigest() : HomeDigest(store,since:store.previousLogin)
        TimelineView(.explicit([Date.distantPast] + items.compactMap(\.deadline).sorted())) { _ in
            let pending = items.visible(at:.now).filter { $0.kind == .decision || $0.kind == .work }
            ScrollView {
                VStack(alignment:.leading,spacing:4) {
                    header(digest,pending.count)
                    if !pending.isEmpty {
                        section("需要你关注",showInbox) {
                            ForEach(Array(pending.prefix(2))) { item in
                                Button { store.openRoom(item.room,event:item.event) } label: {
                                    HStack {
                                        Text(item.title).font(.subheadline).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                        Text(item.id.hasPrefix("approval/") ? "待审批" : "待回复")
                                            .font(.copy).foregroundStyle(Color.waiting).fixedSize()
                                            .padding(.horizontal,8).padding(.vertical,4)
                                            .background(Color.waiting.opacity(0.09),in:Capsule())
                                    }.frame(minHeight:44).padding(.vertical,7)
                                        .padding(.leading,12).padding(.trailing,rowTrailingInset)
                                        .background(Color.surface,in:RoundedRectangle(cornerRadius:14))
                                        .contentShape(Rectangle())
                                }
                            }
                        }
                    }
                    if digest.unread > 0 {
                        section("助手主动消息",{ store.path.append(.voiceInbox(.reminders)) }) {
                            let summary = (store.previousLogin == nil ? "" : "上次登录后收到 \(digest.received) 条，") + "当前 \(digest.unread) 条未读"
                            Text(summary).font(.copy).foregroundStyle(Color.muted).padding(.horizontal,3)
                            group {
                                ForEach(Array(digest.reminders.prefix(2))) { row in
                                    if row.id != digest.reminders.first?.id { Divider() }
                                    Button { store.openRoom(row.id,event:row.message.id) } label: {
                                        HStack(spacing:10) {
                                            Avatar(store:store,roomID:row.id)
                                            lines(row.name,row.message.listSummary)
                                            VStack(alignment:.trailing,spacing:3) {
                                                Text(Date(timeIntervalSince1970:row.message.timestamp/1000),style:.time).foregroundStyle(Color.muted)
                                                Text("\(row.count)").padding(.horizontal,6).padding(.vertical,2)
                                                    .foregroundStyle(Color.surface).background(Color.ink,in:Capsule())
                                            }.font(.meta)
                                        }.contentShape(Rectangle())
                                    }
                                }
                            }
                        }
                    }
                    if !digest.tasks.isEmpty {
                        card("任务动态",{
                            store.board = TaskBoardFilter()
                            store.workspace = 0
                            store.selectedTab = 2
                        }) {
                            ForEach(Array(digest.tasks.prefix(3))) { task in
                                if task.id != digest.tasks.first?.id { Divider() }
                                taskRow(task,digest.dates[task.id])
                            }
                        }
                    } else if store.homeSyncPending && pending.isEmpty && digest.unread == 0 {
                        VStack(alignment:.leading,spacing:12) {
                            ForEach(0..<3,id: \.self) { _ in
                                RoundedRectangle(cornerRadius:14).fill(Color.surface)
                                    .frame(height:76)
                            }
                        }.accessibilityHidden(true)
                    } else if pending.isEmpty && digest.unread == 0 {
                        card("助手",{ store.selectedTab = 0 }) {
                            if digest.recent.isEmpty {
                                Button("查看团队") { store.selectedTab = 1 }
                            }
                            ForEach(Array(digest.recent.prefix(4))) { room in
                                Button { store.openRoom(room.id) } label: {
                                    HStack {
                                        Avatar(store:store,roomID:room.id)
                                        lines(room.name,store.matrix.rooms[room.id]?.lastDisplayMessage?.listSummary ?? "开始对话")
                                    }.contentShape(Rectangle())
                                }
                            }
                        }
                    }
                }.padding(.horizontal,15).padding(.bottom,16)
            }.background(Color.canvas).foregroundStyle(Color.ink).buttonStyle(.plain)
                .refreshable { await store.refresh() }
        }
    }

    private func header(_ digest: HomeDigest,_ pending: Int) -> some View {
        let hour = Calendar.current.component(.hour,from:Date())
        let greeting = hour < 12 ? "早上好" : hour < 18 ? "下午好" : "晚上好"
        return VStack(alignment:.leading,spacing:4) {
            let salutation = Text(greeting + (store.profile.map { "，" + $0.name } ?? "")).font(.title2)
            if pending > 0 {
                let action = Button("有 \(pending) 件事等你确认 ›",action:showInbox)
                    .font(.subheadline).foregroundStyle(Color.tabIndicator).frame(minHeight:44)
                ViewThatFits(in:.horizontal) {
                    HStack {
                        salutation.fixedSize()
                        Spacer(minLength:8)
                        action.fixedSize()
                    }
                    VStack(alignment:.leading,spacing:0) {
                        salutation
                        action
                    }
                }
            } else {
                salutation
            }
            if digest.completed > 0 {
                Text("上次登录后，助手们完成了 \(digest.completed) 个任务。").font(.subheadline)
            }
            if pending == 0 {
                if digest.unread > 0 {
                    Text("助手发来的消息还有 \(digest.unread) 条未读。").font(.subheadline)
                } else if store.homeSyncPending {
                    HStack(spacing:8) {
                        ProgressView().controlSize(.small)
                        Text("正在同步…").font(.subheadline).foregroundStyle(Color.muted)
                    }
                } else if digest.completed == 0 {
                    Text(store.reconnecting || !store.resourceErrors.isEmpty ? "部分信息暂不可用" : "暂时没有需要你处理的事情。").font(.subheadline)
                }
            }
            if let room = digest.recent.first {
                Button { store.openRoom(room.id) } label: {
                    HStack(spacing:8) {
                        Avatar(store:store,roomID:room.id,side:30)
                        Text(room.name).font(.subheadline).lineLimit(1)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        Text("继续对话").font(.meta).foregroundStyle(Color.muted).layoutPriority(1)
                        Image(systemName:"chevron.right").font(.meta)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("home.resume")
            }
        }.padding(.horizontal,3).padding(.top,6)
    }

    private func group<Rows:View>(@ViewBuilder rows:() -> Rows) -> some View {
        VStack(alignment:.leading,spacing:0) { rows() }
            .padding(.leading,12).padding(.trailing,rowTrailingInset)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:14))
    }

    private func card<Rows:View>(_ title:String,_ all:@escaping () -> Void,@ViewBuilder rows:() -> Rows) -> some View {
        section(title,all) { group(rows:rows) }
    }

    private func section<Rows:View>(_ title:String,_ all:@escaping () -> Void,@ViewBuilder rows:() -> Rows) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(title).font(.body).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("全部 ›",action:all).font(.copy).foregroundStyle(Color.muted)
                    .accessibilityLabel("全部" + title).frame(minHeight:44)
            }.padding(.leading,3).padding(.trailing,rowTrailingInset)
            VStack(alignment:.leading,spacing:7) { rows() }
        }
    }

    private func lines(_ title:String,_ detail:String,titleLines:Int = 2) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.subheadline).lineLimit(titleLines).truncationMode(.tail)
            Text(detail).font(.copy).foregroundStyle(Color.muted).lineLimit(1)
        }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).multilineTextAlignment(.leading)
            .padding(.vertical,5)
    }

    private func taskRow(_ task:BoardTask,_ date:Date?) -> some View {
        let done = task.stage == .completed
        let progress = store.taskProgress[task.id]
        let team = store.teams.first { $0.name == task.teamID }?.title ?? task.teamID ?? ""
        let status = TaskStage.label(task.status)
        return Button { store.path.append(.task(task.id)) } label: {
            HStack(spacing:12) {
                if done { Image(systemName:"checkmark.circle").font(.title3).foregroundStyle(Color.tabIndicator) }
                else if task.stage == .active {
                    ZStack {
                        Circle().stroke(Color.tabIndicator.opacity(0.25),lineWidth:2)
                        if let progress, progress.total > 0 {
                            Circle().trim(from:0,to:CGFloat(progress.completed)/CGFloat(progress.total))
                                .stroke(Color.tabIndicator,lineWidth:2).rotationEffect(.degrees(-90))
                        }
                    }.frame(width:19,height:19)
                } else { Image(systemName:"clock").font(.title3).foregroundStyle(Color.waiting) }
                lines(task.title,team.isEmpty ? status : "\(team) · \(status)",titleLines:1)
                if !done, let progress, progress.total > 0 {
                    Text("\(progress.completed)/\(progress.total)").font(.copy).foregroundStyle(Color.muted).fixedSize()
                } else if let date {
                    Text(date,style:Calendar.current.isDateInToday(date) ? .time : .date).font(.meta).foregroundStyle(Color.muted)
                }
            }.contentShape(Rectangle())
        }
    }
}
