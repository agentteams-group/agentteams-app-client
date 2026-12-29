import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ATCore

private enum ChatEnd { case bottom }

@available(macOS 15,*)
private struct ChatTail: ViewModifier {
    let scroll: ScrollViewProxy
    let request: UUID
    let following: Bool

    func body(content: Content) -> some View {
        content.onChange(of:request) { _,_ in scroll.scrollTo(ChatEnd.bottom,anchor:.bottom) }
            .onScrollGeometryChange(for:CGFloat.self) { geometry in
                let end = geometry.contentSize.height + geometry.contentInsets.bottom
                guard end + geometry.contentInsets.top > geometry.containerSize.height else { return 0 }
                return (end - geometry.visibleRect.maxY).rounded()
            } action: { _,distance in
                if following && distance > 1 { scroll.scrollTo(ChatEnd.bottom,anchor:.bottom) }
            }
    }
}

private extension View {
    @ViewBuilder func chatAlignment(atLatest:Bool) -> some View {
        if #available(macOS 15,*) {
            defaultScrollAnchor(atLatest ? .bottom : .top,for:.initialOffset).defaultScrollAnchor(.top,for:.alignment)
        } else { defaultScrollAnchor(atLatest ? .bottom : .top) }
    }

    @ViewBuilder func onUserScroll(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(macOS 15,*) {
            onScrollPhaseChange { previous,next in
                if next == .interacting { action(true) }
                if next == .idle && (previous == .interacting || previous == .decelerating) { action(false) }
            }
        } else {
            background { LegacyHistoryScroll(onScroll:action).allowsHitTesting(false) }
        }
    }
}

private struct LegacyHistoryScroll: NSViewRepresentable {
    let onScroll: (Bool) -> Void

    final class Listener: NSView {
        var onScroll: ((Bool) -> Void)?
        private var monitor: Any?
        private var settled: DispatchWorkItem?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            settled?.cancel()
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { [weak self] event in
                if let self,event.window == self.window,event.scrollingDeltaY != 0,
                   self.bounds.contains(self.convert(event.locationInWindow,from:nil)) {
                    if self.settled == nil { self.onScroll?(true) }
                    self.settled?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        self?.settled = nil
                        self?.onScroll?(false)
                    }
                    self.settled = work
                    DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(200),execute:work)
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
            settled?.cancel()
        }
    }

    func makeNSView(context:Context) -> Listener { Listener() }
    func updateNSView(_ view:Listener,context:Context) { view.onScroll = onScroll }
}

struct ReadingSpot: Equatable {
    let id: String
    var anchor: CGFloat = 0
}

// Avoid invalidating the whole timeline on every pixel of a scroll.
private final class ReadingTracker {
    var top: ReadingSpot?
}

