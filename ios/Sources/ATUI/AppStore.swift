import Foundation
import Network
import Observation
#if os(iOS)
import UIKit
#endif
import ATCore

func connectionMessage(_ error: Error) -> String {
    guard let failure = error as? URLError else { return error.localizedDescription }
    switch failure.code {
    case .notConnectedToInternet: return "网络不可用，请检查网络连接。"
    case .networkConnectionLost: return "网络连接已中断。"
    case .timedOut: return "服务响应超时。"
    case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "暂时无法连接服务器，请检查服务地址和网络。"
    default: return error.localizedDescription
    }
}

struct LoginIssue {
    enum Field { case matrix, controller, credentials }
    let field: Field
    let message: String

    init(_ error: Error, matrix: String, controller: String) {
        if let failure = error as? APIClient.ControllerLoginError {
            field = .controller
            switch failure.cause {
            case APIError.http(401,_), APIError.http(403,_):
                message = "Controller 未授权此账号，请检查部署地址和 Human 账号权限。"
            case is DecodingError: message = "Controller 返回内容异常，请检查地址和部署前缀。"
            default: message = Self.connection(failure.cause,address:controller)
            }
        } else {
            switch error {
            case APIError.http(401,_), APIError.http(403,_):
                field = .credentials
                message = "账号或密码未通过 Matrix 验证，请核对后重试。"
            case is DecodingError:
                field = .matrix
                message = "Matrix 返回内容异常，请检查地址和部署前缀。"
            default:
                field = .matrix
                message = Self.connection(error,address:matrix)
            }
        }
    }

    private static func connection(_ error: Error, address: String) -> String {
        guard let failure = error as? URLError,
              [.cannotConnectToHost,.cannotFindHost,.notConnectedToInternet,.timedOut,.dnsLookupFailed].contains(failure.code),
              let host = try? ServerAddress(address).base.host?.lowercased() else { return connectionMessage(error) }
        let v4 = IPv4Address(host)
        let v6 = IPv6Address(host.trimmingCharacters(in:CharacterSet(charactersIn:"[]")))
        if host == "localhost" || v4?.isLoopback == true || v6?.isLoopback == true {
            #if os(iOS) && !targetEnvironment(simulator)
            return "该地址指向手机本机。连接电脑请填电脑的局域网 IP 和端口。"
            #else
            return "无法连接本机服务，请检查服务是否已启动、端口是否正确。"
            #endif
        }
        let local: Bool
        if let ip = v4 {
            let bytes = ip.rawValue
            local = ip.isLinkLocal || bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
                (bytes[0] == 192 && bytes[1] == 168)
        } else if let ip = v6 {
            local = ip.isLinkLocal || ip.rawValue[0] & 0xfe == 0xfc
        } else { local = host.hasSuffix(".local") }
        if local {
            let reason = failure.code == .timedOut ? "局域网连接超时" : "无法连接局域网服务"
            return reason + "，请检查 Wi-Fi、本地网络权限和服务监听端口。"
        }
        return connectionMessage(error)
    }
}

@MainActor @Observable
public final class AppStore {
    public private(set) var session: AccountSession?
    var profile: Profile?
    var matrix = MatrixState()
    private(set) var profileAvatar: String?
    private(set) var avatarRevision = UUID()
    var avatarLibrary: AvatarLibrary?

    func avatarSaved() {
        avatarImages.removeAllObjects()
        avatarRevision = UUID()
    }

    func refreshProfileAvatar(_ s: AccountSession) async {
        do {
            let url = try await api.profileAvatar(s)
            guard !Task.isCancelled, session?.id == s.id else { return }
            profileAvatar = url
        } catch { return }
    }
    private(set) var respondingToInvites = Set<String>()
    private(set) var inviteErrors: [String:String] = [:]
    // Matrix may still list a private room after the Controller removes its directory entry.
    @ObservationIgnored private var knownAssistantRooms = Set<String>()
    var managers: [Assistant] = [] {
        didSet {
            knownAssistantRooms.formUnion(managers.compactMap(\.roomID))
            knownAssistantRooms.formUnion(managers.compactMap(\.leaderDMRoomID))
        }
    }
    var workers: [Assistant] = []
    var archived: [ArchivedRoomList.Room] = []
    var archiveError: String?
    var deletedRoom: String?
    var readOnly = Set<String>()
    var taskIndex: [TaskRecord] = []
    var taskIndexComplete = false
    private(set) var taskProgress = [String:TaskProgress]()
    var conversationTasks = ConversationTasks()
    var tasks: [BoardTask] = []
    var attention: [WorkItem] = []
    var resourceErrors: [String] = []
    var syncError: String?
    private(set) var syncLimitedUntil: Date?
    var reconnecting: Bool { syncError != nil || syncLimitedUntil != nil }
    var syncRetry = UUID()
    var error: String?
    var loading = false
    var authenticating = false
    var loginIssue: LoginIssue?
    private struct PendingSend {
        let transaction: String
        let group: Bool
        let request: Task<Void,Error>
        var confirmed = false
        var recheckQueue = false
    }
    private var sendingRooms = [String:PendingSend]()
    var sending: Bool { !sendingRooms.isEmpty }
    func sending(in room: String) -> Bool { sendingRooms[room] != nil }
    func sending(_ item: QueuedMessage, room: String) -> Bool { sendingRooms[room]?.transaction == item.id }
    var teams: [Team] = [] {
        didSet { knownAssistantRooms.formUnion(teams.compactMap(\.leaderDMRoomID)) }
    }
    var lastVoiceEvents: [String:String] = [:]
    var previousChatID: String?
    var lastVoiceFile: VoiceFileRequest?
    var path: [Route] = [] {
        didSet {
            if case .room(let previous) = oldValue.last {
                if case .room(let next) = path.last, previous.id == next.id { }
                else { previousChatID = previous.id }
            }
            for case .room(let room) in oldValue where !path.contains(.room(room)) {
                saveHistory(room.id)
            }
        }
    }
    var workspace = 0
    var fileFolders: [String:[String]] = [:]
    var fileTeam = ""
    var board = TaskBoardFilter()
    var artifacts = ArtifactSelection()
    private(set) var projects: [Project] = []
    private(set) var boardError: String?
    var reversed = false
    @ObservationIgnored private var topicReads: [String:UUID] = [:]
    var topics: [String:[AssistantTopic]] = [:] {
        didSet { knownAssistantRooms.formUnion(topics.values.flatMap { $0.map(\.roomId) }) }
    }
    var drafts: [String: Draft] = [:]
    private var expiredSession: (userID: String, matrix: ServerAddress, controller: ServerAddress)?
    private var restorePath: [Route] = []
    var previousTab = 3
    var selectedTab = 3 { didSet { if oldValue != selectedTab { previousTab = oldValue } } }
    var visibleSpeechRoom: String?
    private(set) var previousLogin: Date?

    private func startHomeSession(_ account: AccountSession) {
        previousChatID = nil; lastVoiceEvents = [:]; previousTab = 3
        lastVoiceFile = nil
        let key = "home.login.\(account.matrix.base)|\(account.controller.base)|\(account.userID)"
        previousLogin = UserDefaults.standard.object(forKey:key) as? Date
        UserDefaults.standard.set(Date(),forKey:key)
    }
    var queues: [String: [QueuedMessage]] = [:]
    private var pendingStops: [String: [String:String]] = [:]
    @ObservationIgnored private var executionSnapshot: (room:String, revision:UUID, user:String,
                                                       members:Set<String>, agents:Set<String>, runs:[Execution])?
    private var releases: [String: QueueRelease] = [:]
    private var submittedApprovals: Set<String> = []
    private(set) var sendingDecisions = Set<String>()
    @ObservationIgnored let thumbnails = NSCache<NSString, NSData>()
    #if os(iOS)
    @ObservationIgnored let artifactCovers = ArtifactCoverCache<UIImage>()
    #endif
    @ObservationIgnored let avatarImages = NSCache<NSString, NSData>()
    @ObservationIgnored let api: APIClient
    @ObservationIgnored private let vault: any SessionStorage
    @ObservationIgnored private let messageCache: MessageCache?
    @ObservationIgnored private var pendingHistory = [String:Task<Void,Never>]()
    @ObservationIgnored private var refreshing: UUID?
    private var refreshed = false

    #if os(iOS)
    // A force quit can bypass FileDownload.deinit. Clear only this app's preview cache once per launch.
    private static let clearStalePreviews: Void = {
        try? FileManager.default.removeItem(at:FileDownload.previewDirectory)
    }()
    #endif

    init(session: AccountSession, api: APIClient, vault: any SessionStorage = SessionVault(), messageCache:MessageCache? = nil) {
        self.messageCache = messageCache
        self.vault = vault
        self.session = session
        self.api = api
    }

    public init() {
        messageCache = MessageCache()
        let vault = SessionVault()
        self.vault = vault
        api = APIClient()
        #if os(iOS)
        _ = Self.clearStalePreviews
        #endif
        thumbnails.totalCostLimit = 12 * 1024 * 1024
        avatarImages.totalCostLimit = 8 * 1024 * 1024
        do {
            session = try vault.load()
            if let session { startHomeSession(session) }
        }
        catch { self.error = error.localizedDescription }
    }

