import SwiftUI
import ATCore

@MainActor
public struct RootView: View {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var accountPresented = false
    @State private var voiceArtifactTask: String?
    @State private var voiceFileSearch: VoiceFileRequest?
    #if os(iOS)
    @State private var speech = SpeechInput()
    @State private var voiceNavigationPresented = false
    @State private var voiceArchivePresented = false
    @State private var voiceChatAction: VoiceChatAction?
    @State private var continuous = false
    @State private var composerRoom: RoomDestination?
    @State private var composerTab = 0
    private var composerHere: Bool {
        guard let room = composerRoom else { return true }
        return store.visibleSpeechRoom == room.id && store.selectedTab == composerTab && store.path.last == .room(room) &&
            scenePhase == .active && !accountPresented && !searching && !notifications &&
            !showArchives && !showTopicArchives && !voiceArchivePresented && voiceRoom != nil
    }
    @State private var railState = VoiceRailState()
    @State private var voiceWords = ""
    @State private var voiceJump: UUID?
    @State private var voiceAnswer: String?
    @State private var resolvedVoice: VoiceNavigationAction?
    @State private var testVoiceTranscript: String?
    #if DEBUG && targetEnvironment(simulator)
    @State private var testVoiceCommandIndex = 0
    #endif
    #endif
    private let labels = ["助手", "团队", "工作台", "首页"]
    private let icons = ["bubble.left", "person.2", "briefcase", "house"]

    @State private var searching = false
    @State private var notifications = false
    @State private var showArchives = false
    @State private var showTopicArchives = false
    @FocusState private var searchFocus: Bool
    private var onBoard: Bool { store.selectedTab == 2 && store.workspace == 0 }

    public init() {}

    @ViewBuilder private func workHeader(_ items: [InboxItem]) -> some View {
        HStack(spacing:0) {
            if onBoard && (searching || !store.board.search.isEmpty) {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(Color.muted)
                    TextField("搜索任务、Run ID、项目、负责人",text:$store.board.search)
                        .focused($searchFocus).submitLabel(.search).accessibilityIdentifier("board.search")
                        .onAppear { searchFocus = searching }
                    if !store.board.search.isEmpty {
                        Button { store.board.search = "" } label: {
                            Image(systemName:"xmark.circle.fill").foregroundStyle(Color.muted)
                        }.accessibilityLabel("清空搜索")
                    }
                }.padding(.horizontal,10).frame(height:35).background(Color.canvas,in:RoundedRectangle(cornerRadius:10))
                Button("取消") { store.board.search = ""; searching = false }
                    .foregroundStyle(Color.tabIndicator).frame(width:48,height:44)
            } else {
                AgentTeamsMark(size:store.selectedTab == 2 ? 30 : 32,whiteBackground:store.selectedTab == 2).padding(.trailing,6)
                Text(labels[store.selectedTab]).font(store.selectedTab == 3 ? .title3 : .heading).accessibilityAddTraits(.isHeader)
                Spacer()
                if store.selectedTab == 2 {
                    HStack(spacing:0) {
                        if onBoard {
                            Button { searching = true } label: {
                                Image(systemName:"magnifyingglass").font(.system(size:16)).frame(width:44,height:44)
                            }.accessibilityLabel("搜索任务").accessibilityIdentifier("board.search.open")
                        }
                        inboxBell(count:items.total)
                    }.background(Color.surface,in:Capsule())
                        .overlay(Capsule().stroke(Color.line.opacity(0.65),lineWidth:0.6))
                        .shadow(color:.black.opacity(0.065),radius:9,y:3)
                        .padding(.trailing,6)
                } else {
                    if store.selectedTab == 0 {
                        Button { showTopicArchives = true } label: {
                            Image(systemName:"archivebox").frame(width:44,height:44)
                        }.accessibilityLabel("已归档会话").accessibilityIdentifier("topics.archive.all")
                    }
                    inboxBell(count:items.total)
                }
                Button { accountPresented = true } label: {
                    Group {
                        Avatar(store:store,userID:store.session?.userID,side:28)
                    }.frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("账号与连接")
            }
        }.padding(.leading,16).padding(.trailing,9)
        .sheet(isPresented:$notifications) {
            InboxSheet(store:store)
        }
    }

