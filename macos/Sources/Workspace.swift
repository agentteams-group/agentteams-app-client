import SwiftUI
import ATCore

enum SectionID: String, CaseIterable {
    case home = "首页", assistant = "助手", work = "工作台", teams = "团队"
    var symbol: String {
        switch self {
        case .home: return "house"
        case .assistant: return "bubble.left.and.text.bubble.right"
        case .teams: return "person.2"
        case .work: return "briefcase"
        }
    }
}

struct Conversation: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let assistant: Bool
}

extension Dictionary where Key == String,Value == JSONValue {
    func administered(by id:String,account:String?) -> Bool {
        guard let admin = self["admin"]?.object else { return false }
        let owner = admin["matrixUserId"]?.string ?? admin.text("matrixUserID")
        if !owner.isEmpty { return owner == id }
        guard let account,!account.isEmpty else { return false }
        return admin.text("name") == account
    }
}

struct Draft {
    enum Attempt { case message, supplement(Execution) }
    final class Edit {
        let message:ChatMessage
        let previous:Draft
        init(_ message:ChatMessage,previous:Draft) { self.message = message; self.previous = previous }
    }
    var file: Attachment?
    var text = ""
    var target = ""
    var quote: ChatMessage?
    var edit: Edit?
    var thread: String?
    var transaction = UUID().uuidString { didSet { attempt = nil } }
    var attempt:Attempt?

    func editing(_ message:ChatMessage) -> Draft {
        guard edit == nil else { return self }
        return Draft(text:message.body,edit:Edit(message,previous:self),thread:thread)
    }

    mutating func cancelContext() {
        if let edit { self = edit.previous }
        else { quote = nil; transaction = UUID().uuidString }
    }

    func changesTarget(_ run:Execution?) -> Bool {
        switch attempt {
        case nil: return false
        case .message: return run != nil
        case .supplement(let previous): return run.map(previous.matches) != true
        }
    }
}

struct QueuedDraft: Identifiable {
    var draft: Draft
    let run: Execution
    var releasedAfter: Execution?
    var failed = false
    var id: String { draft.transaction }
}

// Held in memory only during reauthentication. Never retain credentials or
// automatically resume a submission or queue from the previous session.
@MainActor struct ExpiredLocation {
    private let user: String
    private let matrix: ServerAddress
    private let controller: ServerAddress
    private let section: SectionID
    private let selections: [SectionID:String]
    private let work: WorkSelection
    private let drafts: [String:Draft]
    private let otherDrafts: [String:[String:Draft]]
    private let reading: [String:[String:ReadingSpot]]

    init(_ store: Workspace,account: AccountSession) {
        user = account.userID
        matrix = account.matrix
        controller = account.controller
        section = store.section
        selections = store.selections
        work = store.work
        drafts = store.drafts
        otherDrafts = store.otherDrafts
        reading = store.reading
    }

    func matches(_ account: AccountSession) -> Bool {
        user == account.userID && matrix == account.matrix && controller == account.controller
    }

    func restore(_ store: Workspace) {
        guard let s = store.session,matches(s) else { return }
        let rooms = store.conversations
        let archived = Set(store.archived.map { $0.text("room_id") })
        store.drafts = drafts.filter {
            store.matrix.rooms[$0.key]?.encrypted == false && !archived.contains($0.key) && store.canAccessRoom($0.key)
        }
        store.otherDrafts = otherDrafts.filter { store.drafts[$0.key] != nil }
        store.reading = reading.filter { store.matrix.rooms[$0.key] != nil && store.canAccessRoom($0.key) }
        store.selections = selections.filter { area,id in
            rooms.contains { $0.id == id && $0.assistant == (area == .assistant) }
        }
        store.section = section
        if section == .work {
            store.work.page = work.page
            if work.page == .tasks,let task = store.records.first(where:{ $0.id == work.task }) {
                store.work = work
                store.work.archive = archived.contains(task.room)
            } else if work.page == .files,work.files.team.isEmpty || store.teams.contains(where:{ $0.text("name") == work.files.team }) {
                store.work.files.switchTeam(work.files.team)
                store.work.files.enter(work.files.prefix)
            }
        }
    }
}