struct Timeline: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let row: Conversation
    var compact = false
    @Binding var listHidden:Bool
    var embedded = false
    var slideJump: ((SlideJump) -> Void)?
    var filmJump: ((FilmJump) -> Void)?
    var musicJump: ((MusicJump) -> Void)?
    @State private var roomsOpen = false
    @State private var search = ""
    @State private var searching = false
    @State private var squadSent = false
    @State private var squadTemplates = [SquadTemplate]()
    @FocusState private var searchFocused:Bool
    @FocusState private var composerFocused:Bool
    @State private var appendOnFocus = false
    @State private var searchOrigin:String?
    @State private var matches: [MatrixEvent] = []
    @State private var hint = ""
    @State private var jumpCue: (id: UUID, row: String, mention: String?)?
    @State private var jumpRequest: UUID?
    @State private var webLink: ChatWebLink?
    @State private var showTools = true
    @State private var hoverIdentity = false
    @State private var members = false
    @State private var infoTab = "成员"
    @State private var destination: String?
    @State private var retry: String?
    @State private var boundary: String?
    @State private var tracker = ReadingTracker()
    @State private var returnID: String?
    @State private var atEdge = true
    @State private var lastVisible = false
    private var bottom: Bool { atEdge || lastVisible }
    @State private var followingTail = false
    @State private var tailRequest = UUID()
    @State private var userScrolling = false
    @State private var newContent = false
    @State private var older = false
    @State private var olderFailed = false
    @State private var historyAtTop = false
    @State private var readingTarget = UUID()
    @State private var previewAnchor: (ReadingSpot, UUID)?
    @State private var enteredAt = Date()
    @State private var noticedTasks = Set<String>()
    @State private var newTasks: [String] = []
    @State private var retract: ChatMessage?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var title: String { row.title }

    private var canFollowTail: Bool {
        store.selected == room.id && !userScrolling && !searching && draft.thread == nil && store.preview == nil
    }

    private var latestButton: some View {
        Button {
            destination = "end"
        } label: {
            Label(newContent ? "新消息" : "回到最新",systemImage:"arrow.down")
                .font(.system(size:13,weight:.medium)).padding(.horizontal,12).frame(minHeight:34)
                .background(Color.surface,in:Capsule())
                .overlay { Capsule().strokeBorder(Color.muted.opacity(0.25)) }
                .contentShape(Capsule())
        }.buttonStyle(.plain).shadow(color:.black.opacity(0.12),radius:5,x:0,y:2)
            .padding(.trailing,16).padding(.bottom,10)
            .frame(maxWidth:960,alignment:.trailing).frame(maxWidth:.infinity)
    }

    private var managerInput: ManagerChatContext? {
        guard !searching, draft.thread == nil, !room.encrypted, store.selected == room.id,
              let session = store.session, store.profile?.isControllerAdmin == true,
              let manager = store.managers.first(where: { $0.text("roomID") == (store.topicParent(room.id) ?? room.id) && store.canAccessRoom(room.id) }),
              let target = manager["matrixUserID"]?.string, target.hasPrefix("@"), target.contains(":"), target != session.userID else { return nil }
        return ManagerChatContext(session:session,room:room.id,manager:target,api:store.api) {
            store.session?.id == session.id && store.profile?.isControllerAdmin == true && store.selected == room.id &&
            store.matrix.rooms[room.id]?.encrypted == false &&
            store.managers.contains { $0.text("roomID") == (store.topicParent(room.id) ?? room.id) && store.canAccessRoom(room.id) && $0.text("matrixUserID") == target }
        }
    }

    var body: some View {
        HStack(spacing:0) {
            conversation
            if let webLink {
                Divider()
                ChatWebPreview(link:webLink) { self.webLink = nil }.id(webLink.id)
                    .frame(minWidth:300,idealWidth:420,maxWidth:520)
            }
        }
    }

    // Keep short histories measured across section changes. A lazy estimate can
    // shift the restored first visible message as older rows are laid out.
    @ViewBuilder private func messageStack<Content: View>(_ count:Int, @ViewBuilder content:() -> Content) -> some View {
        if count <= 100 {
            VStack(alignment:.leading,spacing:0,content:content)
        } else {
            LazyVStack(alignment:.leading,spacing:0,content:content)
        }
    }

    private var conversation: some View {
        let feed = store.feeds[room.id] ?? RoomFeed(room,agents:store.agentIDs)
        let writable = store.canPost(room.id)
        let canRedact = writable && store.canPost(room.id,event:"m.room.redaction")
        let active = writable && store.hydrated.contains(room.id) ? Execution.active(room,user:store.user,agents:store.agentIDs)
            .filter { !$0.group || store.canPost(room.id,event:"com.agentteams.group_control") } : []
        let controls = active.map { (run:$0,anchor:feed.controlAnchor($0)) }
        let viewing = phase == .active && !searching && !members && store.preview == nil &&
            !room.encrypted && !store.missingHistory(room.id)
        let canRead = bottom && viewing && draft.thread == nil && store.inboxJump == nil &&
            destination == nil && jumpRequest == nil && jumpCue == nil && retry == nil
        let matching = feed.bubbles.filter { bubble in
            let item = bubble.message
            if let root = draft.thread, item.id != root && (item.content.thread ?? room.events[item.id]?.content.thread) != root { return false }
            return search.isEmpty || bubble.text.localizedCaseInsensitiveContains(search) || feed.matchesTool(item.id,query:search)
        }
        let manager = managerInput
        let inputs = manager?.inputs(in:matching.map(\.message),events:room.events)
        let markers = inputs?.markers ?? [:]
        let visible = matching.filter { inputs?.hidden.contains($0.message.id) != true }
        let referenceTeams = store.teams.compactMap { team -> ATCore.Team? in
            guard let data = try? JSONEncoder().encode(["name":team.text("name"),"teamName":team.text("teamName")]) else { return nil }
            return try? JSONDecoder().decode(ATCore.Team.self,from:data)
        }
        let historyEnd = row.assistant ? visible.lastIndex { $0.message.sender == store.user } : visible.indices.last
        let receipt = feed.receipt
        let pendingReply = room.awaitingAssistantReply(in:visible.map(\.message),user:store.user,agents:store.agentIDs)
        return VStack(spacing:0) {
            header(active:active,pending:pendingReply,latest:feed.messages.last)
            if squadSent, manager != nil {
                Text("部署请求已发送，等待 Manager 回报结果。").font(.footnote).foregroundStyle(Color.muted)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16)
            }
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
                    Button("返回会话") { store.switchThread(in:room.id,to:nil) }
                }.padding(10)
            }
            Divider()
            if room.encrypted {
                ContentUnavailableView("加密房间",systemImage:"lock",description:Text("当前版本无法读取或发送加密消息。"))
            } else {
                ScrollViewReader { proxy in
                    if store.syncError == nil && (store.missingHistory(room.id) || store.roomLoadErrors[room.id] != nil) {
                        HStack {
                            if store.hydrating.contains(room.id) { ProgressView("正在补齐历史消息…").controlSize(.small) }
                            else {
                                Text(store.roomLoadErrors[room.id] == nil ? "有一段消息尚未同步" : "会话加载失败")
                                    .help(store.roomLoadErrors[room.id] ?? "")
                                Button("重新同步") { Task { await store.loadState(room.id) } }
                            }
                        }.font(.caption).padding(6)
                    }
                    if store.syncError == nil, let retry {
                        HStack {
                            Text("原消息已撤回或暂时不可用")
                            Button("重试") { jump(retry,proxy:proxy) }
                            Button("关闭") { self.retry = nil }
                        }.font(.caption).padding(6)
                    }
                    if searching && !search.isEmpty {
                        searchResults(proxy)
                    }
                    let scroll = ScrollView {
                        let messages = messageStack(visible.count) {
                            if room.previousBatch != nil && !searching {
                                Button(older ? "加载中…" : olderFailed ? "加载历史失败，点按重试" : "加载更早消息") {
                                    loadOlder(proxy)
                                }.disabled(older).buttonStyle(.plain).foregroundStyle(.secondary)
                                    .frame(maxWidth:.infinity,minHeight:26)
                                    .contentShape(Rectangle())
                                    .onGeometryChange(for:Bool.self) { marker in
                                        guard let viewport = marker.bounds(of:.scrollView) else { return false }
                                        return viewport.minY >= -1 && viewport.minY < marker.size.height
                                    } action: { historyAtTop = $0 }
                                    .onDisappear { historyAtTop = false }
                            }
                            if visible.isEmpty && (controls.isEmpty || !search.isEmpty || draft.thread != nil) {
                                Text(search.isEmpty ? "暂无消息" : "未找到匹配消息").foregroundStyle(.secondary).frame(maxWidth:.infinity)
                            }
                            ForEach(Array(visible.enumerated()),id:\.element.id) { index,item in
                                let grouped = !searching && index > 0 && feed.groups(item,after:visible[index-1],user:store.user)
                                let more = !item.message.runKey.isEmpty && !searching && index+1 < visible.count && feed.groups(visible[index+1],after:item,user:store.user)
                                bubble(item,grouped:grouped,more:more,feed:feed,proxy:proxy,canWrite:writable,canRedact:canRedact,
                                       live:controls.first { $0.anchor == item.id }?.run,awaitingReply:pendingReply?.id == item.message.id,
                                       managerInput:manager,secureMarker:markers[item.message.id],
                                       historical:!searching && index < (historyEnd ?? 0), referenceTeams:referenceTeams)
                                    .padding(.top,grouped ? 5 : 10)
                                    .onGeometryChange(for:CGFloat?.self) { row in
                                        guard let viewport = row.bounds(of:.scrollView),
                                              viewport.minY >= 0,viewport.minY < row.size.height else { return nil }
                                        // scrollTo aligns the same fraction of the row and viewport.
                                        let difference = row.size.height - viewport.height
                                        return abs(difference) < 1 ? 0 : viewport.minY / difference
                                    } action: { fraction in
                                        if let fraction { tracker.top = ReadingSpot(id:item.id,anchor:fraction) }
                                    }
                                    .background {
                                        if let cue = jumpCue, cue.row == item.id {
                                            JumpHighlight(active:viewing && store.selected == room.id) {
                                                guard jumpCue?.id == cue.id,let event = cue.mention else { return }
                                                Task { await store.markRead(room.id,event:event,mention:true) }
                                            } finished: {
                                                if jumpCue?.id == cue.id { jumpCue = nil }
                                            }.id(cue.id)
                                        }
                                    }
                                    .background(alignment:.bottom) {
                                        if item.id == visible.last?.id {
                                            Color.clear.frame(height:1)
                                                .onGeometryChange(for:Bool.self) { marker in
                                                    guard let viewport = marker.bounds(of:.scrollView) else { return false }
                                                    return viewport.maxY >= -1
                                                } action: { lastVisible = $0 }
                                                .onDisappear { lastVisible = false }
                                        }
                                    }
                                    .id(item.id)
                            }
                            if search.isEmpty && draft.thread == nil {
                                ForEach(controls.filter { $0.anchor == nil },id:\.run.agent) { control in
                                    HStack {
                                        if control.run.group { Text(room.members[control.run.agent] ?? control.run.agent).font(.caption) }
                                        process([],id:control.run.id,phase:.running,live:control.run)
                                    }.padding(.top,8)
                                }
                            }
                        }.padding(.horizontal,16).padding(.bottom,10).frame(maxWidth:960).frame(maxWidth:.infinity)
                            .background(alignment:.bottom) { Color.clear.frame(height:1).id(ChatEnd.bottom) }
                            .onGeometryChange(for:Bool.self) { stack in
                                guard let viewport = stack.bounds(of:.scrollView) else { return false }
                                return viewport.maxY >= stack.size.height - 15
                            } action: { atEdge = $0 }
                        legacyTailGeometry(messages,proxy:proxy)
                    }
                    let tracked = tailScroll(scroll,proxy:proxy)
                    let anchored = tracked.onUserScroll { scrolling in
                        userScrolling = scrolling
                        if scrolling { readingTarget = UUID(); followingTail = false; jumpCue = nil }
                        else if historyAtTop && !olderFailed { loadOlder(proxy) }
                    }
                    .simultaneousGesture(TapGesture().onEnded { composerFocused = false })
                    .onChange(of:bottom) { _,visible in if visible { newContent = false } }
                    .onChange(of:store.preview?.id) { previous,next in
                        if previous == nil,next != nil,!bottom,!searching,let spot = tracker.top {
                            previewAnchor = (spot,readingTarget)
                        } else if next == nil,let (spot,target) = previewAnchor {
                            previewAnchor = nil
                            if readingTarget == target,store.selected == room.id,!searching {
                                proxy.scrollTo(spot.id,anchor:UnitPoint(x:0.5,y:spot.anchor))
                            }
                        }
                    }
                    let savedReading = store.reading[room.id]?[draft.thread ?? ""]
                    let restored = anchored.chatAlignment(atLatest:savedReading == nil)
                    .onChange(of:searching) { _,open in
                        guard !open,let saved = searchOrigin else { return }
                        searchOrigin = nil
                        if saved == "end" {
                            tailRequest = UUID()
                        } else { proxy.scrollTo(saved,anchor:.top) }
                    }
                    .onAppear {
                        if room.unread > 0 { boundary = store.markers[room.id] }
                        // Request the saved row in the first layout transaction.
                        // The later check covers a clip view that was not ready yet.
                        if let saved = savedReading, !userScrolling, !searching,
                           store.inboxJump == nil, visible.contains(where:{ $0.id == saved.id }) {
                            proxy.scrollTo(saved.id,anchor:UnitPoint(x:0.5,y:saved.anchor))
                        }
                    }
                    .task {
                        guard let saved = savedReading,
                              store.inboxJump == nil,visible.contains(where:{ $0.id == saved.id }) else { return }
                        // The clip view can still be at its initial origin on the
                        // first layout pass. Stop as soon as the row is restored or
                        // the reader takes control of the scroll view.
                        let target = readingTarget
                        for delay in [0, 60, 100] {
                            if delay > 0 {
                                do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                            } else { await Task.yield() }
                            guard !Task.isCancelled, readingTarget == target, !userScrolling,
                                  !searching, store.inboxJump == nil, store.selected == room.id else { return }
                            if let top = tracker.top, top.id == saved.id, abs(top.anchor - saved.anchor) < 0.003 { return }
                            proxy.scrollTo(saved.id,anchor:UnitPoint(x:0.5,y:saved.anchor))
                        }
                    }
                    .onDisappear {
                        if search.isEmpty,store.matrix.rooms[room.id] != nil {
                            store.reading[room.id,default:[:]][draft.thread ?? ""] = bottom ? nil : tracker.top
                        }
                    }
                    restored.overlay(alignment:.bottomTrailing) {
                        if !bottom && !searching && draft.thread == nil { latestButton }
                    }.onChange(of:store.voiceRoom,initial:true) { _, request in
                        guard let request, request.room == room.id else { return }
                        store.voiceRoom = nil
                        if request.panel == "latest" {
                            members = false; searching = false; search = ""
                            store.switchThread(in:room.id,to:nil)
                            destination = "end"
                            return
                        }
                        if let panel = request.panel { infoTab = panel }
                        members = request.panel != nil
                        if request.search != nil { searchOrigin = bottom ? "end" : tracker.top?.id }
                        search = request.search ?? ""
                        searching = request.search != nil
                    }.onChange(of:store.inboxJump,initial:true) { _,jump in
                        guard let jump,jump.room == room.id else { return }
                        store.inboxJump = nil
                        readingTarget = UUID()
                        followingTail = false
                        self.jump(jump.event,proxy:proxy,mention:jump.mention)
                    }
                    .onChange(of:destination) { _,target in
                        guard let target else { return }
                        readingTarget = UUID()
                        destination = nil
                        if target == "end" {
                            jumpRequest = nil; jumpCue = nil
                            boundary = nil
                            followingTail = true
                            tailRequest = UUID()
                        } else {
                            followingTail = false
                            jump(target,proxy:proxy)
                        }
                    }
                    .onChange(of:draft.thread) { _,thread in
                        readingTarget = UUID()
                        olderFailed = false
                        followingTail = false
                        if let thread { proxy.scrollTo(thread,anchor:.top) }
                        else if let saved = returnID { proxy.scrollTo(saved,anchor:.top); returnID = nil }
                        else { tailRequest = UUID() }
                    }
                    .onChange(of:draft.file?.name) { _,_ in
                        guard search.isEmpty,let last = visible.last else { return }
                        let saved = bottom ? ReadingSpot(id:last.id,anchor:1) : tracker.top
                        guard let saved else { return }
                        Task { @MainActor in
                            await Task.yield()
                            guard store.selected == room.id else { return }
                            proxy.scrollTo(saved.id,anchor:UnitPoint(x:0.5,y:saved.anchor))
                        }
                    }
                    .onChange(of:receipt) { _,_ in
                        if (bottom || followingTail) && canFollowTail {
                            followingTail = true
                            tailRequest = UUID()
                        }
                        else { newContent = true }
                    }
                }
                Divider()
                if store.archived.contains(where:{ $0.text("room_id") == room.id }) {
                    Text("已归档 · 恢复后可继续协作").foregroundStyle(.secondary).padding(12)
                } else if !writable {
                    Text("只读会话 · 当前账号没有发送权限").foregroundStyle(.secondary).padding(12)
                } else { Composer(store:store,room:room,focused:$composerFocused,focusDraft:focusDraft,onSend:{
                                  guard draft.thread == nil else { return }
                                  destination = "end"
                              },active:active,assistant:row.assistant,embedded:embedded,
                                  group:store.matrix.usesGroupReadStatus(room:room.id,assistant:row.assistant)).id(draft.thread) }
            }
        }
        .managerSquadCatalog(store.topicParent(room.id) == nil ? manager : nil,templates:$squadTemplates,sent:$squadSent)
        .task(id:room.id) { await store.loadState(room.id) }
        .onChange(of:viewing && draft.thread == nil && store.selected == room.id ? room.id : nil,initial:true) { _, visible in
            if let visible { store.visibleSpeechRoom = visible }
            else if store.visibleSpeechRoom == room.id { store.visibleSpeechRoom = nil }
        }
        .onChange(of:store.tasks) { _,_ in
            guard row.assistant,store.taskIndexComplete,store.selected == room.id else { return }
            let fresh = store.records.filter { task in
                guard task.main,task.parent.isEmpty,task.sourceRoom == room.id,!store.isArchived(task.room),
                      let date = TaskEvent.date(task.raw["created_at"]),date >= enteredAt else { return false }
                return noticedTasks.insert(task.id).inserted
            }
            guard !fresh.isEmpty,draft.thread == nil,!searching else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration:0.52)) { newTasks = fresh.map(\.title) }
        }
        .task(id:newTasks) {
            guard !newTasks.isEmpty else { return }
            do { try await Task.sleep(for:.seconds(6)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration:0.15)) { newTasks = [] }
        }
        .onDisappear {
            if store.visibleSpeechRoom == room.id { store.visibleSpeechRoom = nil }
            store.cacheRoom(room.id,trim:true)
        }
        .onChange(of:composerFocused) { _,focused in
            guard focused,appendOnFocus else { return }
            appendOnFocus = false
            // AppKit selects the entire draft when focus returns from search.
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView,!editor.hasMarkedText(),
                  editor.string == draft.text,editor.selectedRange().length == draft.text.utf16.count else { return }
            editor.setSelectedRange(NSRange(location:draft.text.utf16.count,length:0))
        }
        .task(id:canRead ? receipt : nil) {
            if let receipt,canRead {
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

    private func header(active:[Execution],pending:ChatMessage?,latest:ChatMessage?) -> some View {
        HStack {
            if !embedded { ReturnButton(store:store) }
            if !embedded && !row.assistant && compact {
                Button { roomsOpen.toggle() } label: { Image(systemName:"sidebar.left") }
                    .help("选择会话").accessibilityLabel("选择会话")
                    .popover(isPresented:$roomsOpen) {
                        RoomList(store:store,rooms:store.conversations.filter { $0.assistant == row.assistant }) {
                            roomsOpen = false
                        }.frame(width:285,height:395)
                    }
            } else if !embedded && !row.assistant {
                let label = listHidden ? "显示会话列表" : "隐藏会话列表"
                Button { listHidden.toggle() } label: { Image(systemName:"sidebar.left") }
                    .help(label).accessibilityLabel(label)
            }
            if !row.assistant {
                Avatar(store:store,name:title,pictures:store.pictures(room))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.system(size:15,weight:.medium)).lineLimit(1).help(title)
                    Text(row.subtitle).font(.system(size:12)).foregroundStyle(Color.muted).lineLimit(1)
                }
            }
            Spacer()
            if !room.encrypted && !embedded {
                RoomTokenMeter(api:store.api,session:store.session,room:room.id).id(room.id)
            }
            if !room.encrypted {
                if let boundary,search.isEmpty,draft.thread == nil {
                    Button("上次读到这里",systemImage:"arrow.up.to.line") {
                        self.boundary = nil
                        destination = boundary
                    }.labelStyle(.iconOnly).help("上次读到这里")
                }
            }
            if !room.encrypted {
                Button {
                    if searching { searchFocused = true }
                    else { searchOrigin = bottom ? "end" : tracker.top?.id; searching = true }
                } label: { Image(systemName:"magnifyingglass") }
                    .keyboardShortcut("f").help("搜索当前房间").accessibilityLabel("搜索当前房间")
            }
            if !room.encrypted,store.teamForGroup(room.id) != nil {
                Button { infoTab = "任务"; members = true } label: { Image(systemName:"checklist") }
                    .help("团队关联任务").accessibilityLabel("团队关联任务")
            }
            if row.assistant && !room.encrypted && showTools {
                if let title = newTasks.first {
                    Button { newTasks = []; infoTab = "任务"; members = true } label: {
                        Label(newTasks.count > 1 ? "\(newTasks.count) 个任务已创建" : "任务已创建",systemImage:"checklist")
                            .font(.caption).padding(6).background(Color.actionPrimary.opacity(0.24),in:RoundedRectangle(cornerRadius:6))
                    }.help(title).transition(.move(edge:.trailing).combined(with:.opacity))
                }
                Button { newTasks = []; infoTab = "任务"; members = true } label: {
                    Image(systemName:"checklist").overlay(alignment:.topTrailing) {
                        if store.taskUpdates.pending[room.id] != nil { Circle().fill(Color.danger).frame(width:6,height:6).offset(x:3,y:-2) }
                    }
                }.help("会话任务").accessibilityLabel(store.taskUpdates.pending[room.id] == nil ? "会话任务" : "会话任务有更新")
                Button { infoTab = "文件"; members = true } label: { Image(systemName:"folder") }
                    .help("会话文件").accessibilityLabel("会话文件")
            }
            if !room.encrypted {
                Button { showTools.toggle() } label: {
                    Image(systemName:showTools ? "chevron.right" : "chevron.left")
                        .overlay(alignment:.topTrailing) {
                            if !showTools,store.taskUpdates.pending[room.id] != nil { Circle().fill(Color.danger).frame(width:6,height:6) }
                        }
                }.help(showTools ? "收起右侧工具栏" : "展开右侧工具栏")
            }
            Button { infoTab = "成员"; members.toggle() } label: { Image(systemName:"ellipsis.circle") }
                .help("会话详情").accessibilityLabel("会话详情").popover(isPresented:$members) { context }
        }.buttonStyle(.plain).padding(.horizontal,16).frame(height:54)
            .overlay { if row.assistant { assistantIdentity(active:active,pending:pending,latest:latest) } }
    }

    private func assistantIdentity(active:[Execution],pending:ChatMessage?,latest:ChatMessage?) -> some View {
        let peer = store.assistantPeer(in:room)
        let agent = (store.managers + store.workers).first { $0.text("matrixUserID") == peer }
        let online = agent?.text("phase") == "Running" && !["Stopped","Sleeping"].contains(agent?.text("state") ?? "")
        let agentName = agent?.text("name") ?? ""
        let busy = active.contains { $0.agent == peer } || (latest?.sender == peer && latest?.streaming == true)
        let until = max(room.typingUntil[peer ?? ""] ?? .distantPast,pending?.assistantWaitDeadline ?? .distantPast)
        let mode = AssistantMotion.resolve(online:online && store.syncError == nil && store.hydrated.contains(room.id),
            status:agent?["agentStatus"]?.string,active:busy,
            waiting:store.inbox(room.id).contains { $0.pending && $0.message.sender == peer })
        let still = reduceMotion || phase != .active || mode != .working
        let sleeping = agent?.text("state") == "Sleeping" || agent?.text("phase") == "Sleeping"
        let identityHint = sleeping ? row.subtitle + " · 助手休眠中" :
            (agent != nil && !online ? row.subtitle + " · 助手不在线" : row.subtitle)
        return VStack(spacing:2) {
            TimelineView(.animation(minimumInterval:1/24,paused:still)) { clock in
                let phase = still ? 0 : clock.date.timeIntervalSinceReferenceDate * .pi / 0.945
                AssistantMotionView(api:store.api,session:store.session,name:agentName,motion:mode,workingUntil:until,size:32) {
                    Avatar(store:store,name:title,pictures:store.pictures(room),size:32,playFrames:!still)
                }.id([room.id,agentName,store.session?.id.uuidString])
                    .rotation3DEffect(.degrees(13 * sin(phase)),axis:(x:0,y:1,z:0))
                    .rotation3DEffect(.degrees(hoverIdentity && !still ? -16 : 5 * sin(phase * 2)),axis:(x:1,y:0,z:0))
            }
            .frame(width:32,height:32).padding(4).drawingGroup().padding(-4)
            Text(title).font(.caption.weight(.medium)).lineLimit(1).frame(maxWidth:140)
        }
        .frame(width:150,height:54)
        .overlay(alignment:.leading) {
            if let manager = managerInput, store.topicParent(room.id) == nil {
                ManagerSquadEntry(context:manager,templates:$squadTemplates,sent:$squadSent).id(manager.key)
                    .opacity(hoverIdentity ? 1 : 0).allowsHitTesting(hoverIdentity)
            }
        }
        .overlay(alignment:.trailing) {
            Button { infoTab = "成员"; members = true } label: { Image(systemName:"wrench") }
                .buttonStyle(.plain).accessibilityLabel("提醒设置").help("提醒设置").opacity(hoverIdentity ? 1 : 0).allowsHitTesting(hoverIdentity)
        }
        .contentShape(Rectangle()).onHover { hoverIdentity = $0 }.help(identityHint)
    }

    private func loadOlder(_ proxy: ScrollViewProxy) {
        guard !older,!searching,store.hydrated.contains(room.id),!store.missingHistory(room.id),
              store.matrix.rooms[room.id]?.previousBatch != nil else { return }
        older = true
        olderFailed = false
        let saved = tracker.top
        let target = readingTarget
        let thread = draft.thread
        Task {
            let loaded = await store.older(room.id,thread:thread,skipInvisiblePages:true)
            older = false
            guard store.selected == room.id,readingTarget == target,!searching else { return }
            olderFailed = !loaded
            if let saved {
                proxy.scrollTo(saved.id,anchor:UnitPoint(x:0.5,y:saved.anchor))
            }
        }
    }

    @ViewBuilder private func tailScroll<Content:View>(_ scroll:Content,proxy:ScrollViewProxy) -> some View {
        if #available(macOS 15,*) {
            scroll.modifier(ChatTail(scroll:proxy,request:tailRequest,following:followingTail && canFollowTail))
        } else {
            scroll.onChange(of:tailRequest) { _,_ in proxy.scrollTo(ChatEnd.bottom,anchor:.bottom) }
        }
    }

    @ViewBuilder private func legacyTailGeometry<Content:View>(_ content:Content,proxy:ScrollViewProxy) -> some View {
        if #available(macOS 15,*) { content }
        else {
            content.onGeometryChange(for:CGFloat.self) { $0.size.height } action: { _ in
                if followingTail && canFollowTail { proxy.scrollTo(ChatEnd.bottom,anchor:.bottom) }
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

    func jump(_ id: String,proxy: ScrollViewProxy,mention: Bool = false) {
        let request = UUID()
        jumpRequest = request
        jumpCue = nil
        Task {
            guard jumpRequest == request else { return }
            defer { if jumpRequest == request { jumpRequest = nil } }
            retry = nil
            let located = await store.locate(room.id,event:id)
            guard jumpRequest == request,store.selected == room.id,let current = store.room else { return }
            guard located,let target = store.feeds[room.id]?.root(for:id,in:current) else { retry = id; return }
            searchOrigin = nil
            search = ""; searching = false
            followingTail = false
            if let thread = draft.thread,target != thread,current.events[target]?.content.thread != thread {
                store.switchThread(in:room.id,to:nil)
            }
            jumpCue = (request,target,mention ? (store.feeds[room.id]?.latestID[id] ?? id) : nil)
            await Task.yield()
            guard request == jumpRequest else { return }
            proxy.scrollTo(target,anchor:.center)
        }
    }

    var context: some View {
        RoomInfo(store:store,room:room,row:row,open:$members,destination:$destination,tab:$infoTab)
    }

    private func process(_ tools:[Object],id:String,phase:RunPhase?,live:Execution?,streaming:Bool = false,continued:Bool = false) -> some View {
        let stopping = live.map { store.isStopping($0,in:room.id) } == true
        var stop:(() -> Void)?
        if let live,live.stop,!continued,!stopping,!store.sending.contains(room.id),!store.missingHistory(room.id) {
            stop = { Task { await store.send(room.id,run:live,stop:true) } }
        }
        return ToolProcess(steps:tools.enumerated().map { ToolActivity($0.element,index:$0.offset) },
                           phase:stopping ? .stopping : phase,expanded:Binding(get:{
                               store.expandedTools[room.id]?.contains(id) == true
                           },set:{ open in
                               if open {
                                   followingTail = false
                                   store.expandedTools[room.id,default:[]].insert(id)
                               }
                               else { store.expandedTools[room.id]?.remove(id) }
                           }),search:search,live:live,stop:stop,streaming:streaming,continued:continued)
    }

    @ViewBuilder private func chatMedia(_ media:WorkFile,mine:Bool) -> some View {
        if media.imageMessage {
            ChatImage(store:store,file:media,mine:mine).id(media.id)
        } else {
            if media.videoMessage && !media.tooLargeToPreview {
                ChatVideo(store:store,file:media).id(media.id)
            } else {
                FileRow(file:media,chat:true,chatStore:store) { store.preview = media }
                if TaskWorkspaceKind.audioTypes.contains(media.type), !media.sensitive, !media.tooLargeToPreview,
                   let login = store.signed {
                    InlineAudio {
                        let data = try await media.read(login,limit:WorkFile.previewLimit)
                        guard store.session?.id == login.account.id else { return nil }
                        return try FileDownload(previewing:data,name:media.name)
                    }.id(media.id).id(login.account.id)
                }
            }
            if !media.videoMessage, let task = media.task {
                Button { store.openTask(task) } label: {
                    Label(task.title,systemImage:"briefcase").lineLimit(1)
                }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).help("查看所属任务")
            }
        }
    }

    func bubble(_ entry: ChatBubble, grouped:Bool, more:Bool, feed: RoomFeed, proxy: ScrollViewProxy,canWrite:Bool,canRedact:Bool,
                live:Execution?,awaitingReply:Bool = false,managerInput:ManagerChatContext?,
                secureMarker:SecureInputPresentation?,historical:Bool,referenceTeams:[ATCore.Team]) -> some View {
        let item = entry.message
        let file = store.chatFile(item,in:room.id)
        let all = feed.messages
        let mine = item.sender == store.user
        let peer = row.assistant ? store.assistantPeer(in:room) : nil
        let recipient = item.redundantAssistantRecipient(user:store.user,peer:peer)
        let refs = TeamFile.references(in:item,teams:referenceTeams)
        let text = TeamFile.displayBody(entry.text,references:refs)
        let visibleText: String
        switch secureMarker {
        case .card(let marker): visibleText = marker.message
        case .repeated(let marker): visibleText = marker.message.isEmpty ? "安全输入请求已在上方显示" : marker.message
        case nil: visibleText = item.hidingAssistantAddress(in:text,recipient:recipient)
        }
        let album = file?.imageMessage == true ? item.imageAlbum : []
        let photos = album.compactMap { entry -> WorkFile? in
            guard case .matrix(let uri) = entry.file.source else { return nil }
            return WorkFile(source:.media(uri),path:entry.file.name,size:Int(entry.file.size ?? 0),imageMessage:true)
        }
        let attachments = (photos.isEmpty ? [file].compactMap { $0 } : photos) + refs.map { ref in
            WorkFile(source:.team(ref.team),path:ref.key,size:Int(ref.size ?? 0),
                     imageMessage:["jpg","jpeg","png","webp","gif"].contains((ref.name as NSString).pathExtension.lowercased()),
                     videoMessage:["mp4","m4v","mov","webm"].contains((ref.name as NSString).pathExtension.lowercased()))
        } + entry.relatedAttachments.compactMap { store.chatFile($0,in:room.id) }
        let groupReadStatus = store.matrix.usesGroupReadStatus(room:room.id,assistant:row.assistant)
        let direct = !mine && row.assistant && store.agentIDs.contains(item.sender) &&
            room.members.keys.allSatisfy { $0 == store.user || $0 == item.sender }
        let name = mine ? "你" : room.members[item.sender] ?? item.sender
        let hasStatus = entry.streaming || item.notice(for:store.user) != nil || feed.stopped.contains(item.id) ||
            feed.stopped.contains(entry.id) || feed.phases[item.id] == .unavailable
        let time = Date(timeIntervalSince1970:item.timestamp/1000)
        let content = HStack(alignment:.top,spacing:9) {
            if mine { Spacer(minLength:32) }
            else if !direct && grouped { Color.clear.frame(width:30,height:1) }
            else if !direct { Avatar(store:store,name:name,pictures:[store.portrait(item.sender,in:room)],size:30) }
            VStack(alignment:mine ? .trailing : .leading,spacing:4) {
                if !mine && !grouped && (!direct || hasStatus) {
                    HStack(spacing:9) {
                        if !mine && !direct { Text(name).font(.system(size:13,weight:.medium)) }
                        Text(time,format:.dateTime.hour().minute()).font(.system(size:12)).foregroundStyle(Color.muted)
                            .help(time.formatted())
                        if feed.stopped.contains(item.id) || feed.stopped.contains(entry.id) { Text("已停止").foregroundStyle(.secondary) }
                        else if feed.phases[item.id] == .unavailable && feed.process[item.id] == nil {
                            Text("运行不可用").foregroundStyle(Color.pendingTool)
                        }
                        else if entry.streaming && live == nil { Text("正在输出…").foregroundStyle(.secondary) }
                        if let notice = item.notice(for:store.user) {
                            if notice.reminder != nil && AssistantReminder(item,user:store.user) == nil { Label("主动提醒",systemImage:"bell") }
                            if notice.isMention { Text("@你") }
                        }
                    }.font(.system(size:13))
                }
                if let slideJump, let link = SlideJump.parse(item.body) {
                    Button("回看第 \(link.page) 页",systemImage:"rectangle.on.rectangle") {
                        slideJump(link)
                    }.buttonStyle(.link)
                }
                if let musicJump, let link = MusicJump.parse(item.body) {
                    Button("回听 " + FilmPoint.clock(link.start) + "–" + FilmPoint.clock(link.end),systemImage:"headphones") {
                        musicJump(link)
                    }.buttonStyle(.link)
                }
                if let filmJump, let (reference,point) = FilmPoint.parse(item.body) {
                    Button("定位到 " + FilmPoint.clock(point.seconds),systemImage:"play.rectangle") {
                        filmJump(FilmJump(reference:reference,point:point))
                    }.buttonStyle(.link)
                }
                if let ref = item.visibleReply(agent:store.agentIDs.contains(item.sender)) {
                    let original = all.first { $0.id == ref }
                    let quote = original.map { source in
                        source.hidingAssistantAddress(in:source.body,recipient:source.redundantAssistantRecipient(user:store.user,peer:peer))
                    }
                    Button("↪ " + (quote ?? "原消息暂不可用")) {
                        jump(ref,proxy:proxy)
                    }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !mine && store.agentIDs.contains(item.sender) && (live != nil || feed.process[item.id] != nil) {
                    process(feed.process[item.id] ?? [],id:entry.id,phase:feed.phases[item.id],live:live,
                            streaming:entry.streaming,continued:feed.continued.contains(item.id))
                }
                if let reminder = AssistantReminder(item,user:store.user) {
                    AssistantReminderCard(reminder:reminder,message:item,canFill:canWrite && draft.text.isEmpty && draft.file == nil && draft.edit == nil && draft.quote == nil) { text in
                        store.drafts[room.id,default:Draft()].text = text
                        store.drafts[room.id]?.transaction = UUID().uuidString
                    }.frame(maxWidth:520,alignment:.leading).id(item.id)
                } else if store.agentIDs.contains(item.sender), let title = item.modelHealthTitle {
                    DisclosureGroup(title) { Text(item.body).textSelection(.enabled) }
                        .font(.caption).foregroundStyle(.secondary)
                } else if !visibleText.isEmpty && file?.name != entry.text && file?.path != entry.text && !(item.processOnly && feed.process[item.id] != nil)
                    && item.content["com.agentteams.execution"] == nil {
                    TimelineReply(mine:mine,agent:store.agentIDs.contains(item.sender),
                                  historical:historical && !entry.streaming && live == nil && !item.stopped) {
                        ChatMemberText(store:store,room:room,message:item,text:visibleText,hiddenRecipient:recipient).lineSpacing(4)
                            .font(.system(size:14)).fixedSize(horizontal:false,vertical:true)
                    }
                        .help(time.formatted())
                        .environment(\.openURL,OpenURLAction { url in
                            if let link = CollaborationLink(url.absoluteString) {
                                if store.task(for:link) != nil { store.openRoom(link.room) }
                                else { store.error = "暂时找不到该任务的协作房间，请刷新后重试。" }
                                return .handled
                            }
                            if !NSEvent.modifierFlags.contains(.command), let link = ChatWebLink(url) {
                                webLink = link
                                return .handled
                            }
                            return ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                        })
                }
                if !attachments.isEmpty {
                    TimelineFiles(store:store,files:attachments,mine:mine,captions:album.map(\.caption)) { media in chatMedia(media,mine:mine) }
                }
                if case .card(let secureMarker) = secureMarker, let managerInput {
                    ManagerSecureInputCard(context:managerInput,marker:secureMarker).id(managerInput.key + secureMarker.id)
                }
                if !mine && store.agentIDs.contains(item.sender) {
                    AgentCards(store:store,room:room,message:item)
                }
                if mine || (direct && !more && !hasStatus && !item.processOnly && live == nil && !entry.text.isEmpty) {
                    HStack(spacing:6) {
                        Text(Date(timeIntervalSince1970:max(item.timestamp,item.updatedAt)/1000),format:.dateTime.hour().minute())
                        if mine { ReadStatus(store:store,room:room,feed:feed,item:item,group:groupReadStatus) }
                        else if let elapsed = feed.elapsedLabel(for:item.id) { Text("· " + elapsed) }
                    }.font(.system(size:12)).foregroundStyle(Color.muted)
                }
            }
            if mine { Avatar(store:store,name:"我",pictures:[store.portrait(item.sender,in:room)],size:30) }
            else { Spacer(minLength:0) }
        }.contextMenu {
            if direct { Text(time.formatted()) }
            if let file, file.videoMessage, let task = file.task {
                Button("查看所属任务") { store.openTask(task) }
            }
            Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.text,forType:.string) }
            if searching { Button("定位原消息") { jump(item.id,proxy:proxy) } }
            if canWrite && draft.edit == nil {
                Button("引用回复") {
                    store.drafts[room.id,default:Draft()].quote = item
                    store.drafts[room.id]?.transaction = UUID().uuidString
                    focusDraft()
                }
            }
            if draft.thread == nil {
                Button("查看话题") {
                    returnID = bottom ? nil : tracker.top?.id
                    let root = item.content.thread ?? room.events[item.id]?.content.thread ?? item.id
                    Task {
                        guard await store.locate(room.id,event:root) else { retry = root; return }
                        if store.selected == room.id { store.switchThread(in:room.id,to:root) }
                    }
                }
            }
            if mine && canWrite {
                if item.content.text("msgtype") == "m.text",draft.edit == nil,draft.file == nil,!store.sending.contains(room.id),
                   room.events[item.id]?.type == "m.room.message",
                   item.content["com.agentteams.control"] == nil,item.content["com.agentteams.answer"] == nil {
                    Button("编辑") { store.drafts[room.id] = draft.editing(item); focusDraft() }
                }
                if canRedact { Button("撤回",role:.destructive) { retract = item } }
            }
        }
        return VStack(alignment:.leading,spacing:5) {
            content
            if awaitingReply, item.assistantWaitDeadline > .now {
                TimelineView(.explicit([.now, item.assistantWaitDeadline])) { _ in
                    if Date.now < item.assistantWaitDeadline {
                        ProgressView().controlSize(.small).accessibilityLabel("助手已读，等待回复")
                            .padding(.leading,row.assistant ? 0 : 38)
                    }
                }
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

}

private struct TimelineFiles<Content:View>:View {
    let store:Workspace
    let files:[WorkFile]
    let mine:Bool
    let captions:[String]
    @ViewBuilder let render:(WorkFile) -> Content
    @State private var expanded = false
    @State private var selection:String?

    var body:some View {
        let images = files.filter(\.imageMessage)
        let documents = files.filter { !$0.imageMessage && !$0.videoMessage }
        VStack(alignment:mine ? .trailing : .leading,spacing:6) {
            if let current = images.first(where:{ $0.id == selection }) ?? images.first {
                render(current)
                    .overlay(alignment:.topLeading) {
                        if images.count > 1, let i = images.firstIndex(where: { $0.id == current.id }) {
                            Text("\(i+1) / \(images.count)").font(.caption).foregroundStyle(.white)
                                .padding(5).background(.black.opacity(0.6),in:Capsule()).padding(7)
                        }
                    }
                if let i = images.firstIndex(where: { $0.id == current.id }), captions.indices.contains(i), !captions[i].isEmpty {
                    Text(verbatim:captions[i]).font(.callout).foregroundStyle(.secondary)
                }
                if images.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing:5) {
                            ForEach(Array(images.enumerated()),id:\.offset) { _, photo in
                                Button { selection = photo.id } label: {
                                    GalleryThumbnail(store:store,file:photo)
                                        .padding(3).overlay { if photo.id == current.id { RoundedRectangle(cornerRadius:9).stroke(Color.accentColor) } }
                                }.buttonStyle(.plain).help(photo.name).accessibilityLabel(photo.name)
                            }
                        }.padding(1)
                    }.frame(maxWidth:320)
                }
            }
            ForEach(Array(files.filter(\.videoMessage).enumerated()),id:\.offset) { _, file in render(file) }
            ForEach(Array(documents.prefix(expanded ? documents.count : 3).enumerated()),id:\.offset) { _, file in render(file) }
            if documents.count > 3 {
                Button(expanded ? "收起文件" : "展开其余 \(documents.count-3) 个文件") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.caption)
            }
        }
    }
}

