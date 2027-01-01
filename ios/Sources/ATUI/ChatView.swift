import SwiftUI
import UniformTypeIdentifiers
import ATCore

// The pagination control is not conversation content. Count the actual layout,
// including folded progress, line wrapping and the user's text size.
struct HistoryFill: Equatable {
    let window: UUID
    let cursor: String
    static let controlHeight: CGFloat = 44

    init?(window:UUID, cursor:String?, content:CGFloat, viewport:CGFloat) {
        guard let cursor, viewport > 0, content - Self.controlHeight < viewport else { return nil }
        self.window = window
        self.cursor = cursor
    }
}

struct ChatView: View {
    @Bindable var store: AppStore
    let destination: RoomDestination
    var voiceNavigation: (() -> Void)? = nil
    var voiceAction: Binding<VoiceChatAction?>? = nil
    var listening: Binding<Bool>? = nil
    var navigating = false
    private var continuous: Bool { listening?.wrappedValue == true }
    @Environment(\.colorScheme) private var appearance
    @FocusState private var composerFocused: Bool
    #if os(iOS)
    @State private var visibleReply: String?
    @Environment(SpeechInput.self) private var voice
    @State private var previewDraft: UUID?
    @State private var correction = VoiceCorrection()
    private var voiceBusy: Bool { voice.draft.scope == key && voice.draft.busy }
    private var recordingBar: Bool { voice.draft.scope == key && voice.draft.showsRecordingBar }
    private var canSendVoice: Bool { voice.draft.phase == .recording && voice.draft.scope == key }
    #else
    private var voiceBusy: Bool { false }
    private var recordingBar: Bool { false }
    private var canSendVoice: Bool { false }
    #endif
    @State private var showQueue = false
    @State private var showMentions = false
    @State private var selection: Range<String.Index>?
    private var cursor: Int? {
        guard let range = selection, range.isEmpty, range.upperBound <= draft.text.endIndex, let index = range.lowerBound.samePosition(in:draft.text) else { return nil }
        return draft.text.distance(from:draft.text.startIndex,to:index)
    }
    @State private var selectingTopic = false
    @State private var creatingTopic = false
    @State private var ready = false
    @State private var roomError: String?
    @State private var loadingHistory = false
    @State private var measuredFill: HistoryFill?
    @State private var fillWindow: UUID?
    @State private var requestedPages = Set<String>()
    @State private var historyPull: Task<Void,Never>?
    @State private var failedHistoryCursor: String?
    @State private var legacyPull: Date?
    @State private var legacyAtTop = false
    @State private var frames = HistoryFrames()
    @State private var timelineCache = TimelineCache()
    @State private var restoreAnchor: HistoryFrames.Anchor?
    @State private var searching = false
    @State private var voiceSearchTerm = ""
    @State private var voiceSearchRevision = UUID()
    @State private var assistantActions = false
    @State private var assistantSettings = false
    @State private var searchTarget: String?
    @State private var searchSummary: (event:String,step:String)?
    @State private var pendingToolJump = false
    @State private var failedSearchTarget: String?
    @State private var thread: String?
    @State private var threadOrigin: String?
    @State private var context = false
    @State private var shelf: ConversationShelf?
    @State private var reading: ChatMessage?
    @State private var attachmentPicker: AttachButton.Picker?
    @State private var previewFile: BrowserFile?
    @State private var previewAnchor: HistoryFrames.Anchor?
    @State private var following = true
    @State private var newMessages = false
    @State private var scrollTarget: String?
    @State private var jumpAnchor: String?
    @State private var flash: UUID?
    @State private var mentionTarget: String?
    @State private var locating = false
    @State private var retract: ChatMessage?
    @State private var readPosition = AppStore.ReadPosition.latest
    @State private var marking: String?
    @State private var failedRead: String?
    @State private var visible = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var room: ChatRoom? { store.matrix.rooms[destination.id]?.displayingTeami(store.managers.first?.matrixUserID) }
    private var secureInput: ManagerChatContext? {
        guard !searching, thread == nil, let session = store.session, let room,
              let target = store.secureInputManager(destination) else { return nil }
        let current = destination
        return ManagerChatContext(session:session,room:room.id,manager:target,api:store.api) {
            store.session?.id == session.id && store.secureInputManager(current) == target
        }
    }

    private var displayTitle: String {
        guard let parent = destination.parentID else {
            guard destination.target == nil else { return destination.name }
            return store.tasks.chatTitle(room:destination.id, fallback:destination.name)
        }
        return store.topics[parent]?.first(where: { $0.roomId == destination.id })?.title ?? destination.name
    }
    private var isAssistant: Bool { store.topicParent(destination) != nil }
    private var groupReadStatus: Bool {
        store.matrix.usesGroupReadStatus(room:destination.id,assistant:isAssistant)
    }
    private var runs: [Execution] { store.active(destination.id) }
    private var selectedRun: Execution? {
        store.executionTarget(destination,targets:draft.targets)
    }
    private var route: SendRoute { store.sendRoute(draft,room:destination.id,selected:selectedRun) }
    private var writable: Bool { destination.newTopic || store.canPost(destination.id) }
    private var canRetract: Bool { store.canPost(destination.id,event:"m.room.redaction") }
    private var sending: Bool { creatingTopic || store.sending(in:destination.id) }
    private var changedTarget: Bool { draft.changedTarget(route, selected:selectedRun) }
    private var key: String { destination.id + "|" + (thread ?? "") }
    private var draft: Draft {
        get { store.drafts[key] ?? Draft() }
        nonmutating set {
            var next = newValue
            next.edited()
            store.drafts[key] = next
        }
    }

    private var timelineCovered: Bool {
        searching || context || shelf != nil || reading != nil || attachmentPicker != nil || retract != nil ||
            (showQueue && size.isAccessibilitySize)
    }

    private var showsReturn: Bool {
        readPosition == .unavailable || ((jumpAnchor != nil || readPosition.target != nil) && !following && thread == nil)
    }

    private var latestButton: some View {
        Button {
            thread = nil
            if readPosition == .unavailable {
                readPosition = .latest
                roomError = nil
            }
            scrollTarget = "bottom"
            newMessages = false
        } label: {
            Label(newMessages ? "新消息" : "回到最新",systemImage:"arrow.down")
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                .padding(.horizontal,12).frame(minHeight:44)
                .background(Color.surface,in:Capsule())
                .overlay { Capsule().strokeBorder(Color.line) }
                .contentShape(Capsule())
        }.buttonStyle(.plain).shadow(color:.black.opacity(0.12),radius:5,y:2)
            .padding(.trailing,12).padding(.bottom,8)
    }

    private var showsConversationTools: Bool {
        ready && isAssistant && !searching && thread == nil && room?.encrypted != true
    }