    func allowsRoom(_ id: String) -> Bool {
        if let parent = topics.first(where:{ $0.value.contains(where:{ $0.roomId == id }) }) {
            return parent.value.contains { $0.roomId == id && !$0.archived } && assistantRooms.contains { $0.id == parent.key }
        }
        if let team = teams.first(where: { $0.leaderDMRoomID == id }) { return isAdmin(team) }
        if managers.contains(where: { $0.roomID == id || $0.leaderDMRoomID == id }) {
            return profile?.permissionLevel == 1
        }
        return !knownAssistantRooms.contains(id)
    }

    var rooms: [ChatRoom] { matrix.rooms.values.filter { allowsRoom($0.id) }.sorted { $0.lastActivity > $1.lastActivity } }
    var allAssistants: [Assistant] { managers + workers }
    func isAdmin(_ team: Team) -> Bool {
        guard let profile, let session else { return false }
        return team.isAdmin(name: profile.name, userID: session.userID)
    }

    func memberRole(_ userID: String, room: String) -> String {
        let team = teams.first { $0.teamRoomID == room || $0.leaderDMRoomID == room }
            ?? tasks.first { $0.roomID == room }.flatMap { task in teams.first { $0.name == task.teamID } }
        if let team, team.admin?.matrixUserId == userID || (session?.userID == userID && isAdmin(team)) {
            return "团队管理员"
        }
        guard let agent = allAssistants.first(where: { $0.matrixUserID == userID }) else { return "成员" }
        if agent.role == "team_leader" || (agent.name == team?.leaderName && (agent.team == nil || agent.team == team?.name)) {
            return "团队负责人"
        }
        return managers.contains { $0.matrixUserID == userID } ? "Manager" : "Worker"
    }

    var assistantRooms: [RoomDestination] {
        guard let profile, let session else { return [] }
        var result: [RoomDestination] = []
        let joined = Set(matrix.rooms.keys)
        if profile.permissionLevel == 1 {
            for manager in managers where !teams.contains(where: { $0.leaderName == manager.name }) {
                for id in [manager.roomID, manager.leaderDMRoomID].compactMap({ $0 }) where joined.contains(id) && !teams.contains(where: { $0.leaderDMRoomID == id }) {
                    guard !result.contains(where: { $0.id == id }) else { continue }
                    result.append(RoomDestination(id: id, name: manager.name == "default" ? "AgentTeams 助手" : manager.name,
                                                  target: manager.matrixUserID))
                }
            }
        }
        for team in teams {
            guard let room = team.leaderRoom(name: profile.name, userID: session.userID, joined: joined) else { continue }
            let leader = allAssistants.first { $0.name == team.leaderName && ($0.team == nil || $0.team == team.name) }
            result.append(RoomDestination(id: room, name: team.title + "助手", target: leader?.matrixUserID, team: team.name))
        }
        return result
    }

    func canPost(_ room: String, event: String = "m.room.message") -> Bool {
        guard let session, allowsRoom(room), !readOnly.contains(room), let chat = matrix.rooms[room] else { return false }
        return chat.canSendEvent(event,user:session.userID)
    }

    func canAnswer(_ question: QuestionRequest) -> Bool {
        guard let session, canPost(question.roomID) else { return false }
        let team = allAssistants.first { $0.matrixUserID == question.sender }?.team
        let admin = teams.contains { $0.name == team && isAdmin($0) }
        return question.canAnswer(user: session.userID, admin: admin)
    }

    func status(_ question: QuestionRequest) -> DecisionStatus {
        let state = question.status(in: matrix.rooms[question.roomID]?.messages ?? [], user: session?.userID ?? "",
                                    submitted: submittedApprovals.contains(question.id))
        if (state == .pending || state == .submitted) && question.responseDeadline <= Date().timeIntervalSince1970 * 1000 {
            return .expired
        }
        return state
    }

    func status(_ approval: Approval) -> DecisionStatus {
        approval.status(in: matrix.rooms[approval.roomID]?.messages ?? [], user: session?.userID ?? "",
                        submitted: submittedApprovals.contains(approval.id))
    }

    var questions: [QuestionRequest] {
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        return rooms.filter { !$0.encrypted }.flatMap { room in
            room.messages.filter { agents.contains($0.sender) }.flatMap { QuestionRequest.parse($0, roomID: room.id) }
                .filter { canAnswer($0) && status($0) == .pending }
        }
    }

    var approvals: [Approval] {
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        return rooms.filter { canPost($0.id) }.flatMap { room in
            room.messages.compactMap { message -> Approval? in
                guard message.sender != session?.userID, agents.contains(message.sender),
                      let approval = Approval(message: message, roomID: room.id),
                      status(approval) == .pending else { return nil }
                return approval
            }
        }
    }