private struct TimelineReply<Content: View>: View {
    let mine: Bool
    let agent: Bool
    let historical: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var height: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        let long = historical && !voiceOver && height > 127
        let folded = long && !expanded
        let dark = scheme == .dark
        let background = mine ? Color(rgb:dark ? 0x163829 : 0xedf8f1)
            : agent ? Color(rgb:dark ? 0x242628 : 0xf6f7f8) : Color.canvas
        VStack(alignment:.leading,spacing:4) {
            content()
                .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(maxHeight:folded ? 126 : nil,alignment:.top)
                .clipped()
                .mask {
                    if folded {
                        LinearGradient(stops:[.init(color:.black,location:0.85),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                    } else { Color.black }
                }
            if long {
                Button(expanded ? "收起" : "展开全文") { expanded.toggle() }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Color(rgb:dark ? 0xaaeaca : 0x18603e))
            }
        }.padding(.horizontal,12).padding(.vertical,9)
            .background(background,in:RoundedRectangle(cornerRadius:14))
    }
}

private struct UploadStyle: ProgressViewStyle {
    func makeBody(configuration:Configuration) -> some View {
        HStack(spacing:6) {
            ProgressView(value:configuration.fractionCompleted).progressViewStyle(.linear)
                .tint(Color.running).frame(minWidth:36,maxWidth:90)
            Text(configuration.fractionCompleted ?? 0,format:.percent.precision(.fractionLength(0)))
                .monospacedDigit().fixedSize()
        }.accessibilityLabel("正在上传附件")
    }
}