    private func inboxBell(count: Int) -> some View {
        Button { notifications = true } label: {
            Image(systemName:"bell").font(.system(size:16)).frame(width:44,height:44)
                .contentShape(Rectangle())
                .overlay(alignment:.topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : String(count)).font(.system(size:10,weight:.semibold))
                            .foregroundStyle(.white).padding(.horizontal,3).frame(minWidth:16,minHeight:16)
                            .background(Color.rgb(0xC1403C),in:Capsule())
                            .overlay(Capsule().stroke(Color.surface,lineWidth:1.5))
                    }
                }
        }.accessibilityLabel("待处理与提醒，\(count) 条").accessibilityIdentifier("inbox.bell")
    }

    public var body: some View {
        Group {
            if store.session == nil { LoginView(store: store) }
            else {
                NavigationStack(path: $store.path) {
                    VStack(spacing: 0) {
                        let inbox = store.inboxItems
                        TimelineView(.explicit([Date.distantPast] + inbox.compactMap(\.deadline).sorted())) { _ in
                            workHeader(inbox.visible(at:.now))
                        }.frame(height:44).background(store.selectedTab == 3 ? Color.canvas : Color.surface)
                        RoomDeletionNotice(store:store)
                        if store.initialConnectionError == nil { SyncFailure(store:store) }
                        if !store.reconnecting && !store.resourceErrors.isEmpty && store.profile != nil && store.matrix.nextBatch != nil {
                            DisclosureGroup("部分数据暂不可用") {
                                ForEach(store.resourceErrors, id: \.self) { Text($0) }
                                Button("重试") { Task { await store.refresh() } }
                            }.padding(10).background(Color.waiting.opacity(0.1))
                        }
                        if let message = store.initialConnectionError {
                            ScrollView {
                                VStack(spacing:10) {
                                    Image(systemName:"wifi.exclamationmark").foregroundStyle(Color.muted)
                                    Text("正在重新连接").font(.bar)
                                    Text(message).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                                    Button("立即重试") { Task { await store.retryConnection() } }
                                        .buttonStyle(ActionStyle(primary:false)).disabled(store.loading)
                                }.padding(20)
                            }.defaultScrollAnchor(.center).frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else if store.profile == nil || store.matrix.nextBatch == nil {
                            ProgressView("正在连接…").frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ZStack {
                                ForEach(labels.indices, id: \.self) { index in
                                    page(index).opacity(index == store.selectedTab ? 1 : 0)
                                        .allowsHitTesting(index == store.selectedTab)
                                        .accessibilityHidden(index != store.selectedTab)
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        Divider()
                        HStack {
                            ForEach([3,0,2,1], id: \.self) { index in
                                Button { store.selectedTab = index } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: icons[index]).font(.body).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        Text(labels[index])
                                    }.frame(maxWidth: .infinity, minHeight: 54)
                                        .background {
                                            if index == store.selectedTab {
                                                RoundedRectangle(cornerRadius: 8).fill(Color.selected)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(store.selectedTab == index ? .isSelected : [])
                            }
                        }.padding(.horizontal, 9).padding(.top, 5)
                    }
                    .background(Color.surface)
                    #if os(iOS)
                    .toolbar(.hidden, for: .navigationBar)
                    #endif
                    .navigationDestination(for: Route.self) { route in
                        Group {
                            switch route {
                            case .room(let room):
                                #if os(iOS)
                                ChatView(store:store,destination:room,voiceNavigation:presentVoiceNavigation,voiceAction:$voiceChatAction,
                                    listening:composerHere ? $continuous : nil,navigating:resolvedVoice != nil)
                                    .id(room.id)
                                #else
                                ChatView(store:store,destination:room)
                                #endif
                            case .team(let name):
                                if let team = store.teams.first(where: { $0.name == name }) {
                                    TeamPage(store: store, team: team)
                                } else { Text("团队已不可访问") }
                            case .task(let id):
                                if let task = store.tasks.first(where: { $0.id == id }) {
                                    TaskDetailView(store: store, task: task)
                                } else { Text("任务已不可访问") }
                            case .taskSection(let id,let section):
                                if let task = store.tasks.first(where:{ $0.id == id }) {
                                    TaskDetailView(store:store,task:task,section:section).id(section)
                                } else { Text("任务已不可访问") }
                            case .voiceArtifacts(let id):
                                if let id, !store.tasks.contains(where:{ $0.id == id }) { Text("任务已不可访问") }
                                else { VoiceArtifactPage(store:store,taskID:id) { voiceArtifactTask = $0 } }
                            case .voiceInbox(let filter): VoiceInboxView(store:store,filter:filter)
                            }
                        }
                    }
                }
                #if os(iOS)
                .overlay {
                    if case .room = store.path.last {
                        EmptyView()
                    } else {
                        VoiceNavigationDock(action:presentVoiceNavigation)
                    }
                }
                .environment(\.startContinuousVoice, startContinuous)
                .environment(\.startComposerVoice, {
                    guard case .room(let room) = store.path.last, (!continuous || !composerHere), !voiceNavigationPresented,
                          !speech.draft.busy, !room.newTopic else { return }
                    if continuous { railState = VoiceRailState() }
                    composerRoom = room
                    composerTab = store.selectedTab
                    startContinuous()
                })
                .onChange(of:composerHere) { _, here in
                    if !here, continuous {
                        let manual = railState.paused
                        railState.input.reset()
                        railState = VoiceRailState()
                        railState.paused = manual
                        if manual { railState.status = "已暂停" }
                    }
                }
                .environment(continuous && composerHere ? railState : nil)
                .onChange(of:continuous) { _, active in
                    if !active { railState = VoiceRailState(); composerRoom = nil }
                }
                .overlay {
                    if continuous && composerHere {
                        ContinuousSpeech(controls:railState,store:store,answer:voiceNavigationPresented ? { voiceAnswer = $0 } : nil,destination:voiceRoom,run:voiceRun,finish:{ continuous = false },
                            navigate:{ voiceJump = nil; voiceWords = $1; resolvedVoice = $0; voiceNavigationPresented = true },
                            insertDraft:insertVoiceDraft,submit:submitVoice,fromComposer:composerRoom != nil)
                            .id(store.session?.id)
                    }
                }
                .accessibilityHidden(voiceNavigationPresented)
                .overlay(alignment:.top) {
                    if voiceNavigationPresented {
                        VoiceNavigationBubble(store:store,speech:speech,artifactTask:voiceArtifactTask,
                                              resolved:resolvedVoice,answer:$voiceAnswer,testTranscript:testVoiceTranscript,close:closeVoiceNavigation,
                                              navigate:openVoiceNavigationDestination,insertDraft:insertVoiceDraft,transcript:$voiceWords)
                            .transition(.opacity)
                    } else if let jump = voiceJump {
                        VoiceFeedback(status:"正在跳转…",words:voiceWords,spinning:true) {}
                            .allowsHitTesting(false)
                            .task(id:jump) {
                                try? await Task.sleep(for:.milliseconds(650))
                                if !Task.isCancelled && voiceJump == jump { voiceJump = nil; voiceWords = "" }
                            }
                    } else if continuous && composerHere {
                        ContinuousFeedback(state:railState).allowsHitTesting(false)
                    }
                }
                .environment(speech)
                .sheet(isPresented:$voiceArchivePresented) { ArchiveList(store:store) }
                #endif
                .sheet(isPresented:$showTopicArchives) {
                    NavigationStack {
                        TopicArchiveList(store:store,parent:nil)
                            .toolbar { Button("完成") { showTopicArchives = false } }
                    }
                }
                .sheet(isPresented: $accountPresented) { AccountView(store: store) }
                .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("知道了", role: .cancel) { store.error = nil }
                } message: { Text(store.error ?? "") }
            }
        }
        .font(.copy).foregroundStyle(Color.ink).tint(.ink)
        .onChange(of:store.session?.id) { _, id in
            if id == nil {
                searching = false
                notifications = false
                showArchives = false
                showTopicArchives = false
                accountPresented = false
                voiceFileSearch = nil
                #if os(iOS)
                continuous = false
                closeVoiceNavigation()
                voiceChatAction = nil
                voiceArchivePresented = false
                #endif
            }
        }
        .task(id: scenePhase == .active ? store.session.map { [$0.id, store.avatarRevision] } : nil) {
            if scenePhase == .active, let session = store.session { await store.refreshProfileAvatar(session) }
        }
        .task(id: scenePhase == .active ? store.session?.id : nil) {
            if scenePhase == .active, let session = store.session { await store.refreshContinuously(session) }
        }
        .task(id: scenePhase == .active ? store.session.map { [$0.id, store.syncRetry] } : nil) {
            if scenePhase == .active, let session = store.session { await store.syncContinuously(session) }
        }
    }

    #if os(iOS)
    private var voiceRoom: RoomDestination? {
        guard case .room(let room) = store.path.last,
              composerRoom == room || store.assistantRooms.contains(where:{ $0.id == room.id }),
              store.matrix.rooms[room.id]?.encrypted == false, store.canPost(room.id) else { return nil }
        return room
    }

    private var voiceRun: Execution? {
        guard let room = voiceRoom else { return nil }
        return store.matrix.rooms[room.id]?.controlTarget(store.active(room.id),mention:nil,reply:nil,
            single:room.team != nil || store.tasks.contains { $0.roomID == room.id })
    }

    private func insertVoiceDraft(_ content: String) {
        guard !content.isEmpty, case .room(let room) = store.path.last, composerRoom == room || store.topicParent(room) != nil else {
            store.error = "请在助手会话中说“填入”并说出内容。未发送。"
            return
        }
        voiceChatAction = .insertDraft(room.id,content)
    }

    private func submitVoice(_ words: String, _ intent: String, _ run: Execution?) async -> Bool {
        guard VoiceDraftCommand.content(words) == nil, let destination = voiceRoom, composerRoom == nil || composerRoom == destination,
              continuous, composerHere, run == voiceRun, !voiceNavigationPresented,
              let room = store.matrix.rooms[destination.id], let user = store.session?.userID,
              !store.sending(in:destination.id) else { return false }
        let id = UUID().uuidString
        var text = words
        var extra: [String:JSONValue] = [:]
        let outgoing = Draft(text:words)
        outgoing.address(&text,extra:&extra,room:room,user:user,leader:destination.team != nil ? destination.target : nil)
        if let run {
            guard !store.stopping(run,room:destination.id) else { return false }
            if intent == "queue", store.canQueue(run,room:destination.id) {
                store.queues[destination.id,default:[]].append(QueuedMessage(id:id,waitingFor:run,text:text,mention:nil,extra:extra))
                return true
            }
            guard intent == "supplement" || intent == "stop" else { return false }
            return await store.control(run,room:destination.id,stop:intent == "stop",text:text,transaction:id,extra:extra)
        }
        guard intent == "send" else { return false }
        return await store.send(room:destination.id,text:text,target:nil,transactionID:id,extra:extra)
    }

    private func startContinuous() {
        guard !continuous, !voiceNavigationPresented, !speech.draft.busy else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        railState.status = voiceRoom == nil ? "持续语音 · 可继续说导航指令" : "持续语音 · 明确指令自动发送"
        continuous = true
    }

    private func presentVoiceNavigation() {
        if continuous { continuous = false; return }
        guard !voiceNavigationPresented, !speech.draft.busy else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        #if DEBUG && targetEnvironment(simulator)
        let samples = ProcessInfo.processInfo.environment["AT_UI_TEST_VOICE_TRANSCRIPTS"]?.components(separatedBy:"\n") ?? []
        if samples.indices.contains(testVoiceCommandIndex) {
            testVoiceTranscript = samples[testVoiceCommandIndex]
            testVoiceCommandIndex += 1
        }
        #endif
        voiceJump = nil
        voiceWords = ""
        voiceNavigationPresented = true
    }

    private func closeVoiceNavigation() {
        voiceJump = nil
        voiceWords = ""
        voiceNavigationPresented = false
        voiceAnswer = nil
        resolvedVoice = nil
        testVoiceTranscript = nil
    }

    private func openRootTab(_ index: Int, workspace: Int? = nil) {
        store.selectedTab = index
        if let workspace { store.workspace = workspace }
        store.path.removeAll()
    }

    private func openVoiceNavigationDestination(_ destination: VoiceNavigationDestination) {
        let words = voiceWords
        closeVoiceNavigation()
        voiceWords = words
        voiceJump = UUID()
        switch destination {
        case .locate(let scope,let target):
            switch scope {
            case "back":
                if !store.path.isEmpty { store.path.removeLast() }
                else { store.selectedTab = store.previousTab }
            case "by_project","by_status","reset_board":
                store.board = TaskBoardFilter()
                store.board.byProject = scope == "by_project"
                openRootTab(2,workspace:0)
            case "new_chat":
                if let parent = store.assistantRooms.first(where:{ $0.id == target }) { store.startTopic(parent) }
            case "root_folder","up_folder":
                var parts = store.fileFolders[store.fileTeam] ?? []
                if scope == "up_folder" && !parts.isEmpty { parts.removeLast() } else { parts = [] }
                store.fileFolders[store.fileTeam] = parts
                voiceFileSearch = VoiceFileRequest(team:store.fileTeam,query:"")
                openRootTab(2,workspace:2)
            case "folder": openVoiceFiles(VoiceFileRequest(team:store.fileTeam,query:target))
            case "recent_file":
                guard let file = store.lastVoiceFile else { store.error = "本次登录还没有预览文件"; return }
                openVoiceFiles(file)
            case "latest_artifact","artifact_type":
                store.artifacts = ArtifactSelection()
                if scope == "artifact_type" {
                    let ext = ["ppt":"pptx","word":"docx","excel":"xlsx","视频":"mp4"][target] ?? target
                    store.artifacts.format = target == "图片" ? .category(.image) : .suffix(ext)
                }
                openRootTab(2,workspace:1)
            default:
                if case .room(let room) = store.path.last { voiceChatAction = .locate(room.id,scope,target) }
                else { store.error = "当前页面没有这个入口" }
            }
        case .filteredTasks(let constraint):
            store.board = TaskBoardFilter()
            store.board.constraint = constraint
            openRootTab(2,workspace:0)
        case .files(let request):
            openVoiceFiles(request)
        case .roomPanel(let id,let panel):
            guard let room = store.rooms.first(where:{ $0.id == id }) else {
                store.error = "会话已不可访问。"
                return
            }
            openVoiceRoute(.room(RoomDestination(id:id,name:room.name,target:nil)))
            if panel != .chatFiles || !room.encrypted { voiceChatAction = .roomPanel(id,panel) }
        case .roomSearch(let id,let query):
            guard let room = store.rooms.first(where:{ $0.id == id }) else {
                store.error = "会话已不可访问。"
                return
            }
            openVoiceRoute(.room(RoomDestination(id:id,name:room.name,target:nil)))
            if !room.encrypted { voiceChatAction = .roomSearch(id,query) }
        case .route(let route): openVoiceRoute(route)
        case .page(let page):
            switch page {
            case .home: openRootTab(3)
            case .archivedChats:
                openRootTab(0)
                showTopicArchives = true
            case .recentChat:
                if let room = HomeDigest(store,since:store.previousLogin).recent.first {
                    openVoiceRoute(.room(room))
                } else {
                    store.error = "暂无可继续的助手会话。"
                }
            case .assistants: openRootTab(0)
            case .teams: openRootTab(1)
            case .workbench: openRootTab(2)
            case .taskBoard:
                store.board.constraint = nil
                openRootTab(2,workspace:0)
            case .unread: openVoiceRoute(.voiceInbox(.unread))
            case .questions: openVoiceRoute(.voiceInbox(.questions))
            case .expiring: openVoiceRoute(.voiceInbox(.expiring))
            case .failedMessages: openVoiceRoute(.voiceInbox(.failedMessages))
            case .files: openVoiceFiles(VoiceFileRequest(query:""))
            case .account: accountPresented = true
            case .inbox: openVoiceRoute(.voiceInbox(.all))
            case .approvals: openVoiceRoute(.voiceInbox(.approvals))
            case .reminders: openVoiceRoute(.voiceInbox(.reminders))
            case .mentions: openVoiceRoute(.voiceInbox(.mentions))
            case .archivedTasks: voiceArchivePresented = true
            case .chatTasks: voiceChatAction = .tasks
            case .chatFiles: voiceChatAction = .files
            case .chatTopics: voiceChatAction = .topics
            case .chatContext, .reminderSettings: voiceChatAction = .context
            }
        case .search(let scope,let query):
            switch scope {
            case .tasks:
                store.board.constraint = nil
                store.board.selected = nil
                store.board.search = query
                openRootTab(2,workspace:0)
            case .files: openVoiceFiles(VoiceFileRequest(query:query))
            case .currentChat: voiceChatAction = .search(query)
            }
        }
    }

    private func openVoiceFiles(_ request: VoiceFileRequest) {
        store.fileTeam = request.team
        store.fileFolders[request.team] = []
        voiceFileSearch = request
        openRootTab(2,workspace:2)
    }

    private func openVoiceRoute(_ route: Route) {
        guard store.path.last != route else { return }
        if case .room(let room) = route {
            if case .room(let current) = store.path.last, current.id == room.id, room.event == nil { return }
            store.openRoom(room.id,name:room.name,event:room.event)
        } else if let id = route.taskDetailsID, store.path.last?.taskDetailsID == id {
            store.path[store.path.count - 1] = route
        } else { store.path.append(route) }
    }
    #endif

    @ViewBuilder private func page(_ index: Int) -> some View {
        if index == 3 {
            if store.selectedTab == 3 {
                HomeView(store:store, showInbox:{ notifications = true })
            }
        } else if index == 2 && index == store.selectedTab {
            VStack(spacing: 0) {
                HStack(spacing:0) {
                    Tabs(labels:["任务","产物","文件"],selected:$store.workspace)
                    if store.workspace == 0 {
                        Menu {
                            Button("按状态") { store.board.byProject = false }
                            Button("按项目") { store.board.byProject = true }
                            Button("反转顺序") { store.reversed.toggle() }
                            Button("已归档任务房间") { showArchives = true }
                            Button("刷新任务") { Task { await store.refresh() } }.disabled(store.loading)
                        } label: {
                            Image(systemName:"ellipsis").font(.body).frame(width:44,height:44)
                        }.accessibilityLabel("看板设置").accessibilityIdentifier("board.view")
                    }
                }.padding(.leading,16).padding(.trailing,9)
                .sheet(isPresented:$showArchives) { ArchiveList(store:store) }
                if store.workspace == 0 { TaskBoardView(store: store) }
                else if store.workspace == 1 { Artifacts(store:store,selection:$store.artifacts) }
                else { FileBrowser(store:store,voiceSearch:$voiceFileSearch) }
            }
        } else if index != 2 {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if index == 0 {
                        let rooms = store.assistantRooms
                        ForEach(["平台助手", "团队助手"], id: \.self) { title in
                            let group = rooms.filter { ($0.team == nil) == (title == "平台助手") }
                            if !group.isEmpty {
                                section(title)
                                    .padding(.top, group.first?.id == rooms.first?.id ? 0 : 8)
                                ForEach(group) { item in
                                    if item.id != group.first?.id {
                                        Divider().opacity(0.5).padding(.leading,45).padding(.vertical,4)
                                    }
                                    AssistantEntry(store:store,parent:item)
                                }
                            }
                        }
                        if rooms.isEmpty { section("暂无可访问的助手") }
                    } else {
                        let teams = store.teams.filter { store.matrix.rooms[$0.teamRoomID ?? ""] != nil }
                        if !store.matrix.invites.isEmpty {
                            section("房间邀请")
                            ForEach(store.matrix.invites.keys.sorted(), id: \.self) { id in InviteRow(store: store, id: id) }
                        }
                        section(teams.isEmpty ? "尚未加入团队" : "已加入的团队")
                        ForEach(teams) { team in
                            ConversationRow(store: store, id: team.teamRoomID ?? "", title: team.title, team: team, showsMentions:false)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            }.refreshable { await store.refresh() }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.meta).foregroundStyle(Color.muted).accessibilityAddTraits(.isHeader).padding(.top, 16).padding(.bottom, 4)
    }
}

private enum AssistantColumns {
    static let create: CGFloat = 32
    static let disclosure: CGFloat = 28
    static let gap: CGFloat = 4
    static let inset: CGFloat = 8
    static let actions = create + disclosure + 2 * gap + inset

    static func summary(_ text: String, at milliseconds: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let milliseconds {
                Text(Date(timeIntervalSince1970: milliseconds / 1000), style: .time)
                    .font(.caption).monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .foregroundStyle(Color.muted)
    }
}

private struct ConversationRow: View {
    let store: AppStore
    let id: String
    let title: String
    var team: Team?
    var roomTitle: String?
    var showsMentions = true
    var isAssistant = false

    @ViewBuilder private func unreadBadge(_ count: Int) -> some View {
        if count > 0 {
            Text("\(count)").font(.meta).accessibilityLabel("\(count) 条未读消息")
                .padding(.horizontal,6).padding(.vertical,2)
                .foregroundStyle(Color.surface).background(Color.ink,in:Capsule())
        }
    }

    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let room = store.matrix.rooms[id]
        let last = room?.lastDisplayMessage
        let content = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout())
        let details = size.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(alignment:.trailing,spacing:3))
        Button {
            if let team { store.path.append(.team(team.id)) }
            else { store.openRoom(id, name: roomTitle ?? title) }
        } label: {
            HStack(spacing: 11) {
                Avatar(store: store, roomID: id)
                content {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing:5) {
                            Text(title).font(.section).lineLimit(isAssistant && !size.isAccessibilitySize ? 1 : nil)
                            if isAssistant {
                                Image(systemName:"message").foregroundStyle(.green).font(.footnote)
                                unreadBadge(room?.unread ?? 0)
                            }
                        }
                        if isAssistant && !size.isAccessibilitySize {
                            AssistantColumns.summary(last?.listSummary ?? "暂无消息", at: last?.updatedAt).font(.copy)
                        } else {
                            Text(last?.listSummary ?? "暂无消息").font(.copy).foregroundStyle(Color.muted).lineLimit(size.isAccessibilitySize ? 2 : 1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !isAssistant || size.isAccessibilitySize {
                        details {
                            if let last { Text(Date(timeIntervalSince1970: last.updatedAt / 1000), style: .time).foregroundStyle(Color.muted) }
                            if showsMentions, let user = store.session?.userID, let highlights = room?.mentionSummary(for:user).count, highlights > 0 {
                                Text("@\(highlights)").foregroundStyle(Color.running).accessibilityLabel("\(highlights) 条提及")
                            }
                            if !isAssistant { unreadBadge(room?.unread ?? 0) }
                        }.font(.meta)
                    }
                }.multilineTextAlignment(.leading)
            }.padding(.vertical, 6).frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(.plain)
        if roomTitle == nil { Divider() }
    }
}

private struct TeamPage: View {
    let store: AppStore
    let team: Team

    var body: some View {
        let roomID = team.teamRoomID ?? ""
        let room = store.matrix.rooms[roomID]
        let directory = team.directory(room: room?.members ?? [:], workers: store.workers, userID: store.session?.userID)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if room != nil {
                    Text(team.title).font(.heading).accessibilityAddTraits(.isHeader)
                    Text(directory.summary).font(.subheadline).foregroundStyle(Color.muted)
                        .padding(.top, 5).padding(.bottom, 12)
                    ConversationRow(store: store, id: roomID, title: "团队群聊", roomTitle: team.title)
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .background(Color.canvas, in: RoundedRectangle(cornerRadius: 14))
                    group("人类成员", directory.people, agents: false)
                    Divider().padding(.top, 10)
                    group("智能体", directory.agents, agents: true)
                } else { Text("团队已不可访问") }
            }.padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Color.surface).detailBar("团队详情")
            .task(id: roomID) { if room != nil { try? await store.loadRoom(roomID) } }
    }

    private func group(_ title: String, _ members: [TeamDirectory.Entry], agents: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.callout.weight(.semibold))
                Text("\(members.count)").font(.copy).foregroundStyle(Color.muted)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                .padding(.top, 20).padding(.bottom, 6)
            ForEach(members.indices, id: \.self) { index in
                let entry = members[index]
                HStack(alignment: agents ? .top : .center, spacing: 11) {
                    Avatar(store: store, roomID: team.teamRoomID, userID: entry.userID ?? "@\(entry.name)",
                           assignedAgent: agents ? entry.name : nil)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name).font(.callout.weight(.medium))
                        if !entry.role.isEmpty {
                            HStack(spacing: 8) {
                                let accent = entry.role != "Worker"
                                Text(entry.role).font(.meta).foregroundStyle(accent ? Color.running : Color.muted)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(accent ? Color.actionPrimary.opacity(0.12) : Color.canvas,
                                                in: RoundedRectangle(cornerRadius: 5))
                                if agents { Text(entry.runtime).font(.copy).foregroundStyle(Color.muted) }
                            }
                        }
                        if agents { Text(entry.intro).font(.subheadline).foregroundStyle(Color.muted) }
                    }
                }.padding(.vertical, 9).accessibilityElement(children: .combine)
            }
        }
    }
}

