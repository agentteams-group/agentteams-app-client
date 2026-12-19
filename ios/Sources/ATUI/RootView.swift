import SwiftUI
import ATCore

@MainActor
public struct RootView: View {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var accountPresented = false
    @State private var voiceArtifactTask: String?
    @State private var voiceFileSearch: String?
    #if os(iOS)
    @State private var speech = SpeechInput()
    @State private var voiceNavigationPresented = false
    @State private var voiceArchivePresented = false
    @State private var voiceChatAction: VoiceChatAction?
    @State private var testVoiceTranscript: String?
    #if DEBUG && targetEnvironment(simulator)
    @State private var testVoiceCommandIndex = 0
    #endif
    #endif
    private let labels = ["助手", "我的团队", "工作台"]
    private let icons = ["bubble.left", "person.2", "briefcase"]

    public init() {}

    public var body: some View {
        Group {
            if store.session == nil { LoginView(store: store) }
            else {
                NavigationStack(path: $store.path) {
                    VStack(spacing: 0) {
                        HStack {
                            Text(labels[store.selectedTab]).font(.heading).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button { accountPresented = true } label: {
                                Avatar(store: store, userID: store.session?.userID, side: 28).frame(width: 44, height: 44).contentShape(Rectangle())
                            }.accessibilityLabel("账号与连接")
                        }.padding(.horizontal, 16)
                        RoomDeletionNotice(store:store)
                        if store.initialConnectionError == nil { SyncFailure(store:store) }
                        if !store.resourceErrors.isEmpty && store.profile != nil && store.matrix.nextBatch != nil {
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
                            let inbox = store.inboxItems
                            TimelineView(.explicit([Date.distantPast] + inbox.compactMap(\.deadline).sorted())) { _ in
                                let visible = inbox.visible(at:.now)
                                ZStack {
                                    ForEach(labels.indices, id: \.self) { index in
                                        page(index,items:visible).opacity(index == store.selectedTab ? 1 : 0)
                                            .allowsHitTesting(index == store.selectedTab)
                                            .accessibilityHidden(index != store.selectedTab)
                                    }
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        Divider()
                        HStack {
                            ForEach(labels.indices, id: \.self) { index in
                                Button { store.selectedTab = index } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: icons[index]).font(.body).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        Text(labels[index])
                                    }.frame(maxWidth: .infinity, minHeight: 51)
                                        .background(index == store.selectedTab ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(store.selectedTab == index ? .isSelected : [])
                            }
                        }.padding(.horizontal, 9).padding(.vertical, 4)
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
                                ChatView(store:store,destination:room,voiceNavigation:presentVoiceNavigation,voiceAction:$voiceChatAction)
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
                                    TaskDetailView(store:store,task:task,section:section)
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
                    if case .room = store.path.last {} else { VoiceNavigationDock(action:presentVoiceNavigation) }
                }
                .accessibilityHidden(voiceNavigationPresented)
                .overlay {
                    if voiceNavigationPresented {
                        VoiceNavigationBubble(store:store,speech:speech,artifactTask:voiceArtifactTask,
                                              testTranscript:testVoiceTranscript,close:closeVoiceNavigation,
                                              navigate:openVoiceNavigationDestination)
                            .transition(.opacity)
                    }
                }
                .environment(speech)
                .sheet(isPresented:$voiceArchivePresented) { ArchiveList(store:store) }
                #endif
                .sheet(isPresented: $accountPresented) { AccountView(store: store) }
                .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("知道了", role: .cancel) { store.error = nil }
                } message: { Text(store.error ?? "") }
            }
        }
        .font(.copy).foregroundStyle(Color.ink).tint(.ink)
        .onChange(of:store.session?.id) { _, id in
            if id == nil {
                accountPresented = false
                voiceFileSearch = nil
                #if os(iOS)
                closeVoiceNavigation()
                voiceChatAction = nil
                voiceArchivePresented = false
                #endif
            }
        }
        .task(id: scenePhase == .active ? store.session?.id : nil) {
            if scenePhase == .active, let session = store.session { await store.refreshContinuously(session) }
        }
        .task(id: scenePhase == .active ? store.session.map { [$0.id, store.syncRetry] } : nil) {
            if scenePhase == .active, let session = store.session { await store.syncContinuously(session) }
        }
    }

    #if os(iOS)
    private func presentVoiceNavigation() {
        guard !voiceNavigationPresented, !speech.draft.busy else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        #if DEBUG && targetEnvironment(simulator)
        let samples = ProcessInfo.processInfo.environment["AT_UI_TEST_VOICE_TRANSCRIPTS"]?.components(separatedBy:"\n") ?? []
        if samples.indices.contains(testVoiceCommandIndex) {
            testVoiceTranscript = samples[testVoiceCommandIndex]
            testVoiceCommandIndex += 1
        }
        #endif
        voiceNavigationPresented = true
    }

    private func closeVoiceNavigation() {
        voiceNavigationPresented = false
        testVoiceTranscript = nil
    }

    private func openRootTab(_ index: Int, workspace: Int? = nil) {
        store.selectedTab = index
        if let workspace { store.workspace = workspace }
        store.path.removeAll()
    }

    private func openVoiceNavigationDestination(_ destination: VoiceNavigationDestination) {
        closeVoiceNavigation()
        switch destination {
        case .route(let route): openVoiceRoute(route)
        case .page(let page):
            switch page {
            case .assistants: openRootTab(0)
            case .teams: openRootTab(1)
            case .workbench: openRootTab(2)
            case .taskBoard: openRootTab(2,workspace:0)
            case .files: openVoiceFiles(search:"")
            case .account: accountPresented = true
            case .inbox: openVoiceRoute(.voiceInbox(.all))
            case .approvals: openVoiceRoute(.voiceInbox(.approvals))
            case .reminders: openVoiceRoute(.voiceInbox(.reminders))
            case .mentions: openVoiceRoute(.voiceInbox(.mentions))
            case .archivedTasks: voiceArchivePresented = true
            case .chatTasks: voiceChatAction = .tasks
            case .chatFiles: voiceChatAction = .files
            case .chatContext: voiceChatAction = .context
            }
        case .search(let scope,let query):
            switch scope {
            case .tasks:
                store.board.selected = nil
                store.board.search = query
                openRootTab(2,workspace:0)
            case .files: openVoiceFiles(search:query)
            case .currentChat: voiceChatAction = .search(query)
            }
        }
    }

    private func openVoiceFiles(search: String) {
        store.fileTeam = ""
        store.fileFolders[""] = []
        voiceFileSearch = search
        openRootTab(2,workspace:2)
    }

    private func openVoiceRoute(_ route: Route) {
        guard store.path.last != route else { return }
        if case .room(let room) = route {
            if case .room(let current) = store.path.last, current.id == room.id { return }
            store.openRoom(room.id,name:room.name)
        } else if let id = route.taskDetailsID, store.path.last?.taskDetailsID == id {
            store.path[store.path.count - 1] = route
        } else { store.path.append(route) }
    }
    #endif

    @ViewBuilder private func page(_ index: Int, items: [InboxItem]) -> some View {
        if index == 2 && index == store.selectedTab {
            VStack(spacing: 0) {
                Tabs(labels: ["任务看板", "产物", "我的文件"], selected: $store.workspace).padding(.horizontal, 16)
                if store.workspace == 0 { TaskBoardView(store: store, items: items) }
                else if store.workspace == 1 { Artifacts(store:store,selection:$store.artifacts) }
                else { FileBrowser(store:store,voiceSearch:$voiceFileSearch) }
            }
        } else if index != 2 {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if index == 0 {
                        InboxPanel(store:store,items:items)
                        let rooms = store.assistantRooms
                        ForEach(["平台助手", "团队助手"], id: \.self) { title in
                            let group = rooms.filter { ($0.team == nil) == (title == "平台助手") }
                            if !group.isEmpty {
                                section(title)
                                ForEach(group) { item in
                                    ConversationRow(store: store, id: item.id, title: item.name,
                                                    pending: items.filter { $0.room == item.id && $0.kind != .mention }.total)
                                }
                            }
                        }
                        if rooms.isEmpty { section("暂无可访问的助手") }
                    } else {
                        let teams = store.teams.filter { store.matrix.rooms[$0.teamRoomID ?? ""] != nil }
                        let teamRooms = Dictionary(uniqueKeysWithValues:teams.map { ($0.id,store.teamRoomIDs($0)) })
                        let joined = teamRooms.values.reduce(into:Set<String>()) { $0.formUnion($1) }
                        InboxPanel(store:store,items:items.filter { joined.contains($0.room) })
                        if !store.matrix.invites.isEmpty {
                            section("房间邀请")
                            ForEach(store.matrix.invites.keys.sorted(), id: \.self) { id in InviteRow(store: store, id: id) }
                        }
                        section(teams.isEmpty ? "尚未加入团队" : "已加入的团队")
                        ForEach(teams) { team in
                            let ids = teamRooms[team.id] ?? []
                            let pending = items.filter { ids.contains($0.room) && !($0.room == team.teamRoomID && $0.kind == .mention) }
                            ConversationRow(store: store, id: team.teamRoomID ?? "", title: team.title, team: team, pending:pending.total)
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

private struct ConversationRow: View {
    let store: AppStore
    let id: String
    let title: String
    var team: Team?
    var pending = 0
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let room = store.matrix.rooms[id]
        let last = room?.lastDisplayMessage
        let content = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout())
        let details = size.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(alignment:.trailing,spacing:3))
        Button {
            if let team { store.path.append(.team(team.id)) }
            else { store.openRoom(id, name: title) }
        } label: {
            HStack(spacing: 11) {
                Avatar(store: store, roomID: id)
                content {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.section)
                        Text(last?.listSummary ?? "暂无消息").font(.copy).foregroundStyle(Color.muted).lineLimit(size.isAccessibilitySize ? 2 : 1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    details {
                        if let last { Text(Date(timeIntervalSince1970: last.updatedAt / 1000), style: .time).foregroundStyle(Color.muted) }
                        if pending > 0 { Text("待处理 \(pending)").foregroundStyle(Color.waiting) }
                        if let highlights = room?.highlights, highlights > 0 {
                            Text("@\(highlights)").foregroundStyle(Color.running).accessibilityLabel("\(highlights) 条提及")
                        }
                        if let count = room?.unread, count > 0 {
                            Text("\(count)").accessibilityLabel("\(count) 条未读消息").padding(.horizontal, 6).padding(.vertical, 2).foregroundStyle(Color.surface).background(Color.ink, in: Capsule())
                        }
                    }.font(.meta)
                }.multilineTextAlignment(.leading)
            }.padding(.vertical, 6).frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(.plain)
        Divider()
    }
}

private struct TeamPage: View {
    @Environment(\.dynamicTypeSize) private var size
    let store: AppStore
    let team: Team
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(store.isAdmin(team) ? "团队管理员" : "成员").foregroundStyle(Color.muted)
                Text(team.title).font(.heading)
                Text("团队群聊").font(.section).accessibilityAddTraits(.isHeader).padding(.top, 10)
                if let id = team.teamRoomID, store.matrix.rooms[id] != nil {
                    ConversationRow(store: store, id: id, title: team.title)
                }
                Text("任务协作房间").font(.section).accessibilityAddTraits(.isHeader).padding(.top, 10)
                ForEach(store.tasks.filter { $0.teamID == team.id && $0.roomID != team.teamRoomID && !store.readOnly.contains($0.roomID ?? "") && store.matrix.rooms[$0.roomID ?? ""] != nil }) { task in
                    if let id = task.roomID { ConversationRow(store: store, id: id, title: task.title) }
                }
                Text("成员").font(.section).accessibilityAddTraits(.isHeader).padding(.top, 10)
                if let roomID = team.teamRoomID, let room = store.matrix.rooms[roomID] {
                    ForEach(room.members.keys.sorted(), id: \.self) { id in
                        let agent = store.allAssistants.first { $0.matrixUserID == id }
                        HStack {
                            Avatar(store: store, roomID: roomID, userID: id, side: 26)
                            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
                            layout {
                                Text(agent?.name ?? room.members[id] ?? id)
                                if !size.isAccessibilitySize { Spacer() }
                                Text(store.memberRole(id,room:roomID)).font(.meta).foregroundStyle(Color.muted)
                            }
                        }.accessibilityElement(children:.combine)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Color.surface).detailBar("我的团队").task { if let id = team.teamRoomID { try? await store.loadRoom(id) } }
    }
}

private struct LoginView: View {
    var store: AppStore
    @State private var matrix = UserDefaults.standard.string(forKey:"matrixAddress") ?? ""
    @State private var controller = UserDefaults.standard.string(forKey:"controllerAddress") ?? ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        ScrollViewReader { proxy in
            form.onChange(of:store.loginIssue?.field) { _, field in
                if let field { proxy.scrollTo(field,anchor:.center) }
            }
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right").font(.title3).padding(10)
                    .foregroundStyle(Color.rgb(0x22252A)).background(Color.lime, in: RoundedRectangle(cornerRadius: 11))
                Text("登录 AgentTeams").font(.heading)
                Text("连接你的工作区").foregroundStyle(Color.muted)
                address("Matrix 地址", $matrix, .matrix)
                address("Controller 地址", $controller, .controller)
                Text("账号").font(.section).padding(.top, 6)
                TextField("用户名或完整 Matrix ID", text: $username).textContentType(.username).addressInput()
                    .padding(.horizontal, 11).frame(minHeight: 44).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
                SecureField("密码", text: $password).textContentType(.password)
                    .padding(.horizontal, 11).frame(minHeight: 44).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
                issue(.credentials)
                if let error = store.error { ErrorBanner(text: error) }
                HStack {
                    Spacer()
                    if store.authenticating { ProgressView() }
                    Button("登录") {
                        Task {
                            if await store.login(matrix:matrix,controller:controller,username:username,password:password) {
                                UserDefaults.standard.set(store.session?.matrix.base.absoluteString,forKey:"matrixAddress")
                                UserDefaults.standard.set(store.session?.controller.base.absoluteString,forKey:"controllerAddress")
                                password = ""
                            }
                        }
                    }.buttonStyle(ActionStyle())
                        .disabled(store.authenticating || (try? ServerAddress(matrix)) == nil || (try? ServerAddress(controller)) == nil ||
                                  username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                }
            }.textFieldStyle(.plain).padding(24).frame(maxWidth: 480)
                .disabled(store.authenticating)
                .onChange(of:matrix) { store.loginIssue = nil }
                .onChange(of:controller) { store.loginIssue = nil }
                .onChange(of:username) { store.loginIssue = nil }
                .onChange(of:password) { store.loginIssue = nil }
        }.frame(maxWidth: .infinity).background(Color.surface)
    }

    @ViewBuilder private func issue(_ field: LoginIssue.Field) -> some View {
        if let issue = store.loginIssue, issue.field == field {
            Text(issue.message).font(.meta).foregroundStyle(Color.danger).id(field)
        }
    }

    private func address(_ label: String, _ value: Binding<String>, _ field: LoginIssue.Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).fontWeight(.medium)
            TextField("https://", text: value).addressInput().accessibilityLabel(label)
                .padding(.horizontal, 11).frame(minHeight: 44).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
            if !value.wrappedValue.isEmpty, (try? ServerAddress(value.wrappedValue)) == nil {
                Text("请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。").font(.meta).foregroundStyle(Color.danger)
            } else { issue(field) }
        }
    }
}

private struct AccountView: View {
    var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLogout = false
    @State private var confirmClear = false
    @State private var cacheResult: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("当前账号") {
                    LabeledContent("名称", value: store.profile?.name ?? "同步中")
                    Text(store.session?.userID ?? "").textSelection(.enabled)
                }
                Section("团队文件与头像") {
                    DashboardConnection(store: store)
                }
                Section("服务地址") {
                    LabeledContent("Matrix") { Text(store.session?.matrix.base.absoluteString ?? "").textSelection(.enabled) }
                    LabeledContent("Controller") { Text(store.session?.controller.base.absoluteString ?? "").textSelection(.enabled) }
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
                } footer: { Text("每个房间最多缓存最近 1,000 条消息。上滑可加载更早的消息。") }
                Section {
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                } footer: { Text("登录凭据保存在系统钥匙串，密码不会保存。") }
            }
            .navigationTitle("账号与连接")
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
        } else if let error = store.syncError {
            HStack {
                ErrorBanner(text:"消息同步中断，正在重连。\n" + error)
                Button("立即重试") { store.syncRetry = UUID() }.buttonStyle(ActionStyle(primary:false))
            }.padding(.trailing,12)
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
        }.font(.copy)
    }
}