// Reposition the same editor and controls to preserve the insertion point and open menus.
struct ComposerLayout: Layout {
    let expanded: Bool
    private let gap:CGFloat = 6

    private func widths(_ width:CGFloat,_ views:Subviews) -> (left:CGFloat,editor:CGFloat,right:CGFloat) {
        let right = views[2].sizeThatFits(.unspecified).width
        let left = views[0].sizeThatFits(.init(width:width * 0.42,height:nil)).width
        return (left,expanded ? width : max(0,width - left - right - 2 * gap),right)
    }

    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        let width = min(proposal.width ?? 960,960)
        let sizes = widths(width,subviews)
        let tools = max(subviews[0].sizeThatFits(.init(width:sizes.left,height:nil)).height,
                        subviews[2].sizeThatFits(.unspecified).height)
        let editor = subviews[1].sizeThatFits(.init(width:sizes.editor,height:nil)).height
        return CGSize(width:width,height:expanded ? editor + gap + tools : max(editor,tools))
    }

    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let sizes = widths(bounds.width,subviews)
        let y = expanded ? bounds.maxY : bounds.midY
        subviews[0].place(at:CGPoint(x:bounds.minX,y:y),anchor:expanded ? .bottomLeading : .leading,
                          proposal:.init(width:sizes.left,height:nil))
        subviews[1].place(at:expanded ? bounds.origin : CGPoint(x:bounds.minX + sizes.left + gap,y:bounds.midY),
                          anchor:expanded ? .topLeading : .leading,proposal:.init(width:sizes.editor,height:nil))
        subviews[2].place(at:CGPoint(x:bounds.maxX,y:y),anchor:expanded ? .bottomTrailing : .trailing,
                          proposal:.init(width:sizes.right,height:nil))
    }
}