private func brandImage(_ name: String, _ fileExtension: String) -> Image? {
    guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension) else { return nil }
    #if os(iOS)
    return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
    #else
    return NSImage(contentsOf: url).map { Image(nsImage: $0) }
    #endif
}

private struct AgentTeamsMark: View {
    let size: CGFloat
    var whiteBackground = false

    private static let logo = brandImage("AgentTeamsBrand", "png")
    private static let loginLogo = brandImage("AgentTeamsLoginBrand", "png")

    var body: some View {
        if let logo = whiteBackground ? Self.loginLogo : Self.logo {
            logo.resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

private struct PrivacyButton: View {
    @State private var presented = false

    var body: some View {
        Button("隐私政策") { presented = true }
            .sheet(isPresented: $presented) {
                NavigationStack {
                    ScrollView {
                        Text(ClientPrivacy.policy).frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    .navigationTitle("隐私政策")
                    .toolbar { Button("完成") { presented = false } }
                }
            }
    }
}

private struct LoginView: View {
    private static let backdrop = brandImage("WorkspaceNight", "jpg")

    var store: AppStore
    @State private var workspace = UserDefaults.standard.string(forKey:"controllerAddress") ?? ""
    @State private var username = ""
    @State private var password = ""
    @State private var showAddressHelp = false
    @State private var scannedFingerprint: String?
    @State private var trustPrompt: LocalTrustPrompt?
    @State private var trustDecision: CheckedContinuation<Bool,Never>?

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            ScrollViewReader { proxy in
                form.onChange(of:store.loginIssue?.field) { _, field in
                    if let field { proxy.scrollTo(field,anchor:.center) }
                }
            }
        }
        .preferredColorScheme(.dark)
        .alert("地址说明", isPresented: $showAddressHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("填写打开 AgentTeams 工作区的网址，包含 HTTP 或 HTTPS。在同一局域网内，可以扫描 Dashboard 设置中「局域网连接」的二维码。")
        }
        .alert(trustPrompt?.changed == true ? "此实例的根证书已更换" : "信任此 AgentTeams 实例？",
               isPresented: Binding(get: { trustPrompt != nil }, set: { if !$0 { trustPrompt = nil } }),
               presenting: trustPrompt) { _ in
            Button("取消", role: .cancel) { resolveTrust(false) }
            Button("信任并登录") { resolveTrust(true) }
        } message: { prompt in
            let check = scannedFingerprint == prompt.fingerprint ? "已与二维码中的根证书指纹核对。" : "请与部署主机 Dashboard 中的根证书指纹核对。"
            Text(verbatim: """
            \(prompt.address)
            AgentTeams Local Root CA

            SHA-256
            \(prompt.fingerprint)

            \(check)信任仅在此 App 中生效。
            """)
        }
        .onDisappear { resolveTrust(false) }
    }

    @MainActor private func confirmTrust(_ prompt: LocalTrustPrompt) async -> Bool {
        await withCheckedContinuation { decision in
            trustDecision = decision
            trustPrompt = prompt
        }
    }

    private func resolveTrust(_ trust: Bool) {
        trustDecision?.resume(returning: trust)
        trustDecision = nil
        trustPrompt = nil
    }

    private var background: some View {
        GeometryReader { geometry in
            if let backdrop = Self.backdrop {
                backdrop.resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
        }
        .overlay {
                LinearGradient(colors: [Color.rgb(0x101E26).opacity(0.36), Color.rgb(0x101E26).opacity(0.56), Color.rgb(0x101E26).opacity(0.43)],
                           startPoint: .top, endPoint: .bottom)
        }
        .background(Color.rgb(0x101E26))
        .accessibilityHidden(true)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 12) {
                    AgentTeamsMark(size: 52, whiteBackground: true)
                    Text("AgentTeams").font(.heading).accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
                .padding(.bottom, 20)
                loginCard
                VStack(spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: "随时随地，连接你的7*24 Agent助手团队")
                            .fixedSize(horizontal: true, vertical: false)
                        Text(verbatim: "随时随地，连接你的\n7*24 Agent助手团队")
                    }
                    .font(.headline).foregroundStyle(.white)
                    Text("人与Agent团队，协作进化")
                        .font(.meta).foregroundStyle(Color.rgb(0xDDE9E9))
                }
                .multilineTextAlignment(.center)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .padding(24).frame(maxWidth: 480)
            .onChange(of:workspace) { store.loginIssue = nil }
            .onChange(of:scannedFingerprint) { store.loginIssue = nil }
            .onChange(of:username) { store.loginIssue = nil }
            .onChange(of:password) { store.loginIssue = nil }
        }
        .scrollDismissesKeyboard(.immediately)
        .frame(maxWidth: .infinity)
    }