    private var conversation: some View {
        // Resize the timeline once with its sibling editor. A bottom safe-area
        // inset changes both the scroll insets and the viewport during keyboard
        // transitions, leaving lazy rows outside the visible region.
        VStack(spacing:0) {
            if destination.newTopic {
                VStack(spacing:12) {
                    Image(systemName:"message").font(.largeTitle).foregroundStyle(.green)
                    Text("想聊点什么？").font(.headline)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { timelineContent }
            composerInset
        }
    }

    private var timelineContent: some View {
        VStack(spacing: 0) {
            SyncFailure(store:store)
            if !store.reconnecting, let error = roomError {
                HStack {
                    ErrorBanner(text: error)
                    Button("重试") {
                        if let failedSearchTarget { searchTarget = failedSearchTarget }
                        else { Task { await prepare() } }
                    }.buttonStyle(ActionStyle(primary: false))
                }
            }
            if let failedRead, failedRead != room?.fullyRead,
               (following && failedRead == room?.latestEventID || failedRead == mentionTarget),
               !store.reconnecting, thread == nil, !searching, roomError == nil, !store.readOnly.contains(destination.id) {
                HStack {
                    Label("已读状态未同步",systemImage:"exclamationmark.circle")
                        .font(.meta).foregroundStyle(Color.waiting)
                    Spacer()
                    Button("重试") { acknowledge() }.buttonStyle(ActionStyle(primary:false))
                        .accessibilityLabel("重试同步已读状态").disabled(marking != nil)
                }.padding(.horizontal,12)
            }
            if room?.encrypted == true { Text("加密房间请使用支持端到端加密的客户端。") }
            else {
                if let thread, !searching {
                    Button("返回完整会话") { self.thread = nil; scrollTarget = threadOrigin ?? thread; threadOrigin = nil }.frame(minHeight: 44)
                }
                timeline.overlay(alignment:.bottomTrailing) {
                    if !searching && (showsReturn || (thread != nil && newMessages) ||
                                      (ready && thread == nil && !following && !locating)) {
                        latestButton
                    }
                }
                .allowsHitTesting(!searching)
                .accessibilityHidden(searching)
                .overlay(alignment:.trailing) {
                    if showsConversationTools {
                        ConversationTools(unread:store.conversationTasks.unread.contains(destination.id),
                                          creations:store.conversationTasks.creations[destination.id] ?? [],
                                          active:visible && phase == .active && !timelineCovered,
                                          voiceNavigation:voiceNavigation) { item in
                            composerFocused = false
                            shelf = item
                        }.id(destination.id)
                    }
                }
                .overlay(alignment:.top) {
                    if searching, let room {
                        RoomSearchView(store:store,room:room,loadingHistory:loadingHistory,older:older,initialTerm:voiceSearchTerm) { id, step in
                            searchSummary = step.map { (id,$0.id) }
                            pendingToolJump = step.map { !$0.thinking || size.isAccessibilitySize } ?? false
                            searching = false
                            searchTarget = id
                        }.id(store.session?.id).id(voiceSearchRevision)
                    }
                }
                if searchTarget != nil && loadingHistory { ProgressView("正在定位历史消息…").font(.meta) }
                if !store.reconnecting && !ready && roomError == nil && room?.messages.isEmpty != false {
                    ProgressView("正在连接房间…").padding()
                }
            }
        }
        .background(Color.surface)
        #if os(iOS)
        .overlay {
            if !showsConversationTools, let voiceNavigation { VoiceNavigationDock(action:voiceNavigation) }
        }
        #endif
    }

    @ViewBuilder private var composerInset: some View {
        if store.readOnly.contains(destination.id) {
            Label("已归档 · 只读",systemImage:"archivebox")
                .frame(maxWidth:.infinity,minHeight:44).background(Color.surface)
                .overlay(alignment:.top) { Divider() }
        }
        else if room?.encrypted != true && !searching {
            composer
        }
    }

    private var conversationWithNavigation: some View {
        conversation
        .overlayPreferenceValue(ElapsedTip.self) { tip in
            if let tip {
                GeometryReader { geometry in
                    let rect = geometry[tip.bounds]
                    let above = rect.midY > geometry.size.height / 2
                    Text(verbatim:tip.text)
                        .font(.meta.monospacedDigit()).foregroundStyle(Color.ink)
                        .padding(.horizontal,12).padding(.vertical,8)
                        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                        .shadow(color:.black.opacity(0.12),radius:6,y:2)
                        .padding(.horizontal,12)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:above ? .bottomLeading : .topLeading)
                        .padding(.top,above ? 0 : max(0,rect.maxY + 6))
                        .padding(.bottom,above ? max(0,geometry.size.height - rect.minY + 6) : 0)
                        .accessibilityIdentifier("chat.tool.elapsed.tip")
                }.allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge:.top,spacing:0) {
            if isAssistant && !searching && !size.isAccessibilitySize {
                Color.clear.frame(height:24).allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                if isAssistant && !searching {
                    let identity = store.topicParent(destination)
                    let agent = identity?.target.flatMap { target in
                        store.allAssistants.first { $0.matrixUserID == target }
                    }
                    let online = agent?.isOnline
                    let role = identity?.team.map { "团队助手 · " + $0 } ?? "AgentTeams 平台助手"
                    AssistantIdentity(store:store,roomID:destination.id,parentID:destination.parentID,name:displayTitle,role:destination.parentID == nil ? role : identity?.name ?? role,online:online) {
                        assistantActions = true
                    }.popover(isPresented:$assistantActions) {
                        VStack(alignment:.leading,spacing:0) {
                            RoomTokenMeter(api:store.api,session:store.session,room:destination.id).id(destination.id)
                            Text(agent?.isSleeping == true ? role + " · 助手休眠中" : (online == false ? role + " · 助手不在线" : role))
                                .font(.meta).foregroundStyle(Color.muted).padding(.vertical,8)
                            Divider()
                            Button { assistantSettings = true } label: {
                                Label("提醒设置",systemImage:"wrench").frame(minHeight:44)
                            }
                        }.font(.callout).buttonStyle(.plain).padding(.horizontal,16).padding(.vertical,4)
                            .fixedSize().presentationCompactAdaptation(.popover)
                            .sheet(isPresented:$assistantSettings) {
                                NavigationStack {
                                    List { ReminderSettings(store:store,destination:destination) }
                                        .detailBar("提醒设置").toolbar { Button("完成") { assistantSettings = false } }
                                }
                            }
                    }
                } else {
                    let role = destination.target == nil ? "\(room?.members.count ?? 0) 位成员" : destination.team.map { "团队助手 · " + $0 } ?? "AgentTeams 平台助手"
                    HStack(spacing: 8) {
                        Avatar(store: store, roomID: destination.id, side: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(displayTitle).font(.bar).lineLimit(1)
                                .accessibilityLabel(displayTitle + "、" + role)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("chat.heading")
                            HStack(spacing:6) {
                                Text(role).font(.meta).foregroundStyle(Color.muted).accessibilityHidden(true)
                                RoomTokenMeter(api:store.api,session:store.session,room:destination.id).id(destination.id)
                            }.lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            ToolbarItem {
                Button {
                    if !searching { searchSummary = nil; voiceSearchTerm = "" }
                    searching.toggle()
                } label: {
                    Image(systemName:searching ? "xmark" : "magnifyingglass")
                }.accessibilityLabel(searching ? "关闭搜索" : "搜索会话")
                    .disabled(!ready || room?.encrypted == true || locating || searchTarget != nil)
            }
            ToolbarItem {
                Button { context = true } label: { Image(systemName: "ellipsis") }.accessibilityLabel("会话上下文")
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(isAssistant && !searching ? Color.clear :
                           (appearance == .dark ? Color.rgb(0x22252B) : Color.white), for: .navigationBar)
        .toolbarBackground(isAssistant && !searching ? .hidden : .visible, for: .navigationBar)
        .toolbarColorScheme(appearance,for:.navigationBar)
        .navigationDestination(item:$previewDraft) { id in
            if let file = draft.attachment, file.id == id { DraftPreview(file:file) }
        }
        #endif
        .navigationDestination(item:$previewFile) { file in
            FilePreview(store:store,file:file)
        }
        .onChange(of:store.queues[destination.id]?.isEmpty != false) { _, empty in
            if empty { showQueue = false }
        }
        .sheet(isPresented: $context) {
            roomContext.presentationDetents(isAssistant ? [.medium,.large] : [.large])
        }
        .onChange(of:navigating) { _, active in
            if active { shelf = nil; context = false }
        }
        .sheet(item:$shelf) { item in
            ConversationPanel(store:store,roomID:destination.id,item:item)
                #if os(iOS)
                .overlay(alignment:.trailing) {
                    if continuous { VoiceNavigationDock(action:{}) }
                }
                #endif
        }
        .sheet(item:$reading) { selected in
            NavigationStack {
                receiptList(selected)
                .detailBar("阅读状态").toolbar { Button("返回会话") { reading = nil } }
            }.presentationDetents([.medium,.large])
        }
    }

    private var historyAnchor: HistoryFill? {
        guard ready, !locating, thread == nil, let room, let measuredFill,
              room.historyWindow == measuredFill.window, room.previousBatch == measuredFill.cursor,
              !room.encrypted, !store.readOnly.contains(destination.id) else { return nil }
        return measuredFill
    }

    private var visibleConversation: some View {
        conversationWithNavigation
        .overlay(alignment:.leading) {
            if let parent = store.topicParent(destination) {
                TopicSwitcher(store:store,parent:parent,selected:destination,expanded:$selectingTopic)
            }
        }
        .onChange(of:!timelineCovered && thread == nil && !assistantSettings && !selectingTopic && previewFile == nil,
                  initial:true) { _, open in
            if open { store.visibleSpeechRoom = destination.id }
            else if store.visibleSpeechRoom == destination.id { store.visibleSpeechRoom = nil }
        }
        .onAppear { visible = true; acknowledge() }
        .onChange(of:runs.isEmpty) { _,finished in
            if finished, visible, phase == .active, isAssistant {
                Task { await store.refresh() }
            }
        }
        .onChange(of:previewFile) { _, file in
            guard file == nil, let previewAnchor else { return }
            self.previewAnchor = nil
            // The source can be outside the lazy stack until navigation has finished.
            if !following, scrollTarget == nil, frames.needsRestore(previewAnchor) {
                restoreAnchor = previewAnchor
            }
        }
        .onDisappear {
            if store.visibleSpeechRoom == destination.id { store.visibleSpeechRoom = nil }
            historyPull?.cancel(); visible = false; showMentions = false; restoreAnchor = nil
        }
        .onChange(of:key) { _,_ in historyPull?.cancel() }
    }

    private var interactiveConversation: some View {
        visibleConversation
        .onChange(of:voiceAction?.wrappedValue, initial:true) { _, action in
            guard let action,
                  case .room(let current) = store.path.last, current.id == destination.id else { return }
            if case .roomSearch(let id,_) = action, id != destination.id { return }
            if case .roomPanel(let id,_) = action, id != destination.id { return }
            voiceAction?.wrappedValue = nil
            composerFocused = false
            switch action {
            case .roomPanel(_,let panel):
                if panel == .chatFiles { shelf = .files }
                else { context = true }
            case .tasks: shelf = .tasks
            case .files: shelf = .files
            case .context: context = true
            case .locate(let id,let scope,let target):
                guard id == destination.id, let room, !room.encrypted else { return }
                let event = voiceMessageID(scope,room:room,user:store.session?.userID ?? "")
                switch scope {
                case "latest_message","activity":
                    thread = nil; scrollTarget = "bottom"; newMessages = false
                case "members": context = true
                case "gallery": shelf = .files
                case "queue": showQueue = true
                case "attach": if writable && !sending && draft.edit == nil { attachmentPicker = .workspace }
                case "mention":
                    let ids = room.members.keys.filter { $0.localizedCaseInsensitiveContains(target) || room.members[$0]?.localizedCaseInsensitiveContains(target) == true }
                    if ids.count == 1, writable, !sending, draft.edit == nil, draft.mention == nil { draft.mention = ids[0] }
                    else { showMentions = true }
                default:
                    guard let event else { store.error = "已加载的会话中没有匹配消息"; return }
                    if scope == "readers" { reading = room.messages.first { $0.id == event } }
                    else if scope == "reply" {
                        if writable && !sending && draft.edit == nil && draft.reply == nil { draft.reply = event; composerFocused = true }
                    } else {
                        thread = scope == "thread" ? event : nil
                        scrollTarget = event
                    }
                }
            case .insertDraft(let id,let content):
                guard id == destination.id, visible, writable, !sending, !draft.busy,
                      draft.edit == nil, draft.failedRoute == nil, !timelineCovered else {
                    store.error = "当前输入框不可用，未填入或发送。"
                    return
                }
                draft.text += (draft.text.isEmpty ? "" : " ") + content
                composerFocused = true
            case .topics: selectingTopic = true
            case .search(let term), .roomSearch(_,let term):
                searchSummary = nil
                voiceSearchTerm = term
                voiceSearchRevision = UUID()
                searching = true
            }
        }
        .onChange(of:key) { showMentions = false; selection = nil; restoreAnchor = nil; previewAnchor = nil; legacyPull = nil }
        .onChange(of:draft.edit) { showMentions = false; selection = nil }
        .onChange(of:phase) { _, active in if active == .active { acknowledge() } }
        .task { if destination.newTopic { ready = true } else if !ready { await prepare() } }
        .onChange(of:store.reconnecting) { wasReconnecting, reconnecting in
            guard wasReconnecting, !reconnecting, visible else { return }
            if !ready, roomError != nil { Task { await prepare() } }
            else if failedRead != nil { acknowledge() }
        }
        .onChange(of:timelineCovered) { _, covered in
            if !covered { acknowledge() }
        }
    }

    var body: some View {
        interactiveConversation
        .task(id:searchTarget) {
            guard let id = searchTarget else { return }
            roomError = nil
            await locate(id)
            guard !Task.isCancelled else { return }
            if roomError != nil {
                failedSearchTarget = id
                searchTarget = nil
            } else {
                failedSearchTarget = nil
            }
        }
        // Bind each task to the layout that created it. A cancelled task for
        // the previous layout must never claim the newly measured cursor.
        .task(id:historyAnchor) { [page = historyAnchor] in
            guard let page, !Task.isCancelled, !loadingHistory, page == historyAnchor else { return }
            if fillWindow != page.window {
                fillWindow = page.window
                requestedPages.removeAll()
                failedHistoryCursor = nil
            }
            guard !requestedPages.contains(page.cursor) else { return }
            loadingHistory = true
            defer { loadingHistory = false }
            do {
                try await store.loadOpeningHistory(destination.id,page:page)
                if !Task.isCancelled { requestedPages.insert(page.cursor) }
            } catch {
                if !Task.isCancelled && historyAnchor == page { failedHistoryCursor = page.cursor }
            }
        }
        .task(id:room?.missingEditRoots) {
            guard ready, !locating, room?.missingEditRoots.isEmpty == false else { return }
            do { try await store.recoverEdits(destination.id) }
            catch { if !Task.isCancelled { roomError = connectionMessage(error) } }
        }
        .onChange(of: room?.id) { _, id in
            if id == nil { ready = false; roomError = "你已离开这个房间。" }
        }
        .confirmationDialog("撤回这条消息？", isPresented: Binding(get: { retract != nil }, set: { if !$0 { retract = nil } }), presenting: retract) { message in
            Button("撤回", role: .destructive) {
                Task {
                    guard let session = store.session, session.userID == message.sender, canRetract else { return }
                    do { try await store.api.redact(session, room: destination.id, event: message.id, transactionID: UUID().uuidString) }
                    catch { roomError = error.localizedDescription }
                }
            }
        }
    }

    private func receiptList(_ selected: ChatMessage) -> some View {
        let agents = Set(store.allAssistants.compactMap(\.matrixUserID))
        let current = room?.messages.first { $0.id == selected.id }
        let readers = current.flatMap { room?.readers(of:$0,agents:agents,humans:store.humanIDs,
                                                     includeUnconfirmed:groupReadStatus) } ?? []
        let results = current.flatMap { room?.supplementReceipts(for:$0) } ?? []
        let readersFirst = (readers.filter(\.read) + readers.filter { !$0.read }).map(\.id)
        let supplementUsers = results.map(\.id)
        let ids = groupReadStatus ? readersFirst + supplementUsers.filter { !readersFirst.contains($0) }
            : supplementUsers + readersFirst.filter { !supplementUsers.contains($0) }
        return List {
            ForEach(ids,id:\.self) { id in
                let reader = readers.first { $0.id == id }
                let result = results.first { $0.id == id }
                let manager = store.managers.first?.matrixUserID == id
                let name = manager ? "Teami" : reader?.name ?? room?.members[id] ?? id
                HStack {
                    Avatar(store:store,roomID:destination.id,userID:id,side:26)
                    VStack(alignment:.leading,spacing:3) {
                        Text(name).font(.copy)
                        if !manager && name != id && (groupReadStatus || result != nil) {
                            Text(id).font(.meta).foregroundStyle(Color.muted)
                        }
                        if let result {
                            Text(result.detail).font(.meta)
                                .foregroundStyle(result.status == .accepted ? Color.running : Color.waiting)
                        }
                    }
                    Spacer()
                    if let reader { Text(reader.read ? "已读" : "未读").font(.meta).foregroundStyle(Color.muted) }
                }
            }
        }
        .overlay { if readers.isEmpty && results.isEmpty { Text("暂无阅读状态").foregroundStyle(Color.muted) } }
    }

    private var roomContext: some View {
        let agents = Set(store.allAssistants.compactMap(\.matrixUserID))
        let rows = room?.conversation(agents:agents) ?? []
        let (files, photos) = roomFiles(rows,teams:store.teams)
        let tasks = isAssistant ? store.conversationTasks.list(destination.id,in:store.tasks)
            : store.tasks.filter { $0.roomID == destination.id }
        return NavigationStack {
            List {
                if isAssistant {
                    if let parent = store.topicParent(destination) {
                        NavigationLink {
                            TopicArchiveList(store:store,parent:parent)
                        } label: {
                            Label("已归档会话",systemImage:"archivebox")
                        }.accessibilityIdentifier("topics.archive.current")
                    }
                }
                if !tasks.isEmpty {
                    ConversationTaskSection(store:store,tasks:tasks,roomID:destination.id,context:$context)
                }
                if isAssistant {
                    ReminderSettings(store: store, destination: destination)
                }
                Section("成员") {
                    ForEach(room?.members.keys.sorted() ?? [], id: \.self) { id in
                        HStack {
                            Avatar(store: store, roomID: destination.id, userID: id, side: 26)
                            LabeledContent(room?.members[id] ?? id, value: store.memberRole(id,room:destination.id))
                        }
                    }
                }
                if !files.isEmpty {
                    Section("会话文件") {
                        if photos.count > 1 { ChatImageGallery(store:store,files:photos).id(store.session?.id) }
                        ForEach(Array(files.enumerated()),id:\.offset) { _, file in
                            FileRow(store:store,item:file,inList:true).id(file)
                        }
                    }
                }
                Section("活动") {
                    ForEach(rows.suffix(5).reversed()) { row in
                        Button {
                            context = false
                            thread = nil
                            scrollTarget = row.id
                        } label: {
                            VStack(alignment:.leading,spacing:3) {
                                HStack {
                                    Text(room?.members[row.message.sender] ?? row.message.sender).lineLimit(1)
                                    Spacer()
                                    Text(Date(timeIntervalSince1970:row.message.timestamp / 1000),style:.time)
                                }.font(.meta).foregroundStyle(Color.muted)
                                Text(row.activityTitle).lineLimit(2)
                            }.frame(minHeight:44)
                        }
                    }
                }
            }.detailBar("会话上下文").toolbar { Button("返回会话") { context = false } }
        }
    }

    // A mixed-height lazy stack can repeatedly re-estimate the last video
    // and reply during a fling. Keep the visible tail measured, leaving older
    // rows lazy. A stable boundary prevents a new event from moving every row
    // between stacks and resetting its local disclosure state.
    @State private var tailStart: String?
    private static let pageSize = 12
    #if !os(iOS)
    @State private var measuredLayout: Bool?
    #endif

    @ViewBuilder private func timelineStack<Content: View>(measured: Bool, @ViewBuilder content: () -> Content) -> some View {
        if measured {
            VStack(spacing:7,content:content).scrollTargetLayout()
        } else {
            LazyVStack(spacing:7,content:content).scrollTargetLayout()
        }
    }

    // The stack already supplies 7 pt. Keep media with its caption, and
    // use more space between independent replies without repeating the sender.
    private func replyInset(_ rows: [ConversationRow], at index: Int, assistant: Bool) -> CGFloat {
        guard assistant, index > 0 else { return 0 }
        let current = rows[index].message
        let previous = rows[index-1].message
        guard current.sender == destination.target else { return 0 }
        guard previous.sender == current.sender else { return 0 }
        if current.runID != nil && current.runID == previous.runID { return 0 }
        let nearby = abs(current.timestamp - previous.timestamp) <= 300_000
        if nearby && (current.attachment != nil || previous.attachment != nil) { return 1 }
        return nearby && current.runID == previous.runID ? 7 : 15
    }

    // Matrix acknowledges as soon as the tail is visible. Freeze the prior
    // receipt so that this acknowledgement cannot collapse text under the reader.
    @State private var readOnEntry: Double?

    private var timeline: some View {
        let agents = Set(store.allAssistants.compactMap(\.matrixUserID))
        let humans = store.humanIDs
        // Resolve the room directory once per timeline, not once per bubble.
        let assistant = store.topicParent(destination)
        let peer = assistant.flatMap { assistant in
            if let target = assistant.target { return target }
            let candidates = room?.members.keys.filter { agents.contains($0) } ?? []
            return candidates.count == 1 ? candidates.first : nil
        }
        let showGroupReads = store.matrix.usesGroupReadStatus(room:destination.id,assistant:assistant != nil)
        let allRows = timelineCache.rows(in:room,agents:agents,thread:thread,assistant:assistant != nil,
                                          live:following && ready && !loadingHistory && visible)
        let manager = secureInput
        let allMessages = allRows.map(\.message)
        let inputs = manager?.inputs(in:allMessages,events:room?.events ?? [:])
        let markers = inputs?.markers ?? [:]
        let hidden = inputs?.hidden ?? []
        let messages = hidden.isEmpty ? allRows : allRows.filter { !hidden.contains($0.message.id) }
        let measuredStart = tailStart.flatMap { id in messages.firstIndex { $0.id == id } }
        let startIndex = measuredStart ?? max(0,messages.count - Self.pageSize)
        #if os(iOS)
        // Only older history is lazy. Keep the reply and bottom anchor in
        // the measured outer stack, including on the first nonempty render.
        let measureRows = true
        let boundary = HistoryFrames.visibleBoundary(count:messages.count, measuredStart:measuredStart,
                                                     pageSize:Self.pageSize, following:following)
        #else
        let measureRows = measuredLayout ?? (!messages.isEmpty && messages.count <= 16 &&
            (destination.parentID != nil || (assistant == nil && store.tasks.contains { $0.roomID == destination.id })))
        let boundary = measureRows ? messages.count : startIndex
        let pages = stride(from:boundary,to:messages.count,by:Self.pageSize).map { start in
            (id:"page:" + messages[start].id, range:start..<min(start + Self.pageSize,messages.count))
        }
        #endif
        let chatMessages = hidden.isEmpty ? allMessages : messages.map(\.message)
        #if os(iOS)
        let groupChat = showGroupReads
        #else
        let groupChat = false
        #endif
        let historyEnd = chatHistoryBoundary(chatMessages, group:groupChat, peer:peer, user:store.session?.userID)
        #if os(iOS)
        let readThrough = room?.fullyRead.flatMap { room?.events[$0]?.timestamp }
        #endif
        let pendingReply = store.session.flatMap { room?.awaitingAssistantReply(in:allMessages,user:$0.userID,agents:agents) }
        let turnDurations = timelineCache.turnDurations
        let selected = thread == nil ? selectedRun : nil
        let actionRow = selected.flatMap { run in
            messages.last { row in
                (row.message.execution != nil || row.process != nil) && run.matches(row.message,room:destination.id)
            }?.id
        }
        let last = room?.latestEventID
        let firstIDs = HistoryFrames.candidates(messages)
        let first = messages.first?.id
        let loadHistory = { pageBack(firstIDs,before:first) }
        return ScrollViewReader { proxy in
            ScrollView {
                let rows = { (range: Range<Int>) in
                    ForEach(range.map { (offset:$0,element:messages[$0]) }, id: \.element.id) { index, row in
                        let message = row.message
                        #if os(iOS)
                        let fold = groupChat || (message.sender == peer && message.wasReadForPreview(onEntry:readOnEntry, through:readThrough, followedByPrompt:index < historyEnd))
                        #else
                        let fold = message.sender == peer && index < historyEnd
                        #endif
                        let date = Date(timeIntervalSince1970: message.timestamp / 1000)
                        VStack(spacing: 9) {
                            if index == 0 || !Calendar.current.isDate(date, inSameDayAs: Date(timeIntervalSince1970: messages[index-1].message.timestamp / 1000)) {
                                HStack {
                                    Color.line.frame(height: 1)
                                    Text(date, format: .dateTime.month().day()).fixedSize().font(.meta).accessibilityAddTraits(.isHeader)
                                    Color.line.frame(height: 1)
                                }.foregroundStyle(Color.muted)
                            }
                            if thread == nil, case let .divider(firstUnread) = readPosition, row.eventIDs.contains(firstUnread) {
                                HStack {
                                    Color.line.frame(height:1)
                                    Text("以下为未读消息").font(.meta).foregroundStyle(Color.muted).fixedSize().accessibilityAddTraits(.isHeader)
                                    Color.line.frame(height:1)
                                }
                            }
                            let match = searchSummary.flatMap { searchTarget == nil && row.eventIDs.contains($0.event) ? $0.step : nil }
                            bubble(message, process: row.process, showsProcessBody:row.processOrigin != nil, relatedAttachments:row.relatedAttachments, agents: agents, humans: humans,
                                   searchSummary:match,elapsed:turnDurations[row.id],control:row.id == actionRow ? selected : nil,
                                   managerInput:manager,secureMarker:markers[message.id],peer:peer,groupReadStatus:showGroupReads,
                                   groupChat:groupChat, historicalAnswer:fold)
                                #if os(iOS)
                                .modifier(ReadingLatestMessage(revision: index == messages.count - 1 ? max(message.timestamp, message.updatedAt) : nil))
                                #endif
                                .padding(.top,replyInset(messages,at:index,assistant:assistant != nil))
                                .background {
                                    if index < 3 || draft.reply == message.id || message.content["url"]?.string?.hasPrefix("mxc://") == true {
                                        Color.clear.onGeometryChange(for:HistoryFrames.Anchor?.self) { geometry in
                                            let rect = geometry.frame(in:.scrollView)
                                            guard let height = geometry.bounds(of:.scrollView)?.height else { return nil }
                                            return HistoryFrames.Anchor.visible(row.id,frame:rect,viewport:height,
                                                                                screenY:geometry.frame(in:.global).minY,includeClipped:index < 3)
                                        } action: { anchor in
                                            guard let anchor else { frames.remove(row.id); return }
                                            frames.record(anchor)
                                            if visible, !following, scrollTarget == nil, let saved = previewAnchor,
                                               saved.id == row.id, abs(saved.correction(at:anchor.screenY)) > 1 {
                                                previewAnchor = nil
                                                restoreAnchor = saved
                                            }
                                        }.onDisappear { frames.remove(row.id) }
                                    }
                                }
                                #if os(iOS)
                                .background {
                                    if index < 3 {
                                        HistoryMarker(id:row.id,frames:frames).allowsHitTesting(false)
                                    }
                                    if let saved = restoreAnchor, row.eventIDs.contains(saved.id) {
                                        HistoryOffset(anchor:$restoreAnchor,frames:frames,saved:saved).allowsHitTesting(false)
                                    }
                                }
                                #endif
                                .background {
                                    if let flash, jumpAnchor == row.id {
                                        JumpHighlight(active:visible && ready && !locating && scrollTarget == nil &&
                                            !timelineCovered && phase == .active && thread == nil &&
                                            store.path.last == .room(destination)) {
                                            guard self.flash == flash, let mentionTarget else { return }
                                            acknowledge(mention:mentionTarget)
                                        } finished: {
                                            if self.flash == flash { self.flash = nil }
                                        }
                                        .id(flash)
                                    }
                                }
                            if pendingReply?.id == message.id, message.assistantWaitDeadline > .now {
                                TimelineView(.explicit([.now, message.assistantWaitDeadline])) { _ in
                                    if Date.now < message.assistantWaitDeadline {
                                        ProgressView().controlSize(.small)
                                            .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,assistantWaitIndent)
                                            .accessibilityLabel("助手已读，等待回复")
                                            .accessibilityIdentifier("chat.awaitingReply")
                                    }
                                }
                            }
                        }
                        // Keep the gutter inside each row. The scroll target layout
                        // must span the viewport even as the bottom anchor changes.
                        .padding(.horizontal,12)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .fixedSize(horizontal:false,vertical:true)
                        .id(row.id)
                    }
                }
                timelineStack(measured:measureRows) {
                    if let cursor = room?.previousBatch {
                        Group {
                            if loadingHistory {
                                HStack(spacing:6) { ProgressView().controlSize(.small); Text("正在查找更早消息…") }
                            } else if failedHistoryCursor == cursor {
                                Button { pageBack(firstIDs,before:first,retry:true) } label: {
                                    Text("加载失败，点按重试").frame(minHeight:44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else {
                                Text("下拉查看更早消息")
                                    .accessibilityAction(named:"加载更早消息",loadHistory)
                            }
                        }.font(.meta).foregroundStyle(Color.muted).frame(minHeight:HistoryFill.controlHeight)
                        #if os(iOS)
                        .background { HistoryOffset(anchor:$restoreAnchor,frames:frames,saved:nil).allowsHitTesting(false) }
                        #endif
                        .onGeometryChange(for:Bool.self) { geometry in
                            if #available(iOS 18, macOS 15, *) { return false }
                            return geometry.frame(in:.global).minY >= frames.top - 4
                        } action: { legacyAtTop = $0 }
                        .onDisappear { legacyAtTop = false }
                    } else if room?.historyExhausted == true, thread == nil, !messages.isEmpty {
                        Text("已到会话开头").font(.meta).foregroundStyle(Color.muted)
                            .frame(maxWidth:.infinity).padding(.vertical,4)
                    }
                    #if os(iOS)
                    if boundary > 0 {
                        LazyVStack(spacing:7) { rows(0..<boundary) }.id("older")
                    }
                    rows(boundary..<messages.count)
                    #else
                    rows(0..<boundary)
                    ForEach(pages,id:\.id) { page in
                        VStack(spacing:7) { rows(page.range) }.id(page.id)
                    }
                    #endif
                    Color.clear.frame(height: 1).id("bottom")
                        // The lazy sentinel can repeatedly mount and disappear while
                        // the keyboard resizes the scroll view. Only user scroll phases
                        // should change follow state on iOS 18+.
                        .onAppear {
                            if #unavailable(iOS 18, macOS 15) {
                                guard ready, !locating, readPosition != .unavailable else { return }
                                following = true; newMessages = false; acknowledge()
                            }
                        }
                        .onDisappear { if #unavailable(iOS 18, macOS 15) { following = false } }
                }.padding(.vertical, 7)
                // Receipt-only pages advance the cursor without changing the stack height.
                // Remeasure only this probe, preserving row identity and scroll position.
                .background {
                    Color.clear
                        .onGeometryChange(for:HistoryFill?.self) { [window = room?.historyWindow, cursor = room?.previousBatch] geometry in
                            guard let window, let viewport = geometry.bounds(of:.scrollView) else { return nil }
                            return HistoryFill(window:window,cursor:cursor,content:geometry.size.height,viewport:viewport.height)
                        } action: { measuredFill = $0 }
                        .id(room?.previousBatch)
                        .allowsHitTesting(false)
                }
                .onGeometryChange(for:Int.self) { Int($0.size.height.rounded()) } action: { height in
                    frames.contentHeight = CGFloat(height)
                    if #available(iOS 18, macOS 15, *) { return }
                    guard following, ready, !loadingHistory, !locating, thread == nil, scrollTarget == nil,
                          store.path.last == .room(destination) else { return }
                    proxy.scrollTo("bottom",anchor:.bottom)
                }
            }
            .overlay {
                if messages.isEmpty && roomError == nil {
                    if !ready || loadingHistory {
                        ProgressView("加载消息…")
                    } else {
                        Text("暂无消息").foregroundStyle(Color.muted)
                    }
                }
            }
            .onChange(of:boundary < messages.count ? messages[boundary].id : nil,initial:true) { _, start in
                #if !os(iOS)
                if !messages.isEmpty, measuredLayout == nil { measuredLayout = measureRows }
                #endif
                if tailStart != start { tailStart = start }
            }
            .accessibilityIdentifier("chat.timeline")
            .accessibilityValue("已加载 \(messages.count) 条消息")
            .onGeometryChange(for:CGFloat.self) { $0.frame(in:.global).minY + $0.safeAreaInsets.top } action: { frames.top = $0 }
            .scrollDismissesKeyboard(.interactively)
            .modifier(ChatScroll(following:$following, legacyPull:$legacyPull, reachedTop:loadHistory,
                                 startedScrolling:{
                                     frames.gesture += 1
                                     restoreAnchor = nil
                                     previewAnchor = nil
                                 }, jump:scrollTarget == "bottom",
                                 first:first, latest:last, opening:jumpAnchor ?? readPosition.target,
                                 progressive:assistant != nil && timelineCache.progressiveID != nil,
                                 recover:{ preferred, retry in
                                     guard restoreAnchor == nil, visible, phase == .active,
                                           let last = messages.last else { return }
                                     let target = preferred.flatMap { id in
                                         messages.first { $0.id == id || $0.eventIDs.contains(id) }
                                     }
                                     #if os(iOS)
                                     if let target {
                                         proxy.scrollTo(target.id,anchor:retry ? .top : .center)
                                     } else if following {
                                         proxy.scrollTo(last.id,anchor:.bottom)
                                     }
                                     #else
                                     if let preferred, pages.contains(where:{ $0.id == preferred }) {
                                         proxy.scrollTo(preferred,anchor:.center)
                                     } else {
                                         proxy.scrollTo(target?.id ?? pages.last?.id ?? last.id,anchor:target == nil ? .bottom : (retry ? .top : .center))
                                     }
                                     #endif
                                 },
                                 track:ready && !loadingHistory && !locating && thread == nil && !timelineCovered &&
                                    scrollTarget == nil && store.path.last == .room(destination)) {
                newMessages = false
                acknowledge()
            })
            #if os(iOS)
            .modifier(KeyboardViewport(following:following && thread == nil,focused:composerFocused,
                                       floatingHeader:isAssistant && !searching && thread == nil,frames:frames))
            #endif
            .task(id:legacyAtTop ? legacyPull : nil) {
                guard let pull = legacyPull, legacyAtTop, Date().timeIntervalSince(pull) < 2 else { return }
                // iOS 17 has no scroll phases. Let the pull spring back before measuring the row.
                try? await Task.sleep(for:.milliseconds(350))
                guard !Task.isCancelled else { return }
                legacyPull = nil
                loadHistory()
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillShowNotification)) { _ in
                visibleReply = nil
                guard !following, let reply = draft.reply, store.path.last == .room(destination),
                      frames.anchor([reply],highlighted:nil) != nil else { return }
                visibleReply = reply
            }
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardDidShowNotification)) { _ in
                defer { visibleReply = nil }
                guard composerFocused, !following, let reply = visibleReply, reply == draft.reply,
                      store.path.last == .room(destination) else { return }
                if size.isAccessibilitySize { restoreAnchor = .init(id:reply,screenY:frames.top + 5,alignment:0) }
                else { proxy.scrollTo(reply,anchor:.top) }
            }
            #endif
            .onChange(of: last) { prior, latest in
                guard ready, let latest, room?.latestMessageAdvanced(from:prior,to:latest) == true else { return }
                if thread != nil, messages.contains(where: {
                    $0.message.sender == store.session?.userID && $0.eventIDs.contains(latest)
                }) { return }
                if following && thread == nil && !locating && !loadingHistory {
                    if #unavailable(iOS 18, macOS 15) { proxy.scrollTo("bottom", anchor: .bottom) }
                    acknowledge()
                } else { newMessages = true }
            }
            .onChange(of: ready) { _, connected in
                if connected && following && destination.event == nil { acknowledge() }
            }
            .onChange(of:restoreAnchor) { _, saved in
                guard let saved, !following else { return }
                guard let row = messages.first(where:{ $0.eventIDs.contains(saved.id) }) else {
                    restoreAnchor = nil
                    return
                }
                let alignment = UnitPoint(x:0.5,y:saved.alignment)
                proxy.scrollTo(row.id,anchor:alignment)
                #if os(iOS)
                // A page of long replies can leave the target outside the estimated
                // visible range. Retry after the lazy stack measures the first layout.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.10) {
                    guard !following, restoreAnchor == saved else { return }
                    guard frames.stillReading else { restoreAnchor = nil; return }
                    proxy.scrollTo(row.id,anchor:.top)
                }
                #else
                restoreAnchor = nil
                #endif
            }
            .onPreferenceChange(SearchToolAnchor.self) { visible in
                guard visible, pendingToolJump else { return }
                pendingToolJump = false
                proxy.scrollTo(SearchToolAnchor.id,anchor:UnitPoint(x:0.5,y:0.3))
            }
            .task(id:scrollTarget) {
                guard let target = scrollTarget else { return }
                let anchor = messages.first { $0.eventIDs.contains(target) }?.id ?? target
                following = target == "bottom"
                if following { restoreAnchor = nil; previewAnchor = nil }
                let openingHistory = locating && readPosition.target == target
                jumpAnchor = following || openingHistory ? nil : anchor
                flash = jumpAnchor == nil ? nil : UUID()
                if !locating || following || openingHistory { mentionTarget = nil }
                await Task.yield()
                guard !Task.isCancelled, target == scrollTarget else { return }
                #if !os(iOS)
                // Materialize a lazy page before asking its nested row to scroll.
                if !following, let index = messages.firstIndex(where:{ $0.id == anchor }),
                   let page = pages.first(where:{ $0.range.contains(index) }) {
                    proxy.scrollTo(page.id,anchor:.center)
                    await Task.yield()
                    guard !Task.isCancelled, target == scrollTarget else { return }
                }
                #endif
                let search = searchTarget != nil
                let targetingTool = search && pendingToolJump
                let alignTop = size.isAccessibilitySize && (search || destination.event == target)
                let alignment: UnitPoint = following ? .bottom : (alignTop ? .top : .center)
                withAnimation(reduced || following || locating ? nil : .easeOut(duration:0.2),completionCriteria:.removed) {
                    if #available(iOS 18, macOS 15, *), target == "bottom" { return }
                    proxy.scrollTo(anchor,anchor:alignment)
                } completion: {
                    // Once the tool appears it owns the final position, even for a very tall process.
                    guard !targetingTool else { return }
                    // Paging can replace lazy row height estimates during the first scroll.
                    if alignTop, jumpAnchor == anchor, !following {
                        restoreAnchor = .init(id:anchor,screenY:frames.top + 5,alignment:0)
                        return
                    }
                    guard search, jumpAnchor == anchor, !following,
                          frames.anchor([anchor],highlighted:anchor) == nil else { return }
                    proxy.scrollTo(anchor,anchor:alignment)
                }
                if locating { following = false; locating = false; newMessages = false }
                scrollTarget = nil
                searchTarget = nil
                if following { acknowledge() }
            }
        }
    }

    private var assistantWaitIndent: CGFloat { isAssistant ? 0 : 36 }

    private func acknowledge(mention: String? = nil) {
        let target = mention ?? (failedRead == mentionTarget ? failedRead : nil)
        guard visible, ready, following || target != nil, !timelineCovered, searchTarget == nil, scrollTarget == nil, !locating,
              readPosition != .unavailable, phase == .active, thread == nil,
              store.path.last == .room(destination), !store.readOnly.contains(destination.id),
              let event = target ?? room?.latestEventID, room?.fullyRead != event, marking == nil else { return }
        marking = event
        Task {
            do {
                try await store.markRead(destination.id,through:event,mention:target != nil)
                failedRead = nil
            } catch { failedRead = event }
            marking = nil
            if following, room?.latestEventID != event, target == nil || failedRead == nil { acknowledge() }
        }
    }

    private func bubble(_ message: ChatMessage, process: RunProcess?, showsProcessBody: Bool, relatedAttachments: [ChatMessage], agents: Set<String>, humans: Set<String>,
                        searchSummary: String?, elapsed: String?, control: Execution?, managerInput: ManagerChatContext?,
                        secureMarker: SecureInputPresentation?, peer: String?, groupReadStatus: Bool, groupChat: Bool, historicalAnswer: Bool) -> some View {
        #if os(iOS)
        let allowReports = groupChat || message.sender == peer
        #else
        let allowReports = false
        #endif
        let mine = message.sender == store.session?.userID
        let readers = mine ? room?.readers(of:message,agents:agents,humans:humans,includeUnconfirmed:groupReadStatus) ?? [] : []
        let results = mine ? room?.supplementReceipts(for:message) ?? [] : []
        return MessageBubble(store: store, message: message, process: process, showsProcessBody:showsProcessBody,
                      relatedAttachments:relatedAttachments, roomID: destination.id,
                      searchSummary:searchSummary,elapsed:elapsed,
                      directRun:timelineCache.directRuns[message.id],
                      assistant:destination.target == message.sender,
                      managerInput:managerInput,secureMarker:secureMarker,
                      assistantPeer:peer,
                      groupChat:groupChat,
                      historicalAnswer:historicalAnswer && message.canFoldHistory(includeProgress:allowReports),
                      progressive:!groupChat && following && ready && !loadingHistory && timelineCache.progressiveID == message.id,
                      actions:control.map { AnyView(executionActions($0)) },
                      receipt:mine ? (results.supplementSummary ?? (groupReadStatus ? readers.groupSummary : readers.summary)) : nil,
                      openReading:mine && groupReadStatus && !readers.isEmpty ? { reading = message } : nil,
                      dismissKeyboard:{ composerFocused = false },
                      previewAttachment:{ file in
                          // A rotation during preview can move a history card out of the viewport.
                          previewAnchor = following ? nil : frames.anchor([message.id],highlighted:nil)
                          previewFile = .workspace(file)
                      },
                      draft: Binding(get: { draft }, set: { draft = $0 })) { id in
            Task { await locate(id) }
        }
        .contextMenu {
            #if os(iOS)
            Button("复制") { UIPasteboard.general.string = message.body }
            #endif
            if writable, draft.edit == nil {
                Button("引用回复") { draft.reply = message.id }
            }
            if thread == nil {
                Button("打开话题") {
                    threadOrigin = message.id
                    thread = message.threadID ?? message.id
                    scrollTarget = thread
                }
            }
            if mine {
                if writable, message.content["msgtype"]?.string == "m.text", message.attachment == nil,
                   message.content["com.agentteams.answer"] == nil, message.content[TeamFile.contentKey] == nil,
                   TeamFile.references(in:message,teams:store.teams).isEmpty,
                   draft.canBeginEditing, !voiceBusy, !sending {
                    Button("编辑") {
                        if let room { draft.beginEditing(message,in:room,user:message.sender) }
                    }
                }
                if canRetract { Button("撤回", role: .destructive) { retract = message } }
            }
            if !readers.isEmpty || !results.isEmpty { Button("阅读状态") { reading = message } }
        }
        .modifier(ToolTimeTargets())
    }

    @State private var composerSlot: CGRect = .zero

    private var composer: some View {
        let expanded = composerFocused || showMentions || recordingBar
        return VStack(spacing: 0) {
            let target = route
            let retryQueue = draft.failedQueue
            let permitted = destination.newTopic || retryQueue != nil ? writable : store.canPost(destination.id,event:target.eventType)
            let canCompose = permitted || writable
            if ready {
                controls
                #if os(iOS)
                if thread == nil, !isAssistant, !recordingBar, !showMentions {
                    RoomPersistControl(store:store,roomID:destination.id).id(destination.id)
                }
                #endif
                if !permitted {
                    Label(target != .message && writable ? "当前执行不允许补充" : "当前账号没有发言权限",
                          systemImage:"lock").font(.meta).foregroundStyle(Color.muted)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                }
            }
            if !draft.references.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing:8) {
                        ForEach(draft.references) { file in
                            let title = file.team + " / " + file.displayName
                            HStack(spacing:0) {
                                Button {
                                    composerFocused = false
                                    previewFile = .team(file)
                                } label: {
                                    Label(title,systemImage:"link").lineLimit(1).truncationMode(.middle)
                                        .padding(.leading,8).frame(minWidth:44,maxWidth:235,minHeight:44)
                                        .contentShape(Rectangle())
                                }.accessibilityLabel("预览引用 " + title)
                                Button {
                                    draft.references.removeAll { $0.id == file.id }
                                } label: {
                                    Image(systemName:"xmark.circle.fill").foregroundStyle(Color.muted)
                                        .frame(width:44,height:44).contentShape(Rectangle())
                                }.accessibilityLabel("移除引用 " + file.displayName)
                            }
                            .background(Color.canvas,in:RoundedRectangle(cornerRadius:8).inset(by:5))
                            .disabled(draft.busy || sending)
                        }
                    }
                }.fixedSize(horizontal:false,vertical:true)
            }
            if let file = draft.attachment {
                HStack(spacing:10) {
                    #if os(iOS)
                    Button {
                        composerFocused = false
                        previewDraft = file.id
                    } label: {
                        DraftAttachmentLabel(file:file)
                    }.buttonStyle(.plain).disabled(draft.busy || sending)
                        .accessibilityIdentifier("draft.preview").accessibilityHint("预览待发送附件")
                    #else
                    if file.mime.hasPrefix("image/") {
                        ImageThumbnail(source:.draft(file)).frame(width:38,height:38)
                    }
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    Text((file.name as NSString).pathExtension.uppercased()).font(.meta).foregroundStyle(Color.muted)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)).font(.meta)
                    Spacer()
                    #endif
                    Button { draft.attachment = nil } label: {
                        Text("移除").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.disabled(draft.busy)
                }
            }
            if draft.reading != nil {
                ProgressView("正在读取附件…").controlSize(.small).font(.meta)
            } else if let percent = draft.uploadPercent {
                ProgressView(value: Double(percent), total: 100) {
                    Text(percent == 100 ? "等待服务器确认…" : "上传中 \(percent)%")
                }.font(.meta).tint(.running)
            }
            if changedTarget {
                HStack {
                    Text("原发送目标已变化，草稿已保留。").font(.meta).foregroundStyle(Color.danger)
                    Spacer()
                    Button("重新确认目标") { draft.failedRoute = nil }.frame(minHeight:44)
                }
            } else if draft.failed && !sending {
                Text((draft.deliveryError ?? "") + (draft.failedQueue == nil ? "发送失败，草稿已保留" : "排队失败，草稿已保留"))
                    .font(.meta).foregroundStyle(Color.danger)
            }
            if let id = draft.edit ?? draft.reply {
                HStack {
                    Text(draft.edit != nil ? "编辑消息" : room?.quote(id,teams:store.teams) ?? "原消息尚未加载").lineLimit(1)
                        .accessibilityIdentifier("chat.draft.context." + id)
                    Spacer()
                    Button("取消") {
                        if draft.edit != nil { store.drafts[key] = draft.restoredDraft }
                        else { draft.reply = nil }
                    }.frame(minWidth:44,minHeight:44).disabled(sending)
                }
            }
            if let user = draft.mention {
                Button((store.managers.first?.matrixUserID == user ? "@Teami" : room?.mentionToken(user) ?? user) + " ×") { draft.mention = nil }.frame(minHeight:44)
            }
            if canCompose, !recordingBar, let room, let user = store.session?.userID,
               showMentions || (composerFocused && draft.mentionQuery(at:cursor) != nil) {
                MentionChoices(store:store,room:room,user:user,query:draft.mentionQuery(at:cursor) ?? "") { choice in
                    showMentions = false
                    if let choice {
                        let next = draft.insertMention(choice,at:cursor)
                        if #available(iOS 18, macOS 15, *) {
                            let index = draft.text.prefix(next).endIndex
                            selection = index..<index
                        }
                        composerFocused = true
                    } else { composerFocused = false }
                }
            }
            #if os(iOS)
            VoiceStatus(voice:voice,scope:key,original:draft.text,store:store,room:destination.id,correction:$correction) { text, request in
                let unchanged = request?.transaction == store.drafts[key]?.transaction
                draft.text = text
                if #available(iOS 18, *) { selection = text.endIndex..<text.endIndex }
                guard let request, unchanged, phase == .active, visible, !timelineCovered, ready,
                      store.path.last == .room(destination), request.route == route, permitted else { return }
                let transaction = draft.transaction
                Task {
                    guard phase == .active, visible, store.path.last == .room(destination),
                          draft.transaction == transaction else { return }
                    await send(request.route,queue:request.queue)
                }
            }.id(key)
            #endif
            ZStack(alignment:.bottomLeading) {
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if draft.edit == nil {
                            AttachButton(store:store, picker:$attachmentPicker, target:destination.name, draftKey:key,
                                         references:Binding(get:{ draft.references },set:{ draft.references = $0 }),
                                         enqueue:queueAction).id(key).disabled(!canCompose || draft.busy || sending)
                        }
                        if !isAssistant {
                            Button {
                                showMentions.toggle()
                            } label: {
                                Image(systemName:"at").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .composerToolTarget()
                            }.accessibilityLabel("提及成员")
                                .disabled(!canCompose || draft.busy || sending)
                        }
                        if let session = store.session, let room, writable {
                            ContextMeter(api:store.api,session:session,room:room,agents:Set(store.allAssistants.compactMap(\.matrixUserID)),
                                         group:groupReadStatus,runs:runs) { id in
                                Avatar(store:store,roomID:room.id,userID:id,side:24)
                            }
                        }
                        Color.clear.frame(height:44)
                            .onGeometryChange(for:CGRect.self) { $0.frame(in:.named("composer")) } action: { composerSlot = $0 }
                        #if os(iOS)
                        if continuous {
                            Button { listening?.wrappedValue = false } label: {
                                Image(systemName:"stop.circle.fill").foregroundStyle(.red).composerToolTarget()
                            }.accessibilityLabel("停止持续语音")
                        } else {
                            VoiceButton(voice:voice,scope:key)
                                .environment(\.composerVoiceAllowed, !destination.newTopic && thread == nil &&
                                    (isAssistant || store.tasks.contains { $0.roomID == destination.id }))
                                .id("voice/" + key).disabled(!voiceBusy && (!canCompose || !ready || draft.busy || sending || draft.edit != nil))
                        }
                        #endif
                    }
                    .opacity(recordingBar ? 0 : 1).allowsHitTesting(!recordingBar).accessibilityHidden(recordingBar)
                    #if os(iOS)
                    .overlay {
                        if recordingBar {
                            RecordingControls(wave:voice.waveform,started:voice.started,local:voice.local,
                                              cancel:voice.reset,stop:{ voice.stop() })
                        }
                    }
                    #endif
                    Button(sending ? "发送中" : retryQueue != nil ? "重试排队" : draft.failed ? "重试" : "发送") {
                        #if os(iOS)
                        if canSendVoice {
                            voice.stop(send:.init(route:target,transaction:store.drafts[key]?.transaction))
                            return
                        }
                        #endif
                        Task { await send(target,queue:retryQueue) }
                    }.buttonStyle(ActionStyle())
                        .disabled(!permitted || !ready || changedTarget || draft.busy || sending ||
                            (voiceBusy ? !canSendVoice || retryQueue != nil :
                                draft.attachment == nil && draft.references.isEmpty && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }.padding(.horizontal,6)
                Group {
                    #if os(iOS)
                    if recordingBar {
                        DictationField(text:voice.draft.preview(addingTo:draft.text))
                    } else {
                        messageField.disabled(!canCompose)
                    }
                    #else
                    messageField.disabled(!canCompose)
                    #endif
                }
                    .frame(width:expanded ? nil : composerSlot.width)
                    .padding(.leading,expanded ? 15 : composerSlot.minX)
                    .padding(.trailing,expanded ? 15 : 0)
                    .padding(.bottom,expanded ? 44 : 0)
            }
            .coordinateSpace(name:"composer")
            .background(Color.surface,in:RoundedRectangle(cornerRadius:22))
            .overlay { RoundedRectangle(cornerRadius:22).strokeBorder(Color.line).allowsHitTesting(false) }
            .shadow(color:.black.opacity(0.06),radius:5,y:1)
            .padding(.vertical,6)
        }.padding(.horizontal,12).background(Color.surface)
        .onDrop(of:[UTType.data],isTargeted:nil) { providers in
            guard ready, writable, draft.edit == nil, !draft.busy, !sending else { return false }
            let originalKey = key
            Task { await store.receiveAttachment(providers,for:originalKey,imagesOnly:false) }
            return true
        }
    }

    private var messageField: some View {
        let text = Binding(get:{ draft.text },set:{ if draft.text != $0 { draft.text = $0 } })
        let prompt = Text("输入消息…").foregroundColor(.muted)
        return Group {
            if #available(iOS 18, macOS 15, *) {
                TextField("输入消息…",text:text,selection:Binding(get:{
                    guard let range = selection, range.upperBound <= draft.text.endIndex,
                          range.lowerBound.samePosition(in:draft.text) != nil, range.upperBound.samePosition(in:draft.text) != nil
                    else { return nil }
                    return TextSelection(range:range)
                },set:{ value in
                    if case .selection(let range) = value?.indices { selection = range } else { selection = nil }
                }),prompt:prompt,axis:.vertical)
            } else {
                TextField("输入消息…",text:text,prompt:prompt,axis:.vertical)
            }
        }
            .font(.chatBody)
            .lineLimit(1...(composerFocused ? (size.isAccessibilitySize ? 3 : 5) : 1)).textFieldStyle(.plain).autocorrectionDisabled()
            .focused($composerFocused)
            .frame(minHeight:44).contentShape(Rectangle())
            .onTapGesture { composerFocused = true }
            .accessibilityLabel("输入消息")
            .accessibilityIdentifier("chat.composer")
    }