@MainActor @Observable final class Workspace {
    @ObservationIgnored var deliveryCovers = DeliveryCovers()
    let api: APIClient
    let mediaTransport: URLSession
    private let vault = SessionVault()
    private var expiredLocation: ExpiredLocation?
    private(set) var resourcesReady = false
    private var checkingRoomAccess = false
    private var visitSession: UUID?
    var previousVisit: Date?
    var homeCounts: [String:Int] = [:]
    var signed: LoginSession?
    var session: AccountSession? { signed?.account }
    let portraits = PortraitCache()
    var avatarLibrary: AvatarLibrary?
    var portraitRevision = UUID()
    let messageImages = NSCache<NSString,CGImage>()
    let temporary: Bool
    var profile: Profile?
    var topicDirectories: [String:[AssistantTopic]] = [:]
    var topicRevision: [String:UUID] = [:]
    var matrix = MatrixState()
    var feeds: [String:RoomFeed] = [:]
    private struct HistoryGap:Equatable {
        var cursor:String
        let end:String
    }
    private var gaps:[String:HistoryGap] = [:]
    func missingHistory(_ id:String) -> Bool { gaps[id] != nil }
    var receipts: [String:ReadPositions] = [:]
    var markers: [String:String] = [:]
    var expandedTools:[String:Set<String>] = [:]
    var reading: [String:[String:ReadingSpot]] = [:]
    var inboxJump: InboxJump?
    var humans: [Object] = []
    var inviters: [String:String] = [:]
    var invitationPictures: [String:Portrait] = [:]
    var knownPrivateRooms: Set<String> = []
    var managers: [Object] = [] {
        didSet { knownPrivateRooms.formUnion((oldValue + managers).flatMap(managerRoomIDs)) }
    }
    var workers: [Object] = []
    var teams: [Object] = [] {
        didSet { knownPrivateRooms.formUnion((oldValue + teams).map { $0.text("leaderDMRoomID") }.filter { !$0.isEmpty }) }
    }
    var tasks: [Object] = []
    var taskIndexComplete = false
    var taskUpdates = RoomTaskUpdates()
    private var historyRequests: [String: UUID] = [:]
    private let messageCache = MessageCache(directory:URL.cachesDirectory.appendingPathComponent("org.agentteams.desktop/RoomMessages"))
    private var cacheLoaded = false
    private var clearingCache = false
    private(set) var cacheEpoch = UUID()
    private var cacheWrites: [String:Task<Void,Never>] = [:]
    private var archiveLoaded = false
    var archived: [Object] = []
    var taskNotice: String?
    var changingTask = false
    private var resourceRevision = 0
    var voiceRoom: VoiceRoomRequest?
    var voiceEvents: [String:String] = [:]
    var voiceComposer: VoiceRoomRequest?
    var listeningRoom: String? {
        didSet { listeningSection = section; listeningPaused = false }
    }
    private var listeningSection = SectionID.home
    var listeningPaused = false
    var visibleSpeechRoom: String?
    var listeningHere: Bool {
        listeningRoom == nil || (listeningRoom == visibleSpeechRoom && listeningRoom == selected && section == listeningSection &&
            !showAccountInfo && !showArchivedChats && voiceTopicParent == nil)
    }
    func acceptsSpeech(_ room:String) -> Bool {
        guard selected == room else { return false }
        if let bound = listeningRoom { return bound == room && listeningHere }
        return section == .assistant && conversations.contains(where:{ $0.id == room && $0.assistant })
    }
    var lastVoiceFile: WorkFile?
    var priorChat: String? { history.reversed().compactMap { $0.room }.first { $0 != selected && canAccessRoom($0) } }
    var showArchivedChats = false
    var voiceTopicParent: Conversation?
    var showAccountInfo = false
    var work = WorkSelection()
    #if SNAPSHOT
    var sampleFiles: [WorkFile] = []
    #endif
    var preview: WorkFile? {
        didSet {
            guard let preview else { return }
            switch preview.source {
            case .personal, .team: lastVoiceFile = preview
            case .task, .media: break
            }
        }
    }
    var records: [WorkItemRecord] { tasks.map(WorkItemRecord.init) }
    private var history: [(section:SectionID,room:String?,search:String,work:WorkSelection)] = []
    var canGoBack: Bool { !history.isEmpty }
    func switchSection(_ area: SectionID) {
        taskWorkspace = nil
        history.removeAll()
        if section != area { search = "" }
        section = area
        if area == .work,work.page == .tasks { work.task = nil }
        if area == .teams,let id = selected,!teams.contains(where:{ $0.text("teamRoomID") == id }) {
            selected = nil
        }
        selectInitial()
    }
    private func remember() {
        guard section == .home || section == .work || selected != nil else { return }
        history.append((section,selected,search,work))
    }
    func goBack() {
        taskWorkspace = nil
        while let previous = history.popLast() {
            if previous.section == .home { section = .home; search = ""; return }
            if previous.section == .work {
                if let id = previous.work.task,previous.work.page == .tasks,!records.contains(where:{ $0.id == id }) { continue }
                work = previous.work
            } else {
                guard let id = previous.room,conversations.contains(where:{ $0.id == id }) else { continue }
                selections[previous.section] = id
            }
            section = previous.section
            search = previous.search
            break
        }
    }
    func openRoom(_ id: String) {
        taskWorkspace = nil
        guard let row = conversations.first(where:{ $0.id == id }) else { error = "尚未加入该房间，或房间已不可用。"; return }
        if selected != id { remember() }
        section = row.assistant ? .assistant : .teams
        search = ""
        selected = id
    }
    func openTask(_ item: WorkItemRecord) {
        if section != .work || work.page != .tasks || work.task != item.id { remember() }
        work.page = .tasks
        if !item.matches(work.query) { work.query = "" }
        if !work.project.isEmpty && work.project != item.group { work.project = item.group }
        work.archive = archived.contains { $0.text("room_id") == item.room }
        work.archiveScope = .all
        work.select(item)
        work.boardTop = item.id
        section = .work
    }
    func showTaskBoard() {
        if let index = history.lastIndex(where:{ $0.section == .work && $0.work.page == .tasks && $0.work.task == nil }) {
            history.removeSubrange((index + 1)..<history.count)
            goBack()
        } else {
            work.task = nil
        }
    }
    var copyTeams:[String] {
        guard let name = profile?.name,!name.isEmpty else { return [] }
        return teams.compactMap { team in
            let member = team["humanMembers"]?.strings.contains(name) == true || team.rows("humanMembers").contains {
                let id = $0["matrixUserId"]?.string ?? $0.text("matrixUserID")
                return $0.text("name") == name && (id.isEmpty || id == user)
            }
            return member || team.administered(by:user,account:name) ? team["name"]?.string : nil
        }
    }

    func showCopy(_ file: WorkFile) {
        let scope: String
        switch file.source {
        case .team(let team) where teams.contains(where:{ $0.text("name") == team }): scope = team
        case .personal(let owner) where profile?.name == owner: scope = ""
        default: error = "已保存的文件区目前不可访问。"; return
        }
        remember()
        preview = nil
        work.files.switchTeam(scope)
        work.files.enter(file.parentDirectory)
        work.files.selected = file.id
        work.files.refresh = UUID()
        work.page = .files
        section = .work
    }
    var taskNavigationExpanded = false
    var focusedTask: String? {
        if let taskWorkspace { return taskWorkspace.item.id }
        guard section == .work, work.page == .tasks, let key = work.task,
              records.contains(where:{ $0.id == key }) else { return nil }
        return key
    }
    var taskWorkspace: TaskWorkspaceContext?
    var speechFocus: (room: String, location: String)?
    var developmentRevision = 0
    func openWorkspace(_ context: TaskWorkspaceContext) {
        guard canAccessRoom(context.room), matrix.rooms[context.room]?.encrypted == false,
              conversations.contains(where:{ $0.id == context.room && !$0.assistant }) else {
            error = "工作台需要可访问的未加密任务会话。"
            return
        }
        openRoom(context.room)
        taskWorkspace = context
    }
    var section = SectionID.home {
        didSet { if section != .teams { taskWorkspace = nil } }
    }
    var selections: [SectionID:String] = [:]
    var drafts: [String:Draft] = [:]
    fileprivate var otherDrafts: [String:[String:Draft]] = [:]
    var sending: Set<String> = []
    var uploads: [String:Progress] = [:]
    var queues: [String:[QueuedDraft]] = [:]
    var stopping: [String:[(run:Execution,event:String)]] = [:]
    var hydrating: Set<String> = []
    var hydrated: Set<String> = []
    var roomLoadErrors: [String:String] = [:]
    var submitted: [String:(source:String,event:String,answer:Object)] = [:]
    var submitting: Set<String> = []
    var attempts: [String:(Object,String)] = [:]
    var questionDrafts: [String:QuestionDraft] = [:]
    var resourceError: String?
    var syncError: String?
    var syncRetry = UUID()
    var error: String?
    var loading = false
    var search = ""
    init(restore:Bool = true,api:APIClient = APIClient(),mediaTransport:URLSession = Dashboard.transport) {
        self.api = api
        self.mediaTransport = mediaTransport
        messageImages.totalCostLimit = 24 * 1024 * 1024
        temporary = !restore
        guard restore else { return }
        do { signed = try vault.load() }
        catch { self.error = error.localizedDescription }
    }

    var user: String { session?.userID ?? "" }
    var humanIDs: Set<String> { Set(humans.compactMap { $0["matrixUserID"]?.string }).union([user]) }
    var agentIDs: Set<String> { Set((managers + workers).compactMap { $0["matrixUserID"]?.string }) }
    var selected: String? {
        get { selections[section] }
        set {
            if newValue != taskWorkspace?.room { taskWorkspace = nil }
            selections[section] = newValue
        }
    }
    var room: ChatRoom? { selected.flatMap { canAccessRoom($0) ? matrix.rooms[$0] : nil } }

    // A previous Team Admin may still be joined in Matrix after reassignment.
    func canAccessRoom(_ id:String) -> Bool {
        guard !checkingRoomAccess else { return false }
        if let parent = topicParent(id) {
            return topicDirectories[parent]?.contains { $0.roomId == id && !$0.archived } == true && canAccessRoom(parent)
        }
        if let team = teams.first(where:{ $0.text("leaderDMRoomID") == id }) {
            return team.administered(by:user,account:profile?.name)
        }
        if managers.contains(where:{ managerRoomIDs($0).contains(id) }) { return profile?.isControllerAdmin == true }
        return !knownPrivateRooms.contains(id)
    }