    @ScaledMetric(relativeTo:.subheadline) private var labelSize:CGFloat = 14

    private func loginField<Content:View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment:.leading, spacing:6) {
            Text(title).font(.system(size:labelSize,weight:.medium)).accessibilityHidden(true)
            content().font(.subheadline).padding(.horizontal,12).frame(minHeight:44)
                .background(Color.canvas, in:RoundedRectangle(cornerRadius:10))
        }
    }

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            addressField
            if (try? ServerAddress(workspace))?.usesUnencryptedHTTP == true {
                Text("HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。")
                    .font(.meta).foregroundStyle(Color.muted)
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
            }
            loginField("账号") {
                TextField("用户名或完整 Matrix ID", text: $username,
                          prompt: Text("用户名或完整 Matrix ID").foregroundColor(.muted))
                    .textContentType(.username).addressInput()
            }
            loginField("密码") {
                SecureField("密码", text: $password, prompt: Text("密码").foregroundColor(.muted))
                    .textContentType(.password)
            }
            issue(.credentials)
            VStack(alignment: .leading, spacing: 4) {
                PrivacyButton().buttonStyle(.borderless)
                Text(ClientPrivacy.consent).foregroundStyle(Color.muted)
            }.font(.footnote)
            if let error = store.error { ErrorBanner(text: error) }
            Button {
                Task {
                    if await store.login(matrix:workspace,controller:workspace,username:username,password:password,
                                         expectedFingerprint:scannedFingerprint,confirmTrust:confirmTrust) {
                        UserDefaults.standard.set(store.session?.controller.base.absoluteString,forKey:"controllerAddress")
                        password = ""
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if store.authenticating { ProgressView().controlSize(.small) }
                    Text(store.authenticating ? "正在进入…" : "同意并进入工作区")
                }
                .frame(maxWidth: .infinity, minHeight: 46)
            }
            .accessibilityIdentifier("进入工作区")
            .buttonStyle(LoginButtonStyle())
            .disabled((try? ServerAddress(workspace)) == nil ||
                      username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
        }
        .textFieldStyle(.plain)
        .foregroundStyle(Color.ink)
        .padding(20)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .environment(\.colorScheme, .light)
        .disabled(store.authenticating)
    }

    private struct LoginButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.bar)
                .foregroundStyle(enabled ? Color.ink : .muted)
                .background(enabled ? (configuration.isPressed ? Color.actionPrimaryPressed : .actionPrimary) : .selected,
                            in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder private func issue(_ field: LoginIssue.Field) -> some View {
        if let issue = store.loginIssue, issue.field == field {
            Text(issue.message).font(.meta).foregroundStyle(Color.danger).id(field)
        }
    }

    private var addressField: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("地址").font(.section)
                Button { showAddressHelp = true } label: {
                    Image(systemName: "info.circle").foregroundStyle(Color.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("地址说明")
                #if os(iOS)
                Spacer()
                AddressScanButton(address: $workspace, password: $password, fingerprint: $scannedFingerprint)
                #endif
            }
            TextField("地址", text: Binding(get: { workspace }, set: { value in
                if value != workspace { scannedFingerprint = nil }
                workspace = value
            }), prompt: Text(verbatim: "https://at.example.com").foregroundColor(.muted))
                .addressInput().accessibilityLabel("地址")
                .padding(.horizontal, 11).frame(minHeight: 44).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
            if !workspace.isEmpty, (try? ServerAddress(workspace)) == nil {
                Text("请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。").font(.meta).foregroundStyle(Color.danger)
            } else {
                issue(.controller)
                issue(.matrix)
            }
        }
    }
}