    private var queueAction: (() -> Void)? {
        guard ready, writable, !voiceBusy, !sending, !draft.busy, !changedTarget,
              draft.edit == nil, draft.failedRoute == nil,
              draft.attachment != nil || !draft.references.isEmpty || !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let run = selectedRun, !store.stopping(run,room:destination.id),
              store.canQueue(run,room:destination.id) else { return nil }
        let target = route
        return { Task { await send(target,queue:run) } }
    }

    private func requestStop(_ run: Execution) {
        Task { _ = await store.control(run,room:destination.id,stop:true,text:"停止当前执行",transaction:UUID().uuidString) }
    }

    private var stopLabel: some View {
        HStack(spacing:4) {
            Image(systemName:"stop")
            Text("停止")
        }.font(.copy).foregroundStyle(sending ? Color.muted : Color.danger)
            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            .accessibilityElement(children:.ignore).accessibilityLabel("停止")
    }

    @ViewBuilder private func executionActions(_ run: Execution) -> some View {
        let stop = store.stopRequest(run,room:destination.id)
        if stop == .rejected && thread == nil { Text("停止被拒绝").font(.meta).foregroundStyle(Color.danger) }
        if stop != .waiting, run.stop, store.canPost(destination.id,event:SendRoute.supplement(run).eventType) {
            Button { requestStop(run) } label: { stopLabel }.buttonStyle(.plain).disabled(sending)
        }
    }