    private func managerRoomIDs(_ manager:Object) -> [String] {
        ([manager.text("roomID"),manager.text("leaderDMRoomID")] + (matrix.directRooms[manager.text("matrixUserID")] ?? []))
            .filter { !$0.isEmpty }
    }

    func assistantPeer(in room:ChatRoom) -> String? {
        if let parent = topicParent(room.id), let main = matrix.rooms[parent] { return assistantPeer(in:main) }
        if let team = teams.first(where:{ $0.text("leaderDMRoomID") == room.id }) {
            let leaders = workers.filter {
                $0.text("name") == team.text("leaderName") && room.members[$0.text("matrixUserID")] != nil
            }
            if leaders.count == 1 { return leaders.first?["matrixUserID"]?.string }
        }
        if let manager = managers.first(where:{ managerRoomIDs($0).contains(room.id) }) {
            return manager["matrixUserID"]?.string
        }
        let agents = room.members.keys.filter { $0 != user && agentIDs.contains($0) }
        return agents.count == 1 ? agents.first : nil
    }

    var visibleInvites:[String] { matrix.invites.keys.filter(canAccessRoom).sorted() }

    func canPost(_ id:String,event:String = "m.room.message") -> Bool {
        guard canAccessRoom(id),!isArchived(id),let room = matrix.rooms[id],!room.encrypted else { return false }
        let power = room.events.values.filter { $0.type == "m.room.power_levels" && $0.state_key == "" }
            .max(by:MatrixEvent.earlier)?.content
        let actual = power?["users"]?.object?[user]?.bytes ?? power?["users_default"]?.bytes ?? 0
        let required = power?["events"]?.object?[event]?.bytes ?? power?["events_default"]?.bytes ?? 0
        return actual >= required
    }

    func reminderScope(_ id:String) -> ReminderScope? {
        guard canAccessRoom(id),!isArchived(id),matrix.rooms[id]?.encrypted == false else { return nil }
        if let team = teams.first(where:{ $0.text("leaderDMRoomID") == id }),!team.text("name").isEmpty {
            return .team(team.text("name"))
        }
        if let manager = managers.first(where:{ $0.text("roomID") == id }),!manager.text("name").isEmpty {
            return .manager(manager.text("name"))
        }
        return nil
    }

    func listedRooms(_ rows:[Conversation]) -> [Conversation] {
        let groups = Set(teams.map { $0.text("teamRoomID") })
        return rows.filter { ($0.assistant && topicParent($0.id) == nil) || groups.contains($0.id) }
    }

    func teamForGroup(_ id:String) -> String? {
        teams.first { $0.text("teamRoomID") == id && !$0.text("name").isEmpty }?.text("name")
    }

    func roomTasks(_ id:String) -> [WorkItemRecord] {
        let team = teamForGroup(id)
        return records.filter { item in
            let linked = team.map { item.team == $0 } ?? item.taskRooms.contains(id)
            return linked && !isArchived(item.room)
        }.sorted { !$0.finished && $1.finished }
    }

    var conversations: [Conversation] {
        var result: [Conversation] = []
        var used: Set<String> = []
        func add(_ id: String, _ title: String, _ subtitle: String, _ assistant: Bool = false) {
            guard !id.isEmpty, matrix.rooms[id] != nil, used.insert(id).inserted,canAccessRoom(id) else { return }
            result.append(Conversation(id:id,title:title,subtitle:subtitle,assistant:assistant))
        }
        for (parent, topics) in topicDirectories where canAccessRoom(parent) {
            for topic in topics where !topic.archived { add(topic.roomId,topic.title,"独立会话",true) }
        }
        for team in teams {
            let label = team["teamName"]?.string ?? team.text("name")
            add(team.text("leaderDMRoomID"), label + "助手", "团队助手 · " + label, true)
        }
        for manager in managers {
            let name = manager.text("name")
            guard !teams.contains(where: { $0.text("leaderName") == name }) else { continue }
            let title = managers.count > 1 ? "平台助手 · \(name)" : "AgentTeams 助手"
            for id in [manager.text("roomID"),manager.text("leaderDMRoomID")] { add(id, title, "平台助手", true) }
            if let id = matrix.directRooms[manager.text("matrixUserID")]?.first(where:{matrix.rooms[$0] != nil}) {
                add(id, title, "平台助手", true)
            }
        }
        for team in teams {
            add(team.text("teamRoomID"),team["teamName"]?.string ?? team.text("name"),"团队群聊")
        }
        for task in tasks where task.text("parent_task_id").isEmpty {
            add(task.text("room_id"),task.text("title"),"任务协作")
        }
        for room in matrix.rooms.values {
            let peers = room.members.filter { $0.key != user }.values.sorted()
            let name = room.name == room.id ? peers.prefix(3).joined(separator:"、") : room.name
            add(room.id, name.isEmpty ? "未命名会话" : name, "协作房间")
        }
        let times = feeds.mapValues(\.lastActivity)
        return result.sorted { (times[$0.id] ?? 0) > (times[$1.id] ?? 0) }
    }

    func login(matrix: String, controller: String, user: String, password: String,
               confirmTrust: @MainActor (LocalTrustPrompt) async -> Bool = { _ in false }) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let server = try ServerAddress(matrix)
            let controller = try ServerAddress(controller)
            for target in server == controller ? [server] : [server,controller] {
                if let prompt = try await LocalServerTrust.check(target.base,expectedFingerprint:nil) {
                    guard await confirmTrust(prompt), !Task.isCancelled else { return }
                    try LocalServerTrust.accept(prompt)
                }
            }
            try Task.checkCancellation()
            let user = user.trimmingCharacters(in:.whitespacesAndNewlines)
            let result: LoginSession
            if server == controller,
               let probe = try? await api.request(Object.self,server:server,path:["dashboard","api","auth","session",""]),
               probe["authenticated"] == .bool(false) {
                result = try await Dashboard.login(server,user:user,password:password)
            } else {
                let account = try await api.macLogin(matrix:server,controller:controller,user:user,password:password)
                result = LoginSession(account:account,cookie:nil)
            }
            do {
                if result.cookie != nil { _ = try await api.me(result.account) }
                if !temporary { try vault.save(result) }
            } catch { await Dashboard.logout(result); throw error }
            if expiredLocation?.matches(result.account) == false { expiredLocation = nil }
            signed = result
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    // A saved Matrix login can outlive Dashboard's server-side session.
    func reconnectDashboard(for id:UUID,password:String) async throws {
        guard let old = signed,old.account.id == id,let name = profile?.name,
              old.account.matrix == old.account.controller else { throw APIError.invalidResponse }
        let fresh = try await Dashboard.login(old.account.controller,user:name,password:password)
        do {
            guard fresh.cookie != nil,fresh.account.userID == old.account.userID else { throw APIError.invalidResponse }
            let me = try await api.me(fresh.account)
            try Task.checkCancellation()
            guard session?.id == id else { throw CancellationError() }
            if !temporary { try vault.save(fresh) }
            profile = me
            cancelCacheWrites()
            messageCache.removeAccount(old.account.id)
            Task { await ChatMediaCache.shared.clear(old.account.id) }
            cacheLoaded = false
            signed = fresh
            avatarLibrary = nil
        } catch {
            await Dashboard.logout(fresh)
            throw error
        }
        await Dashboard.logout(old)
    }