private struct AccountView: View {
    var store: AppStore
    @State private var editing = false
    @State private var saved = false
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLogout = false
    @State private var confirmClear = false
    @State private var cacheResult: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("当前账号") {
                    Button {
                        guard let session = store.session else { return }
                        if store.avatarLibrary == nil { store.avatarLibrary = AvatarLibrary(api:store.api,session:session) }
                        saved = false
                        editing = true
                    } label: {
                        HStack {
                            Avatar(store:store,userID:store.session?.userID,side:52)
                            VStack(alignment:.leading) {
                                Text(store.profile?.name ?? "同步中")
                                Text(store.session?.userID ?? "").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Spacer()
                            Text(saved ? "头像已更新" : "更换头像").font(.subheadline).foregroundStyle(Color.tabIndicator)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(store.profile == nil).accessibilityIdentifier("account.avatar")
                }
                if let session = store.session, session.unifiedGateway {
                    Section("服务地址") { Text(session.matrix.base.absoluteString).textSelection(.enabled) }
                } else {
                    Section("团队文件与头像") {
                        DashboardConnection(store: store).accessibilityHidden(editing)
                    }
                    Section("服务地址") {
                        LabeledContent("Matrix") { Text(store.session?.matrix.base.absoluteString ?? "").textSelection(.enabled) }
                        LabeledContent("Controller") { Text(store.session?.controller.base.absoluteString ?? "").textSelection(.enabled) }
                    }
                }
                Section {
                    Button("清除消息缓存") { confirmClear = true }
                        .accessibilityIdentifier("account.clearMessages")
                        .confirmationDialog("清除所有房间的本地消息缓存？",isPresented:$confirmClear,titleVisibility:.visible) {
                            Button("清除缓存",role:.destructive) {
                                Task {
                                    do {
                                        try await store.clearMessageCache()
                                        cacheResult = "消息缓存已清除"
                                    } catch { cacheResult = "清除失败，请重试" }
                                }
                            }
                        } message: { Text("保留登录状态和服务端消息，最近消息会重新同步。") }
                    if let cacheResult { Text(cacheResult).font(.meta).foregroundStyle(Color.muted) }
                } footer: { Text("每个房间最多缓存最近 2,000 条消息。上滑可加载更早的消息。") }
                #if os(iOS)
                if let session = store.session {
                    Section("Agent 回复时区") {
                        ReportingTimezoneView(api: store.api, session: session).id(session.id)
                    }
                    Section {
                        CloudSpeechPreference(session:session)
                    } footer: { Text("默认使用本地识别。开启后长按会话麦克风，录音逐段上传至百炼并按量计费。离开会话时暂停。") }
                }
                #endif
                Section {
                    PrivacyButton()
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                } footer: { Text("登录凭据保存在系统钥匙串，密码不会保存。") }
            }
            .navigationTitle("账号与连接")
            .sheet(isPresented:$editing) {
                if let session = store.session,let name = store.profile?.name,let library = store.avatarLibrary {
                    AvatarEditor(library:library,name:name) {
                        Avatar(store:store,userID:session.userID,side:78)
                    } connection: {
                        DashboardConnection(store:store,expired:true)
                    } updated: { synced in
                        guard session.id == store.session?.id else { return }
                        store.avatarSaved()
                        saved = synced
                    }
                } else if let session = store.session {
                    ProgressView().onAppear { store.avatarLibrary = AvatarLibrary(api:store.api,session:session) }
                }
            }
            .toolbar { Button("完成") { dismiss() } }
            .confirmationDialog("退出当前账号？", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { dismiss(); Task { await store.logout() } }
            }
        }
    }
}