    @ViewBuilder private var controls: some View {
        let items = store.queues[destination.id] ?? []
        if (!runs.isEmpty && (selectedRun == nil || thread != nil)) || !items.isEmpty {
            let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout(spacing:6))
            line {
                if let run = selectedRun, thread != nil {
                    let stop = store.stopRequest(run,room:destination.id)
                    let status = stop == .waiting ? "停止中" : stop == .rejected ? "停止被拒绝" : "执行中"
                    Text(status + " · " + (room?.members[run.agent] ?? run.agent))
                        .foregroundStyle(stop == .rejected ? Color.danger : Color.running)
                        .lineLimit(size.isAccessibilitySize ? nil : 2)
                    executionActions(run)
                } else if draft.targets.count > 1 && draft.edit == nil {
                    let stoppable = store.stoppableTargets(draft,room:destination.id)
                    let waiting = runs.filter { draft.targets.contains($0.agent) && store.stopping($0,room:destination.id) }
                    if !waiting.isEmpty {
                        Text("停止中 · " + waiting.map { room?.members[$0.agent] ?? $0.agent }.joined(separator:"、"))
                            .foregroundStyle(Color.running)
                    } else if case .supplement(_,let others) = route {
                        Text("补充给 \(others.count + 1) 个 Agent").foregroundStyle(Color.running)
                    }
                    if !size.isAccessibilitySize { Spacer() }
                    if !stoppable.isEmpty {
                        Menu {
                            ForEach(stoppable) { run in
                                Button(run.agent) { requestStop(run) }
                            }
                        } label: { stopLabel }.disabled(sending)
                    }
                } else if selectedRun == nil && !runs.isEmpty && draft.targets.isEmpty && draft.edit == nil {
                    Menu("选择执行中的 Agent") {
                        ForEach(runs) { run in Button(room?.members[run.agent] ?? run.agent) { draft.mention = run.agent } }
                    }.frame(minHeight: 44)
                }
                if !items.isEmpty {
                    let pending = items.contains { store.sending($0,room:destination.id) }
                    let failed = items.filter { $0.failed && !store.sending($0,room:destination.id) }.count
                    Button {
                        composerFocused = false
                        showQueue.toggle()
                    } label: {
                        HStack(spacing:3) {
                            if failed > 0 {
                                Image(systemName:"exclamationmark.circle").foregroundStyle(Color.waiting)
                                Text("排队 \(items.count) · 失败 \(failed)")
                            } else if pending {
                                Text("排队 \(items.count) · 发送中")
                            } else { Text("\(items.count) 条排队中") }
                        }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("queue.toggle")
                        .accessibilityHint(showQueue ? "收起消息队列" : "查看消息队列")
                }
            }.font(.meta)
            .sheet(isPresented:Binding(get:{ showQueue && size.isAccessibilitySize && !items.isEmpty },
                                       set:{ showQueue = $0 })) {
                NavigationStack {
                    QueuedMessages(store:store,room:destination.id)
                        .padding(.horizontal,14).detailBar("待发送消息")
                        .toolbar { Button("关闭") { showQueue = false } }
                }
            }
            if showQueue && !size.isAccessibilitySize && !items.isEmpty {
                QueuedMessages(store:store,room:destination.id)
            }
        }
    }