    func logout(expired: Bool = false) async {
        voiceRoom = nil
        voiceEvents = [:]; voiceComposer = nil; lastVoiceFile = nil
        showArchivedChats = false
        voiceTopicParent = nil
        showAccountInfo = false
        guard let previous = signed else { return }
        do { if !temporary { try vault.clear() } } catch { self.error = error.localizedDescription; return }
        expiredLocation = expired ? ExpiredLocation(self,account:previous.account) : nil
        resourcesReady = false
        checkingRoomAccess = false
        taskWorkspace = nil
        signed = nil
        deliveryCovers = DeliveryCovers()
        cancelCacheWrites()
        messageCache.removeAccount(previous.account.id)
        Task { await ChatMediaCache.shared.clear(previous.account.id) }
        cacheLoaded = false
        archiveLoaded = false
        portraits.clear()
        avatarLibrary = nil
        messageImages.removeAllObjects()
        matrix = MatrixState()
        feeds = [:]; gaps = [:]
        receipts = [:]; markers = [:]; reading = [:]; expandedTools = [:]; inviters = [:]; humans = []
        invitationPictures = [:]
        inboxJump = nil
        profile = nil
        homeCounts = [:]; previousVisit = nil
        selections = [:]; drafts = [:]; managers = []; workers = []; teams = []; tasks = []; taskIndexComplete = false
        topicDirectories = [:]
        topicRevision = [:]
        knownPrivateRooms = []
        otherDrafts = [:]
        submitted = [:]; hydrated = []; hydrating = []; roomLoadErrors = [:]; sending = []; uploads = [:]
        submitting = []; attempts = [:]
        questionDrafts = [:]
        taskUpdates = RoomTaskUpdates()
        archived = []; work = WorkSelection(); preview = nil; history = []
        changingTask = false; taskNotice = nil
        queues = [:]; stopping = [:]
        resourceError = nil; syncError = nil; search = ""; section = .home
        if expired { error = "登录已失效，请重新登录。" }
        await Dashboard.logout(previous)
    }

    func rebuild(_ id: String) {
        if taskWorkspace?.kind == .development, taskWorkspace?.room == id { developmentRevision += 1 }
        feeds[id] = matrix.rooms[id].map { RoomFeed($0,agents:agentIDs) }
        reconcileStops(id)
    }

    private func reconcileStops(_ id:String) {
        guard let requests = stopping[id],let room = matrix.rooms[id],gaps[id] == nil else { return }
        let pending = requests.filter { request in
            let run = request.run
            if run.group,feeds[id]?.groupAck(request.event,agent:run.agent,run:run.id)?.text("status") == "rejected" {
                error = "\(room.members[run.agent] ?? run.agent) 未接受停止请求，请查看当前运行状态。"
                return false
            }
            guard let result = run.confirmation(in:room,user:user) else { return true }
            if result == "unavailable" { error = "运行已不可用，无法确认是否停止。" }
            return false
        }
        stopping[id] = pending.isEmpty ? nil : pending
    }

    func isStopping(_ run:Execution,in id:String) -> Bool {
        stopping[id]?.contains(where:{ run.matches($0.run) }) == true
    }

    func apply(_ sync: SyncResponse) {
        // A limited batch may contain only edits to messages in the previous batch.
        // Retain those roots and redactions, then fill the missing interval separately.
        let old = matrix.rooms
        let since = matrix.nextBatch
        matrix.apply(sync)
        for (id,invite) in sync.rooms?.invite ?? [:] {
            inviters[id] = invite.invite_state?.events?.first { $0.state_key == user && $0.type == "m.room.member" }?.sender
            let url = invite.invite_state?.events?.first { $0.type == "m.room.avatar" && $0.state_key == "" }?.content["url"]?.string
            invitationPictures[id] = Portrait.media(url) == nil ? nil : Portrait(kind:nil,name:id,mxc:url)
        }
        inviters = inviters.filter { matrix.invites[$0.key] != nil }
        invitationPictures = invitationPictures.filter { matrix.invites[$0.key] != nil }
        for (id,change) in sync.rooms?.join ?? [:] {
            matrix.rooms[id]?.retainRoomDetails(change.state?.events ?? [])
            matrix.rooms[id]?.retainRoomDetails(change.timeline?.events ?? [])
            if change.timeline?.limited == true,let before = old[id] {
                matrix.rooms[id]?.events.merge(before.events) { current,_ in current }
                matrix.rooms[id]?.previousBatch = before.previousBatch
                matrix.rooms[id]?.historyCursors.merge(before.historyCursors) { current,_ in current }
                matrix.rooms[id]?.historyExhausted = before.historyExhausted
                // Several limited batches can arrive before the first one is repaired.
                // Preserve the earliest unread cursor and extend only the upper bound.
                if let cursor = gaps[id]?.cursor ?? since {
                    gaps[id] = HistoryGap(cursor:cursor,end:change.timeline?.prev_batch ?? sync.next_batch)
                }
                hydrated.remove(id)
            }
            if feeds[id] == nil || change.timeline?.events?.isEmpty == false { rebuild(id) }
        }
        for id in sync.rooms?.leave?.keys.map({$0}) ?? [] { clearRoom(id) }
    }

    private func cancelCacheWrites() {
        cacheEpoch = UUID()
        for task in cacheWrites.values { task.cancel() }
        cacheWrites.removeAll()
    }

    private func discardCache(_ id:String) {
        matrix.rooms[id]?.pendingHistory = nil
        cacheWrites.removeValue(forKey:id)?.cancel()
        if let account = session?.id { messageCache.remove(id,account:account) }
    }

    private func cacheEligible(_ id:String) -> Bool {
        !temporary && !clearingCache && archiveLoaded && !checkingRoomAccess && canAccessRoom(id) && !isArchived(id) &&
            matrix.rooms[id]?.encrypted == false && gaps[id] == nil
    }

    private func restoreCache(_ s:AccountSession) async {
        guard !temporary,!clearingCache,!cacheLoaded,archiveLoaded,!checkingRoomAccess,matrix.nextBatch != nil else { return }
        cacheLoaded = true
        let revision = cacheEpoch
        let histories = await messageCache.read(account:s.id,joined:Set(matrix.rooms.keys.filter(cacheEligible)))
        guard s.id == session?.id,revision == cacheEpoch else { return }
        knownPrivateRooms.formUnion(histories.values.filter { $0.requiresDirectory == true }.map(\.roomID))
        for id in knownPrivateRooms where !canAccessRoom(id) { clearRoom(id,keepMembership:true) }
        for (id,history) in histories where cacheEligible(id) {
            matrix.rooms[id]?.restoreHistory(history)
            if id == selected {
                rebuild(id)
                if matrix.rooms[id]?.pendingHistory != nil { Task { await self.loadState(id) } }
            }
            cacheRoom(id,trim:id != selected)
        }
        for id in matrix.rooms.keys where histories[id] == nil { scheduleCacheWrite(id) }
    }