struct Composer: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    @FocusState.Binding var focused:Bool
    let focusDraft: () -> Void
    let onSend: () -> Void
    let active:[Execution]
    let assistant:Bool
    var embedded = false
    let group:Bool
    @State private var voice = VoiceInput()
    @Environment(\.scenePhase) private var phase
    @State private var recordingTarget:(account:UUID,transaction:String,run:Execution?)?
    @State private var selecting = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var queueOpen = false
    @State private var reading = false
    var queue: [QueuedDraft] { store.queues[room.id] ?? [] }
    var busy: Bool { store.sending.contains(room.id) || reading }
    var draft: Draft { store.drafts[room.id] ?? Draft() }
    var runs: [Execution] { active.filter { !store.isStopping($0,in:room.id) } }
    var run: Execution? {
        if draft.edit != nil { return nil }
        return runs.first { !$0.group || $0.agent == draft.target }
    }
    var destination: Execution? { run?.steer == true ? run : nil }
    var canSend: Bool { !busy && !draft.changesTarget(destination) && !voice.session.holdsSend && (draft.file != nil || !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
    func submit() {
        guard canSend else { return }
        let current = destination,transaction = draft.transaction,account = store.session?.id
        Task {
            guard store.session?.id == account,store.selected == room.id,
                  store.drafts[room.id]?.transaction == transaction else { return }
            if draft.edit == nil { onSend() }
            await store.send(room.id,run:current)
        }
    }
    private func acceptVoice() {
        guard voice.session.canInsert,let target = recordingTarget,phase == .active,
              store.selected == room.id,store.session?.id == target.account,
              draft.transaction == target.transaction,!busy else { voice.cancel(); return }
        let send = voice.session.shouldSend
        voice.insert(into:&store.drafts[room.id,default:Draft()])
        if send && target.run == destination { submit() }
        else { focusDraft() }
    }

    private var inputBar:some View {
        ComposerLayout(expanded:focused) {
            HStack(spacing:5) {
                Menu {
                    Group {
                        Button("照片图库") { choosingPhoto = true }
                        Button("本机文件或图片") { pick() }
                        Button("我的文件") { selecting = true }
                    }.disabled(draft.file != nil)
                    if let run,canSend,draft.attempt == nil {
                        Divider()
                        Button("排队发送") { store.enqueue(room.id,run:run); queueOpen = true }
                    }
                } label: {
                    Label("添加附件",systemImage:"plus").labelStyle(.iconOnly)
                        .frame(width:26,height:26).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("附件与排队发送")
                    .disabled(busy || draft.edit != nil)
                if !assistant {
                    Menu {
                        Button("取消指定") { store.drafts[room.id]?.target = ""; store.drafts[room.id]?.transaction = UUID().uuidString }
                        ForEach(room.members.keys.filter { $0 != store.user }.sorted(),id:\.self) { member in
                            Button(room.members[member] ?? member) {
                                store.drafts[room.id, default:Draft()].target = member
                                store.drafts[room.id]?.transaction = UUID().uuidString
                            }
                        }
                    } label: {
                        Label("提及成员",systemImage:"at").labelStyle(.iconOnly)
                            .frame(width:26,height:26).contentShape(Rectangle())
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("提及成员")
                        .disabled(busy || draft.edit != nil)
                }
                if let session = store.session {
                    ContextMeter(api:store.api,session:session,room:room,agents:store.agentIDs,
                                 group:group,runs:active) { id in
                        Avatar(store:store,name:room.members[id] ?? id,pictures:[store.portrait(id,in:room)],size:22)
                    }
                }
                if !draft.target.isEmpty {
                    Text(room.members[draft.target] ?? draft.target).lineLimit(1).font(.caption)
                }
            }
            TextField(run?.steer == true ? "补充当前任务…" : "输入消息…",text:Binding(get:{draft.text},set:{ value in
                store.drafts[room.id,default:Draft()].text = value
                store.drafts[room.id]?.transaction = UUID().uuidString
            }),axis:.vertical)
                .font(.system(size:14)).lineLimit(1...(focused ? 6 : 1)).textFieldStyle(.plain).focused($focused)
                .onPasteCommand(of:[.image]) { providers in
                    guard let item = providers.first else { return }
                    Task { await readAttachment { _ in try await Attachment.pasted(item) } }
                }
                .onKeyPress(keys:[.return],phases:.down) { key in
                    Self.handleReturn(in:NSApp.keyWindow?.firstResponder as? NSTextView,modifiers:key.modifiers,submit:submit)
                }
            HStack(spacing:9) {
                if store.listeningRoom == room.id {
                    Button("停止持续语音",systemImage:"stop.circle.fill") { store.listeningRoom = nil }
                        .labelStyle(.iconOnly).foregroundStyle(.red).help("停止持续语音")
                } else if let signed = store.signed {
                    let allowed = (embedded || assistant || store.records.contains { $0.room == room.id }) &&
                        draft.thread == nil && draft.edit == nil && draft.attempt == nil
                    VoiceControls(store:store,voice:voice,signed:signed,room:allowed ? room.id : nil) {
                        if store.drafts[room.id] == nil { store.drafts[room.id] = Draft() }
                        recordingTarget = (signed.account.id,draft.transaction,destination)
                    }.disabled(voice.session.holdsSend || busy)
                }
                Button(!busy && draft.attempt != nil ? "重试" : draft.edit != nil ? "更新" : "发送") { submit() }
                    .buttonStyle(Primary()).disabled(!canSend)
            }
        }
    }

    static func handleReturn(in editor:NSTextView?,modifiers:EventModifiers,submit:()->Void) -> KeyPress.Result {
        guard let editor,!editor.hasMarkedText() else { return .ignored }
        let keys = modifiers.subtracting([.capsLock,.numericPad])
        if keys == .shift {
            editor.insertText("\n",replacementRange:editor.selectedRange())
        } else if keys.isEmpty { submit() }
        else { return .ignored }
        return .handled
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if !queue.isEmpty {
                DisclosureGroup("排队 · \(queue.count)",isExpanded:$queueOpen) {
                    ScrollView {
                        ForEach(Array(queue.enumerated()),id:\.element.id) { index,entry in
                            HStack {
                                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                if entry.failed { Text("未发送").foregroundStyle(Color.danger) }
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
                    if !busy && draft.attempt != nil {
                        Text(file.uri == nil ? "上传失败" : "已上传，发送失败").foregroundStyle(Color.danger).fixedSize()
                    }
                    if !busy { Button("移除") { attach(nil) } }
                }.font(.caption)
            }
            if busy && store.uploads[room.id] == nil { ProgressView(reading ? "读取附件…" : "发送中…").controlSize(.small) }
            if !busy,draft.attempt != nil {
                HStack {
                    Text(draft.changesTarget(destination) ? "运行已变化，无法按原目标重试。" : "上次发送未确认。")
                        .foregroundStyle(Color.pendingTool)
                    Spacer()
                    Button("改为新草稿") {
                        store.drafts[room.id]?.transaction = UUID().uuidString
                        focusDraft()
                    }.controlSize(.small)
                }.font(.caption)
            }
            if let source = draft.quote ?? draft.edit?.message {
                HStack {
                    Text((draft.edit == nil ? "回复 · " : "编辑 · ") + source.body).lineLimit(1)
                    Spacer()
                    Button("取消") { store.drafts[room.id]?.cancelContext() }.disabled(busy)
                }.font(.caption)
            }
            if runs.count > 1 && run == nil && draft.edit == nil {
                Text("请用 @ 选择要补充的对象").font(.caption).foregroundStyle(Color.muted)
            }
            Group {
                if voice.session.phase != .idle {
                    VoicePanel(state:voice.session,levels:voice.levels,cancel:voice.cancel,
                               stop:{ voice.stop() },send:{ voice.stop(send:true) },insert:acceptVoice)
                } else { inputBar }
            }.padding(.horizontal,10).padding(.vertical,6)
                .background(Color.canvas,in:RoundedRectangle(cornerRadius:focused ? 14 : 20))
        }.padding(.horizontal,16).padding(.top,6).padding(.bottom,8).frame(maxWidth:960).frame(maxWidth:.infinity)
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
        .onChange(of:voice.session.phase) { _,next in
            if next == .ready { acceptVoice() }
        }
        .onChange(of:phase) { _,next in
            if next == .background || (next == .inactive && voice.session.phase != .authorizing) { voice.cancel() }
        }
        .onDisappear { voice.cancel() }
        .onChange(of:store.voiceComposer,initial:true) { _, request in
            guard let request, request.room == room.id else { return }
            store.voiceComposer = nil
            if request.panel == "queue" { queueOpen = true }
            if request.panel == "attach", !busy, store.canPost(room.id) { selecting = true }
        }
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
        let thread = draft.thread
        reading = true
        defer { reading = false }
        do {
            let file = try await read(login)
            guard store.session?.id == login.account.id,store.matrix.rooms[room.id]?.encrypted == false,
                  !store.isArchived(room.id),draft.thread == thread,draft.file == nil,draft.edit == nil else { return }
            attach(file)
        } catch { if store.session?.id == login.account.id { store.error = error.localizedDescription } }
    }
}