    private func send(_ target: SendRoute, queue: Execution? = nil) async {
        guard let sessionID = store.session?.id, !draft.busy, !voiceBusy, !sending, !changedTarget, target == route else { return }
        #if os(iOS)
        if correction.enqueue(scope:key,transaction:draft.transaction,route:target,queue:queue) { return }
        #endif
        let outgoing = draft
        let originalKey = key
        var text = outgoing.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var extra: [String: JSONValue] = [:]
        if let queue, selectedRun != queue || !store.canQueue(queue,room:destination.id) || store.stopping(queue, room: destination.id) {
            store.error = "执行状态已变化，请重新确认排队。"
            return
        }
        var created: RoomDestination?
        if destination.newTopic {
            creatingTopic = true
            do {
                created = try await store.createTopic(destination,text:text.isEmpty ? outgoing.attachment?.name ?? "文件讨论" : text)
            } catch {
                creatingTopic = false
                if sessionID == store.session?.id { store.error = connectionMessage(error) }
                return
            }
        }
        defer { creatingTopic = false }
        let sendID = created?.id ?? destination.id
        guard sessionID == store.session?.id, visible, store.path.last == .room(destination),
              store.drafts[originalKey]?.transaction == outgoing.transaction else { return }
        if let attachment = outgoing.attachment {
            guard outgoing.edit == nil else { roomError = "编辑消息时请先移除附件。"; return }
            do {
                let file = try await store.uploadAttachment(attachment,for:originalKey,room:sendID,route:target,queue:queue)
                guard sessionID == store.session?.id, store.drafts[originalKey]?.transaction == outgoing.transaction,
                      visible, key == originalKey, store.path.last == .room(destination) else { return }
                guard target == route else { store.error = "执行目标已变化，请确认后重新发送。"; return }
                extra = file.content
                if text.isEmpty { text = file.name }
            } catch {
                guard sessionID == store.session?.id, store.drafts[originalKey]?.transaction == outgoing.transaction,
                      visible, key == originalKey, !(error is CancellationError) else { return }
                store.error = connectionMessage(error)
                return
            }
        }
        if !outgoing.references.isEmpty {
            guard outgoing.edit == nil else { roomError = "编辑消息时请先移除文件引用。"; return }
            let payload = TeamFile.payload(outgoing.references)
            guard TeamFile.references(payload,teams:store.teams) == outgoing.references else {
                roomError = "团队文件区已变更，请重新选择文件。"
                return
            }
            extra[TeamFile.contentKey] = payload
            text = TeamFile.body(text,references:outgoing.references)
        }
        guard let room = store.matrix.rooms[sendID], let user = store.session?.userID else { return }
        outgoing.address(&text,extra:&extra,room:room,user:user,leader:destination.team != nil ? destination.target : nil,
                         agents:isAssistant ? [] : Set(store.workers.compactMap(\.matrixUserID)))
        if outgoing.edit == nil, extra["m.mentions"] == nil, queue == nil,
           case .message = target,
           let peer = room.workerRecipient(user:user,directory:store.workers.map { ($0.roomID,$0.matrixUserID) }) {
            extra["m.mentions"] = .object(["user_ids":.array([.string(peer)])])
        }
        if outgoing.edit == nil, let parent = outgoing.reply ?? thread {
            var relation: [String: JSONValue] = ["m.in_reply_to": .object(["event_id": .string(parent)])]
            if let thread { relation["rel_type"] = .string("m.thread"); relation["event_id"] = .string(thread) }
            extra["m.relates_to"] = .object(relation)
        }
        let success: Bool
        if let run = queue {
            guard writable, run == selectedRun, store.canQueue(run,room:destination.id), !store.stopping(run,room:destination.id) else {
                store.error = "执行状态已变化，请重新确认排队。"
                return
            }
            store.queues[destination.id, default: []].append(QueuedMessage(id: outgoing.transaction, waitingFor:run,
                text: text, mention: nil, extra: extra))
            success = true
        } else if case .supplement(let run,let others) = target {
            success = await store.control(run,room:destination.id,stop:false,text:text,transaction:outgoing.transaction,extra:extra,others:others)
        } else {
            success = await store.send(room: sendID, text: text, target: nil,
                                       transactionID: outgoing.transaction, extra: extra)
        }
        guard sessionID == store.session?.id, store.drafts[originalKey]?.transaction == outgoing.transaction else { return }
        if success {
            store.drafts[originalKey] = outgoing.restoredDraft
            if let created, visible, store.path.last == .room(destination) {
                store.showTopic(created,replacing:true)
            }
            if visible && key == originalKey && outgoing.restoredDraft == nil { composerFocused = false }
            showMentions = false
            if !following || thread != nil { scrollTarget = "bottom" }
        }
        else {
            store.drafts[originalKey]?.failed = true
            store.drafts[originalKey]?.failedRoute = target
        }
    }

    private var canPageBack: Bool {
        visible && ready && phase == .active && !timelineCovered && !locating && searchTarget == nil &&
            scrollTarget == nil && restoreAnchor == nil && store.path.last == .room(destination)
    }

    private func pageBack(_ firstIDs: [String], before first: String?, retry: Bool = false) {
        guard canPageBack, !loadingHistory, let cursor = room?.previousBatch,
              retry || failedHistoryCursor != cursor else { return }
        let scope = key
        let gesture = frames.gesture
        loadingHistory = true
        failedHistoryCursor = nil
        historyPull = Task {
            defer { loadingHistory = false; historyPull = nil }
            do { try await store.loadEarlierRows(destination.id,before:first,thread:thread,assistant:isAssistant,cache:timelineCache,manager:secureInput) }
            catch {
                if !Task.isCancelled && key == scope { failedHistoryCursor = room?.previousBatch }
                return
            }
            // The final spring-back layout can arrive after the idle phase. Read the
            // last visible position of the old rows before SwiftUI lays out the new page.
            guard key == scope, canPageBack, !following, frames.gesture == gesture, cursor != room?.previousBatch else { return }
            let observed = frames.anchor(firstIDs,highlighted:jumpAnchor)
            #if os(iOS)
            guard let anchor = observed ?? frames.measured(firstIDs), frames.stillReading else { return }
            #else
            guard let anchor = observed else { return }
            #endif
            following = false
            // The header stays at the same index when older rows are inserted.
            // Pin the first visible message instead, then correct its sub-row offset.
            restoreAnchor = anchor
            #if os(iOS)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
                if restoreAnchor == anchor { restoreAnchor = nil }
            }
            #endif
        }
    }

    private func older() async {
        guard !loadingHistory else { return }
        loadingHistory = true
        defer { loadingHistory = false }
        do { try await store.olderMessages(destination.id) }
        catch { roomError = error.localizedDescription }
    }

    private func locateMention() async {
        guard let user = store.session?.userID else { return }
        var seen = Set<String>()
        while let room, !Task.isCancelled {
            if let id = room.latestMention(for:user) { await locate(id,mention:true); return }
            if let marker = room.fullyRead, room.events[marker] != nil { break }
            guard let cursor = room.previousBatch, seen.insert(cursor).inserted else { break }
            await older()
            if roomError != nil { break }
        }
        locating = false
        if !Task.isCancelled && roomError == nil { roomError = "暂未找到提及你的原消息。" }
    }

    private func locate(_ id: String, mention: Bool = false) async {
        mentionTarget = nil
        locating = true; following = false; thread = nil
        if room?.events[id] == nil, room?.previousBatch != nil {
            loadingHistory = true
            defer { loadingHistory = false }
            do { try await store.olderMessages(destination.id,until:id) }
            catch { roomError = error.localizedDescription; locating = false; return }
        }
        guard !Task.isCancelled else { return }
        if let root = room?.canonicalID(id),
           let row = room?.conversation(agents:Set(store.allAssistants.compactMap(\.matrixUserID))).first(where:{ $0.eventIDs.contains(root) }) {
            if mention { mentionTarget = room?.messages.first(where:{ $0.id == root })?.latestID }
            scrollTarget = row.id
        } else { locating = false; roomError = "原消息已撤回或暂不可读。" }
    }

    private func prepare() async {
        ready = false
        roomError = nil
        readPosition = .latest
        do {
            if !store.readOnly.contains(destination.id) { try await store.loadRoom(destination.id) }
            guard !Task.isCancelled else { return }
            do { readPosition = try await store.readPosition(for:destination) }
            catch is CancellationError { return }
            catch {
                readPosition = .unavailable
                roomError = "无法定位上次阅读位置。" + connectionMessage(error)
            }
            guard !Task.isCancelled else { return }
            if room?.missingEditRoots.isEmpty == false {
                do { try await store.recoverEdits(destination.id) }
                catch { if !Task.isCancelled { roomError = connectionMessage(error) } }
            }
            guard !Task.isCancelled else { return }
            readOnEntry = room?.fullyRead.flatMap { room?.events[$0]?.timestamp }
            locating = destination.event != nil || destination.mention || readPosition != .latest
            following = !locating
            ready = true
            if let id = destination.event { await locate(id,mention:destination.mention) }
            else if destination.mention { await locateMention() }
            else if readPosition == .unavailable {
                locating = false
                roomError = roomError ?? "暂时找不到上次阅读位置。"
            } else { scrollTarget = readPosition.target ?? "bottom" }
        } catch { if !Task.isCancelled { roomError = error.localizedDescription } }
    }
}

extension ChatMessage {
    func visibleQuoteID(isAgent: Bool) -> String? {
        guard let target = content.explicitReply else { return nil }
        // A harness also links ordinary answers to the triggering event for routing.
        let automatic = runID?.isEmpty == false || content["org.agentteams.reply_txn"]?.string?.hasPrefix("matrix-reply:") == true
        if isAgent && automatic && threadID == nil,
           content["body"]?.string?.hasPrefix("> <@") != true,
           content["formatted_body"]?.string?.hasPrefix("<mx-reply>") != true { return nil }
        return target
    }
}

extension ChatRoom {
    func latestMessageAdvanced(from prior: String?, to latest: String?) -> Bool {
        guard let latest, latest != prior, let event = events[latest] else { return false }
        guard let prior, let previous = events[prior] else { return true }
        return event.timestamp >= previous.timestamp
    }
}

// A composer edit can redraw ChatView without changing any timeline inputs.
final class TimelineCache {
    private var snapshot: (room:String, revision:UUID, agents:Set<String>, thread:String?, assistant:Bool, rows:[ConversationRow])?
    private(set) var turnDurations: [String:String] = [:]
    struct DirectRun {
        let start, finish: Double
        let output: Double?
    }
    private(set) var directRuns = [String:DirectRun]()
    private(set) var progressiveID: String?