    func cacheRoom(_ id:String,trim:Bool = false) {
        cacheWrites.removeValue(forKey:id)?.cancel()
        guard cacheLoaded,cacheEligible(id),let s = session,var room = matrix.rooms[id] else { return }
        if trim,room.messages.count > ChatRoom.cacheLimit {
            let state = room.events.values.filter { $0.state_key != nil }
            room.trimHistory()
            room.retainRoomDetails(Array(state))
            matrix.rooms[id] = room
        }
        messageCache.save(room,account:s.id,requiresDirectory:knownPrivateRooms.contains(id))
        if trim { rebuild(id) }
    }

    private func scheduleCacheWrite(_ id:String) {
        guard cacheLoaded,cacheEligible(id),cacheWrites[id] == nil else { return }
        cacheWrites[id] = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(1)) } catch { return }
            guard let self else { return }
            self.cacheRoom(id,trim:id != self.selected)
        }
    }

    func clearMessageCache() async {
        guard !clearingCache else { return }
        clearingCache = true
        defer { clearingCache = false }
        let account = session?.id
        for task in cacheWrites.values { task.cancel() }
        cacheWrites.removeAll()
        do {
            try await ChatMediaCache.shared.clearAll()
            try await messageCache.clear()
            guard session?.id == account else { return }
            cancelCacheWrites()
            cacheLoaded = false
            matrix = MatrixState()
            feeds = [:]; gaps = [:]; receipts = [:]; markers = [:]; reading = [:]
            hydrated = []; hydrating = []; roomLoadErrors = [:]
        }
        catch { self.error = error.localizedDescription }
    }

    func apply(_ packet:MacSync) {
        apply(packet.sync)
        markers.merge(packet.markers) { _,new in new }
        for (id,readers) in packet.receipts {
            receipts[id,default:[:]].merge(readers,uniquingKeysWith:ReadPosition.latest)
        }
    }

    func connect(_ s: AccountSession) async {
        let key = "home.visit." + s.controller.base.absoluteString + "/" + s.userID
        if visitSession != s.id {
            visitSession = s.id
            previousVisit = UserDefaults.standard.object(forKey:key) as? Date
            if !temporary { UserDefaults.standard.set(Date(),forKey:key) }
        }
        checkingRoomAccess = !resourcesReady
        async let resources: Void = refreshLoop(s)
        while !Task.isCancelled && s.id == session?.id {
            do {
                let generation = cacheEpoch
                let packet = try await api.macSync(s,since:matrix.nextBatch)
                let sync = packet.sync
                guard !Task.isCancelled, s.id == session?.id else { break }
                guard generation == cacheEpoch else { continue }
                apply(packet)
                await restoreCache(s)
                for (id,change) in sync.rooms?.join ?? [:] {
                    if matrix.rooms[id]?.encrypted == true { discardCache(id) }
                    else if change.timeline?.events?.isEmpty == false { scheduleCacheWrite(id) }
                }
                let recovered = syncError != nil
                syncError = nil
                selectInitial()
                if let id = selected {
                    let page = sync.rooms?.join?[id]?.timeline
                    if (recovered && roomLoadErrors[id] != nil) || page?.limited == true ||
                        page?.events?.contains(where:{ feeds[id]?.missing.contains($0.replacementID ?? "") == true }) == true {
                        Task { await self.loadState(id) }
                    }
                }
                for id in Set(queues.keys).union(stopping.keys) where queues[id]?.isEmpty == false || stopping[id] != nil {
                    Task {
                        if self.missingHistory(id) { await self.loadState(id) }
                        else { await self.drain(id) }
                    }
                }
            } catch {
                guard !Task.isCancelled, s.id == session?.id else { break }
                if (error as? APIError)?.isUnauthorized == true { await logout(expired:true); break }
                syncError = "重连中 · \(error.localizedDescription)"
                try? await Task.sleep(for:.seconds(3))
            }
        }
        _ = await resources
    }

    private func refreshLoop(_ s: AccountSession) async {
        while !Task.isCancelled && session?.id == s.id {
            await refresh(s)
            do { try await Task.sleep(for:.seconds(30)) } catch { return }
        }
    }

    func refresh(_ s: AccountSession) async {
        resourceRevision += 1
        let revision = resourceRevision
        var failures: [String] = []
        do {
            let value = try await api.me(s)
            guard s.id == session?.id else { return }
            profile = value
        } catch {
            guard s.id == session?.id else { return }
            if (error as? APIError)?.isUnauthorized == true { await logout(expired:true); return }
            failures.append(error.localizedDescription)
        }
        if profile?.isControllerAdmin == true {
            let directory = try? await api.list(s,"humans")
            guard s.id == session?.id else { return }
            humans = directory ?? []
        } else { humans = [] }
        let oldAgents = agentIDs
        if profile?.isControllerAdmin != true { managers = [] }
        var index: [Object] = []
        var complete = false
        for (key,path) in [("managers",\Workspace.managers),("teams",\Workspace.teams),
                           ("workers",\Workspace.workers),("tasks",\Workspace.tasks)] {
            if key == "managers",profile?.isControllerAdmin != true { continue }
            do {
                let result = try await api.controllerJSON(s,[key])
                guard case .array = result[key] else { throw APIError.invalidResponse }
                guard session?.id == s.id,revision == resourceRevision else { return }
                if key == "tasks" {
                    index = result.rows(key)
                    complete = result["complete"] == .bool(true)
                } else { self[keyPath:path] = result.rows(key) }
            } catch {
                guard session?.id == s.id,revision == resourceRevision else { return }
                if case APIError.http(403,_) = error {
                    self[keyPath:path] = []
                    if key == "managers" { continue }
                }
                if key == "tasks",case APIError.http(403,_) = error { continue }
                if key == "tasks" { index = tasks.filter { !["workflow","project-summary"].contains($0.text("task_kind")) } }
                failures.append("\(key) · \(error.localizedDescription)")
            }
            if key == "teams" {
                checkingRoomAccess = false
            }
        }
        // The task index does not cover separately loaded project workflows.
        let previousIDs = Set(records.filter { !$0.workflowNode && !$0.projectSummary }.map(\.id))
        do {
            let projects = try await api.projectTasks(s)
            guard session?.id == s.id,revision == resourceRevision,!Task.isCancelled else { return }
            tasks = ProjectTasks.merge(index:index,workflows:projects.rows)
            if projects.unavailable > 0 { failures.append("\(projects.unavailable) 个项目的工作流暂不可用") }
        } catch {
            guard session?.id == s.id,revision == resourceRevision,!Task.isCancelled else { return }
            if (error as? APIError)?.isUnauthorized == true { await logout(expired:true); return }
            switch error {
            case APIError.http(403,_),APIError.http(404,_): tasks = index
            default:
                tasks = ProjectTasks.merge(index:index,workflows:tasks.filter { ["workflow","project-summary"].contains($0.text("task_kind")) })
                failures.append("项目 · " + error.localizedDescription)
            }
        }
        taskIndexComplete = complete
        if complete {
            clearTaskSelection(previousIDs.subtracting(records.map(\.id)))
        }
        do {
            let list = try await api.controllerJSON(s,["task-rooms","archived"])
            guard session?.id == s.id,revision == resourceRevision else { return }
            archived = list.rows("rooms")
            archiveLoaded = true
            for row in archived {
                pauseQueue(row.text("room_id"))
                discardCache(row.text("room_id"))
            }
        } catch {
            failures.append("归档列表 · " + error.localizedDescription)
        }
        guard session?.id == s.id,revision == resourceRevision else { return }
        for id in knownPrivateRooms where !canAccessRoom(id) { clearRoom(id,keepMembership:true) }
        if complete { taskUpdates.refresh(records.filter { !isArchived($0.room) }) }
        if oldAgents != agentIDs { for id in matrix.rooms.keys { rebuild(id) } }
        for parent in Array(topicDirectories.keys) where canAccessRoom(parent) {
            try? await loadTopics(parent)
        }
        guard session?.id == s.id,revision == resourceRevision else { return }
        resourceError = failures.isEmpty ? nil : failures.joined(separator:"\n")
        resourcesReady = true
        await restoreCache(s)
        selectInitial()
    }

    func selectInitial() {
        if let location = expiredLocation {
            guard resourcesReady,matrix.nextBatch != nil else { return }
            expiredLocation = nil
            location.restore(self)
        }
        if section != .work,section != .home,room == nil {
            selected = listedRooms(conversations).first { $0.assistant == (section == .assistant) }?.id
        }
    }

    func perform(onFailure: ((Error) -> Void)? = nil,_ operation: (AccountSession) async throws -> Void) async {
        guard let s = session else { return }
        do { try await operation(s) }
        catch {
            guard s.id == session?.id, !Task.isCancelled else { return }
            if (error as? APIError)?.isUnauthorized == true { await logout(expired:true) }
            else if let onFailure { onFailure(error) }
            else { self.error = error.localizedDescription }
        }
    }

    func loadState(_ id: String) async {
        guard let account = session?.id,canAccessRoom(id),hydrating.insert(id).inserted else { return }
        defer { if account == session?.id { hydrating.remove(id) } }
        await perform(onFailure:{ [self] error in
            if canAccessRoom(id) { roomLoadErrors[id] = error.localizedDescription }
        }) { s in
            if !hydrated.contains(id) {
                let events = try await api.roomState(s,room:id)
                guard !Task.isCancelled,s.id == session?.id,matrix.rooms[id] != nil else { return }
                matrix.rooms[id]?.ingestMac(events)
            }
            while let gap = gaps[id] {
                let page = try await api.backfill(s,room:id,from:gap.cursor,to:gap.end)
                guard !Task.isCancelled,s.id == session?.id,canAccessRoom(id),matrix.rooms[id] != nil else { return }
                guard gaps[id] == gap else { continue }
                let batch = (page.chunk ?? []).filter { $0.isTimelineEvent }
                matrix.rooms[id]?.ingestMac(batch)
                rebuild(id)
                if let next = page.end,!next.isEmpty,next != gap.end {
                    guard next != gap.cursor else { throw APIError.invalidResponse }
                    gaps[id]?.cursor = next
                } else { gaps[id] = nil }
            }
            let missing = feeds[id]?.missing.sorted() ?? []
            for ref in missing {
                if Task.isCancelled { return }
                let path = ["_matrix","client","v3","rooms",id,"event",ref]
                guard let event = try? await api.request(MatrixEvent.self,server:s.matrix,path:path,token:s.accessToken),
                      s.id == session?.id,event.event_id == ref,event.type == "m.room.message" else { continue }
                matrix.rooms[id]?.ingest([event])
            }
            if !missing.isEmpty { rebuild(id); scheduleCacheWrite(id) }
            guard !Task.isCancelled,s.id == session?.id,matrix.rooms[id] != nil,gaps[id] == nil else { return }
            hydrated.insert(id)
            roomLoadErrors[id] = nil
            reconcileStops(id)
            if queues[id]?.isEmpty == false { await drain(id) }
            var seen = Set<String>()
            while !Task.isCancelled, s.id == session?.id, selected == id, cacheEligible(id),
                  matrix.rooms[id]?.pendingHistory != nil, historyRequests[id] == nil,
                  let cursor = matrix.rooms[id]?.previousBatch, seen.insert(cursor).inserted {
                if !(await older(id)) { break }
            }
        }
    }

    @discardableResult
    func older(_ id: String, thread: String? = nil, skipInvisiblePages: Bool = false) async -> Bool {
        guard let s = session,canAccessRoom(id),historyRequests[id] == nil else { return true }
        let request = UUID()
        historyRequests[id] = request
        defer { if historyRequests[id] == request { historyRequests[id] = nil } }
        func readableIDs() -> [String] {
            (feeds[id]?.bubbles ?? []).filter {
                guard $0.message.readableHistoryItem else { return false }
                guard let thread else { return true }
                return $0.message.id == thread || ($0.message.content.thread ?? matrix.rooms[id]?.events[$0.message.id]?.content.thread) == thread
            }.map(\.message.id)
        }
        let visible = Set(skipInvisiblePages ? readableIDs() : [])
        var seen = Set<String>()
        do {
            repeat {
                guard !Task.isCancelled, !skipInvisiblePages || selected == id,
                      let cursor = matrix.rooms[id]?.previousBatch,
                      seen.insert(cursor).inserted else { return true }
                let page = try await api.messages(s,room:id,from:cursor,limit:seen.count > 1 || taskWorkspace?.room == id ? 200 : 50)
                guard !Task.isCancelled,s.id == session?.id,canAccessRoom(id),
                      cursor == matrix.rooms[id]?.previousBatch else { return true }
                let events = (page.chunk ?? []).filter { $0.isTimelineEvent }
                matrix.rooms[id]?.prepend(page.chunk ?? [],end:page.end,from:cursor)
                matrix.rooms[id]?.retainRoomDetails(events)
                rebuild(id)
                scheduleCacheWrite(id)
                if skipInvisiblePages, readableIDs().prefix(while:{ !visible.contains($0) }).count >= ChatMessage.historyPageTarget { return true }
            } while skipInvisiblePages
            return true
        } catch {
            guard !Task.isCancelled,s.id == session?.id else { return true }
            if (error as? APIError)?.isUnauthorized == true { await logout(expired:true); return true }
            if !skipInvisiblePages && syncError == nil { self.error = error.localizedDescription }
            return false
        }
    }

    func markRead(_ id: String, event: String, mention: Bool = false) async {
        guard let s = session, selected == id, gaps[id] == nil,canAccessRoom(id), NSApp.isActive, NSApp.keyWindow != nil,
              markers[id] != event || (matrix.rooms[id]?.unread ?? 0) > 0 else { return }
        guard let room = matrix.rooms[id],let feed = feeds[id] else { return }
        let prior = markers[id]
        if mention {
            guard feed.unreadNotices(for:user,after:prior,in:room).contains(where:{
                $0.isMention && (feed.latestID[$0.id] ?? $0.id) == event
            }) else { return }
        } else if feed.receipt != event { return }
        do {
            guard let receipt = room.receiptThrough(event) else { return }
            try await api.markRead(s,room:id,event:event,receipt:receipt)
            guard session?.id == s.id,let current = feeds[id],var updated = matrix.rooms[id],
                  markers[id] == prior || markers[id] == event else { return }
            if current.receipt == event {
                updated.unread = 0
                updated.highlights = 0
            } else if mention, updated.events[event] != nil {
                updated.highlights = current.unreadNotices(for:user,after:event,in:updated).filter(\.isMention).count
            } else { return }
            markers[id] = event
            updated.fullyRead = event
            matrix.rooms[id] = updated
        } catch { /* Preserve unread state until a successful receipt. */ }
    }

    func locate(_ id: String,event: String) async -> Bool {
        if let room = matrix.rooms[id],feeds[id]?.root(for:event,in:room) != nil { return true }
        // Both timeline callers present their own inline retry when locating fails.
        await perform(onFailure:{ _ in }) { s in
            let page = try await api.context(s,room:id,event:event)
            guard s.id == session?.id,matrix.rooms[id] != nil else { return }
            var events = page
            if let root = page.first?.replacementID,matrix.rooms[id]?.events[root] == nil,
               !page.contains(where:{ $0.event_id == root }) {
                events += try await api.context(s,room:id,event:root)
                guard s.id == session?.id else { return }
            }
            matrix.rooms[id]?.ingestMac(events)
            rebuild(id)
        }
        guard let room = matrix.rooms[id] else { return false }
        return feeds[id]?.root(for:event,in:room) != nil
    }

    func switchThread(in id:String,to thread:String?) {
        guard drafts[id]?.thread != thread,canAccessRoom(id),matrix.rooms[id]?.encrypted == false else { return }
        // The empty key is the main timeline. A Matrix thread root is a nonempty event ID.
        if let old = drafts[id],!old.text.isEmpty || old.file != nil || old.edit != nil || old.quote != nil || !old.target.isEmpty {
            otherDrafts[id,default:[:]][old.thread ?? ""] = old
        }
        drafts[id] = otherDrafts[id]?.removeValue(forKey:thread ?? "") ?? Draft(thread:thread)
    }

    func enqueue(_ id: String,run: Execution) {
        guard canAccessRoom(id),let draft = drafts[id],draft.edit == nil,draft.attempt == nil,!isArchived(id) else { return }
        queues[id,default:[]].append(QueuedDraft(draft:draft,run:run))
        drafts[id] = Draft(thread:draft.thread)
    }

    func drain(_ id: String) async {
        guard canPost(id) else { pauseQueue(id); return }
        while !isArchived(id),let entry = queues[id]?.first,!entry.failed,let room = matrix.rooms[id],!sending.contains(id),gaps[id] == nil,
              agentIDs.contains(entry.run.agent) {
            let waiting:Execution
            if let previous = entry.releasedAfter {
                guard let next = previous.nextDirectRun(in:room,user:user) else { break }
                waiting = next
            } else { waiting = entry.run }
            guard let result = waiting.confirmation(in:room,user:user) else { break }
            if result == "unavailable" {
                queues[id]?[0].failed = true
                error = "运行已不可用，排队消息尚未发送。"
                break
            }
            if !waiting.group && result != "completed" {
                pauseQueue(id)
                error = "本轮已停止或失败，排队消息已保留。请手动重试或移除。"
                break
            }
            guard !Execution.active(room,user:user,agents:agentIDs).contains(where:{ $0.agent == entry.run.agent }) else { break }
            await send(id,queued:entry) { [self] in
                // Mark the other queued DMs while the room send lock is still held.
                // A failed upload must not make later entries wait for a nonexistent run.
                guard !waiting.group, var pending = queues[id] else { return }
                for index in pending.indices where pending[index].id != entry.id &&
                    !pending[index].run.group && pending[index].run.agent == waiting.agent {
                    pending[index].releasedAfter = waiting
                }
                queues[id] = pending
            }
            if queues[id]?.first?.id == entry.id { break }
        }
    }

    func send(_ id: String, run: Execution? = nil, stop: Bool = false,queued: QueuedDraft? = nil, spoken: Draft? = nil, delivered: (() -> Void)? = nil) async {
        guard !stop || run != nil else { return }
        if let queued,queues[id]?.contains(where:{ $0.id == queued.id }) != true { return }
        guard canAccessRoom(id) else { error = "仅该团队的管理员能使用团队助手私聊。"; return }
        guard !isArchived(id) else { error = "房间已归档，恢复后可继续协作。"; return }
        let event = run?.group == true ? "com.agentteams.group_control" : "m.room.message"
        guard canPost(id,event:event) else { error = "当前账号没有发送权限。"; return }
        guard let room = matrix.rooms[id], !room.encrypted, let s = session, sending.insert(id).inserted else { return }
        defer { sending.remove(id) }
        let draft = spoken ?? queued?.draft ?? drafts[id] ?? Draft()
        if !stop && draft.changesTarget(run) {
            error = "运行已变化，请先确认草稿，再重新发送。"
            return
        }
        let transaction = stop ? UUID().uuidString : draft.transaction
        var body = stop ? "停止" : draft.text
        guard draft.file != nil || !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        if !stop && !draft.target.isEmpty {
            guard room.members[draft.target] != nil else { error = "提及的成员已离开。"; return }
            body = draft.target + " " + body
        }
        var extra: Object = [:]
        if let run {
            guard !isStopping(run,in:id) else { return }
            guard hydrated.contains(id),gaps[id] == nil,Execution.active(room,user:user,agents:agentIDs).contains(run),
                  stop || (draft.edit == nil && (!run.group || draft.target == run.agent)),
                  stop ? run.stop : run.steer else { error = "运行状态已改变，请检查后重试。"; return }
            extra = run.control(stop ? "stop" : "steer")
            if !stop && draft.file != nil && !run.media { error = "当前运行不支持补充附件，请使用排队。"; return }
        }
        if let edit = draft.edit?.message, !stop {
            guard edit.sender == user else { return }
            extra = ["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string(edit.id)]),
                     "m.new_content":.object(["body":.string(body),"msgtype":.string("m.text")])]
            body = "* " + body
        } else if !stop {
            var relation: Object = [:]
            if let quote = draft.quote { relation["m.in_reply_to"] = .object(["event_id":.string(quote.id)]) }
            if let thread = draft.thread {
                relation["rel_type"] = .string("m.thread")
                relation["event_id"] = .string(thread)
                if draft.quote == nil {
                    relation["is_falling_back"] = .bool(true)
                    relation["m.in_reply_to"] = .object(["event_id":.string(thread)])
                }
            }
            if !relation.isEmpty { extra["m.relates_to"] = .object(relation) }
        }
        if !stop && queued == nil && spoken == nil {
            drafts[id]?.attempt = run.map(Draft.Attempt.supplement) ?? .message
        }
        var sent = false
        await perform { _ in
            let peer = run == nil && draft.edit == nil && queued?.run.group != true && draft.target.isEmpty
                ? room.workerRecipient(user:user,directory:workers.map { ($0.text("roomID"),$0.text("matrixUserID")) })
                : nil
            if let queued, let peer, peer != queued.run.agent { return }
            let target = stop ? nil : (draft.target.isEmpty ? peer : draft.target)
            if !stop && draft.edit == nil && hydrated.contains(id) {
                let agents = agentIDs
                let people = humanIDs
                let audience = room.members.map { id,name in
                    JSONValue.object(["user_id":.string(id),"display_name":.string(name),
                                      "kind":.string(agents.contains(id) ? "agent" : people.contains(id) ? "human" : "member")])
                }
                extra["com.agentteams.read_audience"] = .object(["version":.number(1),"members":.array(audience)])
            }
            if !stop,let attachment = draft.file {
                let uri: String
                if let existing = attachment.uri { uri = existing }
                else {
                    let progress = Progress(totalUnitCount:Int64(attachment.bytes.count))
                    progress.localizedDescription = attachment.name
                    progress.localizedAdditionalDescription = attachment.detail
                    uploads[id] = progress
                    defer { if uploads[id] === progress { uploads[id] = nil } }
                    uri = try await attachment.upload(s,transport:mediaTransport,progress:progress)
                }
                guard session?.id == s.id,canAccessRoom(id),let current = matrix.rooms[id],!current.encrypted else { return }
                if let index = queues[id]?.firstIndex(where:{$0.id == transaction}) {
                    queues[id]?[index].draft.file?.uri = uri
                } else if drafts[id]?.transaction == transaction { drafts[id]?.file?.uri = uri }
                else if otherDrafts[id]?[draft.thread ?? ""]?.transaction == transaction {
                    otherDrafts[id]?[draft.thread ?? ""]?.file?.uri = uri
                }
                guard canPost(id,event:event) else { error = "房间已归档或发送权限已变化，附件未发送。"; return }
                if let target,current.members[target] == nil { error = "提及的成员已离开，附件未发送。"; return }
                if let run,gaps[id] != nil || !Execution.active(current,user:user,agents:agentIDs).contains(run) {
                    error = "附件已上传，运行已变化，请重新确认。"; return
                }
                extra.merge(attachment.content(uri:uri,caption:body)) { _,new in new }
            } else {
                extra["body"] = .string(body)
                extra["msgtype"] = .string("m.text")
            }
            if let target { extra["m.mentions"] = .object(["user_ids":.array([.string(target)])]) }
            let route = run?.route(transaction) ?? ["m.room.message",transaction]
            let response = try await api.matrixJSON(s,["rooms",id,"send"] + route,method:"PUT",body:extra)
            guard !response.text("event_id").isEmpty else { throw APIError.invalidResponse }
            guard session?.id == s.id else { return }
            sent = true
            delivered?()
            if spoken != nil { return }
            if stop,let run {
                stopping[id,default:[]].append((run,response.text("event_id")))
                // Sync may have already delivered the Agent's acknowledgement during the PUT.
                reconcileStops(id)
                return
            }
            if queued != nil { queues[id]?.removeAll { $0.id == transaction }; return }
            if drafts[id]?.transaction == transaction {
                drafts[id] = draft.edit?.previous ?? Draft(thread:draft.thread)
            } else if otherDrafts[id]?[draft.thread ?? ""]?.transaction == transaction {
                otherDrafts[id]?[draft.thread ?? ""] = draft.edit?.previous
            }
        }
        if !sent && session?.id == s.id,queued != nil,let index = queues[id]?.firstIndex(where:{$0.id == transaction}) {
            queues[id]?[index].failed = true
        }
    }
}