private struct InviteRow: View {
    let store: AppStore
    let id: String
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(store.matrix.invites[id] ?? id).font(.bar)
            Text(store.matrix.inviters[id].map { "邀请人 " + $0 } ?? "邀请人信息不可用")
                .font(.meta).foregroundStyle(Color.muted)
            if let failure = store.inviteErrors[id] {
                Text(failure).font(.meta).foregroundStyle(Color.danger)
            }
            HStack {
                Button("加入房间") { Task { await store.respondToInvite(id,accept:true) } }.buttonStyle(ActionStyle())
                Button("拒绝") { Task { await store.respondToInvite(id,accept:false) } }.buttonStyle(ActionStyle(primary:false))
                if store.respondingToInvites.contains(id) { ProgressView().controlSize(.small) }
            }.disabled(store.respondingToInvites.contains(id))
        }.padding(.vertical, 4)
    }
}

struct SyncFailure: View {
    let store: AppStore
    var body: some View {
        if let until = store.syncLimitedUntil {
            TimelineView(.periodic(from:.now,by:1)) { context in
                let seconds = max(0,Int(ceil(until.timeIntervalSince(context.date))))
                ErrorBanner(text:"同步请求过于频繁，\(seconds) 秒后自动重试。")
            }
        } else if store.syncError != nil {
            HStack {
                Label("正在重新连接…",systemImage:"wifi.exclamationmark")
                    .font(.meta).foregroundStyle(Color.muted)
                Spacer()
                Button("立即重试") { store.syncRetry = UUID() }.buttonStyle(ActionStyle(primary:false))
            }.padding(.horizontal,12).background(Color.canvas)
        }
    }
}

