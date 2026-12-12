import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ATCore

struct Timeline: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let row: Conversation
    @State private var search = ""
    @State private var searching = false
    @FocusState private var searchFocused:Bool
    @FocusState private var composerFocused:Bool
    @State private var appendOnFocus = false
    @State private var searchOrigin:String?
    @State private var matches: [MatrixEvent] = []
    @State private var hint = ""
    @State private var anchor: String?
    @State private var members = false
    @State private var inbox = false
    @State private var destination: String?
    @State private var retry: String?
    @State private var boundary: String?
    @State private var topID: String?
    @State private var returnID: String?
    @State private var atEdge = true
    @State private var lastVisible = false
    private var bottom: Bool { atEdge || lastVisible }
    @State private var newContent = false
    @State private var older = false
    @State private var retract: ChatMessage?
    @Environment(\.scenePhase) private var phase
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var title: String { row.title }

    var body: some View {
        let feed = store.feeds[room.id] ?? RoomFeed(room,agents:store.agentIDs)
        let writable = store.canPost(room.id)
        let canRedact = writable && store.canPost(room.id,event:"m.room.redaction")
        let visible = feed.bubbles.filter { bubble in
            let item = bubble.message
            if let root = draft.thread, item.id != root && (item.content.thread ?? room.events[item.id]?.content.thread) != root { return false }
            return search.isEmpty || bubble.text.localizedCaseInsensitiveContains(search)
        }
        let receipt = feed.receipt
        let notices = feed.notices(for:store.user)
        let unread = feed.unreadNotices(for:store.user,after:store.markers[room.id],in:room)
        VStack(spacing:0) {
            HStack {
                ReturnButton(store:store)
                Avatar(store:store,name:title,pictures:store.pictures(room))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:16,weight:.medium)).lineLimit(1)
                    Text(row.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !room.encrypted {
                    if let boundary,search.isEmpty,draft.thread == nil {
                        Button("上次读到这里",systemImage:"arrow.up.to.line") {
                            self.boundary = nil
                            destination = boundary
                        }.labelStyle(.iconOnly).help("上次读到这里")
                    }
                    if !bottom && search.isEmpty && draft.thread == nil {
                        Button(newContent ? "新消息" : "回到最新",systemImage:"arrow.down.to.line") {
                            destination = "end"
                        }.buttonStyle(Primary()).fixedSize()
                    }
                    Button { inbox.toggle() } label: {
                        Image(systemName:unread.isEmpty ? "bell" : "bell.badge.fill")
                    }.help("提及和主动提醒").accessibilityLabel("提及和主动提醒，\(unread.count) 条未读")
                        .popover(isPresented:$inbox) { noticeList(notices,unread:Set(unread.map(\.id))) }
                }
                if !room.encrypted {
                    Button {
                        if searching { searchFocused = true }
                        else { searchOrigin = bottom ? "end" : topID; searching = true }
                    } label: { Image(systemName:"magnifyingglass") }
                        .keyboardShortcut("f").help("搜索当前房间").accessibilityLabel("搜索当前房间")
                }
                Button { members.toggle() } label: { Image(systemName:"ellipsis.circle") }
                    .help("会话详情").accessibilityLabel("会话详情").popover(isPresented:$members) { context }
            }.buttonStyle(.plain).padding(.horizontal,20).frame(height:62)
            if searching {
                HStack {
                    TextField("搜索当前房间",text:$search).textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .task {
                            // Wait until AppKit has installed the new field in its key view loop.
                            await Task.yield()
                            if !Task.isCancelled { searchFocused = true }
                        }
                        .task(id:search) { await findMessages() }
                    Button("取消") {
                        search = ""
                        searching = false
                        if writable { focusDraft() }
                    }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal).padding(.bottom,8)
            }
            if draft.thread != nil {
                HStack {
                    Text("话题 · \(visible.count) 条消息")
                    Spacer()
                    Button("返回会话") { changeDraft { $0.thread = nil } }
                }.padding(10)
            }
            Divider()
            if room.encrypted {
                ContentUnavailableView("加密房间",systemImage:"lock",description:Text("当前版本无法读取或发送加密消息。"))
            } else {
                ScrollViewReader { proxy in
                    if store.missingHistory(room.id) {
                        HStack {
                            if store.hydrating.contains(room.id) { ProgressView("正在补齐历史消息…").controlSize(.small) }
                            else {
                                Text("有一段消息尚未同步")
                                Button("重新同步") { Task { await store.loadState(room.id) } }
                            }
                        }.font(.caption).padding(6)
                    }
                    if let retry {
                        HStack {
                            Text("原消息已撤回或暂时不可用")
                            Button("重试") { jump(retry,proxy:proxy) }
                            Button("关闭") { self.retry = nil }
                        }.font(.caption).padding(6)
                    }
                    if searching && !search.isEmpty {
                        searchResults(proxy)
                    }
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
                                bubble(item,feed:feed,proxy:proxy,canWrite:writable,canRedact:canRedact)
                                    .background(anchor == item.id ? Color.lime.opacity(0.14) : .clear,in:RoundedRectangle(cornerRadius:9))
                                    .background(alignment:.bottom) {
                                        if item.id == visible.last?.id {
                                            // The final bubble can be visible even when a lazy stack has discarded its footer.
                                            Color.clear.frame(height:1)
                                                .onGeometryChange(for:Bool.self) { marker in
                                                    guard let viewport = marker.bounds(of:.scrollView) else { return false }
                                                    return viewport.maxY >= -1
                                                } action: { visible in
                                                    lastVisible = visible
                                                }
                                                .onDisappear { lastVisible = false }
                                        }
                                    }
                                    .id(item.id)
                            }
                        }.scrollTargetLayout().padding(.horizontal,24).padding(.vertical,14).frame(maxWidth:820)
                        .frame(maxWidth:.infinity)
                        .onGeometryChange(for:Bool.self) { stack in
                            guard let viewport = stack.bounds(of:.scrollView) else { return false }
                            // A recycled last row may not issue a second visibility change.
                            return viewport.maxY >= stack.size.height - 15
                        } action: { visible in
                            atEdge = visible
                        }
                    }
                    .onChange(of:bottom) { _,visible in if visible { newContent = false } }
                    .scrollPosition(id:$topID,anchor:.top)
                    .defaultScrollAnchor(.bottom)
                    .onChange(of:searching) { _,open in
                        guard !open,let saved = searchOrigin else { return }
                        searchOrigin = nil
                        if saved == "end" {
                            if let last = visible.last { proxy.scrollTo(last.id,anchor:.bottom) }
                        } else { proxy.scrollTo(saved,anchor:.top) }
                    }
                    .onAppear {
                        if room.unread > 0 { boundary = store.markers[room.id] }
                        if draft.thread == nil,let saved = store.reading[room.id],visible.contains(where:{ $0.id == saved }) {
                            proxy.scrollTo(saved,anchor:.top)
                        }
                    }
                    .onDisappear {
                        if search.isEmpty,draft.thread == nil,store.matrix.rooms[room.id] != nil {
                            store.reading[room.id] = bottom ? nil : topID
                        }
                    }
                    .onChange(of:destination) { _,target in
                        guard let target else { return }
                        destination = nil
                        if target == "end" {
                            boundary = nil
                            if let last = visible.last { proxy.scrollTo(last.id,anchor:.bottom) }
                        } else { jump(target,proxy:proxy) }
                    }
                    .onChange(of:draft.thread) { _,thread in
                        if let thread { proxy.scrollTo(thread,anchor:.top) }
                        else if let saved = returnID { proxy.scrollTo(saved,anchor:.top); returnID = nil }
                        else if let last = visible.last { proxy.scrollTo(last.id,anchor:.bottom) }
                    }
                    .onChange(of:receipt) { _,_ in
                        if bottom && search.isEmpty && draft.thread == nil,let last = visible.last {
                            Task { @MainActor in
                                await Task.yield()
                                guard store.selected == room.id,search.isEmpty,draft.thread == nil else { return }
                                proxy.scrollTo(last.id,anchor:.bottom)
                            }
                        } else { newContent = true }
                    }
                }
                Divider()
                if store.archived.contains(where:{ $0.text("room_id") == room.id }) {
                    Text("已归档 · 恢复后可继续协作").foregroundStyle(.secondary).padding(12)
                } else if !writable {
                    Text("只读会话 · 当前账号没有发送权限").foregroundStyle(.secondary).padding(12)
                } else { Composer(store:store,room:room,focused:$composerFocused) }
            }
        }
        .task(id:room.id) { await store.loadState(room.id) }
        .onChange(of:composerFocused) { _,focused in
            guard focused,appendOnFocus else { return }
            appendOnFocus = false
            // AppKit selects the entire draft when focus returns from search.
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView,!editor.hasMarkedText(),
                  editor.string == draft.text,editor.selectedRange().length == draft.text.utf16.count else { return }
            editor.setSelectedRange(NSRange(location:draft.text.utf16.count,length:0))
        }
        .task(id:bottom && phase == .active && search.isEmpty && draft.thread == nil && !room.encrypted && !store.missingHistory(room.id) ? receipt : nil) {
            if let receipt, bottom, phase == .active, search.isEmpty, draft.thread == nil, !room.encrypted,!store.missingHistory(room.id) {
                try? await Task.sleep(for:.milliseconds(300))
                if !Task.isCancelled { await store.markRead(room.id,event:receipt) }
            }
        }
        .alert("撤回这条消息？",isPresented:Binding(get:{ retract != nil },set:{ if !$0 { retract = nil } }),presenting:retract) { item in
            Button("取消",role:.cancel) {}
            Button("撤回",role:.destructive) {
                Task { await store.perform { s in
                    guard item.sender == store.user,store.canPost(room.id),store.canPost(room.id,event:"m.room.redaction") else { return }
                    _ = try await store.api.matrixJSON(s,["rooms",room.id,"redact",item.id,UUID().uuidString],method:"PUT",body:[:])
                }}
            }
        }
    }

    func findMessages() async {
        matches = []; hint = ""
        guard !search.isEmpty,let s = store.session,!room.encrypted else { return }
        do {
            try await Task.sleep(for:.milliseconds(350))
            let result = try await store.api.search(s,room:room.id,term:search)
            guard !Task.isCancelled,s.id == store.session?.id else { return }
            matches = result
            hint = "服务端最近 \(result.count) 条 · 下方为已加载消息"
        } catch {
            if !Task.isCancelled { hint = "服务端检索不可用，仅搜索已加载消息" }
        }
    }

    func searchResults(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(hint).font(.caption).foregroundStyle(.secondary)
            if !matches.isEmpty {
                ScrollView {
                    ForEach(matches,id:\.event_id) { event in
                        Button {
                            if let id = event.replacementID ?? event.event_id { jump(id,proxy:proxy) }
                        } label: {
                            HStack {
                                Text(event.content.text("body")).lineLimit(1)
                                Spacer()
                                Text(Date(timeIntervalSince1970:event.timestamp/1000),style:.date).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.frame(maxHeight:110)
            }
        }.padding(10)
    }

    func jump(_ id: String,proxy: ScrollViewProxy) {
        Task {
            retry = nil
            let located = await store.locate(room.id,event:id)
            guard store.selected == room.id,let current = store.room else { return }
            guard located,let target = store.feeds[room.id]?.root(for:id,in:current) else { retry = id; return }
            searchOrigin = nil
            search = ""; searching = false
            store.drafts[room.id]?.thread = nil
            anchor = target
            await Task.yield()
            proxy.scrollTo(target,anchor:.center)
        }
    }

    func noticeList(_ notices: [RoomNotice],unread: Set<String>) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text("提及和主动提醒").fontWeight(.medium)
            if notices.isEmpty { Text("已加载的消息中暂无提醒").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    LazyVStack(spacing:10) {
                        ForEach(notices) { notice in
                            Button {
                                inbox = false
                                destination = notice.id
                            } label: {
                                HStack(alignment:.top) {
                                    let from = notice.message.sender
                                    Avatar(store:store,name:room.members[from] ?? from,pictures:[store.portrait(from,in:room)],size:28)
                                    VStack(alignment:.leading,spacing:4) {
                                        HStack {
                                            Text(notice.title).lineLimit(1)
                                            Spacer()
                                            if unread.contains(notice.id) { Text("未读").font(.caption) }
                                            Text(Date(timeIntervalSince1970:notice.message.timestamp/1000),style:.date)
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Text(notice.message.body).lineLimit(2).font(.callout).foregroundStyle(.secondary)
                                    }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight:290)
            }
        }.frame(width:310).padding(14)
    }

    var context: some View {
        RoomInfo(store:store,room:room,row:row,open:$members,destination:$destination)
    }

    func bubble(_ entry: ChatBubble, feed: RoomFeed, proxy: ScrollViewProxy,canWrite:Bool,canRedact:Bool) -> some View {
        let item = entry.message
        let file = store.chatFile(item,in:room.id)
        let all = feed.messages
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
                    if feed.stopped.contains(item.id) || feed.stopped.contains(entry.id) { Text("已停止").foregroundStyle(.secondary) }
                    else if entry.streaming { Text("正在输出…").foregroundStyle(.secondary) }
                    if let notice = item.notice(for:store.user) {
                        if notice.reminder != nil { Label("主动提醒",systemImage:"bell") }
                        if notice.isMention { Text("@你") }
                    }
                    if mine {
                        ReadStatus(store:store,room:room,feed:feed,item:item)
                        Text("你")
                    }
                }.font(.system(size:13))
                if let ref = item.reply {
                    Button("↪ " + (all.first { $0.id == ref }?.body ?? "原消息暂不可用")) {
                        jump(ref,proxy:proxy)
                    }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let media = file {
                    if media.imageMessage {
                        ChatImage(store:store,file:media,mine:mine).id(media.id)
                    } else {
                        FileRow(file:media) { store.preview = media }
                        if let task = media.task {
                            Button { store.openTask(task) } label: {
                                Label(task.title,systemImage:"briefcase").lineLimit(1)
                            }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).help("查看所属任务")
                        }
                    }
                }
                if !entry.text.isEmpty && file?.name != entry.text && file?.path != entry.text && !(item.processOnly && feed.process[item.id] != nil)
                    && item.content["com.agentteams.execution"] == nil {
                    Text((try? AttributedString(markdown:entry.text,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(entry.text)).textSelection(.enabled).lineSpacing(4)
                        .fixedSize(horizontal:false,vertical:true).padding(.horizontal,12).padding(.vertical,9)
                        .background(mine ? Color.chosen : Color.canvas,in:RoundedRectangle(cornerRadius:11))
                        .environment(\.openURL,OpenURLAction { url in
                            if let link = CollaborationLink(url.absoluteString) {
                                if store.task(for:link) != nil { store.openRoom(link.room) }
                                else { store.error = "暂时找不到该任务的协作房间，请刷新后重试。" }
                                return .handled
                            }
                            return ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                        })
                }
                if !mine && store.agentIDs.contains(item.sender) {
                    AgentCards(store:store,room:room,message:item,tools:feed.process[item.id] ?? [])
                }
            }
            if mine { Avatar(store:store,name:"我",pictures:[store.portrait(item.sender,in:room)]) }
            else { Spacer(minLength:0) }
        }.contextMenu {
            Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.text,forType:.string) }
            if searching { Button("定位原消息") { jump(item.id,proxy:proxy) } }
            if canWrite { Button("引用回复") { changeDraft { $0.edit = nil; $0.quote = item }; focusDraft() } }
            if draft.thread == nil {
                Button("查看话题") {
                    returnID = bottom ? nil : topID
                    let root = item.content.thread ?? room.events[item.id]?.content.thread ?? item.id
                    Task {
                        guard await store.locate(room.id,event:root) else { retry = root; return }
                        if store.selected == room.id { changeDraft { $0.thread = root } }
                    }
                }
            }
            if mine && canWrite {
                if item.content.text("msgtype") == "m.text",draft.file == nil,room.events[item.id]?.type == "m.room.message",
                   item.content["com.agentteams.control"] == nil,item.content["com.agentteams.answer"] == nil {
                    Button("编辑") { changeDraft { $0.edit = item; $0.quote = nil; $0.text = item.body }; focusDraft() }
                }
                if canRedact { Button("撤回",role:.destructive) { retract = item } }
            }
        }
    }

    private func focusDraft() {
        Task { @MainActor in
            await Task.yield()
            guard store.selected == room.id,!composerFocused else { return }
            appendOnFocus = !draft.text.isEmpty
            composerFocused = true
        }
    }

    func changeDraft(_ change:(inout Draft)->Void) {
        var d = draft
        change(&d)
        d.transaction = UUID().uuidString
        store.drafts[room.id] = d
    }
}

private struct UploadStyle: ProgressViewStyle {
    func makeBody(configuration:Configuration) -> some View {
        HStack(spacing:6) {
            ProgressView(value:configuration.fractionCompleted).progressViewStyle(.linear)
                .tint(.green).frame(minWidth:36,maxWidth:90)
            Text(configuration.fractionCompleted ?? 0,format:.percent.precision(.fractionLength(0)))
                .monospacedDigit().fixedSize()
        }.accessibilityLabel("正在上传附件")
    }
}

struct Composer: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    @FocusState.Binding var focused:Bool
    @State private var voice = VoiceInput()
    @State private var selecting = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var queueOpen = false
    @State private var reading = false
    var queue: [QueuedDraft] { store.queues[room.id] ?? [] }
    var busy: Bool { store.sending.contains(room.id) || reading }
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var runs: [Execution] {
        guard store.hydrated.contains(room.id) else { return [] }
        let groupAllowed = store.canPost(room.id,event:"com.agentteams.group_control")
        return Execution.active(room,user:store.user,agents:store.agentIDs).filter {
            (!$0.group || groupAllowed) && !store.isStopping($0,in:room.id)
        }
    }
    var run: Execution? {
        if draft.edit != nil { return nil }
        return runs.first { !$0.group || $0.agent == draft.target }
    }
    var canSend: Bool { !busy && !voice.session.holdsSend && (draft.file != nil || !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
    func submit() {
        guard canSend else { return }
        let current = run
        Task { await store.send(room.id,run:current?.steer == true ? current : nil) }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if !queue.isEmpty {
                DisclosureGroup("排队 · \(queue.count)",isExpanded:$queueOpen) {
                    ScrollView {
                        ForEach(Array(queue.enumerated()),id:\.element.id) { index,entry in
                            HStack {
                                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                if entry.failed { Text("未发送").foregroundStyle(.orange) }
                                if entry.run.group { Text("@" + (room.members[entry.run.agent] ?? entry.run.agent)).font(.caption) }
                                Text(entry.draft.text + " " + (entry.draft.file?.name ?? "")).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                Spacer()
                                Button(entry.failed ? "重试" : "提前发送") {
                                    Task { await store.send(room.id,queued:entry) }
                                }
                                Button("移除") { store.queues[room.id]?.removeAll { $0.id == entry.id } }
                            }.disabled(busy)
                        }
                    }.frame(maxHeight:110)
                }
            }
            voicePanel
            if let progress = store.uploads[room.id] {
                HStack {
                    Label(progress.localizedDescription,systemImage:"arrow.up.circle").lineLimit(1).truncationMode(.middle)
                    Text(progress.localizedAdditionalDescription).foregroundStyle(.secondary).fixedSize()
                    ProgressView(progress).progressViewStyle(UploadStyle())
                }.font(.caption)
            } else if let file = draft.file {
                HStack {
                    Label(file.name,systemImage:file.type.hasPrefix("image/") ? "photo" : "paperclip")
                        .lineLimit(1).truncationMode(.middle)
                    Text(file.detail).foregroundStyle(.secondary).fixedSize()
                    if !busy && store.failed[room.id] == draft.transaction {
                        Text(file.uri == nil ? "上传失败" : "已上传，发送失败").foregroundStyle(.orange).fixedSize()
                    }
                    if !busy { Button("移除") { attach(nil) } }
                }.font(.caption)
            }
            if busy && store.uploads[room.id] == nil { ProgressView(reading ? "读取附件…" : "发送中…").controlSize(.small) }
            if let pending = store.stopping[room.id] {
                Text(pending.map { room.members[$0.agent] ?? $0.agent }.joined(separator:"、") + " · 停止中…").font(.caption)
            }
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
                    if let run {
                        Button("排队") { store.enqueue(room.id,run:run); queueOpen = true }.disabled(!canSend)
                    }
                    if let run,run.stop {
                        Button("停止",systemImage:"stop") { Task { await store.send(room.id,run:run,stop:true) } }
                            .buttonStyle(.plain).foregroundStyle(.red).disabled(busy)
                    }
                }
            }
            HStack(spacing:9) {
                Menu {
                    Button("照片图库") { choosingPhoto = true }
                    Button("本机文件或图片") { pick() }
                    Button("我的文件") { selecting = true }
                } label: { Label("添加附件",systemImage:"plus").labelStyle(.iconOnly) }.menuStyle(.borderlessButton).fixedSize().help("添加附件")
                    .disabled(busy || draft.edit != nil || draft.file != nil)
                Menu {
                    Button("取消指定") { store.drafts[room.id]?.target = ""; store.drafts[room.id]?.transaction = UUID().uuidString }
                    ForEach(room.members.keys.filter { $0 != store.user }.sorted(),id:\.self) { member in
                        Button(room.members[member] ?? member) {
                            store.drafts[room.id, default:Draft()].target = member
                            store.drafts[room.id]?.transaction = UUID().uuidString
                        }
                    }
                } label: { Label("提及成员",systemImage:"at").labelStyle(.iconOnly) }.menuStyle(.borderlessButton).fixedSize().help("提及成员")
                if !draft.target.isEmpty { Text(room.members[draft.target] ?? draft.target).lineLimit(1).font(.caption) }
                TextField(run?.steer == true ? "补充当前任务…" : "写消息…",text:Binding(get:{draft.text},set:{ value in
                    store.drafts[room.id,default:Draft()].text = value
                    store.drafts[room.id]?.transaction = UUID().uuidString
                }),axis:.vertical)
                    .lineLimit(1...6).textFieldStyle(.plain).focused($focused)
                    .onPasteCommand(of:[.image]) { providers in
                        guard let item = providers.first else { return }
                        Task { await readAttachment { _ in try await Attachment.pasted(item) } }
                    }
                    .onKeyPress(keys:[.return],phases:.down) { key in
                        guard key.modifiers.isEmpty else { return .ignored }
                        submit(); return .handled
                    }
                Button { Task { await voice.start() } } label: { Image(systemName:"mic") }
                    .buttonStyle(.plain).help("语音输入").accessibilityLabel("语音输入").disabled(voice.session.holdsSend || busy)
                Button(store.failed[room.id] == draft.transaction ? "重试" : draft.edit != nil ? "更新" : run?.steer == true ? "发送补充" : "发送") { submit() }
                    .buttonStyle(Primary()).disabled(!canSend)
            }.padding(8).background(Color.canvas,in:RoundedRectangle(cornerRadius:12))
        }.padding(.horizontal,20).padding(.vertical,12)
        .photosPicker(isPresented:$choosingPhoto,selection:$photo,matching:.images,preferredItemEncoding:.current)
        .onChange(of:photo) { _,item in
            guard let item else { return }
            photo = nil
            Task {
                await readAttachment { _ in
                    guard let data = try await item.loadTransferable(type:Data.self) else { throw APIError.invalidResponse }
                    return try Attachment.image(data)
                }
            }
        }
        .dropDestination(for:URL.self) { urls,_ in
            guard !busy,draft.edit == nil,draft.file == nil,urls.count == 1,let url = urls.first,url.isFileURL else { return false }
            return attachLocal(url)
        }
        .onDisappear { voice.cancel() }
        .sheet(isPresented:$selecting) {
            VStack {
                HStack { Text("选入会话"); Spacer(); Button("取消") { selecting = false } }.padding()
                Library(store:store,outputs:false) { file in
                    selecting = false
                    Task { await readAttachment { login in
                        Attachment(name:file.displayName,bytes:try await file.read(login))
                    } }
                }
            }.frame(width:620,height:460)
        }
    }
    @ViewBuilder var voicePanel: some View {
        let state = voice.session
        if state.phase != .idle {
            HStack(spacing:9) {
                switch state.phase {
                case .idle: EmptyView()
                case .authorizing: ProgressView("等待授权…").controlSize(.small)
                case .recording(let start):
                    Image(systemName:"waveform").foregroundStyle(.red).accessibilityLabel("正在录音")
                    Text(start,style:.timer).monospacedDigit().fixedSize()
                case .transcribing: ProgressView("正在本地转写…").controlSize(.small)
                case .ready: Text("转写完成").foregroundStyle(.secondary)
                case .failed(let message): Text(message).foregroundStyle(.orange)
                }
                if !state.text.isEmpty { Text(state.text).lineLimit(3).textSelection(.enabled) }
                Spacer(minLength:0)
                Button(state.holdsSend ? "取消" : "关闭") { voice.cancel() }
                if case .recording = state.phase { Button("结束录音") { voice.stop() } }
                if state.canInsert {
                    Button(state.phase == .ready ? "插入草稿" : "保留部分文字") {
                        voice.insert(into:&store.drafts[room.id,default:Draft()])
                    }
                }
            }.font(.caption).controlSize(.small)
        }
    }
    func attach(_ file: Attachment?) {
        store.drafts[room.id,default:Draft()].file = file
        store.drafts[room.id]?.transaction = UUID().uuidString
    }
    func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK,let url = panel.url else { return }
        _ = attachLocal(url)
    }
    func attachLocal(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys:[.isRegularFileKey]))?.isRegularFile == true else { return false }
        Task { await readAttachment { _ in
            try await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return Attachment(name:url.lastPathComponent,bytes:try Data(contentsOf:url))
            }.value
        } }
        return true
    }
    func readAttachment(_ read:(LoginSession) async throws -> Attachment) async {
        guard !busy,draft.file == nil,draft.edit == nil,let login = store.signed else { return }
        reading = true
        defer { reading = false }
        do {
            let file = try await read(login)
            guard store.session?.id == login.account.id,store.matrix.rooms[room.id]?.encrypted == false,
                  !store.isArchived(room.id),draft.file == nil,draft.edit == nil else { return }
            attach(file)
        } catch { if store.session?.id == login.account.id { store.error = error.localizedDescription } }
    }
}