    func prime(_ rows: [ConversationRow], in room:ChatRoom, agents:Set<String>, thread:String?, assistant:Bool) {
        guard let revision = room.messageRevision else { return }
        snapshot = (room.id,revision,agents,thread,assistant,rows)
        turnDurations = durations(in:rows,messages:room.messages,roomID:room.id)
    }

    func rows(in room: ChatRoom?, agents: Set<String>, thread: String?, assistant: Bool = false,
              live: Bool = true) -> [ConversationRow] {
        // A remounted row must display the complete answer, even on a cache hit.
        defer { if !live { progressiveID = nil } }
        guard let room, let revision = room.messageRevision else {
            snapshot = nil
            progressiveID = nil
            turnDurations = [:]
            directRuns = [:]
            return room?.conversation(agents:agents,thread:thread,combineSupplements:assistant) ?? []
        }
        if let snapshot, snapshot.room == room.id, snapshot.revision == revision, snapshot.agents == agents, snapshot.thread == thread, snapshot.assistant == assistant {
            return snapshot.rows
        }
        let rows = room.conversation(agents:agents,thread:thread,combineSupplements:assistant)
        turnDurations = durations(in:rows,messages:room.messages,roomID:room.id)
        // A single sync can include both preview and final. Never replay an observed stream or history.
        if let prior = snapshot, prior.room == room.id, prior.thread == thread, prior.agents == agents,
           let previous = prior.rows.last?.message, let answer = rows.last?.message,
           answer.id != previous.id, answer.timestamp >= previous.timestamp, agents.contains(answer.sender),
           let run = answer.runID, answer.execution == nil, !answer.streaming, !answer.stopped,
           answer.content["msgtype"] == .string("m.text"), !answer.body.isEmpty,
           !prior.rows.contains(where:{ $0.message.sender == answer.sender && $0.message.runID == run &&
               ($0.message.streaming || $0.message.content["org.agentteams.answer_preview"] == .bool(true)) }) {
            progressiveID = answer.id
        } else if progressiveID != rows.last?.message.id { progressiveID = nil }
        snapshot = (room.id,revision,agents,thread,assistant,rows)
        return rows
    }

    // Match the observed turn, never the initiating user's timestamp or the sum of tool times.
    private func durations(in rows: [ConversationRow], messages: [ChatMessage],roomID:String) -> [String:String] {
        struct Turn: Hashable {
            let sender, run: String
            let thread: String?
        }
        var starts = [Turn:Double]()
        for preview in messages where preview.content["org.agentteams.answer_preview"] == .bool(true) {
            guard let run = preview.runID, preview.timestamp > 0 else { continue }
            let key = Turn(sender:preview.sender,run:run,thread:preview.threadID)
            if starts[key] == nil { starts[key] = preview.timestamp }
        }
        // Direct replies can have real execution receipts but no reasoning or tool blocks.
        directRuns = [:]
        var executions = [Turn:Double]()
        var finished = [String:ChatMessage]()
        var ended = [Turn:Double]()
        let detailed = Set(rows.compactMap { row -> Turn? in
            let origin = row.processOrigin ?? row.message
            guard row.process != nil, let run = origin.runID else { return nil }
            return Turn(sender:origin.sender,run:run,thread:origin.threadID)
        })
        for notice in messages {
            if let run = notice.runID, notice.blocks.contains(where:{
                $0["type"] == .string("end") && $0["kind"] == .string("completed")
            }) {
                ended[Turn(sender:notice.sender,run:run,thread:notice.threadID)] = notice.timestamp
            }
            guard let data = notice.execution, let run = data["run_id"]?.string, !run.isEmpty else { continue }
            if data["status"] == .string("running"), notice.timestamp > 0 {
                for alias in [run,data["message_run_id"]?.string,"codex:message:\(roomID):\(run)"].compactMap({ $0 }) {
                    executions[Turn(sender:notice.sender,run:alias,thread:notice.threadID)] = notice.timestamp
                }
            } else if data["status"] == .string("completed"), let id = data["message_id"]?.string {
                finished[id] = notice
            }
        }
        var labels = [String:String]()
        for row in rows {
            let message = row.message
            guard let run = message.runID, !run.isEmpty else { continue }
            let key = Turn(sender:message.sender,run:run,thread:message.threadID)
            if let process = row.process {
                let start = row.progressStart?.timestamp ?? row.processOrigin?.timestamp ?? message.timestamp
                if start > 0, process.status == nil || process.status == "completed" {
                    starts[key] = min(starts[key] ?? start,start)
                }
                if row.processOrigin == nil { continue }
            }
            let receipt = finished[message.id].flatMap { row.eventIDs.contains($0.id) ? $0.timestamp : nil }
            if !detailed.contains(key), !message.streaming, !message.stopped,
               message.attachment == nil, message.execution == nil, !message.body.isEmpty, message.content["msgtype"] == .string("m.text") ||
                    message.content["org.agentteams.answer_preview"] == .bool(true),
               let start = executions[key], let finish = receipt ?? ended[key],
               start <= message.timestamp, finish >= start {
                let output = starts[key].flatMap { (start...finish).contains($0) ? $0 : nil }
                directRuns[message.id] = DirectRun(start:start,finish:finish,output:output)
                starts[key] = start
            }
            guard let start = starts[key], message.updatedAt > start,
                  !message.streaming, !message.stopped, message.execution == nil,
                  message.content["org.agentteams.answer_preview"] != .bool(true),
                  message.content["org.agentteams.approval"] == nil,
                  message.content["msgtype"] == .string("m.text"),
                  message.blocks.isEmpty ? message.content["org.agentteams.progress_only"] != .bool(true) && !message.body.isEmpty :
                      message.blocks.contains(where:{ $0["type"] == .string("text") && $0["isStreaming"] != .bool(true) }),
                  let seconds = Int(exactly:((message.updatedAt - start) / 1000).rounded(.down)) else { continue }
            starts[key] = nil
            if seconds == 0 {
                labels[row.id] = "用时不到 1 秒"
                continue
            }
            var parts = [String]()
            if seconds >= 86400 { parts.append("\(seconds / 86400) 天") }
            if seconds >= 3600 { parts.append("\(seconds / 3600 % 24) 小时") }
            if seconds >= 60 { parts.append("\(seconds / 60 % 60) 分") }
            parts.append(String(format:seconds >= 60 ? "%02d 秒" : "%d 秒",seconds % 60))
            labels[row.id] = "用时 " + parts.joined(separator:" ")
        }
        return labels
    }
}

// Keep geometry out of observable view state while the user scrolls.
final class HistoryFrames {
    var gesture = 0
    var contentHeight: CGFloat = 0
    var top: CGFloat = 0

    #if os(iOS)
    weak var scroll: UIScrollView?
    let markers = NSMapTable<NSString,UIView>.strongToWeakObjects()

    @MainActor func measured(_ ids:[String]) -> Anchor? {
        guard let scroll, let window = scroll.window else { return nil }
        for id in ids {
            guard let view = markers.object(forKey:id as NSString), view.window === window,
                  view.isDescendant(of:scroll) else { continue }
            let rect = view.convert(view.bounds,to:scroll).offsetBy(dx:0,dy:-scroll.bounds.minY)
            if let anchor = Anchor.visible(id,frame:rect,viewport:scroll.bounds.height,
                                           screenY:view.convert(.zero,to:window).y,includeClipped:true) { return anchor }
        }
        return nil
    }

    @MainActor var stillReading: Bool {
        scroll?.isTracking != true && scroll?.isDecelerating != true
    }

    #endif

    static func reachedTop(offset: CGFloat, topInset: CGFloat, userScroll: Bool) -> Bool {
        userScroll && offset + topInset <= 12
    }

    static func candidates(_ rows: [ConversationRow]) -> [String] {
        // A process at the page boundary may fold into a different row after prepending.
        rows.prefix(3).sorted { $0.process == nil && $1.process != nil }.map(\.id)
    }

    // Preserve the identity of the two stacks while reading. Moving rows
    // from VStack to LazyVStack replaces real heights with estimates.
    static func visibleBoundary(count:Int, measuredStart:Int?, pageSize:Int, following:Bool) -> Int {
        if !following, let measuredStart { return measuredStart }
        guard count > 64 else { return 0 }
        return tailBoundary(count:count,start:measuredStart ?? max(0,count-pageSize),pageSize:pageSize)
    }

    // Move only complete pages into history. Appending a single row should
    // never create a lazy page with the estimated height of a full page.
    static func tailBoundary(count: Int, start: Int, pageSize: Int) -> Int {
        start + max(0, count - start - pageSize) / pageSize * pageSize
    }

    // "Near enough to resume following" is a gesture policy. Once following,
    // an overestimated offset past the end is drift just like a missed append.
    static func needsTailCorrection(contentHeight: CGFloat, visibleEnd: CGFloat,
                                    bottomInset: CGFloat, viewport: CGFloat, topInset: CGFloat) -> Bool {
        guard viewport > 0, contentHeight + topInset + bottomInset > viewport else { return false }
        return abs(contentHeight + bottomInset - visibleEnd) > 10
    }

    static func isNearBottom(contentHeight: CGFloat, visibleEnd: CGFloat, bottomInset: CGFloat) -> Bool {
        // SwiftUI includes the area under the composer and keyboard in visibleRect.
        contentHeight + bottomInset - visibleEnd <= 28
    }

    struct Anchor: Equatable {
        let id: String
        let screenY, alignment: CGFloat

        func correction(at y: CGFloat) -> CGFloat { y - screenY }

        static func visible(_ id:String,frame:CGRect,viewport:CGFloat,screenY:CGFloat,includeClipped:Bool = false) -> Self? {
            // A long answer can occupy the whole viewport with its first line above the top edge.
            guard frame.minY < viewport, frame.maxY > 0, includeClipped || frame.minY >= 0 else { return nil }
            if frame.minY < 0 { return Self(id:id,screenY:screenY,alignment:0) }
            let space = viewport - frame.height
            return Self(id:id,screenY:screenY,alignment:space > 0 ? min(1,frame.minY / space) : 0.5)
        }
    }
    private var visible = [String:Anchor]()

    func record(_ anchor: Anchor) { visible[anchor.id] = anchor }

    func record(_ id: String, frame: CGRect, viewport: CGFloat, screenY: CGFloat) {
        visible[id] = Anchor.visible(id,frame:frame,viewport:viewport,screenY:screenY)
    }

    func remove(_ id: String) { visible[id] = nil }

    func needsRestore(_ saved: Anchor) -> Bool {
        guard let current = visible[saved.id] else { return true }
        return abs(saved.correction(at:current.screenY)) > 1
    }

    func anchor(_ ids: [String], highlighted: String?) -> Anchor? {
        if let highlighted, ids.contains(highlighted), let anchor = visible[highlighted] { return anchor }
        return ids.compactMap { visible[$0] }.first
    }
}

#if os(iOS)
// A recycled row can reappear at identical coordinates without a geometry change.
private struct HistoryMarker: UIViewRepresentable {
    let id:String
    let frames:HistoryFrames
    func makeUIView(context:Context) -> UIView { UIView() }
    func updateUIView(_ view:UIView,context:Context) {
        frames.markers.setObject(view,forKey:id as NSString)
    }
}

// A lazy stack uses estimated heights during scrollTo. Correct the residual once
// the real bubble is laid out, unless the reader has already started scrolling.
private struct HistoryOffset: UIViewRepresentable {
    @Binding var anchor: HistoryFrames.Anchor?
    let frames: HistoryFrames
    let saved: HistoryFrames.Anchor?

    final class Probe: UIView {
        var restore: ((UIView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { self.restore?(self) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.restore = { view in
            guard let window = view.window else { return }
            var parent = view.superview
            while let current = parent, !(current is UIScrollView) { parent = current.superview }
            guard let scroll = parent as? UIScrollView else { return }
            guard let saved else { frames.scroll = scroll; return }
            guard anchor == saved else { return }
            defer { anchor = nil }
            guard !scroll.isTracking, !scroll.isDecelerating else { return }
            let delta = saved.correction(at:view.convert(.zero,to:window).y)
            if abs(delta) > 0.5 { scroll.contentOffset.y += delta }
        }
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {}
}
#endif

// Let SwiftUI preserve the bottom edge during keyboard and media size changes.
// Writing a scroll offset from its own geometry callback can loop during layout.
struct TailCorrection: Equatable {
    let viewport: CGFloat
    let end: CGFloat

    init?(contentHeight: CGFloat, visibleEnd: CGFloat, bottomInset: CGFloat,
          viewport: CGFloat, topInset: CGFloat) {
        let end = contentHeight + bottomInset
        guard HistoryFrames.needsTailCorrection(contentHeight:contentHeight, visibleEnd:visibleEnd,
            bottomInset:bottomInset, viewport:viewport, topInset:topInset) else { return nil }
        self.viewport = viewport
        self.end = end
    }
}

@available(iOS 18, macOS 15, *)
struct BottomEdge: ViewModifier {
    let jump, track: Bool
    var shortContentAlignment: UnitPoint = .top
    @State private var position = ScrollPosition(idType:String.self)
    #if os(iOS)
    @State private var correction: TailCorrection?
    #endif

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(.bottom,for:.initialOffset)
            .defaultScrollAnchor(track ? .bottom : nil,for:.sizeChanges)
            .defaultScrollAnchor(shortContentAlignment,for:.alignment)
            .scrollPosition($position)
            #if os(iOS)
            // A live run can grow across multiple layouts while still away
            // from the bottom. Retry on resize, never on every offset change.
            .onScrollGeometryChange(for: TailCorrection?.self) { g in
                TailCorrection(contentHeight:g.contentSize.height,visibleEnd:g.visibleRect.maxY,
                               bottomInset:g.contentInsets.bottom,viewport:g.containerSize.height,
                               topInset:g.contentInsets.top)
            } action: { _, size in
                correction = size
            }
            .task(id: track ? correction : nil) {
                guard track, correction != nil else { return }
                // Let the native size anchor settle through bursty edits.
                do { try await Task.sleep(for:.milliseconds(90)) } catch { return }
                guard !Task.isCancelled, track, correction != nil else { return }
                position.scrollTo(edge:.bottom)
            }
            #endif
            .onChange(of:jump) { _, requested in
                if requested { position.scrollTo(edge:.bottom) }
            }

    }
}

// Keep the last real scroll target without invalidating the list on every swipe.
final class TimelineViewport {
    private(set) var last: String?
    private(set) var visible = [String]()
    var nearBottom = true
    func update(_ ids:[String]) -> Bool {
        visible = ids
        guard let row = ids.first(where:{ $0 != "bottom" }) else { return true }
        last = row
        return false
    }
}

#if os(iOS)
// Keep the lazy scroll view at its resting height while editing at the tail.
// Short conversations and history readers need the actual viewport instead.
private struct KeyboardViewport: ViewModifier {
    let following, focused, floatingHeader: Bool
    let frames: HistoryFrames
    @State private var resting = CGSize.zero
    func body(content:Content) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let pinned = following && resting.width == size.width &&
                resting.height > size.height && frames.contentHeight >= resting.height
            // Keep the first row below the navigation bar at rest. Only the
            // scrolling content can draw behind the floating controls.
            let bleed: CGFloat = floatingHeader ? min(76,max(0,proxy.frame(in:.global).minY)) : 0
            content.scrollClipDisabled(floatingHeader)
                .frame(width:size.width,height:pinned ? resting.height : size.height)
                .frame(width:size.width,height:size.height,alignment:.bottom)
                .mask {
                    VStack(spacing:0) {
                        if bleed > 0 {
                            LinearGradient(colors:[.clear,.black.opacity(0.25),.black],
                                           startPoint:.top,endPoint:.bottom).frame(height:bleed)
                        }
                        Rectangle()
                    }.padding(.top,-bleed)
                }
                .onChange(of:size, initial:true) { _, next in
                    if !focused && (next.width != resting.width || next.height > resting.height) { resting = next }
                }
        }
    }
}
#endif

private struct ChatScroll: ViewModifier {
    @Binding var following: Bool
    @Binding var legacyPull: Date?
    let reachedTop, startedScrolling: () -> Void
    let jump: Bool
    let first, latest, opening: String?
    let progressive: Bool
    let recover: (String?,Bool) -> Void
    let track: Bool
    let reachedBottom: () -> Void
    @State private var interacting = false
    @State private var activeDisclosure: ProcessDisclosureAnchor?
    private var readingProcess: Bool { activeDisclosure != nil }
    @State private var moved = false
    @State private var emptyViewport = true
    @State private var viewport = TimelineViewport()