struct ErrorBanner: View {
    let text: String
    var body: some View { Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.orange.opacity(0.1)) }
}

struct DashboardConnection: View {
    let store: AppStore
    var expired = false
    @State private var password = ""
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.session?.unifiedGateway == true {
                ErrorBanner(text:"无法验证当前账号，请重新登录工作区。")
            } else {
            let linked = store.session?.dashboardID != nil
            Text(expired && linked ? "Dashboard 登录已失效" : linked ? "已配置 Dashboard" : "连接 Dashboard").font(.bar)
            Text("使用当前 Matrix 账号验证团队文件和头像权限。密码不会保存。")
                .font(.meta).foregroundStyle(Color.muted)
            if let session = store.session {
                Text(session.controller.url(["dashboard",""]).absoluteString)
                    .font(.meta).textSelection(.enabled)
            }
            HStack {
                SecureField("当前账号密码", text: $password)
                    .textContentType(.password).textFieldStyle(.roundedBorder)
                    .frame(minHeight:44)
                Button(loading ? "验证中…" : linked ? "重新验证" : "连接") {
                    Task {
                        loading = true
                        failure = nil
                        defer { loading = false; password = "" }
                        do { try await store.connectDashboard(password: password) }
                        catch APIError.http(401, _) { failure = "验证失败，请核对当前账号密码。" }
                        catch { failure = error.localizedDescription }
                    }
                }.buttonStyle(ActionStyle()).disabled(password.isEmpty || loading)
            }
            if let failure { ErrorBanner(text: failure) }
            }
        }.font(.copy)
    }
}

struct TopicArchiveList: View {
    let store: AppStore
    let parent: RoomDestination?
    @State private var search = ""
    @State private var restoring: String?
    @State private var failure: String?
    @State private var deletion: (AssistantTopic, RoomDestination)?
    private func restore(_ item: AssistantTopic, _ room: RoomDestination) {
        restoring = item.roomId
        Task {
            defer { restoring = nil }
            do { try await store.setTopicArchived(item,parent:room,archived:false) }
            catch { failure = connectionMessage(error) }
        }
    }
    private var parents: [RoomDestination] {
        store.assistantRooms.filter { parent == nil || $0.id == parent?.id }
    }
    private func archived(_ room: RoomDestination) -> [AssistantTopic] {
        (store.topics[room.id] ?? []).filter {
            $0.archived && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }.sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
    }
    var body: some View {
        List {
            ForEach(parents) { room in
                let items = archived(room)
                if !items.isEmpty {
                    Section(room.name) {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment:.leading,spacing:5) {
                                    Text(item.title).lineLimit(1)
                                    Text(store.matrix.rooms[item.roomId]?.lastDisplayMessage?.listSummary ?? "暂无消息")
                                        .font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                                }
                                Spacer()
                                if item.deleting == true {
                                    Button("重试删除",role:.destructive) { deletion = (item,room) }.buttonStyle(.borderless)
                                } else {
                                    Button("恢复") { restore(item,room) }.buttonStyle(.borderless)
                                        .foregroundStyle(Color.green).accessibilityLabel("恢复会话")
                                }
                                Menu {
                                    Button("永久删除",systemImage:"trash",role:.destructive) { deletion = (item,room) }
                                } label: {
                                    Image(systemName:"ellipsis").frame(width:36,height:40)
                                }.accessibilityLabel("归档会话操作")
                            }
                            .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                                Button("删除",role:.destructive) { deletion = (item,room) }
                                if item.deleting != true { Button("恢复") { restore(item,room) }.tint(.green) }
                            }.disabled(restoring != nil)
                        }
                    }
                }
            }
        }
        .overlay {
            if parents.allSatisfy({ archived($0).isEmpty }) {
                Text(search.isEmpty ? "暂无已归档会话" : "没有匹配的会话").foregroundStyle(Color.muted)
            }
        }
        .navigationTitle("已归档会话")
        .searchable(text:$search,prompt:"搜索会话")
        .task { for room in parents { await store.loadTopics(room) } }
        .refreshable { for room in parents { await store.loadTopics(room) } }
        .alert("永久删除会话？",isPresented:Binding(get:{deletion != nil},set:{if !$0 {deletion = nil}}),presenting:deletion) { pair in
            Button("取消",role:.cancel) {}
            Button("永久删除",role:.destructive) {
                restoring = pair.0.roomId
                Task {
                    defer { restoring = nil }
                    do { try await store.deleteTopic(pair.0,parent:pair.1) }
                    catch {
                        await store.loadTopics(pair.1)
                        failure = "删除尚未确认，请稍后重试。"
                    }
                }
            }
        } message: { pair in
            Text("将删除「\(pair.0.title)」的 Matrix 房间、聊天记录和助手会话数据，无法恢复。")
        }
        .alert("操作失败",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure = nil}})) {
            Button("知道了") { failure = nil }
        } message: { Text(failure ?? "") }
    }
}