    func login(matrix rawMatrix: String, controller rawController: String, username: String, password: String,
               expectedFingerprint: String? = nil,
               confirmTrust: @MainActor (LocalTrustPrompt) async -> Bool = { _ in false }) async -> Bool {
        guard session == nil, !authenticating else { return false }
        authenticating = true; error = nil; loginIssue = nil
        defer { authenticating = false }
        do {
            let matrix = try ServerAddress(rawMatrix), controller = try ServerAddress(rawController)
            for target in matrix == controller ? [matrix] : [matrix,controller] {
                if let prompt = try await LocalServerTrust.check(target.base, expectedFingerprint: target == matrix ? expectedFingerprint : nil) {
                    guard await confirmTrust(prompt), !Task.isCancelled else { return false }
                    try LocalServerTrust.accept(prompt)
                }
            }
            try Task.checkCancellation()
            let s = try await api.loginHuman(matrix: matrix, controller: controller,
                                             username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            do { try vault.save(s) }
            catch { try? await api.logout(s); self.error = error.localizedDescription; return false }
            if let previous = expiredSession, previous.userID != s.userID || previous.controller != s.controller || previous.matrix != s.matrix {
                knownAssistantRooms = []; topics = [:]
                drafts = [:]
                restorePath = []
                selectedTab = 3
                workspace = 0
                expiredSession = nil
            }
            startHomeSession(s)
            session = s
            return true
        } catch { loginIssue = LoginIssue(error,matrix:rawMatrix,controller:rawController); return false }
    }

    func connectDashboard(password: String) async throws {
        guard let original = session else { throw APIError.invalidResponse }
        let linked = try await api.connectDashboard(original, password: password)
        guard session?.id == original.id, session?.dashboardID == original.dashboardID, !Task.isCancelled else {
            await api.logoutDashboard(linked)
            throw CancellationError()
        }
        do { try vault.save(linked) }
        catch { await api.logoutDashboard(linked); throw error }
        session = linked
        avatarLibrary = nil
        avatarImages.removeAllObjects()
        await api.logoutDashboard(original)
    }

    func logout() async {
        guard let s = session else { return }
        do { try vault.clear() }
        catch { self.error = error.localizedDescription; return }
        reset()
        knownAssistantRooms = []; topics = [:]
        expiredSession = nil
        drafts = [:]
        restorePath = []
        selectedTab = 3
        workspace = 0
        do { try await api.logout(s) }
        catch { self.error = "本地登录已清除，服务器注销未完成：\(error.localizedDescription)" }
    }

    private func reset() {
        cancelHistoryWrites()
        if let session {
            messageCache?.removeAccount(session.id)
            Task { await ChatMediaCache.shared.clear(session.id) }
        }
        refreshing = nil; refreshed = false; loading = false
        fileFolders = [:]; fileTeam = ""; artifacts = ArtifactSelection()
        board = TaskBoardFilter(); projects = []; boardError = nil; reversed = false
        avatarImages.removeAllObjects()
        thumbnails.removeAllObjects()
        #if os(iOS)
        artifactCovers.clear()
        #endif
        session = nil
        profile = nil
        profileAvatar = nil
        avatarLibrary = nil
        matrix = MatrixState()
        respondingToInvites = []; inviteErrors = [:]
        teams = []
        managers = []
        workers = []
        archived = []; readOnly = []; archiveError = nil; deletedRoom = nil
        taskIndex = []
        taskIndexComplete = false
        taskProgress = [:]
        conversationTasks = ConversationTasks()
        tasks = []
        attention = []
        for pending in sendingRooms.values { pending.request.cancel() }
        queues = [:]; pendingStops = [:]; releases = [:]; sendingRooms = [:]
        executionSnapshot = nil
        submittedApprovals = []; sendingDecisions = []
        path = []
        resourceErrors = []
        syncError = nil
        syncLimitedUntil = nil
        error = nil
    }

    private func expire(_ s: AccountSession) {
        guard session?.id == s.id else { return }
        if let current = session { Task { await api.logoutDashboard(current) } }
        try? vault.clear()
        expiredSession = (s.userID, s.matrix, s.controller)
        restorePath = path
        reset()
        error = "登录已过期，请重新登录。"
    }

    private func revokeRoomAccess(_ id: String) {
        discardHistory(id)
        clearQueue(id)
        drafts = drafts.filter { !$0.key.hasPrefix(id + "|") }
        if let index = path.firstIndex(where: { route in
            if case .room(let room) = route { return room.id == id }
            return false
        }) {
            path.removeSubrange(index...)
            error = "此会话已不可访问。"
        }
    }

    private func restore() {
        guard matrix.nextBatch != nil, refreshed, profile != nil, let previous = expiredSession else { return }
        expiredSession = nil
        defer { restorePath = [] }
        drafts = drafts.filter { key, _ in
            guard let room = key.split(separator:"|",maxSplits:1).first.map(String.init) else { return false }
            return matrix.rooms[room] != nil && allowsRoom(room)
        }
        guard session?.userID == previous.userID, path.isEmpty else { return }
        for item in restorePath {
            switch item {
            case .room(let room):
                guard matrix.rooms[room.id] != nil, allowsRoom(room.id) else { return }
                if room.target != nil || room.team != nil {
                    guard let current = assistantRooms.first(where: { $0.id == room.id }),
                          current.target == room.target, current.team == room.team else { return }
                }
            case .team(let id):
                guard let room = teams.first(where:{ $0.name == id })?.teamRoomID, matrix.rooms[room] != nil else { return }
            case .task(let id), .taskSection(let id,_):
                guard tasks.contains(where: { $0.id == id }) else { return }
            case .voiceArtifacts(let id):
                if let id, !tasks.contains(where:{ $0.id == id }) { return }
            case .voiceInbox: break
            }
            path.append(item)
        }
    }

    var initialConnectionError: String? {
        guard profile == nil || matrix.nextBatch == nil, syncLimitedUntil == nil else { return nil }
        return syncError ?? (profile == nil ? resourceErrors.first : nil)
    }

    func retryConnection() async {
        guard syncLimitedUntil == nil else { return }
        if syncError != nil { syncRetry = UUID() }
        if profile == nil || !resourceErrors.isEmpty { await refresh() }
    }

    private func cancelHistoryWrites() {
        for task in pendingHistory.values { task.cancel() }
        pendingHistory.removeAll()
    }

    private func discardHistory(_ id:String) {
        matrix.rooms[id]?.pendingHistory = nil
        pendingHistory.removeValue(forKey:id)?.cancel()
        if let session { messageCache?.remove(id,account:session.id) }
    }

    private func saveHistory(_ id:String) {
        pendingHistory.removeValue(forKey:id)?.cancel()
        guard let session, let messageCache, allowsRoom(id), !readOnly.contains(id), var room = matrix.rooms[id] else { return }
        if room.messages.count > ChatRoom.cacheLimit, !path.contains(where:{ route in
            if case .room(let destination) = route { return destination.id == id }
            return false
        }) {
            room.trimHistory()
            matrix.rooms[id] = room
        }
        messageCache.save(room,account:session.id)
    }

    private func scheduleHistory(_ id:String) {
        guard messageCache != nil, pendingHistory[id] == nil else { return }
        pendingHistory[id] = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(1)) } catch { return }
            self?.saveHistory(id)
        }
    }

    func clearMessageCache() async throws {
        cancelHistoryWrites()
        executionSnapshot = nil
        matrix = MatrixState()
        syncRetry = UUID()
        try await ChatMediaCache.shared.clearAll()
        try await messageCache?.clear()
    }

    func syncContinuously(_ s: AccountSession) async {
        let generation = syncRetry
        var delay = 1
        while !Task.isCancelled && session?.id == s.id {
            do {
                if let until = syncLimitedUntil {
                    if until > Date() {
                        try await Task.sleep(for:.seconds(until.timeIntervalSinceNow))
                        continue
                    }
                    syncLimitedUntil = nil
                }
                let since = matrix.nextBatch
                let response = try await api.syncUpdates(s, since: since, wait: syncError == nil)
                guard !Task.isCancelled, session?.id == s.id, syncRetry == generation else { return }
                let joined = response.rooms?.join ?? [:]
                var histories = since == nil ? await messageCache?.read(account:s.id,joined:Set(joined.keys)) ?? [:] : [:]
                if since != nil {
                    for (id, update) in joined where update.timeline?.limited == true {
                        guard let room = matrix.rooms[id] else { continue }
                        histories[id] = room.pendingHistory ?? room.cachedHistory()
                    }
                }
                guard !Task.isCancelled, session?.id == s.id, syncRetry == generation else { return }
                matrix.apply(response,userID:s.userID)
                if response.avatarChanged(for:s.userID, current:profileAvatar) { avatarRevision = UUID() }
                for (id,update) in joined {
                    guard allowsRoom(id), !readOnly.contains(id), matrix.rooms[id]?.encrypted == false else {
                        discardHistory(id)
                        continue
                    }
                    if let history = histories[id] {
                        matrix.rooms[id]?.restoreHistory(history, timeline:update.timeline?.events ?? [])
                        matrix.rooms[id]?.trimHistory()
                    }
                    if update.timeline?.events?.isEmpty == false { scheduleHistory(id) }
                }
                if sending || !drafts.isEmpty || !queues.isEmpty {
                    for (room, joined) in response.rooms?.join ?? [:] {
                        if let events = joined.timeline?.events { reconcileDeliveries(in:room, events:events) }
                    }
                }
                if !inviteErrors.isEmpty { inviteErrors = inviteErrors.filter { matrix.invites[$0.key] != nil } }
                for room in response.rooms?.leave?.keys.map({ $0 }) ?? [] {
                    discardHistory(room)
                    if readOnly.contains(room) { clearQueue(room) }
                    else { revokeRoomAccess(room) }
                }
                for room in Array(pendingStops.keys) {
                    let current = Set(active(room).map(\.id))
                    pendingStops[room] = pendingStops[room]?.filter { current.contains($0.key) }
                    if pendingStops[room]?.isEmpty == true { pendingStops[room] = nil }
                }
                for room in queues.keys { checkQueue(in:room) }
                delay = 1
                syncError = nil
                restore()
            } catch {
                guard !Task.isCancelled, session?.id == s.id else { return }
                if let limit = error as? APIClient.RateLimit {
                    syncLimitedUntil = Date().addingTimeInterval(Double(limit.seconds))
                    syncError = "同步请求过于频繁。"
                    continue
                }
                syncError = connectionMessage(error)
                if (error as? APIError)?.isUnauthorized == true { expire(s); return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(30, delay * 2)
            }
        }
    }

    func refreshContinuously(_ s: AccountSession) async {
        while !Task.isCancelled && session?.id == s.id {
            await refresh()
            if case .room(let active) = path.last, let parent = topicParent(active), !active.newTopic {
                await loadTopics(parent)
            }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
    }

    func refresh() async {
        guard let s = session, refreshing == nil else { return }
        refreshing = s.id; loading = true
        defer { if refreshing == s.id { refreshing = nil; loading = false } }
        var failures: [String] = []
        do {
            let value = try await api.me(s)
            guard session?.id == s.id, !Task.isCancelled else { return }
            if profile != value { profile = value }
        } catch {
            if (error as? APIError)?.isUnauthorized == true { expire(s); return }
            failures.append("账号：\(connectionMessage(error))")
        }
        guard session?.id == s.id, !Task.isCancelled else { return }
        if profile?.permissionLevel != 1 && !managers.isEmpty { managers = [] }
        do {
            let value = try await api.teams(s)
            guard session?.id == s.id, !Task.isCancelled else { return }
            if teams != (value.teams ?? []) { teams = value.teams ?? [] }
        } catch {
            guard session?.id == s.id, !Task.isCancelled else { return }
            if case APIError.http(403,_) = error { teams = [] }
            failures.append("团队：\(error.localizedDescription)")
        }
        if profile?.permissionLevel == 1 {
            do {
                let value = try await api.managers(s)
                guard session?.id == s.id, !Task.isCancelled else { return }
                if managers != (value.managers ?? []) { managers = value.managers ?? [] }
            } catch {
                guard session?.id == s.id, !Task.isCancelled else { return }
                if case APIError.http(403,_) = error { managers = [] }
                failures.append("Manager：\(error.localizedDescription)")
            }
        }
        do {
            let value = try await api.workers(s)
            guard session?.id == s.id, !Task.isCancelled else { return }
            if workers != (value.workers ?? []) { workers = value.workers ?? [] }
        } catch { failures.append("助手：\(error.localizedDescription)") }
        var boardFailure: String?
        var workflows = [Workflow]()
        var cachedWorkflowIDs = Set<String>()
        func boardMessage(_ error: Error) -> String {
            if case APIError.http(403,_) = error { return "没有查看任务的权限" }
            return "任务加载失败，请刷新重试"
        }
        do {
            let index = try await api.tasks(s)
            guard session?.id == s.id, !Task.isCancelled else { return }
            let records = index.tasks ?? []
            let complete = index.complete == true
            if records != taskIndex || complete != taskIndexComplete {
                taskIndex = records
                taskIndexComplete = complete
                taskProgress = TaskProgress.index(records,complete:complete)
                let merged = TaskRecord.merge(records,workflow:tasks.filter { !$0.projectID.isEmpty })
                if tasks != merged { tasks = merged }
            }
            if index.complete == false {
                boardFailure = "部分项目的任务尚未加载"
                failures.append("部分项目的任务尚未加载")
            }
        } catch {
            guard session?.id == s.id, !Task.isCancelled else { return }
            boardFailure = boardMessage(error)
            if case APIError.http(403,_) = error {
                taskIndex = []; taskProgress = [:]; taskIndexComplete = false; tasks = []
            }
            failures.append("任务列表：\(error.localizedDescription)")
        }
        do {
            let projects = try await api.projects(s).projects ?? []
            var nextTasks: [BoardTask] = []
            var nextAttention: [WorkItem] = []
            for project in projects {
                do {
                    let workflow = try await api.workflow(s, project: project)
                    workflows.append(workflow)
                    nextTasks += workflow.boardTasks
                } catch {
                    boardFailure = boardMessage(error)
                    if TaskBoardFilter.mayUseCachedWorkflow(after:error) {
                        let cached = tasks.filter { $0.projectID == project.project_id && $0.teamID == project.team_id }
                        cachedWorkflowIDs.formUnion(cached.map(\.id))
                        nextTasks += cached
                    }
                    failures.append("任务 \(project.title)：\(error.localizedDescription)")
                }
                do {
                    let response = try await api.attention(s, project: project)
                    nextAttention += (response.items ?? []).filter { !$0.resolved }.map { WorkItem(project: project, item: $0) }
                } catch { failures.append("待办 \(project.title)：\(error.localizedDescription)") }
                guard session?.id == s.id, !Task.isCancelled else { return }
            }
            guard session?.id == s.id, !Task.isCancelled else { return }
            if self.projects != projects { self.projects = projects }
            let merged = TaskRecord.merge(taskIndex,workflow:nextTasks)
            if tasks != merged { tasks = merged }
            attention = nextAttention
        } catch {
            guard session?.id == s.id, !Task.isCancelled else { return }
            boardFailure = boardMessage(error)
            if case APIError.http(403,_) = error {
                projects = []; attention = []; tasks = TaskRecord.merge(taskIndex,workflow:[])
            } else if TaskBoardFilter.mayUseCachedWorkflow(after:error) {
                cachedWorkflowIDs = Set(tasks.filter { !$0.projectID.isEmpty }.map(\.id))
            }
            failures.append("任务：\(error.localizedDescription)")
        }
        guard session?.id == s.id, !Task.isCancelled else { return }
        boardError = boardFailure
        do {
            let rooms = try await api.archived(s)
            guard session?.id == s.id, !Task.isCancelled else { return }
            archiveError = nil
            archived = rooms
            for room in rooms where !readOnly.contains(room.id) { discardHistory(room.id) }
            let archivedIDs = Set(rooms.map(\.id))
            if readOnly != archivedIDs { readOnly = archivedIDs }
        } catch {
            guard session?.id == s.id, !Task.isCancelled else { return }
            archiveError = error.localizedDescription
            failures.append("归档：\(error.localizedDescription)")
        }
        var updatedTasks = conversationTasks
        updatedTasks.update(tasks:tasks,records:taskIndex,workflows:workflows,archived:readOnly,
                                 complete:boardFailure == nil && archiveError == nil,cachedWorkflowIDs:cachedWorkflowIDs)
        if updatedTasks != conversationTasks { conversationTasks = updatedTasks }
        resourceErrors = failures
        for id in matrix.rooms.keys where !allowsRoom(id) { revokeRoomAccess(id) }
        refreshed = true
        restore()
    }

    func openArchive(_ room: ArchivedRoomList.Room) async {
        guard let s = session else { return }
        do {
            let page = try await api.archivedHistory(s, room: room.id)
            guard session?.id == s.id, readOnly.contains(room.id) else { return }
            var history = matrix.rooms[room.id] ?? ChatRoom(id: room.id, name: room.name)
            history.ingest((page.chunk ?? []).filter { $0.state_key == nil })
            history.previousBatch = page.end
            matrix.rooms[room.id] = history
            openRoom(room.id,name:tasks.first { $0.roomID == room.id }?.title ?? room.name)
        } catch { self.error = error.localizedDescription }
    }

    func mutate(_ room: String, name: String, action: RoomAction) async throws {
        guard let s = session else { return }
        try await api.changeArchive(s, room: room, action: action)
        guard session?.id == s.id else { return }
        if action != .unarchive { discardHistory(room) }
        if action == .archive { readOnly.insert(room) }
        else { readOnly.remove(room); archived.removeAll { $0.id == room } }
        if action == .delete {
            deletedRoom = name
            matrix.rooms.removeValue(forKey: room)
            for task in tasks where task.roomID == room { taskProgress[task.id] = nil }
            tasks.removeAll { $0.roomID == room }
            taskIndex.removeAll { $0.room_id == room || $0.room_id == "room:" + room }
            clearQueue(room)
            drafts = drafts.filter { !$0.key.hasPrefix(room + "|") }
            path = []
        }
        await refresh()
    }

    func openRoom(_ id: String, name: String? = nil, event: String? = nil, mention: Bool = false) {
        guard let room = matrix.rooms[id] else { error = "尚未加入此房间。"; return }
        guard allowsRoom(id) else { error = "当前账号无权访问此助手会话。"; return }
        var destination = assistantRooms.first { $0.id == id } ?? RoomDestination(id: id, name: name ?? room.name, target: nil)
        if let parent = assistantRooms.first(where:{ topics[$0.id]?.contains(where:{ $0.roomId == id }) == true }),
           let topic = topics[parent.id]?.first(where:{ $0.roomId == id }) {
            destination = RoomDestination(id:id,name:topic.title,target:parent.target,team:parent.team,parentID:parent.id)
        }
        destination.event = event
        destination.mention = mention
        path.append(.room(destination))
    }

    func respondToInvite(_ id: String, accept: Bool) async {
        guard let s = session, let name = matrix.invites[id], matrix.rooms[id] == nil,
              respondingToInvites.insert(id).inserted else { return }
        let sender = matrix.inviters[id]
        inviteErrors[id] = nil
        defer { if session?.id == s.id { respondingToInvites.remove(id) } }
        do {
            if accept {
                try await api.join(s,room:id)
                guard session?.id == s.id, matrix.rooms[id] != nil || matrix.invites[id] != nil else { return }
                matrix.rooms[id] = matrix.rooms[id] ?? ChatRoom(id:id,name:name)
                openRoom(id,name:name)
            } else {
                // Matrix rejects an invitation with /leave. Check for acceptance on another device first.
                let joined = try await api.joinedRooms(s)
                guard session?.id == s.id, matrix.invites[id] != nil, matrix.rooms[id] == nil,
                      matrix.inviters[id] == sender else { return }
                if joined.contains(id) {
                    syncRetry = UUID()
                } else {
                    try await api.rejectInvite(s,room:id)
                    guard session?.id == s.id, matrix.inviters[id] == sender else { return }
                }
            }
            matrix.invites[id] = nil
            matrix.inviters[id] = nil
        } catch {
            guard session?.id == s.id, matrix.invites[id] != nil, matrix.inviters[id] == sender else { return }
            if (error as? APIError)?.isUnauthorized == true { expire(s); return }
            inviteErrors[id] = connectionMessage(error)
        }
    }

    private struct RoomAccessChanged: LocalizedError {
        var errorDescription: String? { "房间权限已变化，请重试。" }
    }

    func loadRoom(_ id: String) async throws {
        guard let s = session else { return }
        // Never replace a concurrent membership or power change from /sync with an older /state.
        for _ in 0..<2 {
            let revision = matrix.rooms[id]?.accessRevision
            let state = try await api.roomState(s, room:id)
            guard session?.id == s.id else { return }
            try Task.checkCancellation()
            guard var room = matrix.rooms[id] else { throw APIError.http(403,"房间不可用") }
            guard room.accessRevision == revision else { continue }
            room.ingestRoomState(state)
            matrix.rooms[id] = room
            return
        }
        throw RoomAccessChanged()
    }

    func recoverEdits(_ id: String) async throws {
        guard let s = session, let room = matrix.rooms[id], !room.encrypted, !readOnly.contains(id) else { return }
        var originals = [MatrixEvent]()
        for root in room.missingEditRoots {
            try Task.checkCancellation()
            guard session?.id == s.id, matrix.rooms[id] != nil else { return }
            do { originals.append(try await api.originalMessage(s,room:id,event:root)) }
            catch APIError.http(403, _), APIError.http(404, _), APIError.invalidResponse { continue }
        }
        guard !Task.isCancelled, session?.id == s.id, matrix.rooms[id]?.encrypted == false,
              !readOnly.contains(id), !originals.isEmpty else { return }
        matrix.rooms[id]?.restoreOriginals(originals)
        scheduleHistory(id)
    }

    enum ReadPosition: Equatable {
        case latest, divider(String), unmarked(String), unavailable

        var target: String? {
            switch self {
            case .divider(let id), .unmarked(let id): id
            default: nil
            }
        }
    }

    func readPosition(for destination: RoomDestination) async throws -> ReadPosition {
        let id = destination.id
        guard destination.event == nil, !destination.mention, let sessionID = session?.id else { return .latest }
        var seen = Set<String>()
        while session?.id == sessionID, let room = matrix.rooms[id] {
            try Task.checkCancellation()
            guard !room.encrypted, !readOnly.contains(id), !tasks.contains(where:{ $0.roomID == id }),
                  allowsRoom(id) else { return .latest }
            let agents = Set(allAssistants.compactMap(\.matrixUserID))
            if let marker = room.fullyRead, !marker.isEmpty {
                if let event = room.events[marker], event.replacementID.map({ room.events[$0] != nil }) ?? true {
                    if let first = room.firstUnreadRow(agents:agents) { return .divider(first) }
                    if marker == room.latestEventID || (room.unread == 0 && room.highlights == 0) { return .latest }
                    // Streaming edits and tool results can update a row above or at the marker.
                    // Scroll to the affected row without inventing an unread boundary.
                    let updated = Set(room.messages.lazy.filter { $0.updatedAt > event.timestamp }.map(\.id))
                    if let row = room.conversation(agents:agents).first(where:{ !$0.eventIDs.isDisjoint(with:updated) }) {
                        return .unmarked(row.id)
                    }
                    return .unavailable
                }
            } else {
                // A notification count is not a row index. Stop at the first page with visible content.
                guard room.unread > 0 || room.highlights > 0 else { return .latest }
                if let first = room.conversation(agents:agents).first { return .unmarked(first.id) }
            }
            guard let cursor = room.previousBatch, seen.insert(cursor).inserted else { return .unavailable }
            try await olderMessages(id)
        }
        throw CancellationError()
    }

    private func searchSession(_ id: String) throws -> AccountSession {
        guard let session, allowsRoom(id), matrix.rooms[id]?.encrypted == false,
              !readOnly.contains(id) else { throw APIError.http(403,"无法检索此会话。") }
        return session
    }

    func searchSupplements(_ id: String, from: String) async throws -> (events:[MatrixEvent],next:String?) {
        let s = try searchSession(id)
        let page = try await api.searchSupplements(s,room:id,from:from)
        guard try searchSession(id).id == s.id else { throw CancellationError() }
        return page
    }

    func searchMessages(_ id: String, term: String, next: String?, previous: [MatrixEvent]) async throws
        -> (events:[MatrixEvent],next:String?) {
        let s = try searchSession(id)
        guard let room = matrix.rooms[id] else { throw CancellationError() }
        let page = try await api.searchMessages(s,room:id,term:term,next:next)
        var combined = previous + page.events
        var hits = ChatRoom(id:id)
        hits.ingest(combined)
        for root in hits.missingEditRoots where room.events[root] == nil && !room.wasRedacted(root) {
            try Task.checkCancellation()
            guard try searchSession(id).id == s.id else { throw CancellationError() }
            do { combined.append(try await api.originalMessage(s,room:id,event:root)) }
            catch APIError.http(403,_), APIError.http(404,_), APIError.invalidResponse { continue }
        }
        guard try searchSession(id).id == s.id else { throw CancellationError() }
        return (combined,page.next)
    }

    // Open the live room first. Repair only this room, stopping as soon as a
    // contiguous page reaches the cache, the window fills or the server ends.
    func reconnectHistory(_ id: String) async throws {
        guard let account = session?.id else { return }
        var seen = Set<String>()
        while session?.id == account, !readOnly.contains(id), allowsRoom(id),
              let room = matrix.rooms[id], !room.encrypted, room.pendingHistory != nil,
              let cursor = room.previousBatch, seen.insert(cursor).inserted {
            try await olderMessages(id)
        }
    }

    func loadTaskContext(_ id: String) async throws {
        guard matrix.rooms[id]?.pendingHistory == nil,
              tasks.contains(where:{ $0.roomID == id }), !readOnly.contains(id) else { return }
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        try await olderMessages(id, while: { room in
            !self.readOnly.contains(id) && room.conversation(agents:agents).allSatisfy {
                $0.process != nil || $0.message.execution != nil
            }
        })
    }

    func loadEarlierRows(_ id: String, before first: String?, thread: String?, assistant:Bool = false,
                         cache:TimelineCache? = nil, manager:ManagerChatContext? = nil) async throws {
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        guard let account = session?.id, let initial = matrix.rooms[id] else { return }
        let request = HistoryRequest(first:first,agents:agents,thread:thread,assistant:assistant,initialCursor:initial.previousBatch)
        var seen = Set<String>()
        while session?.id == account, let cursor = matrix.rooms[id]?.previousBatch, seen.insert(cursor).inserted {
            try Task.checkCancellation()
            var complete = false
            try await olderMessages(id,history:request,cache:cache,pageComplete: { room, rows in
                let hidden = manager?.inputs(in:rows.map(\.message),events:room.events).hidden ?? []
                let earlier = rows.prefix { row in
                    guard let first else { return true }
                    return row.id != first && !row.eventIDs.contains(first)
                }
                let readable = earlier.lazy.filter { row in
                    initial.events[row.message.id] == nil && !hidden.contains(row.message.id)
                        && row.message.readableHistoryItem
                }
                complete = readable.prefix(ChatMessage.historyPageTarget).count == ChatMessage.historyPageTarget
                return complete
            })
            if complete { return }
            await Task.yield()
        }
    }

    struct HistoryRequest: Sendable {
        let first:String?
        let agents:Set<String>
        let thread:String?
        let assistant:Bool
        var initialCursor:String? = nil

        // Run the fold outside the main actor. Tool edits can change a row ID
        // while the same answer remains on screen.
        nonisolated func prepare(_ base:ChatRoom, events:[MatrixEvent], cursor:String?, start:String) async -> (ChatRoom,[ConversationRow]) {
            var room = base
            room.prepend(events,end:cursor,from:start)
            return (room,room.conversation(agents:agents,thread:thread,combineSupplements:assistant))
        }
    }

    func olderMessages(_ id: String, until target: String? = nil, history:HistoryRequest? = nil, cache:TimelineCache? = nil,
                       pageComplete: ((ChatRoom,[ConversationRow]) -> Bool)? = nil,
                       while needsMore: ((ChatRoom) -> Bool)? = nil) async throws {
        guard let s = session, let start = matrix.rooms[id]?.previousBatch else { return }
        var cursor: String? = start
        var seen = Set<String>()
        var events = [MatrixEvent]()
        var prepared:(revision:UUID,room:ChatRoom,rows:[ConversationRow])?
        // Publish a jump once, merging into the latest sync state. Keep progress on a retryable failure.
        defer {
            if cursor != start, !Task.isCancelled, session?.id == s.id, allowsRoom(id),
               matrix.rooms[id]?.previousBatch == start, matrix.rooms[id]?.encrypted == false {
                if let prepared, let history,
                   matrix.rooms[id]?.applyPreparedHistory(prepared.room,revision:prepared.revision,from:start) == true {
                    cache?.prime(prepared.rows,in:prepared.room,agents:history.agents,thread:history.thread,assistant:history.assistant)
                } else {
                    matrix.rooms[id]?.prepend(events,end:cursor,from:start)
                }
                scheduleHistory(id)
            }
        }
        while let from = cursor {
            try Task.checkCancellation()
            guard session?.id == s.id, allowsRoom(id), matrix.rooms[id]?.previousBatch == start,
                  matrix.rooms[id]?.encrypted == false else { return }
            if let needsMore {
                guard seen.count < 8, var combined = matrix.rooms[id] else { return }
                if !events.isEmpty { combined.prepend(events,end:cursor,from:start) }
                guard needsMore(combined) else { return }
            }
            if let target, matrix.rooms[id]?.events[target] != nil { return }
            seen.insert(from)
            let page = try await api.messages(s,room:id,from:from,limit:history.map { $0.initialCursor != from } == true ? 200 : 50)
            let chunk = page.chunk ?? []
            events += chunk
            cursor = chunk.isEmpty || page.end.map(seen.contains) == true ? nil : page.end
            if needsMore != nil { continue }
            if let history {
                prepared = nil
                guard !chunk.isEmpty, let base = matrix.rooms[id], base.previousBatch == start else { return }
                let (room,rows) = await history.prepare(base,events:events,cursor:cursor,start:start)
                if let revision = base.messageRevision, base.pendingHistory == nil,
                   events.allSatisfy({ $0.state_key != nil || ["m.room.message","com.agentteams.group_control","m.reaction"].contains($0.type) }) {
                    prepared = (revision,room,rows)
                }
                if pageComplete?(room, rows) == true || room.previousBatch != cursor || seen.count >= 8 { return }
                continue
            }
            guard let target, !chunk.contains(where:{ $0.event_id == target && $0.state_key == nil }) else { return }
        }
    }

    private func latest(_ id: String) -> [Execution] {
        guard let session, allowsRoom(id), !readOnly.contains(id), let room = matrix.rooms[id], !room.encrypted else { return [] }
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        // The composer and multiple visible rows ask for the same runs during a layout pass.
        // Membership and the agent directory can change independently of the message revision.
        if let snapshot = executionSnapshot, snapshot.room == id, snapshot.revision == room.messageRevision,
           snapshot.user == session.userID, snapshot.agents == agents,
           snapshot.members.count == room.members.count, snapshot.members.isSuperset(of:room.members.keys) {
            return snapshot.runs
        }
        let runs = room.latestExecutions(user:session.userID,agents:agents)
        if let revision = room.messageRevision {
            executionSnapshot = (id,revision,session.userID,Set(room.members.keys),agents,runs)
        }
        return runs
    }

    func active(_ id: String) -> [Execution] {
        latest(id).filter { $0.status == "running" || $0.status == "stopping" }
    }

    func stopRequest(_ run: Execution, room: String) -> ChatRoom.StopRequest {
        guard let user = session?.userID, let chat = matrix.rooms[room] else { return .none }
        return chat.stopRequest(run,user:user,pendingID:pendingStops[room]?[run.id])
    }

    func stopping(_ run: Execution, room: String) -> Bool {
        stopRequest(run,room:room) == .waiting
    }

    private func clearQueue(_ room: String) {
        queues[room] = nil
        releases[room] = nil
        pendingStops[room] = nil
    }

    func removeQueued(_ item: QueuedMessage, room: String) {
        guard !sending(in:room) else { return }
        let wasFirst = queues[room]?.first?.id == item.id
        queues[room]?.removeAll { $0.id == item.id }
        if queues[room]?.isEmpty == true { queues[room] = nil }
        else if wasFirst { checkQueue(in:room) }
    }

    func checkQueue(in room: String) {
        guard let id = session?.id, let first = queues[room]?.first else { return }
        // A sync may contain the next completion while this room still awaits its HTTP response.
        if sending(in:room) {
            sendingRooms[room]?.recheckQueue = true
            return
        }
        Task {
            guard session?.id == id else { return }
            await sendQueued(first,room:room,automatic:true)
        }
    }

    func canQueue(_ run: Execution, room: String) -> Bool {
        guard let s = session, allowsRoom(room), !readOnly.contains(room), let chat = matrix.rooms[room] else { return false }
        let peer = assistantRooms.first { $0.id == room }?.target
        return chat.canQueue(run,user:s.userID,assistant:peer)
    }

    func sendQueued(_ selected: QueuedMessage, room: String, automatic: Bool = false) async {
        guard let s = session, !sending(in:room), let chat = matrix.rooms[room],
              let item = queues[room]?.first(where:{ $0.id == selected.id }) else { return }
        guard !automatic || item.id == queues[room]?.first?.id else { return }
        guard let run = latest(room).first(where:{ $0.agent == item.waitingFor.agent }),
              canQueue(run,room:room) else {
            if !automatic { error = "无法确认当前执行状态，请稍后重试。" }
            return
        }
        if automatic, ["stopped","failed","unavailable"].contains(run.status) {
            // A later successful request must not release messages from this interruption.
            if var queue = queues[room] {
                for index in queue.indices where queue[index].waitingFor.agent == run.agent {
                    queue[index].manualOnly = true
                }
                queues[room] = queue
            }
            return
        }
        guard !stopping(run,room:room), !automatic || (!item.failed && !item.manualOnly) else { return }
        let route: SendRoute = run.status == "running" ? .supplement(run) : .message
        if let previous = item.failedRoute, previous != route {
            deliveryFailure("原执行目标已变化，未重发排队消息。",room:room,transaction:item.id)
            return
        }
        let peer = assistantRooms.first { $0.id == room }?.target
        let fresh = releases[room,default:QueueRelease()].consume(run,waitingFor:item.waitingFor,
                                                                  room:chat,user:s.userID,assistant:peer)
        guard !automatic || fresh else { return }
        guard chat.canPostMessage(user:s.userID) else {
            if let index = queues[room]?.firstIndex(where:{ $0.id == item.id }) {
                queues[room]?[index].failedRoute = route
                queues[room]?[index].deliveryError = "当前账号没有发言权限。"
            }
            return
        }
        let sent: Bool
        switch route {
        case .supplement(let target, _):
            guard target.steer && (item.extra["url"] == nil || target.media) else {
                error = "当前执行不支持这条补充。"
                return
            }
            sent = await control(target,room:room,stop:false,text:item.text,transaction:item.id,extra:item.extra)
        case .message:
            var extra = item.extra
            if item.mention == nil, extra["m.mentions"] == nil, !run.group,
               let recipient = chat.workerRecipient(user:s.userID,directory:workers.map { ($0.roomID,$0.matrixUserID) }),
               recipient == run.agent {
                extra["m.mentions"] = .object(["user_ids":.array([.string(recipient)])])
            }
            sent = await send(room:room,text:item.text,target:item.mention,transactionID:item.id,extra:extra)
        }
        guard session?.id == s.id, let index = queues[room]?.firstIndex(where: { $0.id == item.id }) else { return }
        if sent { removeQueued(item,room:room) }
        else { queues[room]?[index].failedRoute = route }
    }

    // The server may commit a PUT even if its response never reaches this device.
    private func submit(_ s: AccountSession, room: String, transaction: String, group: Bool,
                        text: String, content: [String:JSONValue],
                        operation: @escaping @MainActor (String) async throws -> Void) async -> Bool {
        let request = Task {
            try Task.checkCancellation()
            var body = text
            if (content["msgtype"] ?? .string("m.text")) == .string("m.text"),
               content["com.agentteams.answer"] == nil, let id = content.explicitReply,
               let chat = matrix.rooms[room], let prefix = chat.events[id]?.reminderPrefix(in:room,recipient:s.userID),
               !chat.wasRedacted(id) {
                let controlsRun = group || content["com.agentteams.control"] != nil
                let runs = controlsRun ? active(room) : []
                let verified = await api.reminderPrefix(s,room:room,event:id)
                try Task.checkCancellation()
                guard let current = matrix.rooms[room], current.accessRevision == chat.accessRevision,
                      !controlsRun || runs == active(room) else {
                    throw RoomAccessChanged()
                }
                if prefix == verified, !current.wasRedacted(id) { body = prefix + text }
            }
            guard session?.id == s.id, canPost(room,event:group ? "com.agentteams.group_control" : "m.room.message")
            else { throw RoomAccessChanged() }
            try await operation(body)
        }
        sendingRooms[room] = PendingSend(transaction:transaction,group:group,request:request)
        defer {
            if session?.id == s.id, sendingRooms.removeValue(forKey:room)?.recheckQueue == true {
                checkQueue(in:room)
            }
        }
        do {
            try await withTaskCancellationHandler {
                try await request.value
            } onCancel: { request.cancel() }
            return session?.id == s.id
        } catch {
            guard session?.id == s.id else { return false }
            if sendingRooms[room]?.confirmed == true || matrix.rooms[room]?.events.values.contains(where: {
                $0.confirmsSend(transaction,in:room,sender:s.userID,group:group)
            }) == true { return true }
            if let key = drafts.first(where: { $0.key.hasPrefix(room + "|") && $0.value.transaction == transaction })?.key {
                drafts[key]?.deliveryError = connectionMessage(error)
            } else {
                deliveryFailure(connectionMessage(error),room:room,transaction:transaction)
            }
            return false
        }
    }

    func reconcileDeliveries(in room: String, events: [MatrixEvent]) {
        guard let user = session?.userID, !events.isEmpty else { return }
        if let pending = sendingRooms[room], events.contains(where: {
            $0.confirmsSend(pending.transaction,in:room,sender:user,group:pending.group)
        }) {
            sendingRooms[room]?.confirmed = true
            pending.request.cancel()
        }
        func delivered(_ transaction: String, _ route: SendRoute?) -> Bool {
            guard let route else { return false }
            let group: Bool
            switch route {
            case .message: group = false
            case .supplement(let run, _): group = run.group
            }
            return events.contains { $0.confirmsSend(transaction,in:room,sender:user,group:group) }
        }
        for (key, draft) in drafts where draft.failed && draft.failedQueue == nil && key.hasPrefix(room + "|") {
            if delivered(draft.transaction,draft.failedRoute) { drafts[key] = draft.restoredDraft }
        }
        for item in queues[room] ?? [] where delivered(item.id,item.failedRoute) {
            queues[room]?.removeAll { $0.id == item.id }
            if queues[room]?.isEmpty == true { queues[room] = nil }
        }
    }

    func stoppableTargets(_ draft: Draft, room: String) -> [Execution] {
        let targets = Set(draft.targets)
        guard canPost(room,event:"com.agentteams.group_control") else { return [] }
        return active(room).filter { $0.group && $0.stop && targets.contains($0.agent) && !stopping($0,room:room) }
    }

    func sendRoute(_ draft: Draft, room: String, selected: Execution?) -> SendRoute {
        guard draft.edit == nil, !draft.text.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("/") else { return .message }
        let runs: [Execution]
        if draft.targets.count > 1 {
            let current = active(room)
            runs = draft.targets.compactMap { id in current.first { $0.agent == id && $0.group } }
            guard runs.count == draft.targets.count else { return .message }
        } else if let selected {
            runs = [selected]
        } else { return .message }
        guard let first = runs.first,
              runs.allSatisfy({ $0.steer && !stopping($0,room:room) && (draft.attachment == nil || $0.media) })
        else { return .message }
        return .supplement(first,others:Array(runs.dropFirst()))
    }

    private func deliveryFailure(_ reason: String, room: String, transaction: String) {
        if let index = queues[room]?.firstIndex(where:{ $0.id == transaction }) {
            queues[room]?[index].deliveryError = reason
        } else { error = reason }
    }

    private func validDelivery(_ extra: [String:JSONValue], room: String, transaction: String) -> Bool {
        // A queued message can outlive the sender's access to a referenced workspace.
        if let payload = extra[TeamFile.contentKey] {
            let files = TeamFile.references(payload,teams:teams)
            guard !files.isEmpty, TeamFile.payload(files) == payload else {
                deliveryFailure("团队文件区已变更，未发送文件引用。",room:room,transaction:transaction)
                return false
            }
        }
        let ids = (extra["m.mentions"]?.object?["user_ids"]?.strings ?? []) +
            (extra["m.new_content"]?.object?["m.mentions"]?.object?["user_ids"]?.strings ?? [])
        guard ids.allSatisfy({ matrix.rooms[room]?.members[$0] != nil }) else {
            deliveryFailure("提及的成员已不在房间。",room:room,transaction:transaction)
            return false
        }
        return true
    }

    var humanIDs: Set<String> {
        var ids = Set(teams.compactMap { $0.admin?.matrixUserId })
        for team in teams {
            ids.formUnion((team.humanMembers ?? []).compactMap { $0.object?["matrixUserId"]?.string })
        }
        if let user = session?.userID { ids.insert(user) }
        return ids
    }

    func readAudience(_ room: ChatRoom, extra: [String:JSONValue]) -> JSONValue? {
        guard room.hasMemberState, let user = session?.userID, room.members[user] != nil,
              extra["m.relates_to"]?.object?["rel_type"] != .string("m.replace"),
              extra["com.agentteams.control"]?.object?["action"] != .string("stop") else { return nil }
        let agents = Set(allAssistants.compactMap(\.matrixUserID))
        let humans = humanIDs
        let members = room.members.keys.sorted().map { id -> JSONValue in
            let kind = agents.contains(id) ? "agent" : humans.contains(id) ? "human" : "member"
            return .object(["user_id":.string(id),"display_name":.string(room.members[id] ?? id),"kind":.string(kind)])
        }
        return .object(["version":.number(1),"members":.array(members)])
    }

    func control(_ run: Execution, room: String, stop: Bool, text: String, transaction: String,
                 extra: [String: JSONValue] = [:], others: [Execution] = []) async -> Bool {
        let targets = [run] + others
        let current = active(room)
        guard let s = session, !sending(in:room),
              others.isEmpty || (!stop && targets.allSatisfy(\.group) && Set(targets.map(\.agent)).count == targets.count),
              targets.allSatisfy({ current.contains($0) && !stopping($0,room:room) &&
                  (stop ? $0.stop : $0.steer && (extra["url"] == nil || $0.media)) })
        else { error = "执行状态已更新，请重新确认目标。"; return false }
        guard canPost(room,event:SendRoute.supplement(run).eventType) else {
            deliveryFailure("没有当前执行的控制权限。",room:room,transaction:transaction)
            return false
        }
        guard validDelivery(extra,room:room,transaction:transaction) else { return false }
        var requestID: String?
        var content = extra.merging(run.control(stop: stop, transaction: transaction)) { _, new in new }
        if run.group {
            if !others.isEmpty {
                content["targets"] = .array(targets.map { .object(["agent_id":.string($0.agent),"run_id":.string($0.run)]) })
            }
            if !stop, let chat = matrix.rooms[room] {
                content["com.agentteams.read_audience"] = readAudience(chat,extra:content)
            }
        } else if !stop {
            return await send(room:room,text:text,target:nil,transactionID:transaction,extra:content)
        }
        let sent = await submit(s,room:room,transaction:transaction,group:run.group,
                                text:text,content:content) { [api, content] body in
            if run.group {
                var content = content
                content["body"] = .string(body)
                requestID = try await api.sendGroupControl(s,room:room,transactionID:transaction,content:content)
            } else {
                requestID = try await api.send(s,room:room,body:body,transactionID:transaction,extra:content)
            }
        }
        guard sent, session?.id == s.id else { return false }
        // A sync echo may have confirmed the send before HTTP returned. In that case the room already has the request.
        if stop, let requestID, active(room).contains(run) { pendingStops[room, default: [:]][run.id] = requestID }
        return true
    }

    func send(room: String, text: String, target: String?, transactionID: String, extra: [String: JSONValue] = [:]) async -> Bool {
        guard let s = session, !sending(in:room), let current = matrix.rooms[room] else { return false }
        guard canPost(room) else {
            deliveryFailure("当前账号没有发言权限。",room:room,transaction:transactionID)
            return false
        }
        guard validDelivery(extra,room:room,transaction:transactionID) else { return false }
        if let target, current.members[target] == nil { error = "提及的成员已不在房间。"; return false }
        let body = target.map { "@\($0.dropFirst().split(separator: ":").first.map(String.init) ?? $0) \(text)" } ?? text
        var content = extra
        content["com.agentteams.read_audience"] = readAudience(current,extra:extra)
        return await submit(s,room:room,transaction:transactionID,group:false,
                            text:body,content:content) { [api, content] body in
            _ = try await api.send(s, room: room, body: body, transactionID: transactionID, mention: target, extra: content)
        }
    }

    func answer(_ question: QuestionRequest, selected: [String: Set<String>], custom: [String: String], transactionID: String) async -> Bool {
        guard let session, !sending(in:question.roomID) else { return false }
        guard questions.contains(question) else { error = "提问已更新或结束，请查看最新内容。"; return false }
        guard let (body, content) = question.response(selected:selected,custom:custom,actor:session.userID) else { return false }
        sendingDecisions.insert(question.id)
        defer { if self.session?.id == session.id { sendingDecisions.remove(question.id) } }
        let sent = await send(room: question.roomID, text: body, target: question.sender, transactionID: transactionID, extra: content)
        if sent { submittedApprovals.insert(question.id) }
        return sent
    }

    func answer(_ approval: Approval, approve: Bool, transactionID: String) async -> Bool {
        guard let s = session, !sending(in:approval.roomID) else { return false }
        guard approvals.contains(approval) else { error = "审批已更新或结束，请重新核对请求。"; return false }
        sendingDecisions.insert(approval.id)
        defer { if session?.id == s.id { sendingDecisions.remove(approval.id) } }
        if approval.taskID != nil {
            do {
                try await api.decideTask(s, approval: approval, allow: approve)
                guard session?.id == s.id else { return false }
                submittedApprovals.insert(approval.id)
                return true
            } catch {
                if session?.id == s.id { self.error = error.localizedDescription }
                return false
            }
        }
        let sent = await send(room: approval.roomID, text: approval.command(approve: approve), target: approval.sender,
                              transactionID: transactionID, extra: approval.answerContent(approve: approve, actor: s.userID))
        if sent { submittedApprovals.insert(approval.id) }
        return sent
    }

    func markRead(_ id: String, through event: String, mention: Bool = false) async throws {
        guard let s = session, allowsRoom(id), !readOnly.contains(id), let room = matrix.rooms[id],
              !room.encrypted, room.fullyRead != event else { return }
        let receipt: String
        if mention {
            guard room.unreadMentions(for:s.userID).contains(where:{ $0.latestID == event }),
                  let prior = room.receiptThrough(event) else { return }
            receipt = prior
        } else {
            guard room.latestEventID == event, let latest = room.receiptEventID else { return }
            receipt = latest
        }
        try await api.markRead(s,room:id,event:event,receipt:receipt)
        guard session?.id == s.id, var current = matrix.rooms[id],
              current.fullyRead == room.fullyRead || current.fullyRead == event else { return }
        if current.latestEventID == event {
            current.fullyRead = event
            current.unread = 0
            current.highlights = 0
        } else if mention, current.events[event] != nil {
            current.fullyRead = event
            current.highlights = current.unreadMentions(for:s.userID).count
        } else { return }
        matrix.rooms[id] = current
    }
}

enum Route: Hashable {
    case room(RoomDestination)
    case team(String)
    case task(String)
    case taskSection(String, VoiceTaskSection)
    case voiceArtifacts(String?)
    case voiceInbox(VoiceInboxFilter)

    var taskDetailsID: String? {
        switch self {
        case .task(let id), .taskSection(let id,_): id
        default: nil
        }
    }
}

enum SendRoute: Equatable {
    case message
    case supplement(Execution, others: [Execution] = [])

    var eventType: String {
        if case .supplement(let run,_) = self, run.group { return "com.agentteams.group_control" }
        return "m.room.message"
    }
}

struct QueuedMessage: Identifiable {
    let id: String
    let waitingFor: Execution
    let text: String
    let mention: String?
    let extra: [String: JSONValue]
    var failedRoute: SendRoute?
    var deliveryError: String?
    var manualOnly = false
    var failed: Bool { failedRoute != nil }
}

struct Draft {
    var references: [TeamFile] = []
    var attachment: Attachment?
    var text = "" {
        didSet { inlineMentions.removeAll { !ChatMention.contains($0.token,in:text) } }
    }
    var inlineMentions = [ChatMention]()
    var mention: String?
    var reply: String?
    var edit: String?
    var beforeEdit: (text:String, inline:[ChatMention], mention:String?, reply:String?)?
    var transaction = UUID().uuidString
    var failed = false
    var deliveryError: String?
    var failedRoute: SendRoute?
    var failedQueue: Execution?
    var reading: UUID?
    var uploadPercent: Int?
    var busy: Bool { reading != nil || uploadPercent != nil }

    var canBeginEditing: Bool {
        edit == nil && attachment == nil && references.isEmpty && !busy && !failed && failedRoute == nil
    }

    var restoredDraft: Draft? {
        guard let beforeEdit else { return nil }
        return Draft(text:beforeEdit.text,inlineMentions:beforeEdit.inline,mention:beforeEdit.mention,reply:beforeEdit.reply)
    }

    func changedTarget(_ route: SendRoute, selected: Execution?) -> Bool {
        if let failedQueue { return failedQueue != selected }
        return failedRoute.map { $0 != route } ?? false
    }

    mutating func edited() {
        transaction = UUID().uuidString
        failed = false
        deliveryError = nil
        failedRoute = nil
        failedQueue = nil
    }
}

struct RoomDestination: Identifiable, Hashable {
    let id: String
    let name: String
    let target: String?
    var team: String?
    var event: String?
    var mention = false
    var parentID: String? = nil
    var newTopic = false
}

extension AppStore {
    func topicScope(_ parent: RoomDestination) -> [String:String] {
        if let team = parent.team { return ["team":team] }
        return ["manager":managers.first(where: { $0.roomID == parent.id })?.name ?? "default"]
    }

    func loadTopics(_ parent: RoomDestination) async {
        guard let s = session, assistantRooms.contains(parent) else { return }
        let read = UUID()
        topicReads[parent.id] = read
        do {
            let page = try await api.request(AssistantDirectory.self, server:s.controller,
                path:["api","v1","assistant","conversations"],token:s.accessToken,query:topicScope(parent))
            guard session?.id == s.id, topicReads[parent.id] == read, assistantRooms.contains(parent),
                  page.mainRoomId == parent.id, page.topics.allSatisfy({ $0.roomId != parent.id }) else { return }
            let previous = topics[parent.id] ?? []
            topics[parent.id] = page.topics
            if case .room(let current) = path.last, current.parentID == parent.id, !current.newTopic,
               previous.contains(where:{ $0.roomId == current.id }),
               !page.topics.contains(where:{ $0.roomId == current.id && !$0.archived }) {
                showTopic(parent,replacing:true)
            }
            let present = Set(page.topics.map(\.roomId))
            for removed in previous where !present.contains(removed.roomId) {
                revokeRoomAccess(removed.roomId)
                matrix.rooms.removeValue(forKey:removed.roomId)
            }
        } catch {
            // A failed refresh does not prove deletion. Retain the last verified
            // directory while its parent is still authorized.
            return
        }
    }

    func topicParent(_ room: RoomDestination) -> RoomDestination? {
        assistantRooms.first { $0.id == (room.parentID ?? room.id) }
    }

    func secureInputManager(_ destination: RoomDestination) -> String? {
        guard profile?.permissionLevel == 1, let user = session?.userID,
              !destination.newTopic, let parent = topicParent(destination), parent.team == nil,
              matrix.rooms[destination.id]?.encrypted == false, !readOnly.contains(destination.id),
              let manager = managers.first(where:{ $0.roomID == parent.id }),
              let target = manager.matrixUserID, target == parent.target, target != user,
              target.hasPrefix("@"), target.contains(":") else { return nil }
        if destination.parentID != nil {
            guard topics[parent.id]?.contains(where:{ $0.roomId == destination.id }) == true else { return nil }
        }
        return target
    }

    func showTopic(_ dest: RoomDestination, replacing: Bool) {
        if replacing, case .room = path.last { path.removeLast() }
        path.append(.room(dest))
    }

    func startTopic(_ parent: RoomDestination, replacing: Bool = false) {
        guard assistantRooms.contains(parent) else { return }
        showTopic(RoomDestination(id:UUID().uuidString,name:"新对话",target:parent.target,
                                 team:parent.team,parentID:parent.id,newTopic:true),replacing:replacing)
    }

    func renameTopic(_ item: AssistantTopic, parent: RoomDestination, title: String) async throws {
        guard let s = session, assistantRooms.contains(parent), !item.archived else { throw CancellationError() }
        let result = try await api.request(AssistantTopic.self, server:s.controller,
            path:["api","v1","assistant","conversations"],token:s.accessToken,method:"PATCH",query:topicScope(parent),
            body:["id":.string(item.id),"mainRoomId":.string(parent.id),"title":.string(title)])
        guard session?.id == s.id, assistantRooms.contains(parent), result.id == item.id,
              result.roomId == item.roomId else { throw CancellationError() }
        topicReads[parent.id] = nil
        topics[parent.id] = topics[parent.id]?.map { $0.id == item.id ? result : $0 }
    }

    func deleteTopic(_ item: AssistantTopic, parent: RoomDestination) async throws {
        struct Receipt: Decodable { let id: String; let deleted: Bool }
        guard let s = session, assistantRooms.contains(parent), item.archived, item.roomId != parent.id,
              topics[parent.id]?.contains(where:{ $0.id == item.id && $0.roomId == item.roomId && $0.archived }) == true
        else { throw CancellationError() }
        var query = topicScope(parent)
        query["id"] = item.id
        query["mainRoomId"] = parent.id
        let result = try await api.request(Receipt.self, server:s.controller,
            path:["api","v1","assistant","conversations"],token:s.accessToken,method:"DELETE",query:query)
        guard session?.id == s.id, result.id == item.id, result.deleted else { throw APIError.invalidResponse }
        topicReads[parent.id] = nil
        topics[parent.id]?.removeAll { $0.id == item.id }
        revokeRoomAccess(item.roomId)
        matrix.rooms.removeValue(forKey:item.roomId)
    }

    func setTopicArchived(_ item: AssistantTopic, parent: RoomDestination, archived: Bool) async throws {
        guard let s = session, assistantRooms.contains(parent), item.roomId != parent.id,
              topics[parent.id]?.contains(where:{ $0.id == item.id && $0.roomId == item.roomId }) == true else {
            throw CancellationError()
        }
        let result = try await api.request(AssistantTopic.self, server:s.controller,
            path:["api","v1","assistant","conversations"],token:s.accessToken,method:"PATCH",query:topicScope(parent),
            body:["id":.string(item.id),"mainRoomId":.string(parent.id),"archived":.bool(archived)])
        guard session?.id == s.id, assistantRooms.contains(parent) else { throw CancellationError() }
        guard result.id == item.id, result.roomId == item.roomId, result.archived == archived else {
            throw APIError.invalidResponse
        }
        topicReads[parent.id] = nil
        topics[parent.id] = topics[parent.id]?.map { $0.id == item.id ? result : $0 }
        if archived, case .room(let current) = path.last, current.id == item.roomId {
            showTopic(parent,replacing:true)
        }
    }

    func joinTopic(_ topic: AssistantTopic, parent: RoomDestination, creating: Bool = false) async throws -> RoomDestination {
        guard !topic.archived, let s = session, assistantRooms.contains(parent) else { throw CancellationError() }
        if matrix.rooms[topic.roomId] == nil {
            try await api.join(s,room:topic.roomId)
            guard session?.id == s.id, assistantRooms.contains(parent) else { throw CancellationError() }
            matrix.rooms[topic.roomId] = matrix.rooms[topic.roomId] ?? ChatRoom(id:topic.roomId,name:topic.title)
        }
        try await loadRoom(topic.roomId)
        guard session?.id == s.id, assistantRooms.contains(parent) else { throw CancellationError() }
        // /state does not contain the timeline. An existing topic can be opened
        // before incremental sync delivers its first page.
        if !creating, let current = matrix.rooms[topic.roomId], current.messages.isEmpty, !current.encrypted {
            let page = try await api.messages(s,room:topic.roomId)
            guard session?.id == s.id, assistantRooms.contains(parent), var room = matrix.rooms[topic.roomId],
                  !room.encrypted, allowsRoom(topic.roomId) else { throw CancellationError() }
            if room.messages.isEmpty {
                room.ingest((page.chunk ?? []).filter { $0.state_key == nil })
                room.previousBatch = page.end
                matrix.rooms[topic.roomId] = room
                scheduleHistory(topic.roomId)
            }
        }
        return RoomDestination(id:topic.roomId,name:topic.title,target:parent.target,team:parent.team,parentID:parent.id)
    }

    func createTopic(_ draft: RoomDestination, text: String) async throws -> RoomDestination {
        guard let s = session, let parent = topicParent(draft), draft.newTopic else { throw CancellationError() }
        let item = try await api.request(AssistantTopic.self, server:s.controller,
            path:["api","v1","assistant","conversations"],token:s.accessToken,method:"POST",query:topicScope(parent),
            body:["id":.string(draft.id),"mainRoomId":.string(parent.id),"message":.string(String(text.prefix(300)))])
        guard session?.id == s.id, item.id == draft.id, item.roomId != parent.id else { throw CancellationError() }
        let dest = try await joinTopic(item,parent:parent,creating:true)
        topicReads[parent.id] = nil
        topics[parent.id] = [item] + (topics[parent.id] ?? []).filter { $0.id != item.id }
        return dest
    }
}