    @ViewBuilder func body(content: Content) -> some View {
        // An inline disclosure changes content height without delivering a new message.
        let timeline = content.environment(\.inspectingProcess,Binding(get:{ activeDisclosure },set:{ inspecting in
            guard let inspecting else { activeDisclosure = nil; return }
            startedScrolling()
            activeDisclosure = inspecting
            following = false
        }))
        if #available(iOS 18, macOS 15, *) {
            let autoFollow = track && following && !interacting && !readingProcess
            timeline.modifier(BottomEdge(jump:jump,track:autoFollow,shortContentAlignment:.bottom))
            .onChange(of:track) { _, enabled in
                if !enabled { activeDisclosure = nil }
            }
            .onChange(of:jump) { _, requested in
                if requested { activeDisclosure = nil }
            }
            #if !os(iOS)
            // Lazy row estimates can change after the initial bottom alignment.
            // Bound the checks per incoming event, never from the layout callback.
            .task(id:autoFollow ? latest : nil) {
                guard autoFollow, latest != nil else { return }
                // AgentText may still be revealing a long reply at the first check.
                // Check once more after its 40 x 24 ms reveal, only while following.
                for delay in (progressive ? [160,1000] : [160]) {
                    do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                    guard !Task.isCancelled, following, !interacting, !readingProcess else { return }
                    if !viewport.nearBottom && !viewport.visible.isEmpty && !viewport.visible.contains("bottom") {
                        recover(nil,false)
                    }
                }
            }
            #endif
            .onScrollTargetVisibilityChange(idType:String.self,threshold:0.001) { ids in
                emptyViewport = viewport.update(ids)
            }
            .task(id:track && !moved && !following && !readingProcess && opening != nil ? first : nil) {
                // An automatic cache prepend can move the unread row twice as the
                // lazy stack replaces estimates. Verify the real target after layout.
                guard track, !moved, !following, !readingProcess, first != nil, let opening else { return }
                for retry in [false,true] {
                    do { try await Task.sleep(for:.milliseconds(retry ? 180 : 80)) } catch { return }
                    guard !Task.isCancelled, !moved, !following, !readingProcess,
                          !viewport.visible.contains(opening) else { return }
                    recover(opening,retry)
                }
            }
            .task(id:emptyViewport && track && !interacting && !readingProcess && first != nil) {
                // Intermediate empty layouts are normal during a fling or navigation.
                guard emptyViewport, track, !interacting, !readingProcess, first != nil else { return }
                do { try await Task.sleep(for:.milliseconds(320)) } catch { return }
                guard !Task.isCancelled, emptyViewport, !interacting else { return }
                let preferred = moved ? viewport.last : opening ?? viewport.last
                recover(following ? nil : preferred,false)
            }
            .onScrollPhaseChange { previous, phase, context in
                // Changing the anchor while decelerating changes the geometry
                // being measured. Only commit follow mode when the gesture ends.
                if phase == .interacting || phase == .decelerating {
                    if !interacting { startedScrolling() }
                    interacting = true
                    moved = true
                    activeDisclosure = nil
                } else if phase == .idle, interacting {
                    interacting = false
                    following = isNearBottom(context.geometry)
                    if following {
                        reachedBottom()
                    } else if HistoryFrames.reachedTop(offset:context.geometry.contentOffset.y,
                                                       topInset:context.geometry.contentInsets.top,
                                                       userScroll:true) {
                        reachedTop()
                    }
                }
            }
            #if !os(iOS)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                isNearBottom(geometry)
            } action: { _, atBottom in
                viewport.nearBottom = atBottom
            }
            #endif
        } else {
            timeline.defaultScrollAnchor(.bottom)
                .simultaneousGesture(DragGesture().onChanged { _ in activeDisclosure = nil }.onEnded { drag in
                    legacyPull = drag.translation.height > abs(drag.translation.width) ? Date() : nil
                })
        }
    }

    @available(iOS 18, macOS 15, *)
    private func isNearBottom(_ geometry: ScrollGeometry) -> Bool {
        HistoryFrames.isNearBottom(contentHeight:geometry.contentSize.height, visibleEnd:geometry.visibleRect.maxY,
                                   bottomInset:geometry.contentInsets.bottom)
    }
}

extension SupplementReceipt {
    var detail: String {
        switch status {
        case .accepted: return "已加入当前执行"
        case .unconfirmed: return "暂无补充回执"
        case .rejected("run_ended"): return "补充被拒绝 · 本轮已结束"
        case .rejected("run_ending"): return "补充被拒绝 · 本轮正在结束"
        case .rejected("native_control_rejected"): return "运行时拒绝了补充"
        case .rejected: return "补充被拒绝"
        }
    }
}

extension Array where Element == SupplementReceipt {
    var supplementSummary: String? {
        guard let first else { return nil }
        if count == 1 {
            switch first.status {
            case .accepted: return "已加入当前执行"
            case .unconfirmed: return "补充待确认"
            case .rejected: return "补充被拒绝"
            }
        }
        let accepted = filter { $0.status == .accepted }.count
        let rejected = count - accepted - filter { $0.status == .unconfirmed }.count
        return "已接受 \(accepted)/\(count)" + (rejected == 0 ? "" : " · 已拒绝 \(rejected)")
    }
}

extension Array where Element == MessageReader {
    var groupSummary: String { isEmpty ? "已发送" : "已读 \(filter(\.read).count)" }

    var summary: String {
        guard let first else { return "已发送" }
        if count == 1 {
            if first.acceptedSupplement { return "已加入当前执行" }
            return first.read ? "已读" : "未读"
        }
        let read = filter(\.read).count
        return "已读 \(read) · 未读 \(count - read)"
    }
}

struct MessageHeader: View {
    let message: ChatMessage
    let name: String
    let process: Bool
    let receipt: String?
    var elapsed: String? = nil
    var hideName = false
    var openReading: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var size

    private var date: Date { Date(timeIntervalSince1970:(elapsed == nil ? message.timestamp : message.updatedAt) / 1000) }
    var status: String? {
        if let receipt { return receipt }
        guard !process else { return nil }
        if message.streaming && !message.hasSeparateRunStatus { return "正在输出…" }
        if message.stopped, message.execution == nil,
           message.content["org.agentteams.answer_preview"] == .bool(true) || message.content["msgtype"] == .string("m.text") {
            return "已停止"
        }
        return nil
    }
    var spoken: String { [name,date.formatted(),status,elapsed].compactMap { $0 }.joined(separator:"、") }

