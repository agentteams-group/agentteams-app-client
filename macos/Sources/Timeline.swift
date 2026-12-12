import SwiftUI
import ATCore

struct Timeline: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let row: Conversation
    @State private var search = ""
    @State private var searching = false
    @State private var members = false
    @State private var bottom = true
    @State private var newContent = false
    @State private var older = false
    @State private var retract: ChatMessage?
    @Environment(\.scenePhase) private var phase
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var title: String { row.title }

    var body: some View {
        let messages = room.messages
        let visible = messages.filter { item in
            if let root = draft.thread, item.id != root && item.content.thread != root { return false }
            return (search.isEmpty || item.body.localizedCaseInsensitiveContains(search))
              && (item.content["com.agentteams.execution"] == nil || !item.body.isEmpty)
        }
        let receipt = messages.last.map { room.receipt(for:$0) }
        VStack(spacing:0) {
            HStack {
                Avatar(store:store,name:title,pictures:store.pictures(room))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:16,weight:.medium)).lineLimit(1)
                    Text(row.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { searching.toggle(); search = "" } label: { Image(systemName:"magnifyingglass") }
                    .keyboardShortcut("f").help("搜索已加载的消息")
                Button { members.toggle() } label: { Image(systemName:"ellipsis.circle") }
                    .help("会话详情").popover(isPresented:$members) { context }
            }.buttonStyle(.plain).padding(.horizontal,20).frame(height:62)
            if searching {
                TextField("搜索已加载的消息",text:$search).textFieldStyle(.roundedBorder).padding(.horizontal).padding(.bottom,8)
            }
            if draft.thread != nil {
                HStack {
                    Text("话题 · \(visible.count) 条消息")
                    Spacer()
                    Button("返回会话") { store.drafts[room.id]?.thread = nil }
                }.padding(10)
            }
            Divider()
            if room.encrypted {
                ContentUnavailableView("加密房间",systemImage:"lock",description:Text("当前版本无法读取或发送加密消息。"))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:15) {
                            if room.previousBatch != nil {
                                Button(older ? "加载中…" : "加载更早消息") {
                                    Task {
                                        older = true
                                        let anchor = visible.first?.id
                                        await store.older(room.id)
                                        older = false
                                        if let anchor { proxy.scrollTo(anchor,anchor:.top) }
                                    }
                                }.disabled(older).buttonStyle(.plain).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                            }
                            if visible.isEmpty {
                                Text(search.isEmpty ? "暂无消息" : "未找到匹配消息").foregroundStyle(.secondary).frame(maxWidth:.infinity)
                            }
                            ForEach(visible) { item in
                                bubble(item,all:messages,proxy:proxy)
                                    .id(item.id)
                            }
                            Color.clear.frame(height:1).id("end")
                                .onAppear { bottom = true; newContent = false }
                                .onDisappear { bottom = false }
                        }.padding(.horizontal,24).padding(.vertical,14).frame(maxWidth:820)
                        .frame(maxWidth:.infinity)
                    }
                    .defaultScrollAnchor(.bottom)
                    .overlay(alignment:.bottomTrailing) {
                        if newContent {
                            Button("↓ 新消息") { proxy.scrollTo("end",anchor:.bottom); newContent = false }
                                .buttonStyle(Primary()).padding()
                        }
                    }
                    .onChange(of:receipt) { _,_ in
                        if bottom && search.isEmpty && draft.thread == nil { proxy.scrollTo("end",anchor:.bottom) }
                        else { newContent = true }
                    }
                }
                Divider()
                Composer(store:store,room:room)
            }
        }
        .task(id:room.id) { await store.loadState(room.id) }
        .task(id:bottom && phase == .active && search.isEmpty && draft.thread == nil && !room.encrypted ? receipt : nil) {
            if let receipt, bottom, phase == .active, search.isEmpty, draft.thread == nil, !room.encrypted {
                try? await Task.sleep(for:.milliseconds(300))
                if !Task.isCancelled { await store.markRead(room.id,event:receipt) }
            }
        }
        .alert("撤回这条消息？",isPresented:Binding(get:{ retract != nil },set:{ if !$0 { retract = nil } }),presenting:retract) { item in
            Button("取消",role:.cancel) {}
            Button("撤回",role:.destructive) {
                Task { await store.perform { s in
                    _ = try await store.api.matrixJSON(s,["rooms",room.id,"redact",item.id,UUID().uuidString],method:"PUT",body:[:])
                }}
            }
        }
    }

    var context: some View {
        VStack(alignment:.leading) {
            ForEach(store.records.filter { $0.room == room.id && $0.parent.isEmpty }) { task in
                Button(task.title,systemImage:"briefcase") { members = false; store.openTask(task) }
            }
            Text("会话成员 · \(room.members.count)").font(.headline)
            ScrollView {
                ForEach(room.members.keys.sorted(),id:\.self) { id in
                    HStack {
                        Avatar(store:store,name:room.members[id] ?? id,pictures:[store.portrait(id,in:room)])
                        VStack(alignment:.leading) {
                            Text(room.members[id] ?? id)
                            Text(id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                    }
                }
            }
            Text(room.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }.frame(width:300,height:360).padding()
    }

    func bubble(_ item: ChatMessage, all: [ChatMessage], proxy: ScrollViewProxy) -> some View {
        let mine = item.sender == store.user
        let name = mine ? "你" : (row.assistant && store.agentIDs.contains(item.sender) ? title : room.members[item.sender] ?? item.sender)
        let time = Date(timeIntervalSince1970:item.timestamp/1000)
        return HStack(alignment:.top,spacing:9) {
            if mine { Spacer(minLength:32) }
            else { Avatar(store:store,name:name,pictures:[store.portrait(item.sender,in:room)]) }
            VStack(alignment:mine ? .trailing : .leading,spacing:6) {
                HStack(spacing:9) {
                    if !mine { Text(name).fontWeight(.medium) }
                    Text(time,format:.dateTime.hour().minute()).foregroundStyle(.secondary)
                        .help(time.formatted())
                    if item.streaming { Text("正在输出…").foregroundStyle(.secondary) }
                    if mine { Text("你") }
                }.font(.system(size:13))
                if let ref = item.reply {
                    Button("↪ " + (all.first { $0.id == ref }?.body ?? "原消息暂不可用")) {
                        proxy.scrollTo(ref,anchor:.center)
                    }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !item.body.isEmpty {
                    Text(.init(item.body)).textSelection(.enabled).lineSpacing(4)
                        .fixedSize(horizontal:false,vertical:true).padding(.horizontal,12).padding(.vertical,9)
                        .background(mine ? Color.chosen : Color.canvas,in:RoundedRectangle(cornerRadius:11))
                }
                if !mine && store.agentIDs.contains(item.sender) {
                    AgentCards(store:store,room:room,message:item,all:all)
                }
            }
            if mine { Avatar(store:store,name:"我",pictures:[store.portrait(item.sender,in:room)]) }
            else { Spacer(minLength:0) }
        }.contextMenu {
            Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.body,forType:.string) }
            Button("引用回复") { changeDraft { $0.edit = nil; $0.quote = item } }
            Button("查看话题") { changeDraft { $0.thread = item.content.thread ?? item.id } }
            if mine {
                if item.content.text("msgtype") == "m.text" {
                    Button("编辑") { changeDraft { $0.edit = item; $0.quote = nil; $0.text = item.body } }
                }
                Button("撤回",role:.destructive) { retract = item }
            }
        }
    }

    func changeDraft(_ change:(inout Draft)->Void) {
        var d = draft
        change(&d)
        d.transaction = UUID().uuidString
        store.drafts[room.id] = d
    }
}

struct Composer: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var runs: [Execution] {
        store.hydrated.contains(room.id) ? Execution.active(room,user:store.user,agents:store.agentIDs) : []
    }
    var run: Execution? {
        if draft.edit != nil { return nil }
        return runs.first { !$0.group || $0.agent == draft.target }
    }
    var canSend: Bool { !store.sending.contains(room.id) && !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    func submit() {
        guard canSend else { return }
        let current = run
        Task { await store.send(room.id,run:current?.steer == true ? current : nil) }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if let source = draft.quote ?? draft.edit {
                HStack {
                    Text((draft.edit == nil ? "回复 · " : "编辑 · ") + source.body).lineLimit(1)
                    Spacer()
                    Button("取消") {
                        if draft.edit != nil { store.drafts[room.id]?.text = "" }
                        store.drafts[room.id]?.edit = nil; store.drafts[room.id]?.quote = nil
                    }
                }.font(.caption)
            }
            if !runs.isEmpty {
                HStack {
                    Text(run.map { (room.members[$0.agent] ?? $0.agent) + " · 正在执行" } ?? "选择 @ 对象以控制运行")
                        .font(.caption).foregroundStyle(.green)
                    Spacer()
                    if let run,run.stop {
                        Button("停止",systemImage:"stop") { Task { await store.send(room.id,run:run,stop:true) } }
                            .buttonStyle(.plain).foregroundStyle(.red)
                    }
                }
            }
            HStack(spacing:9) {
                Menu {
                    Button("取消指定") { store.drafts[room.id]?.target = "" }
                    ForEach(room.members.keys.filter { $0 != store.user }.sorted(),id:\.self) { member in
                        Button(room.members[member] ?? member) {
                            store.drafts[room.id, default:Draft()].target = member
                            store.drafts[room.id]?.transaction = UUID().uuidString
                        }
                    }
                } label: { Image(systemName:"at") }.menuStyle(.borderlessButton).fixedSize().help("提及成员")
                if !draft.target.isEmpty { Text(room.members[draft.target] ?? draft.target).lineLimit(1).font(.caption) }
                TextField(run?.steer == true ? "补充当前任务…" : "写消息…",text:Binding(get:{draft.text},set:{ value in
                    store.drafts[room.id,default:Draft()].text = value
                    store.drafts[room.id]?.transaction = UUID().uuidString
                }),axis:.vertical)
                    .lineLimit(1...6).textFieldStyle(.plain)
                    .onKeyPress(keys:[.return],phases:.down) { key in
                        guard key.modifiers.isEmpty else { return .ignored }
                        submit(); return .handled
                    }
                Button(draft.edit != nil ? "更新" : run?.steer == true ? "发送补充" : "发送") { submit() }
                    .buttonStyle(Primary()).disabled(!canSend)
            }.padding(8).background(Color.canvas,in:RoundedRectangle(cornerRadius:12))
        }.padding(.horizontal,20).padding(.vertical,12)
    }
}
