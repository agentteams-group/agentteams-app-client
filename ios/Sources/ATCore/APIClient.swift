import Foundation

package struct ReportingTimezone: Decodable, Sendable {
    package let timezone, defaultTimezone, effectiveTimezone: String
}

public enum APIError: LocalizedError {
    case invalidAddress
    case http(Int, String)
    case invalidResponse
    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "请输入完整的 http:// 或 https:// 服务地址，不要包含账号、密码或查询参数。"
        case .http(let status, let detail):
            if status == 401 { return "登录已失效，请退出后重新登录。" }
            if status == 403 { return "当前账号没有访问权限：\(detail)" }
            if status == 413 { return "文件超过服务器允许的大小，请选择较小的文件。" }
            if status == 404 { return "服务未提供此接口，请确认地址和 AT 版本。\(detail)" }
            return "请求失败（\(status)）：\(detail)"
        case .invalidResponse: return "服务返回了无法识别的响应。"
        }
    }
    public var isUnauthorized: Bool { if case .http(401, _) = self { return true }; return false }
}

// Never forward a login body or a bearer token through a redirect.
final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: (@Sendable (Int) -> Void)?
    init(progress: (@Sendable (Int) -> Void)? = nil) { self.progress = progress }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        LocalServerTrust.handle(challenge,completion:completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend total: Int64) {
        guard total > 0 else { return }
        progress?(min(100, Int(100 * Double(totalBytesSent) / Double(total))))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public final class APIClient: @unchecked Sendable {
    let transport: URLSession
    package let mediaCache: ChatMediaCache

    public convenience init(transport: URLSession? = nil) {
        self.init(transport: transport, mediaCache: .shared)
    }

    package init(transport: URLSession? = nil, mediaCache: ChatMediaCache) {
        self.mediaCache = mediaCache
        if let transport { self.transport = transport }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 45
            config.timeoutIntervalForResource = 60
            self.transport = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        }
    }

    package struct RateLimit: LocalizedError {
        package let seconds: Int
        package var errorDescription: String? { "请求过于频繁，请在 \(seconds) 秒后重试。" }

        init(milliseconds: JSONValue?, header: String?) {
            let ms: Double?
            if case let .number(value) = milliseconds { ms = value }
            else { ms = milliseconds?.string.flatMap(Double.init) }
            let valid = [ms.map { $0 / 1000 }, header.flatMap(Double.init)].compactMap { $0 }
                .first { $0.isFinite && $0 > 0 }
            seconds = Int(min(300,ceil(valid ?? 30)))
        }
    }

    public func request<T: Decodable>(_ type: T.Type, server: ServerAddress, path: [String],
                                      token: String? = nil, method: String = "GET",
                                      query: [String: String] = [:], body: [String: JSONValue]? = nil) async throws -> T {
        do {
            return try await perform(type,server:server,path:path,token:token,method:method,query:query,body:body)
        } catch let limit as RateLimit {
            throw APIError.http(429,limit.localizedDescription)
        }
    }

    private func perform<T: Decodable>(_ type: T.Type, server: ServerAddress, path: [String],
                                       token: String?, method: String, query: [String:String],
                                       body: [String:JSONValue]?, timeout: TimeInterval? = nil, noStore: Bool = false) async throws -> T {
        var request = URLRequest(url: server.url(path, query: query))
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if noStore {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.httpShouldHandleCookies = false
            request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse,
              !noStore || (http.url == request.url && data.count <= 32 * 1024) else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if noStore { throw APIError.http(http.statusCode,HTTPURLResponse.localizedString(forStatusCode:http.statusCode)) }
            let json = try? JSONDecoder().decode([String: JSONValue].self, from: data)
            if path.first == "_matrix", http.statusCode == 429 || json?["errcode"] == .string("M_LIMIT_EXCEEDED") {
                throw RateLimit(milliseconds:json?["retry_after_ms"],header:http.value(forHTTPHeaderField:"Retry-After"))
            }
            throw APIError.http(http.statusCode, json?["error"]?.string ?? json?["message"]?.string ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    package func reportingTimezone(_ session: AccountSession, update: String? = nil) async throws -> ReportingTimezone {
        try await perform(ReportingTimezone.self, server: session.controller, path: ["api","v1","chat","timezone"],
            token: session.accessToken, method: update == nil ? "GET" : "PUT", query: [:],
            body: update.map { ["timezone": .string($0)] }, noStore: true)
    }

    package func chatContext(_ session: AccountSession, room: String, agent: String,
                             action: ContextAction? = nil) async throws -> ChatContextUsage {
        let ids = ["room_id":room, "agent_id":agent]
        let path = ["api","v1","chat","context"] + (action.map { [$0.rawValue] } ?? [])
        return try await perform(ChatContextUsage.self, server:session.controller, path:path,
            token:session.accessToken, method:action == nil ? "GET" : "POST", query:action == nil ? ids : [:],
            body:action == nil ? nil : ids.mapValues(JSONValue.string), noStore:true)
    }

    package func taskTraces(_ s: AccountSession, task: BoardTask, main: Bool) async throws -> JSONValue {
        let path = ["api","v1"] + ["tasks",task.taskID,"traces"]
        let team = task.teamID ?? ""
        // Controller may spend up to 90 seconds querying Langfuse. Keep other requests on their normal timeout.
        let config = transport.configuration
        config.timeoutIntervalForRequest = 100
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        return try await APIClient(transport:session).perform(JSONValue.self,server:s.controller,path:path,
            token:s.accessToken,method:"GET",query:team.isEmpty ? [:] : ["team":team],body:nil,
            timeout:config.timeoutIntervalForRequest)
    }

    public func attention(_ s: AccountSession, team: Team) async throws -> [WorkItem] {
        struct Response: Decodable {
            struct Entry: Decodable {
                let taskId, question, kind: String
                let roomId, eventId, timeoutAt: String?
                let resolved: Bool
            }
            let items: [Entry]
        }
        let result = try await controller(Response.self, s, ["teams",team.name,"attention"])
        return result.items.filter { !$0.resolved }.map { entry in
            let item = AttentionItem(task_id:entry.taskId, task_title:entry.taskId, room_id:entry.roomId,
                                     kind:entry.kind, question:entry.question, event_id:entry.eventId,
                                     resolved:entry.resolved, expires_at:entry.timeoutAt.map(JSONValue.string))
            return WorkItem(team:team,item:item)
        }
    }

    public func login(matrix: ServerAddress, controller: ServerAddress, username: String, password: String) async throws -> AccountSession {
        do { return try await loginHuman(matrix:matrix,controller:controller,username:username,password:password) }
        catch let failure as ControllerLoginError { throw failure.cause }
    }

    package struct ControllerLoginError: Error {
        package let cause: Error
    }

    package func loginHuman(matrix: ServerAddress, controller: ServerAddress, username: String, password: String) async throws -> AccountSession {
        let login = try await request(LoginResponse.self, server: matrix, path: ["_matrix", "client", "v3", "login"], method: "POST", body: [
            "type": .string("m.login.password"),
            "identifier": .object(["type": .string("m.id.user"), "user": .string(username)]),
            "password": .string(password), "initial_device_display_name": .string(Self.deviceName),
        ])
        let session = AccountSession(matrix: matrix, controller: controller, accessToken: login.access_token, userID: login.user_id)
        do { _ = try await me(session) }
        catch { try? await logout(session); throw ControllerLoginError(cause:error) }
        return session
    }

    private static var deviceName: String {
        #if os(watchOS)
        return "AgentTeams Watch"
        #else
        return "AgentTeams iOS"
        #endif
    }

    public func me(_ s: AccountSession) async throws -> Profile { try await controller(Profile.self, s, ["me"]) }
    public func managers(_ s: AccountSession) async throws -> ManagerList { try await controller(ManagerList.self, s, ["managers"]) }
    public func workers(_ s: AccountSession) async throws -> WorkerList { try await controller(WorkerList.self, s, ["workers"]) }
    public func teams(_ s: AccountSession) async throws -> TeamList { try await controller(TeamList.self, s, ["teams"]) }
    public func tasks(_ s: AccountSession) async throws -> TaskIndex { try await controller(TaskIndex.self, s, ["tasks"]) }
    // Archived project nodes have project-local IDs. Keep them out of live task lookup.
    public func taskHistory(_ s: AccountSession) async throws -> [TaskRecord] {
        var result: [TaskRecord] = []
        var from = 0
        while true {
            try Task.checkCancellation()
            let page = try await controller(TaskIndex.self, s, ["tasks"], query:[
                "scope":"archived","from":String(from),"limit":"200"
            ])
            result += (page.tasks ?? []).filter { $0.task_kind == "history" && $0.task_id == $0.main_task_id }
            guard page.has_more == true else { return result }
            guard let next = page.next_from, next > from else { throw APIError.invalidResponse }
            from = next
        }
    }
    private func controller<T: Decodable>(_ type: T.Type, _ s: AccountSession, _ path: [String], query: [String: String] = [:]) async throws -> T {
        try await request(type, server: s.controller, path: ["api", "v1"] + path, token: s.accessToken, query: query)
    }
    func matrix<T: Decodable>(_ type: T.Type, _ s: AccountSession, _ path: [String], method: String = "GET",
                                      query: [String: String] = [:], body: [String: JSONValue]? = nil) async throws -> T {
        try await request(type, server: s.matrix, path: ["_matrix", "client", "v3"] + path,
                          token: s.accessToken, method: method, query: query, body: body)
    }
    package func ownProfile(_ s: AccountSession) async throws -> (name: String?, avatar: String?) {
        let profile = try await matrix([String: JSONValue].self, s, ["profile", s.userID])
        return (profile["displayname"]?.string, profile["avatar_url"]?.string)
    }

    package func profileAvatar(_ s: AccountSession) async throws -> String? {
        do {
            let result = try await matrix([String:JSONValue].self, s, ["profile", s.userID, "avatar_url"])
            return result["avatar_url"]?.string
        } catch APIError.http(404, _) { return nil }
    }

    public func sync(_ s: AccountSession, since: String?) async throws -> SyncResponse {
        try await sync(s, since: since, wait: true)
    }
    public func sync(_ s: AccountSession, since: String?, wait: Bool) async throws -> SyncResponse {
        do { return try await syncUpdates(s,since:since,wait:wait) }
        catch let limit as RateLimit { throw APIError.http(429,limit.localizedDescription) }
    }
    package func syncUpdates(_ s: AccountSession, since: String?, wait: Bool) async throws -> SyncResponse {
        var query = ["timeout": since == nil || !wait ? "0" : "30000",
                     "filter": #"{"room":{"timeline":{"limit":50},"state":{"lazy_load_members":true}},"presence":{"types":[]}}"#]
        if let since { query["since"] = since }
        return try await perform(SyncResponse.self,server:s.matrix,path:["_matrix","client","v3","sync"],
                                 token:s.accessToken,method:"GET",query:query,body:nil)
    }
    public func messages(_ s: AccountSession, room: String, from: String? = nil, limit: Int = 50) async throws -> MessagePage {
        var query = ["dir":"b", "limit":String(limit)]
        if let from { query["from"] = from }
        return try await matrix(MessagePage.self, s, ["rooms", room, "messages"], query: query)
    }
    package func searchMessages(_ s: AccountSession, room: String, term: String, next: String? = nil,
                                limit: Int = 50) async throws -> (events:[MatrixEvent],next:String?) {
        struct Results: Decodable {
            struct Categories: Decodable {
                struct RoomEvents: Decodable {
                    struct Hit: Decodable { let result: MatrixEvent? }
                    let results: [Hit]?
                    let next_batch: String?
                }
                let room_events: RoomEvents?
            }
            let search_categories: Categories
        }
        guard room.hasPrefix("!"), !term.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              (1...100).contains(limit) else { throw APIError.invalidAddress }
        let filter: JSONValue = .object(["rooms":.array([.string(room)]),"types":.array([.string("m.room.message")]),
                                         "limit":.number(Double(limit))])
        let criteria: JSONValue = .object(["search_term":.string(term),"order_by":.string("recent"),"filter":filter])
        let response = try await matrix(Results.self,s,["search"],method:"POST",
            query:next.map { ["next_batch":$0] } ?? [:],body:["search_categories":.object(["room_events":criteria])])
        let page = response.search_categories.room_events
        let events = (page?.results ?? []).compactMap(\.result).filter {
            $0.room_id == room && $0.type == "m.room.message" && $0.state_key == nil &&
            $0.event_id?.hasPrefix("$") == true && $0.sender?.hasPrefix("@") == true && !$0.content.isEmpty
        }
        let cursor = page?.next_batch
        return (events,cursor == next || cursor == "" ? nil : cursor)
    }

    // Group steering has a body but is not indexed as m.room.message.
    package func searchSupplements(_ s: AccountSession, room: String, from: String) async throws
        -> (events:[MatrixEvent],next:String?) {
        let page = try await matrix(MessagePage.self,s,["rooms",room,"messages"],
            query:["dir":"b","limit":"50","from":from,"filter":#"{"types":["com.agentteams.group_control"]}"#])
        let events = (page.chunk ?? []).filter {
            $0.room_id == room && $0.type == "com.agentteams.group_control" && $0.state_key == nil &&
            $0.event_id?.hasPrefix("$") == true && $0.sender?.hasPrefix("@") == true && $0.content["action"] == .string("steer")
        }
        return (events,page.end == from || page.end == "" ? nil : page.end)
    }

    public func originalMessage(_ s: AccountSession, room: String, event: String) async throws -> MatrixEvent {
        guard room.hasPrefix("!"), event.hasPrefix("$") else { throw APIError.invalidAddress }
        let result = try await matrix(MatrixEvent.self,s,["rooms",room,"event",event])
        guard result.room_id == room, result.event_id == event, result.type == "m.room.message",
              result.replacementID == nil, result.state_key == nil else { throw APIError.invalidResponse }
        return result
    }

    package func reminderPrefix(_ s: AccountSession, room: String, event: String) async -> String? {
        guard room.hasPrefix("!"), event.hasPrefix("$"),
              let parent = try? await perform(MatrixEvent.self,server:s.matrix,
                  path:["_matrix","client","v3","rooms",room,"event",event],token:s.accessToken,
                  method:"GET",query:[:],body:nil,timeout:3.5),
              parent.event_id == event, parent.room_id == room else { return nil }
        return parent.reminderPrefix(in:room,recipient:s.userID)
    }

    public func roomState(_ s: AccountSession, room: String) async throws -> [MatrixEvent] {
        try await matrix([MatrixEvent].self, s, ["rooms", room, "state"])
    }
    package func joinedRooms(_ s: AccountSession) async throws -> [String] {
        struct Membership: Decodable { let joined_rooms: [String] }
        return try await matrix(Membership.self,s,["joined_rooms"]).joined_rooms
    }

    package func secureInput(_ s: AccountSession,id: String) async throws -> SecureInputTicket {
        try await secureInput(s,id:id,action:nil,body:nil)
    }

    package func submitSecureInput(_ s: AccountSession,id: String,envelope: SecureInputEnvelope) async throws -> SecureInputTicket {
        try await secureInput(s,id:id,action:"submit",body:["iv":.string(envelope.iv),
            "ciphertext":.string(envelope.ciphertext),"wrappedKey":.string(envelope.wrappedKey)])
    }

    private func antigravityAction<T: Decodable>(_ type: T.Type,_ s: AccountSession,
                                                 ticket: SecureInputTicket,action: String) async throws -> T {
        guard s.controller.acceptsSecureInput, SquadCatalog.matches(ticket.id,"[a-f0-9]{32}") else {
            throw APIError.invalidAddress
        }
        try ticket.check(id:ticket.id,recipient:s.userID)
        guard ticket.isAntigravity, ticket.canEnter else { throw APIError.invalidResponse }
        return try await perform(type,server:s.controller,
            path:["api","v1","secure-inputs",ticket.id,action],token:s.accessToken,
            method:"POST",query:[:],body:[:],noStore:true)
    }

    private struct AccountState: Decodable { let authenticated: Bool }

    package func antigravitySignedIn(_ s: AccountSession,ticket: SecureInputTicket) async throws -> Bool {
        try await antigravityAction(AccountState.self,s,ticket:ticket,action:"status").authenticated
    }

    package func logoutAntigravity(_ s: AccountSession,ticket: SecureInputTicket) async throws {
        let state = try await antigravityAction(AccountState.self,s,ticket:ticket,action:"logout")
        guard !state.authenticated else { throw APIError.invalidResponse }
    }

    package func startAntigravity(_ s: AccountSession,ticket: SecureInputTicket) async throws -> URL {
        struct Start: Decodable { let url: String }
        let response = try await antigravityAction(Start.self,s,ticket:ticket,action:"start")
        guard let url = SecureInputTicket.googleURL(response.url,step:.login) else { throw APIError.invalidResponse }
        return url
    }

    package func deviceLogin(_ s: AccountSession, ticket: SecureInputTicket, action: DeviceLoginAction) async throws -> DeviceLoginState {
        guard s.controller.acceptsSecureInput, let provider = ticket.deviceProvider, ticket.status == .pending,
              SquadCatalog.matches(ticket.id,"[a-f0-9]{32}"), let expiry = ticket.expiration, expiry > Date()
        else { throw APIError.invalidAddress }
        try ticket.check(id:ticket.id,recipient:s.userID)
        let reply = try await perform(DeviceLoginResponse.self,server:s.controller,
            path:["api","v1","secure-inputs",ticket.id,action.rawValue],token:s.accessToken,
            method:"POST",query:[:],body:[:],noStore:true)
        return try reply.validated(for:action,provider:provider)
    }

    package func cancelSecureInput(_ s: AccountSession,id: String) async throws -> SecureInputTicket {
        try await secureInput(s,id:id,action:"cancel",body:[:])
    }

    private func secureInput(_ s: AccountSession,id: String,action: String?,body: [String:JSONValue]?) async throws -> SecureInputTicket {
        guard s.controller.acceptsSecureInput, SquadCatalog.matches(id,"[a-f0-9]{32}") else { throw APIError.invalidAddress }
        let ticket = try await perform(SecureInputTicket.self,server:s.controller,
            path:["api","v1","secure-inputs",id] + (action.map { [$0] } ?? []),token:s.accessToken,
            method:action == nil ? "GET" : "POST",query:[:],body:body,noStore:true)
        try ticket.check(id:id,recipient:s.userID)
        return ticket
    }

    package func deploySquad(_ s: AccountSession,room: String,manager: String,prompt: String,requestID: UUID) async throws -> String {
        let current = try await managers(s).managers?.first(where:{ $0.name == "default" })
        guard current?.roomID == room, current?.matrixUserID == manager, current?.phase == "Running",
              try await joinedRooms(s).contains(room) else { throw APIError.http(403,"默认 Manager 未就绪或当前账号未加入私聊") }
        return try await send(s,room:room,body:prompt,transactionID:requestID.uuidString.lowercased(),mention:manager)
    }

    public func join(_ s: AccountSession, room: String) async throws {
        let reply = try await matrix([String: JSONValue].self, s, ["join", room], method: "POST", body: [:])
        if room.hasPrefix("!"), reply["room_id"] != .string(room) { throw APIError.invalidResponse }
    }
    public func rejectInvite(_ s: AccountSession, room: String) async throws {
        _ = try await matrix([String: JSONValue].self, s, ["rooms", room, "leave"], method: "POST", body: [:])
    }
    public func createDirectRoom(_ s: AccountSession, userID: String) async throws -> String {
        let result = try await matrix([String: JSONValue].self, s, ["createRoom"], method: "POST", body: [
            "is_direct": .bool(true), "preset": .string("trusted_private_chat"), "invite": .array([.string(userID)]),
        ])
        guard let id = result["room_id"]?.string else { throw APIError.invalidResponse }
        return id
    }
    public func setDirectRooms(_ s: AccountSession, rooms: [String: [String]]) async throws {
        _ = try await matrix([String: JSONValue].self, s, ["user", s.userID, "account_data", "m.direct"], method: "PUT",
                             body: rooms.mapValues { .array($0.map(JSONValue.string)) })
    }
    public func send(_ s: AccountSession, room: String, body: String, transactionID: String,
                     mention: String? = nil, extra: [String: JSONValue] = [:]) async throws -> String {
        var content = extra
        if content["msgtype"] == nil { content["msgtype"] = .string("m.text") }
        content["body"] = .string(body)
        if let mention { content["m.mentions"] = .object(["user_ids": .array([.string(mention)])]) }
        let result = try await matrix([String: JSONValue].self, s, ["rooms", room, "send", "m.room.message", transactionID], method: "PUT", body: content)
        guard let id = result["event_id"]?.string else { throw APIError.invalidResponse }
        return id
    }
    static func groupTransactionID(_ transaction: String, explicit: String? = nil) -> String {
        "agentteams_group_" + (explicit ?? transaction.replacingOccurrences(of:"-",with:"").lowercased())
    }

    public func groupControl(_ s: AccountSession, room: String, transactionID: String, content: [String: JSONValue]) async throws {
        _ = try await sendGroupControl(s, room:room, transactionID:transactionID, content:content)
    }

    package func sendGroupControl(_ s: AccountSession, room: String, transactionID: String, content: [String: JSONValue]) async throws -> String {
        var payload = content
        let id = Self.groupTransactionID(transactionID, explicit:payload.removeValue(forKey:"transaction_id")?.string)
        if payload["msgtype"] == nil { payload["msgtype"] = .string("m.text") }
        let result = try await matrix([String: JSONValue].self, s, ["rooms", room, "send", "com.agentteams.group_control", id],
                                      method: "PUT", body: payload)
        guard let event = result["event_id"]?.string else { throw APIError.invalidResponse }
        return event
    }

    public func redact(_ s: AccountSession, room: String, event: String, transactionID: String) async throws {
        _ = try await matrix([String: JSONValue].self, s, ["rooms", room, "redact", event, transactionID], method: "PUT", body: [:])
    }

    public func markRead(_ s: AccountSession, room: String, event: String) async throws {
        try await markRead(s, room:room, event:event, receipt:event)
    }

    public func markRead(_ s: AccountSession, room: String, event: String, receipt: String) async throws {
        _ = try await matrix([String: JSONValue].self, s, ["rooms", room, "read_markers"], method: "POST",
                             body: ["m.fully_read": .string(event), "m.read": .string(receipt)])
    }
    func fileRequest(_ s: AccountSession, path: [String], query: [String:String], matrix: Bool) throws -> URLRequest {
        guard path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") }) else { throw APIError.invalidAddress }
        var request = URLRequest(url: (matrix ? s.matrix : s.controller).url((matrix ? ["_matrix"] : ["api","v1"]) + path, query: query))
        request.setValue("Bearer \(s.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    public func bytes(_ s: AccountSession, path: [String], query: [String: String] = [:],
                      matrix: Bool = false, data: Data? = nil, mime: String = "application/octet-stream",
                      createOnly: Bool = false) async throws -> Data {
        try await bytes(s, path:path, query:query, matrix:matrix, data:data, mime:mime, createOnly:createOnly, delegate:nil)
    }

    private func bytes(_ s: AccountSession, path: [String], query: [String:String], matrix: Bool, data: Data?,
                       mime: String, createOnly: Bool, delegate: URLSessionTaskDelegate?) async throws -> Data {
        var request = try fileRequest(s,path:path,query:query,matrix:matrix)
        if let data {
            request.httpMethod = matrix ? "POST" : "PUT"
            request.setValue(mime, forHTTPHeaderField: "Content-Type")
            if createOnly { request.setValue("*", forHTTPHeaderField: "If-None-Match") }
            request.httpBody = data
        }
        let (bytes, response) = try await transport.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
        return bytes
    }

    public func upload(_ s: AccountSession, name: String, data: Data, mime: String) async throws -> String {
        try await upload(s, name:name, data:data, mime:mime) { _ in }
    }

    package func upload(_ s: AccountSession, name: String, data: Data, mime: String,
                        progress: @escaping @Sendable (Int) -> Void) async throws -> String {
        let result = try await bytes(s, path:["media","v3","upload"], query:["filename":name], matrix:true,
                                     data:data, mime:mime, createOnly:false, delegate:NoRedirect(progress:progress))
        guard let url = try JSONDecoder().decode([String: JSONValue].self, from: result)["content_uri"]?.string,
              mediaParts(url) != nil else { throw APIError.invalidResponse }
        return url
    }

    public func download(_ s: AccountSession, mxc: String) async throws -> Data {
        try await media(s,mxc:mxc,operation:"download")
    }

    public func thumbnail(_ s: AccountSession, mxc: String) async throws -> Data {
        try await media(s,mxc:mxc,operation:"thumbnail",query:["width":"400","height":"320","method":"scale"])
    }

    private func media(_ s: AccountSession, mxc: String, operation: String, query: [String:String] = [:]) async throws -> Data {
        try await media(mxc:mxc,operation:operation) { path in
            try await bytes(s,path:path,query:query,matrix:true)
        }
    }

    private func mediaParts(_ mxc: String) -> [String]? {
        guard mxc.hasPrefix("mxc://") else { return nil }
        let parts = mxc.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts
    }

    func media<T>(mxc: String, operation: String, fetch: ([String]) async throws -> T) async throws -> T {
        guard let parts = mediaParts(mxc) else { throw APIError.invalidAddress }
        do { return try await fetch(["client","v1","media",operation] + parts) }
        catch APIError.http(404, _) { return try await fetch(["media","v3",operation] + parts) }
    }

    public func logout(_ s: AccountSession) async throws {
        _ = try await matrix([String: JSONValue].self, s, ["logout"], method: "POST", body: [:])
    }
}

package struct RoomTokenUsage: Decodable, Sendable {
    package static func refreshDelay(failures: Int) -> Int? {
        failures >= 3 ? nil : (failures == 0 ? 10 : 30)
    }
    package let input, output, cached, turns: Int
    package let updated: Int64
    package let workers: [String:Int]?
    package var hitRate: Double? { input > 0 ? Double(cached) / Double(input) : nil }
    package struct Share: Identifiable {
        package let id: String
        package let tokens: Int
        package let fraction: Double
        package let colorIndex: Int
    }
    package var shares: [Share] {
        guard let workers, !workers.isEmpty, input >= 0, output >= 0, input <= Int.max - output else { return [] }
        let total = input + output
        var remaining = total
        var result: [Share] = []
        for (index, name) in workers.keys.sorted().enumerated() {
            guard let tokens = workers[name], tokens > 0, tokens <= remaining else { return [] }
            remaining -= tokens
            result.append(Share(id:name,tokens:tokens,fraction:Double(tokens)/Double(total),colorIndex:index))
        }
        if remaining > 0 {
            result.append(Share(id:"未归属",tokens:remaining,fraction:Double(remaining)/Double(total),colorIndex:-1))
        }
        return result.sorted { $0.tokens > $1.tokens }
    }
}
extension APIClient {
    package func roomUsage(_ s: AccountSession, room: String) async throws -> RoomTokenUsage {
        let result = try await perform(RoomTokenUsage.self, server:s.controller,path:["api","v1","chat","usage"],
                          token:s.accessToken,method:"GET",query:["room_id":room],body:nil,noStore:true)
        guard result.updated > 0, result.updated <= 8_640_000_000_000, result.turns >= 0,
              result.input >= 0, result.output >= 0, result.input <= Int.max - result.output,
              result.cached >= 0, result.cached <= result.input else { throw APIError.invalidResponse }
        return result
    }
}