extension Workspace {
    func isArchived(_ room:String) -> Bool {
        archived.contains { $0.text("room_id") == room }
    }

    private func pauseQueue(_ id:String) {
        guard let queued = queues[id] else { return }
        for i in queued.indices { queues[id]?[i].failed = true }
    }

    private func clearTaskSelection(_ removed:Set<String>) {
        guard !removed.isEmpty else { return }
        if let item = preview?.task,removed.contains(item.id) { preview = nil }
        if let id = work.task,removed.contains(id) { work.task = nil }
        if let id = work.boardTop,removed.contains(id) { work.boardTop = nil }
        if removed.contains(work.outputs.task) { work.outputs = FileLocation() }
        history.removeAll { removed.contains($0.work.outputs.task) || removed.contains($0.work.task ?? "") }
    }

    func clearRoom(_ id:String,keepMembership:Bool = false) {
        if taskWorkspace?.room == id { taskWorkspace = nil }
        discardCache(id)
        history.removeAll { $0.section != .work && $0.room == id }
        if inboxJump?.room == id { inboxJump = nil }
        if !keepMembership { matrix.rooms[id] = nil; matrix.invites[id] = nil }
        feeds[id] = nil; gaps[id] = nil; roomLoadErrors[id] = nil
        drafts[id] = nil; otherDrafts[id] = nil; uploads[id] = nil; hydrated.remove(id)
        queues[id] = nil; stopping[id] = nil
        receipts[id] = nil; markers[id] = nil; reading[id] = nil; expandedTools[id] = nil; inviters[id] = nil
        func belongsToRoom(_ key:String) -> Bool {
            key.hasPrefix("question/" + id + "/") || key.hasPrefix("approval/" + id + "/")
        }
        questionDrafts = questionDrafts.filter { !belongsToRoom($0.key) }
        attempts = attempts.filter { !belongsToRoom($0.key) }
        submitting = submitting.filter { !belongsToRoom($0) }
        submitted = submitted.filter { !belongsToRoom($0.key) }
        selections = selections.filter { $0.value != id }
    }