private struct AssistantEntry: View {
    let store: AppStore
    let parent: RoomDestination
    @State private var expanded = true
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:AssistantColumns.gap) {
                ConversationRow(store:store,id:parent.id,title:parent.name,roomTitle:parent.name,showsMentions:false,isAssistant:true)
                    .padding(.trailing, store.topics[parent.id] == nil ? AssistantColumns.actions : AssistantColumns.inset)
                if let items = store.topics[parent.id] {
                    Button { store.startTopic(parent) } label: {
                        Image(systemName:"plus").frame(width:AssistantColumns.create,height:AssistantColumns.create).background(.green.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                    }.foregroundStyle(.green).accessibilityLabel("新建对话")
                    if items.contains(where:{ !$0.archived }) {
                        Button { expanded.toggle() } label: {
                            Image(systemName:expanded ? "chevron.down":"chevron.right").font(.footnote).frame(width:AssistantColumns.disclosure,height:44)
                        }.foregroundStyle(Color.muted).accessibilityLabel("展开或收起会话")
                    } else {
                        Color.clear.frame(width:AssistantColumns.disclosure,height:44).accessibilityHidden(true)
                    }
                }
            }
            if expanded, let items = store.topics[parent.id], items.contains(where:{ !$0.archived }) {
                TopicRows(store:store,parent:parent,selected:nil,limit:3)
                    .padding(.leading,14).overlay(alignment:.leading) { Capsule().fill(Color.line).frame(width:1).padding(.vertical,8) }
                    .padding(.leading,42)
            }
        }.task(id:parent) { await store.loadTopics(parent) }
    }
}

struct TopicSwitcher: View {
    let store: AppStore
    let parent: RoomDestination
    let selected: RoomDestination
    @Binding var expanded: Bool
    var body: some View {
        GeometryReader { proxy in
            if expanded || store.topics[parent.id]?.contains(where:{ !$0.archived }) == true {
                ZStack(alignment:.leading) {
                    if expanded {
                        Color.black.opacity(0.13).onTapGesture { expanded = false }
                        VStack(spacing:8) {
                            HStack {
                                Button { expanded = false; store.showTopic(parent,replacing:true) } label: {
                                    HStack { Text(parent.name).font(.headline); Image(systemName:"message").foregroundStyle(.green) }
                                }.foregroundStyle(Color.ink).accessibilityIdentifier("topic.primary")
                                Spacer()
                                Button { expanded = false; store.startTopic(parent,replacing:true) } label: {
                                    Image(systemName:"plus").frame(width:32,height:32).background(.green.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                                }.foregroundStyle(.green)
                            }
                            TopicRows(store:store,parent:parent,selected:selected,limit:5)
                        }.padding(12).padding(.leading,14).frame(width:proxy.size.width*0.78)
                          .background(Color.surface,in:RoundedRectangle(cornerRadius:16)).shadow(radius:8,y:3)
                          .frame(maxHeight:.infinity,alignment:(store.topics[parent.id]?.filter { !$0.archived }.count ?? 0)>5 ? .top:.center).padding(.vertical,16)
                    }
                    Button { expanded.toggle() } label: {
                        Image(systemName:expanded ? "chevron.left":"chevron.right").font(.footnote)
                          .frame(width:22,height:52).background(Color.surface,in:Capsule()).shadow(radius:2)
                    }.foregroundStyle(Color.muted).accessibilityLabel("切换会话")
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            }
        }.task(id:parent.id) { await store.loadTopics(parent) }
    }
}

private struct TopicRows: View {
    let store: AppStore
    let parent: RoomDestination
    let selected: RoomDestination?
    let limit: Int
    @State private var all = false
    @State private var search = ""
    @State private var saving = false
    @State private var renaming: AssistantTopic?
    @State private var title = ""
    var body: some View {
        let directory = store.topics[parent.id] ?? []
        let items = directory.filter { !$0.archived }.sorted { activity($0) > activity($1) }
        let shown = items.filter { !all || search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        VStack(spacing:0) {
            if all { TextField("搜索会话",text:$search).textFieldStyle(.roundedBorder) }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(shown) { item in
                        HStack(spacing:0) {
                            Button {
                                let path = store.path
                                Task {
                                    do {
                                        let dest = try await store.joinTopic(item,parent:parent)
                                        if store.path == path { store.showTopic(dest,replacing:selected != nil) }
                                    } catch { store.error = connectionMessage(error) }
                                }
                            } label: { row(item) }.buttonStyle(.plain)
                            Menu {
                                Button("重命名",systemImage:"pencil") { title = item.title; renaming = item }
                                Button("归档会话",systemImage:"archivebox") { change(item) }
                            } label: {
                                Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle())
                            }.foregroundStyle(Color.muted).disabled(saving).accessibilityLabel("更多会话操作")
                        }.overlay(alignment:.bottom) {
                            if item.id != shown.last?.id { Divider().opacity(0.55).padding(.horizontal,10) }
                        }
                    }
                }
            }.frame(height:CGFloat(min(shown.count,all ? 7:limit))*64)
            if items.count > limit {
                Button(all ? "收起" : "查看全部 \(items.count) 个会话") { all.toggle() }
                    .font(.footnote).foregroundStyle(Color.muted).buttonStyle(.plain).frame(minHeight:40)
            }
        }
        .alert("重命名会话",isPresented:Binding(get:{renaming != nil},set:{if !$0 {renaming = nil}}),presenting:renaming) { item in
            TextField("会话名称",text:$title)
            Button("取消",role:.cancel) {}
            Button("保存") {
                let value = title.trimmingCharacters(in:.whitespacesAndNewlines)
                saving = true
                Task {
                    defer { saving = false }
                    do { try await store.renameTopic(item,parent:parent,title:value) }
                    catch { store.error = connectionMessage(error) }
                }
            }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || title.unicodeScalars.count > 64)
        }
    }
    private func change(_ item: AssistantTopic) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await store.setTopicArchived(item,parent:parent,archived:true)
                all = false
                search = ""
            } catch is CancellationError {
            } catch { store.error = connectionMessage(error) }
        }
    }
    func activity(_ item: AssistantTopic) -> Double {
        store.matrix.rooms[item.roomId]?.lastDisplayMessage?.updatedAt ?? item.createdAt
    }
    func row(_ item: AssistantTopic) -> some View {
        let room = store.matrix.rooms[item.roomId]
        let active = selected?.id == item.roomId
        return VStack(alignment:.leading,spacing:5) {
            HStack(spacing:5) {
                Text(item.title).font(.system(size:15)).foregroundStyle(active ? Color.green:Color.ink)
                if (room?.unread ?? 0)>0 { Circle().fill(.red).frame(width:7,height:7) }
                Spacer()
            }
            AssistantColumns.summary(room?.lastDisplayMessage?.listSummary ?? "暂无消息", at: activity(item))
                .font(.caption)
                .padding(.trailing, selected == nil ? max(0,AssistantColumns.actions - 54) : 0)
        }.lineLimit(1).padding(.horizontal,10).frame(height:64)
          .background(active ? Color.green.opacity(0.08):Color.clear,in:RoundedRectangle(cornerRadius:10))
          .contentShape(Rectangle())
    }
}
