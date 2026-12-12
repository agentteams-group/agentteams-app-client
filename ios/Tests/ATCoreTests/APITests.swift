import Foundation
import Testing
@testable import ATCore

@Suite(.serialized)
struct APITests {
    private func client(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> APIClient {
        StubProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return APIClient(transport: URLSession(configuration: config))
    }
    private func session() throws -> AccountSession {
        AccountSession(matrix: try ServerAddress("https://matrix.example.com"),
                       controller: try ServerAddress("https://controller.example.com/prefix"),
                       accessToken: "test-token", userID: "@alice:example.com")
    }

    @Test func dashboardKeepsCookieSeparateAndVerifiesMatrixIdentity() async throws {
        let api = client { request in
            let path = request.url?.path ?? ""
            if path.contains("/dashboard/") {
                #expect(request.url?.host == "controller.example.com")
                #expect(path.hasPrefix("/prefix/dashboard/api/"))
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                if path.contains("/auth/login") {
                    let body = try JSONDecoder().decode([String:String].self, from: request.bodyData)
                    #expect(body["username"] == "@alice:example.com")
                    #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
                    return (200, #"{"success":true,"mode":"matrix","user":{"username":"alice"},"matrix":{"userId":"@alice:example.com","accessToken":"second"}}"#)
                }
                #expect(request.value(forHTTPHeaderField:"Cookie") == "at_dash_sess=sample")
                if path.contains("/avatars/agent/default") { return (200, "image") }
                if path.contains("/collaboration-files") {
                    #expect(request.url?.query?.contains("team=blue") == true)
                    return (200, #"{"root":"teams/blue/shared/","objects":[{"key":"docs/","isPrefix":true,"size":0},{"key":"../x","isPrefix":false,"size":1},{"key":"other/z","isPrefix":false,"size":1}]}"#)
                }
                #expect(path.contains("/auth/logout"))
                return (200,"{}")
            }
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            if path.hasSuffix("/me") { return (200, #"{"name":"alice","permissionLevel":2}"#) }
            #expect(path.hasSuffix("/logout"))
            return (200,"{}")
        }
        let original = try session()
        let linked = try await api.connectDashboard(original, password:"test")
        #expect(linked.id == original.id)
        #expect(linked.accessToken == original.accessToken)
        let restored = try JSONDecoder().decode(AccountSession.self, from: JSONEncoder().encode(linked))
        let avatar = try await api.dashboardAvatar(restored, name:"default", agent:true)
        #expect(avatar == Data("image".utf8))
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"blue","humanMembers":["alice",{"name":"bob"}]}"#.utf8))
        #expect(team.includes(human:"alice") && team.includes(human:"bob") && !team.includes(human:"other"))
        let entries = try await api.teamFiles(restored, team:team, folder:[])
        #expect(entries.map(\.name) == ["docs"])
        #expect(entries.first?.directory == true)
        try await api.logout(restored)
    }

    @Test func dashboardFailsClosedOnOtherAccountOrMissingLogin() async throws {
        let api = client { request in
            if request.url?.path.contains("/auth/login") == true {
                return (200, #"{"success":true,"mode":"matrix","user":{"username":"alice"},"matrix":{"userId":"@alice:other","accessToken":"wrong"}}"#)
            }
            #expect(request.url?.path.contains("/logout") == true)
            return (200,"{}")
        }
        let original = try session()
        await #expect(throws: APIError.self) { try await api.connectDashboard(original, password:"test") }
        await #expect(throws: APIError.self) { try await api.dashboardAvatar(original, name:"default", agent:true) }
    }

    @Test func lifecycleChecksRightsAndKeepsReasonAndTeam() async throws {
        let api = client { request in
            if request.httpMethod == "GET" {
                return (200, #"{"is_task_room":true,"archived":false,"can_archive":true,"can_delete":false}"#)
            }
            #expect(request.url?.path == "/prefix/api/v1/tasks/main/cancel")
            #expect(request.url?.query == "team=blue")
            let body = try JSONDecoder().decode([String:String].self, from: request.bodyData)
            #expect(body == ["reason":"停止测试"])
            return (200, #"{"projection":"pending","task":{"status":"cancelled"}}"#)
        }
        let status = try await api.archiveStatus(session(), room: "!r:s")
        #expect(status.permits(.archive))
        #expect(!status.permits(.unarchive))
        #expect(!status.permits(.delete))
        let task = BoardTask(id:"blue//main", taskID:"main", projectID:"", teamID:"blue", title:"T",
                             projectTitle:"", status:"assigned", assignee:"w", roomID:"!r:s", summary:nil)
        let reply = try await api.cancel(session(), task: task, main: true, reason: "  停止测试 ")
        #expect(reply["projection"]?.string == "pending")
    }

    @Test func groupTransactionBelongsInURLNotEventContent() async throws {
        let api = client { request in
            #expect(request.url?.path.hasSuffix("/send/com.agentteams.group_control/agentteams_group_aabb") == true)
            let body = try JSONDecoder().decode([String:JSONValue].self, from: request.bodyData)
            #expect(body["transaction_id"] == nil)
            #expect(body["msgtype"] == .string("m.text"))
            #expect(body["action"] == .string("steer"))
            return (200, #"{"event_id":"$g"}"#)
        }
        try await api.groupControl(session(), room:"!r:s", transactionID:"AA-BB",
                                   content:["transaction_id":.string("aabb"),"action":.string("steer"),"body":.string("继续")])
    }

    @Test func imageWithCaptionAndProtectedDownload() async throws {
        let api = client { request in
            if request.httpMethod == "GET" {
                #expect(request.url?.host == "matrix.example.com")
                #expect(request.url?.path.hasSuffix("/media/download/other.example/id") == true)
                return (200,"image")
            }
            let content = try JSONDecoder().decode([String:JSONValue].self, from: request.bodyData)
            #expect(content["msgtype"] == .string("m.image"))
            #expect(content["body"] == .string("配文"))
            #expect(content["filename"] == .string("图.png"))
            return (200, #"{"event_id":"$ok"}"#)
        }
        _ = try await api.send(session(), room: "!r:s", body: "配文", transactionID: "t",
            extra: ["msgtype":.string("m.image"),"filename":.string("图.png"),"url":.string("mxc://other.example/id")])
        let data = try await api.download(session(), mxc: "mxc://other.example/id")
        #expect(data == Data("image".utf8))
        await #expect(throws: APIError.self) { try await api.download(session(), mxc: "https://other.example/id") }
    }

    @Test func loginUsesMatrixIdentityForControllerAndDoesNotPersistPassword() async throws {
        var paths: [String] = []
        let api = client { request in
            paths.append(request.url!.path)
            if request.url!.path.hasSuffix("login") {
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                let body = try JSONDecoder().decode([String: JSONValue].self, from: request.bodyData)
                #expect(body["identifier"]?.object?["user"]?.string == "alice")
                #expect(body["password"]?.string == " secret ")
                return (200, #"{"access_token":"test-token","user_id":"@alice:example.com"}"#)
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            return (200, #"{"name":"alice","permissionLevel":2}"#)
        }
        let s = try session()
        let loggedIn = try await api.login(matrix: s.matrix, controller: s.controller, username: "alice", password: " secret ")
        #expect(paths == ["/_matrix/client/v3/login", "/prefix/api/v1/me"])
        #expect(loggedIn.userID == "@alice:example.com")
        #expect(!String(decoding: try JSONEncoder().encode(loggedIn), as: UTF8.self).contains("secret"))
    }

    @Test func failedControllerAuthorizationRevokesNewMatrixToken() async throws {
        var revoked = false
        let api = client { request in
            switch request.url!.lastPathComponent {
            case "login": return (200, #"{"access_token":"test-token","user_id":"@alice:example.com"}"#)
            case "logout": revoked = true; return (200, "{}")
            default: return (403, #"{"error":"not a registered Human"}"#)
            }
        }
        let s = try session()
        do {
            _ = try await api.login(matrix: s.matrix, controller: s.controller, username: "alice", password: "password")
            Issue.record("Expected Controller permission rejection")
        } catch let error as APIError {
            if case .http(let status, _) = error { #expect(status == 403) } else { Issue.record("Wrong error") }
        }
        #expect(revoked)
    }

    @Test func sendPreservesTransactionIDAndStructuredMention() async throws {
        let api = client { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url!.lastPathComponent == "retry-same-id")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            let body = try JSONDecoder().decode([String: JSONValue].self, from: request.bodyData)
            #expect(body["m.mentions"]?.object?["user_ids"]?.strings == ["@worker:example.com"])
            #expect(body["body"]?.string == "@worker 继续")
            return (200, #"{"event_id":"$message"}"#)
        }
        let result = try await api.send(session(), room: "!room/a:example.com", body: "@worker 继续",
                                        transactionID: "retry-same-id", mention: "@worker:example.com")
        #expect(result == "$message")
    }

    @Test func workflowKeepsTeamScopeAndRawTaskDetails() async throws {
        let api = client { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(query.contains(URLQueryItem(name: "team", value: "team/a")))
            #expect(query.contains(URLQueryItem(name: "includeTasks", value: "true")))
            return (200, #"{"project_id":"same-id","title":"项目","status":"active","team_id":"team/a","nodes":null,"tasks_detail":null}"#)
        }
        let project = try JSONDecoder().decode(Project.self, from: Data(#"{"project_id":"same-id","title":"项目","status":"active","team_id":"team/a"}"#.utf8))
        let result = try await api.workflow(session(), project: project)
        #expect(result.boardTasks.isEmpty)
    }

    @Test func syncEncodesCursorAndDoesNotLeakBearerInURL() async throws {
        let api = client { request in
            #expect(!request.url!.absoluteString.contains("test-token"))
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(query.contains(URLQueryItem(name: "since", value: "cursor+&/")))
            #expect(query.contains(URLQueryItem(name: "timeout", value: "30000")))
            return (200, #"{"next_batch":"next"}"#)
        }
        #expect(try await api.sync(session(), since: "cursor+&/").next_batch == "next")
    }

    @Test func serverFailureIsNotReportedAsEmptyTasks() async throws {
        let api = client { _ in (503, #"{"error":"storage unavailable"}"#) }
        do { _ = try await api.projects(session()); Issue.record("Expected error") }
        catch let error as APIError {
            if case .http(let status, let detail) = error { #expect(status == 503); #expect(detail == "storage unavailable") }
            else { Issue.record("Wrong error") }
        }
    }

    @Test func approvalCommandsTargetEachRuntimeAndRejectInvalidIDs() throws {
        for runtime in ["openclaw", "qwenpaw", "hermes", "deepseek-harness", "openhuman", "codex"] {
            let event = try JSONDecoder().decode(MatrixEvent.self, from: Data("""
            {"event_id":"$approval","sender":"@bot:s","type":"m.room.message","content":{"body":"approve?","org.agentteams.approval":{"version":1,"runtime":"\(runtime)","status":"pending","request_id":"req-1","context_id":"ctx-1","tool_name":"shell"}}}
            """.utf8))
            var room = ChatRoom(id: "!r:s"); room.ingest([event])
            let approval = try #require(Approval(message: room.messages[0], roomID: room.id))
            #expect(approval.command(approve: true).contains("req-1"))
            #expect(approval.command(approve: false).contains("req-1"))
            #expect(approval.answerContent(approve: true, actor: "@alice:s")["m.relates_to"]?.object?["m.in_reply_to"]?.object?["event_id"]?.string == "$approval")
        }
        let event = try JSONDecoder().decode(MatrixEvent.self, from: Data(#"{"event_id":"$bad","type":"m.room.message","content":{"org.agentteams.approval":{"version":1,"runtime":"qwenpaw","status":"pending","request_id":"one\n/approve two","tool_name":"shell"}}}"#.utf8))
        var room = ChatRoom(id: "!r:s"); room.ingest([event])
        #expect(Approval(message: room.messages[0], roomID: room.id) == nil)
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, body) = try Self.handler!(request)
            var headers = ["Content-Type":"application/json"]
            if request.url?.path.contains("/dashboard/api/auth/login") == true {
                headers["Set-Cookie"] = "at_dash_sess=sample; Path=/; HttpOnly; SameSite=Lax"
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private extension URLRequest {
    var bodyData: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