    func openHistory(_ id:String) async {
        if matrix.rooms[id] != nil || !isArchived(id) { openRoom(id); return }
        // Archived rooms may be absent from initial /sync. Only load history the current user can read.
        await perform { s in
            let state = try await api.roomState(s,room:id)
            let page = try await api.request(MessagePage.self,server:s.matrix,
                path:["_matrix","client","v3","rooms",id,"messages"],token:s.accessToken,
                query:["dir":"b","limit":"50"])
            guard session?.id == s.id,isArchived(id),!Task.isCancelled else { return }
            var room = matrix.rooms[id] ?? ChatRoom(id:id)
            room.ingestMac(state)
            room.ingestMac((page.chunk ?? []).filter { $0.isTimelineEvent })
            room.previousBatch = page.end
            matrix.rooms[id] = room
            hydrated.insert(id)
            rebuild(id)
            openRoom(id)
        }
    }

    func changeRoom(_ change:RoomOperation,room id:String,session s:AccountSession) async throws {
        let path = ["task-rooms",id,"archive"]
        let status = try await api.controllerJSON(s,path)
        guard session?.id == s.id,!Task.isCancelled else { return }
        guard change.allowed(status,room:id,records:records) else {
            throw APIError.http(409,"房间状态或权限已变更，请刷新任务后重试。")
        }
        let response = try await api.controllerJSON(s,["task-rooms",id,change.rawValue],method:"POST",body:[:])
        guard session?.id == s.id else { return }
        if change == .delete {
            guard response["deleted"] == .bool(true) else { throw APIError.invalidResponse }
            resourceRevision += 1
            let removed = Set(RoomOperation.affected(id,records:records).map(\.id))
            tasks.removeAll { removed.contains(WorkItemRecord($0).id) }
            clearTaskSelection(removed)
            archived.removeAll { $0.text("room_id") == id }
            clearRoom(id)
            let missed = response["failed_to_kick_users"]?.strings.count ?? 0
            taskNotice = missed == 0 ? "已永久删除协作房间及关联任务文件。" : "房间已删除，\(missed) 名成员未能移出。"
            return
        }
        let check = try await api.controllerJSON(s,path)
        guard session?.id == s.id else { return }
        guard check["archived"] == .bool(change == .archive) else { throw APIError.invalidResponse }
        resourceRevision += 1
        if change == .archive {
            if !isArchived(id) { archived.append(["room_id":.string(id)]) }
            discardCache(id)
            pauseQueue(id)
            taskNotice = "协作房间已归档。历史消息和产物已保留。"
        } else {
            archived.removeAll { $0.text("room_id") == id }
            taskNotice = "协作房间已恢复，可以继续发送消息。"
        }
    }
}