    var body: some View {
        let mine = receipt != nil
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment:mine ? .trailing : .leading,spacing:2))
            : AnyLayout(HStackLayout(alignment:openReading == nil ? .center : .top, spacing:7))
        if let openReading, let status {
            layout {
                Text(date,style:.time).font(.meta).foregroundStyle(Color.muted).fixedSize()
                    .accessibilityIdentifier("chat.time." + message.id)
                Button(action:openReading) {
                    Text(status).font(.meta).foregroundStyle(Color.muted)
                        .frame(minWidth:44,minHeight:44,alignment:.top).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityHint("查看已读和未读成员")
                    .accessibilityIdentifier("chat.readers." + message.id)
            }
        } else {
            layout {
            if !mine && !hideName && elapsed == nil { Text(name).font(.copy.weight(.medium)) }
            if !mine, let status { Text(status).font(.meta).foregroundStyle(message.streaming ? Color.running : .muted) }
            Text(date,style:.time).font(.meta).foregroundStyle(Color.muted).fixedSize()
            if let elapsed { Text("· " + elapsed).font(.meta).monospacedDigit().foregroundStyle(Color.muted) }
            if mine, let status {
                Image(systemName:"checkmark").font(.meta).foregroundStyle(Color.muted)
                Text(status).font(.meta).foregroundStyle(Color.muted)
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(spoken)
            .accessibilityIdentifier((process ? "chat.process.time." : "chat.time.") + message.id)
        }
    }
}

private struct MessageBubble: View {
    @State private var webLink: ChatWebLink?
    @State private var member: ChatMention?
    var store: AppStore
    let message: ChatMessage
    let process: RunProcess?
    var showsProcessBody = false
    let relatedAttachments: [ChatMessage]
    let roomID: String
    let searchSummary: String?
    let elapsed: String?
    var directRun: TimelineCache.DirectRun? = nil
    let assistant: Bool
    var managerInput: ManagerChatContext? = nil
    var secureMarker: SecureInputPresentation? = nil
    var assistantPeer: String? = nil
    let groupChat: Bool
    let historicalAnswer: Bool
    let progressive: Bool
    let actions: AnyView?
    let receipt: String?
    var openReading: (() -> Void)? = nil
    let dismissKeyboard: () -> Void
    let previewAttachment: (WorkspaceFile) -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Binding var draft: Draft
    let locate: (String) -> Void
    private var mine: Bool { message.sender == store.session?.userID }
    private var room: ChatRoom? { store.matrix.rooms[roomID]?.displayingTeami(store.managers.first?.matrixUserID) }
    @ViewBuilder private func attachmentView(_ file: WorkspaceFile, imageURI: String?, delivery: TaskDelivery?) -> some View {
        #if os(iOS)
        if file.isVideo {
            ChatVideoAttachment(store:store,file:.workspace(file),sourceTask:delivery?.resolve(room:roomID,index:store.taskIndex,tasks:store.tasks)?.task)
                .id(file).id(store.session?.id)
        } else {
            regularAttachmentView(file,imageURI:imageURI)
            ChatAudio(store:store,file:.workspace(file))
        }
        #else
        regularAttachmentView(file,imageURI:imageURI)
        #endif
    }

    @ViewBuilder private func regularAttachmentView(_ file: WorkspaceFile,imageURI: String?) -> some View {
        if let imageURI {
            FileRow(store:store,file:file,imageURI:imageURI)
                #if os(iOS)
                .overlay(alignment:.topTrailing) {
                    ChatMediaActions { previewAttachment(file) }
                }
                #endif
        } else {
            Button { previewAttachment(file) } label: {
                FileRow(store:store,file:file).metadata(largeText:size.isAccessibilitySize,chat:true)
            }.buttonStyle(.plain)
        }
    }

    var body: some View {
        let reminder = AssistantReminder(message,user:store.session?.userID ?? "")
        let name = mine ? "你" : room?.members[message.sender] ?? message.sender.components(separatedBy: ":").first ?? message.sender
        let recipient = message.redundantAssistantRecipient(user:store.session?.userID,peer:assistantPeer)
        let mentions = MessageMentions(members:room?.members ?? [:],explicit:message.mentionedUsers.filter { $0 != recipient })
        HStack(alignment: .top, spacing: 8) {
            if mine { Spacer(minLength: 28) } else if !assistant { Avatar(store: store, roomID: roomID, userID: message.sender, side: 28) }
            VStack(alignment: mine ? .trailing : .leading, spacing: (assistant || mine) ? 2 : 3) {
                if !assistant && elapsed != nil {
                    Text(name).font(.copy.weight(.medium))
                } else if !assistant && !mine {
                    MessageHeader(message:message,name:name,process:process != nil,receipt:nil)
                }
                let agent = store.allAssistants.contains { $0.matrixUserID == message.sender }
                if process == nil || showsProcessBody, let id = message.visibleQuoteID(isAgent:agent) {
                    let excerpt = room?.quote(id,teams:store.teams) ?? "原消息尚未加载"
                    let original = room?.messages.first { $0.id == id || $0.latestID == id }
                    let quote = original?.hidingAssistantAddress(in:excerpt,
                        recipient:original?.redundantAssistantRecipient(user:store.session?.userID,peer:assistantPeer)) ?? excerpt
                    Button { locate(id) } label: {
                        Text(quote).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                            .font(.meta).foregroundStyle(Color.muted).padding(.leading, 8)
                            .overlay(alignment: .leading) { Color.line.frame(width: 2) }
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel("引用，" + quote).accessibilityHint("定位原消息")
                        .disabled(room?.wasRedacted(id) == true)
                }
                if process == nil || showsProcessBody {
                    let missing = mentions.missing(in:message.body)
                    if !missing.isEmpty {
                        Text(mentions.render(AttributedString(missing.joined(separator:"、")))).font(.chatBody)
                    }
                }
                let references = TeamFile.references(in:message,teams:store.teams)
                let album = message.imageAlbum
                let gallery = album.isEmpty ? chatGalleryImages(references,photo:message.imageURI == nil ? nil : message.attachment)
                    : album.map { BrowserFile.workspace($0.file) }
                let approval = agent ? Approval(message:message,roomID:roomID) : nil
                let prompt = approval?.codexPrompt(message.body)
                let displayText = prompt == nil
                    ? message.hidingAssistantAddress(in:TeamFile.displayBody(message.captionOrText, references:references),recipient:recipient) : ""
                if let process {
                    ProcessView(process:process,store:store,roomID:roomID,message:message,searchSummary:searchSummary,actions:actions)
                } else if assistant, let directRun {
                    DirectRunHeader(run:directRun)
                }
                if process == nil || showsProcessBody {
                    let assistantAnswer = (assistantPeer == message.sender || (groupChat && agent && !mine)) &&
                        (message.attachment != nil || (message.content["msgtype"] == .string("m.text")
                            && (message.content["org.agentteams.progress_only"] != .bool(true) || (assistantPeer == message.sender && message.canFoldHistory(includeProgress:true)))))
                    if case let .repeated(marker) = secureMarker {
                        AgentText(store:store,text:marker.message.isEmpty ? "请使用上方的安全输入卡。" : marker.message,sender:name,streaming:false)
                    } else if case let .card(secureMarker) = secureMarker, let managerInput {
                        if !secureMarker.message.isEmpty {
                            AgentText(store:store,text:secureMarker.message,sender:name,streaming:false)
                        }
                        ManagerSecureInputCard(context:managerInput,marker:secureMarker).id(managerInput.key + secureMarker.id)
                    } else if agent && (message.execution != nil || !message.blocks.isEmpty) {
                        RunView(store: store, roomID: roomID, message: message, draft:$draft,searchSummary:searchSummary,
                                actions:process == nil ? actions : nil,progressive:progressive,hiddenRecipient:recipient,
                                assistantAnswer:assistantAnswer,historicalAnswer:historicalAnswer)
                    } else if agent, let id = message.assignment, let task = store.tasks.first(where: { $0.taskID == id && $0.roomID == roomID }) {
                        TaskCard(store: store, task: task, sender: name)
                    } else if let reminder {
                        AssistantReminderCard(reminder:reminder,message:message,
                            canFill:draft.canBeginEditing && draft.text.isEmpty && draft.reply == nil) { text in
                            draft.text = text
                            draft.transaction = UUID().uuidString
                        }.id(message.id)
                    } else if agent, let title = message.modelHealthTitle {
                        DisclosureGroup(title) { Text(message.body).textSelection(.enabled) }
                            .font(.meta).foregroundStyle(Color.muted)
                    } else if agent && !displayText.isEmpty {
                        AgentText(store: store, text: displayText, sender: name,streaming:message.streaming,progressive:progressive,
                                  assistantAnswer:assistantAnswer,historicalAnswer:historicalAnswer)
                    } else if !displayText.isEmpty {
                        MessageText(text: displayText, mine: mine, groupHistory:groupChat ? historicalAnswer : nil)
                    }
                }
                if !gallery.isEmpty {
                    ChatImageGallery(store:store,files:gallery,captions:album.map(\.caption)).id(store.session?.id)
                        .simultaneousGesture(TapGesture().onEnded { dismissKeyboard() })
                }
                #if os(iOS)
                if !references.isEmpty {
                    ChatReferenceList(store:store,files:references.filter { !gallery.contains(.team($0)) })
                        .id(store.session?.id)
                }
                #else
                ForEach(Array(references.enumerated()),id:\.offset) { _, file in
                    if !gallery.contains(.team(file)) { FileRow(store:store,item:.team(file)) }
                }
                #endif
                if let file = message.attachment {
                    VStack(alignment:.leading,spacing:0) {
                        if !gallery.contains(.workspace(file)) {
                            attachmentView(file,imageURI:message.imageURI,delivery:agent ? message.delivery : nil)
                        }
                        if agent, !file.isVideo, let delivery = message.delivery {
                            if let source = delivery.resolve(room:roomID,index:store.taskIndex,tasks:store.tasks) {
                                Button { store.path.append(.task(source.task.id)) } label: {
                                    HStack(spacing:6) {
                                        Image(systemName:"checklist")
                                        VStack(alignment:.leading,spacing:2) {
                                            Text(source.task.title).lineLimit(1)
                                            if let node = source.node { Text(node).foregroundStyle(Color.muted).lineLimit(1) }
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.right")
                                    }.font(.meta).frame(minHeight:44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityHint("打开所属任务")
                            } else {
                                Text("来源任务 " + delivery.taskID).font(.meta).foregroundStyle(Color.muted)
                                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            }
                        }
                    }.padding(.top,assistant && !displayText.isEmpty ? 6 : 0)
                }
                ForEach(relatedAttachments,id:\.id) { item in
                    if let file = item.attachment { attachmentView(file,imageURI:item.imageURI,delivery:agent ? item.delivery : nil).padding(.top,assistant ? 6 : 0) }
                }
                if reminder == nil && (mine || elapsed != nil || (assistant && process == nil && message.execution == nil && !message.hasSeparateRunStatus)) {
                    MessageHeader(message:message,name:name,process:false,receipt:receipt,elapsed:elapsed,hideName:assistant,openReading:openReading)
                }
                if let approval {
                    TimelineView(.explicit(decisionDates(approval.expiresAt))) { _ in
                        ApprovalActions(store:store,approval:approval,prompt:prompt,status:store.status(approval))
                            .id(approval.sourceVersion)
                    }
                }
            }
            if mine { Avatar(store: store, roomID: roomID, userID: message.sender, side: 28) } else { Spacer(minLength: 0) }
        }
        .environment(\.messageMentions,mentions)
        .environment(\.openURL,OpenURLAction { url in
            if let link = ChatWebLink(url) { webLink = link; return .handled }
            guard url.scheme == "agentteams-mention" else { return .systemAction }
            guard let person = mentions.member(url) else { return .discarded }
            member = person
            return .handled
        })
        .sheet(item:$webLink) { link in
            ChatWebPreview(link:link) { webLink = nil }
                .environment(\.openURL,OpenURLAction { _ in .systemAction })
        }
        .popover(item:$member) { person in
            HStack(spacing:10) {
                Avatar(store:store,roomID:roomID,userID:person.id,side:34)
                VStack(alignment:.leading,spacing:3) {
                    Text(person.name).font(.bar)
                    Text(person.id).font(.meta).foregroundStyle(Color.muted).textSelection(.enabled)
                }
            }.padding(14).frame(maxWidth:300).presentationCompactAdaptation(.popover)
        }
    }
}

func decisionDates(_ expiresAt: Double?) -> [Date] {
    guard let expiresAt else { return [.distantPast] }
    return [.distantPast, Date(timeIntervalSince1970: expiresAt / 1000)]
}

private extension DecisionStatus {
    var title: String {
        switch self {
        case .pending: return "等待处理"
        case .submitted: return "已提交，等待运行时确认"
        case .approved: return "已批准"
        case .rejected: return "已拒绝"
        case .answered: return "已答复"
        case .cancelled: return "已取消"
        case .expired: return "已过期"
        }
    }
}

struct QuestionActions: View {
    var store: AppStore
    let request: QuestionRequest
    let status: DecisionStatus
    @State private var selected: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var transaction = UUID().uuidString
    @State private var confirming = false

    init(store:AppStore, request:QuestionRequest, status:DecisionStatus) {
        self.store = store
        self.request = request
        self.status = status
        _selected = State(initialValue:request.initialChoices)
    }

    var body: some View {
        let editable = status == .pending && store.canAnswer(request)
        VStack(alignment: .leading, spacing: 7) {
            Label("补充提问", systemImage: "questionmark.bubble").font(.bar)
            if let user = request.requestedOf { Text("指定答复人 · " + user).font(.meta).foregroundStyle(Color.muted) }
            ForEach(request.questions) { question in
                Text(question.text).font(.copy)
                if editable && !question.options.isEmpty {
                    Text(question.multiSelect ? "可多选，也可填写回答" : "单选，也可填写回答").font(.meta).foregroundStyle(Color.muted)
                }
                if editable {
                    ForEach(question.options) { option in
                        Button {
                            var choices = selected[question.id] ?? []
                            if choices.contains(option.id) { choices.remove(option.id) }
                            else if question.multiSelect { choices.insert(option.id) }
                            else { choices = [option.id] }
                            selected[question.id] = choices
                            transaction = UUID().uuidString
                        } label: {
                            let checked = selected[question.id]?.contains(option.id) == true
                            VStack(alignment:.leading,spacing:3) {
                                Label(option.label + (option.recommended ? " · 推荐" : ""), systemImage:checked ? "checkmark.circle.fill" : "circle")
                                if let detail = option.detail, !detail.isEmpty {
                                    Text(detail).font(.meta).foregroundStyle(Color.muted)
                                }
                            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected[question.id]?.contains(option.id) == true ? .isSelected : [])
                    }
                    TextField("补充回答", text: Binding(get: { custom[question.id] ?? "" }, set: {
                        custom[question.id] = $0
                        transaction = UUID().uuidString
                    }), axis: .vertical).textFieldStyle(.roundedBorder)
                }
            }
            if editable {
                let response = request.response(selected:selected,custom:custom,actor:store.session?.userID ?? "")
                Button(store.sendingDecisions.contains(request.id) ? "提交中…" : "提交回答") {
                    confirming = true
                }.buttonStyle(ActionStyle())
                    .disabled(store.sending(in:request.roomID) || response == nil)
                    .confirmationDialog("将回答发到当前会话？",isPresented:$confirming,titleVisibility:.visible) {
                        Button("确认提交") {
                            Task { _ = await store.answer(request,selected:selected,custom:custom,transactionID:transaction) }
                        }
                    } message: { Text(request.sender + "\n" + (response?.0 ?? "")) }
            } else { Text(status.title).font(.meta).foregroundStyle(Color.muted) }
        }.panel(waiting:status == .pending).disabled(store.sendingDecisions.contains(request.id))
    }
}

extension Approval {
    func codexPrompt(_ body: String) -> String? {
        let prefix = "Codex needs human input (\(requestID)): "
        let suffix = "\nUse /approve \(requestID), /reject \(requestID), or /answer \(requestID) text."
        guard runtime == "codex", body.hasPrefix(prefix), body.hasSuffix(suffix) else { return nil }
        let summary = body.dropFirst(prefix.count).dropLast(suffix.count)
        return summary.isEmpty ? nil : String(summary)
    }
}

private struct ApprovalActions: View {
    var store: AppStore
    let approval: Approval
    let prompt: String?
    let status: DecisionStatus
    @State private var expanded = false
    @State private var choice: Bool?
    @State private var approveTransaction = UUID().uuidString
    @State private var rejectTransaction = UUID().uuidString
    private var canDecide: Bool { status == .pending && store.canPost(approval.roomID) }

    private var details: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing:4) {
                Image(systemName:expanded ? "chevron.down" : "chevron.right")
                Text(expanded ? "收起工具参数" : "查看工具参数")
            }.font(.meta).foregroundStyle(Color.muted).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起工具参数" : "查看工具参数")
    }

    private var actions: some View {
        HStack(spacing:10) {
            Button("拒绝", role:.destructive) { choice = false }.buttonStyle(ActionStyle(primary:false))
            Button("允许本次") { choice = true }.buttonStyle(ActionStyle())
        }.disabled(store.sending(in:approval.roomID))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(alignment:.firstTextBaseline) {
                Label("工具审批 · \(approval.tool)",systemImage:"hand.raised").font(.bar)
                Spacer(minLength:4)
                Text(store.sendingDecisions.contains(approval.id) ? "提交中…" : status.title)
                    .font(.meta).foregroundStyle(status == .pending ? Color.waiting : .muted)
            }
            if let prompt { Text(verbatim:prompt).font(.copy).textSelection(.enabled) }
            if let risk = approval.riskDetails { Text(risk).font(.copy) }
            if let severity = approval.severity { Text("风险级别 · " + severity).font(.meta).foregroundStyle(Color.waiting) }
            if canDecide && !expanded {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:10) { details.fixedSize(); Spacer(minLength:0); actions.fixedSize() }
                    VStack(alignment:.leading,spacing:0) {
                        details
                        actions.frame(maxWidth:.infinity,alignment:.trailing)
                    }
                }
            } else {
                details
                if expanded {
                    Text(approval.sender + " · " + approval.runtime).font(.meta).textSelection(.enabled)
                    Text("请求 · " + approval.requestID).font(.meta).textSelection(.enabled)
                    if !approval.contextID.isEmpty {
                        Text("执行上下文 · " + approval.contextID).font(.meta).textSelection(.enabled)
                    }
                    if !approval.parameters.isEmpty { ToolValue(text:approval.parameters) }
                    if canDecide { actions.frame(maxWidth:.infinity,alignment:.trailing) }
                }
            }
        }
        .panel(waiting: status == .pending)
        .confirmationDialog(choice == true ? "批准这次工具调用？" : "拒绝这次工具调用？", isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }), titleVisibility: .visible) {
            let approve = choice == true
            Button(approve ? "批准本次" : "拒绝本次", role: approve ? nil : .destructive) {
                Task { _ = await store.answer(approval, approve: approve, transactionID: approve ? approveTransaction : rejectTransaction) }
                choice = nil
            }
        } message: { Text("\(approval.sender) · \(approval.tool)\n仅处理请求 \(approval.requestID)，结果将发送到当前协作房间。") }
    }
}

private struct QueuedMessages: View {
    let store: AppStore
    let room: String
    @State private var expanded: String?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let items = store.queues[room] ?? []
        let busy = store.sending(in:room)
        ScrollView {
            VStack(spacing:0) {
                ForEach(Array(items.enumerated()),id:\.element.id) { index,item in
                    let sending = store.sending(item,room:room)
                    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout(spacing:6))
                    layout {
                        Button {
                            expanded = expanded == item.id ? nil : item.id
                        } label: {
                            VStack(alignment:.leading,spacing:2) {
                                Text("\(index + 1). " + item.text)
                                    .lineLimit(expanded == item.id ? nil : 2)
                                if let name = item.extra["filename"]?.string, name != item.text {
                                    Label(name,systemImage:"paperclip").foregroundStyle(Color.muted)
                                        .lineLimit(expanded == item.id ? nil : 1)
                                }
                                if sending { Text("发送中…").foregroundStyle(Color.muted) }
                                else if item.failed {
                                    Text(item.deliveryError ?? "发送失败，内容已保留。")
                                        .foregroundStyle(Color.waiting).lineLimit(expanded == item.id ? nil : 2)
                                } else if item.manualOnly {
                                    Text("执行已中断，请手动发送或移除").foregroundStyle(Color.waiting)
                                }
                            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("queue.item.\(index)")
                            .accessibilityHint(expanded == item.id ? "收起全文" : "查看全文")
                        HStack(spacing:size.isAccessibilitySize ? 24 : 4) {
                            Button { Task { await store.sendQueued(item,room:room) } } label: {
                                Text(item.failed ? "重试" : "提前发送").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                            }.disabled(!store.canPost(room)).accessibilityIdentifier("queue.send.\(index)")
                                .accessibilityLabel((item.failed ? "重试" : "提前发送") + "第\(index + 1)条排队消息")
                            Button(role:.destructive) { store.removeQueued(item,room:room) } label: {
                                Text("移除").foregroundStyle(Color.danger).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                            }.accessibilityIdentifier("queue.remove.\(index)")
                                .accessibilityLabel("移除第\(index + 1)条排队消息")
                        }.fixedSize(horizontal:true,vertical:false).disabled(busy).opacity(busy ? 0.45 : 1)
                    }.padding(.vertical,size.isAccessibilitySize ? 6 : 0)
                    if index + 1 < items.count { Divider() }
                }
            }
        }.frame(maxHeight:size.isAccessibilitySize ? .infinity : expanded != nil || items.contains(where:\.failed) ? 160 : min(160,CGFloat(items.count) * 50))
    }
}

private struct DirectRunHeader: View {
    @State private var disclosure = ProcessDisclosureAnchor()
    let run: TimelineCache.DirectRun
    @State private var expanded = false
    @Environment(\.inspectingProcess) private var inspecting
    var body: some View {
        Button {
            disclosure.toggle($expanded,inspecting:inspecting)
        } label: {
            HStack(spacing:6) {
                Image(systemName:"checkmark.circle").foregroundStyle(Color.rgb(0x29CA65)).frame(width:18)
                Text("已完成").fontWeight(.medium).foregroundStyle(Color.ink)
                Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(Color.muted)
            }.font(.meta)
                #if os(iOS)
                .padding(.bottom,expanded ? 0 : 2)
                .frame(minHeight:44,alignment:expanded ? .center : .bottom)
                #else
                .frame(minHeight:44)
                #endif
                .contentShape(Rectangle())
        }.buttonStyle(.plain).processAnchor(disclosure).accessibilityValue(expanded ? "已展开" : "已折叠")
        if expanded {
            entry("开始执行",run.start)
            if let output = run.output { entry("开始输出",output) }
            entry("执行完成",run.finish)
        }
    }

    private func entry(_ label: String, _ timestamp: Double) -> some View {
        HStack(spacing:10) {
            Text(Date(timeIntervalSince1970:timestamp/1000),format:.dateTime.hour().minute().second()).monospacedDigit()
            Text(label)
        }.font(.meta).foregroundStyle(Color.muted).frame(minHeight:27)
    }
}
