import Foundation

private final class Stub: URLProtocol {
    static var sends = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let result: String
        switch url.lastPathComponent {
        case "me": result = #"{"name":"me","permissionLevel":1}"#
        case "managers": result = #"{"managers":[{"name":"Manager","matrixUserID":"@manager:demo","roomID":"!demo"}]}"#
        case "workers": result = #"{"workers":[]}"#
        case "teams": result = #"{"teams":[]}"#
        case "review-decision":
            precondition(request.httpMethod == "POST" && url.path == "/api/v1/tasks/build/review-decision")
            result = #"{"status":"submitted"}"#
        case "archived": result = #"{"rooms":[]}"#
        case "tasks": result = #"{"tasks":[{"title":"Build","status":"in_progress","task_id":"build","task_kind":"main","team_id":"dev","persist":{"mode":"follow_up","generation":"one","state":"tracking"}}]}"#
        case "persist":
            precondition(request.httpMethod == "POST" && url.path == "/api/v1/tasks/build/persist" && url.query == "team=dev")
            let stream = request.httpBodyStream!
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let count = stream.read(&buffer, maxLength: buffer.count)
            let payload = try! JSONDecoder().decode([String: JSONValue].self, from: Data(buffer.prefix(count)))
            if payload["mode"] == .string("off") {
                precondition(payload["generation"] == .string("one") && payload["maxTokens"] == nil)
                result = #"{"task":{"id":"build","team":"dev"}}"#
            } else {
                precondition(payload["generation"] == .string("two") && payload["goal"] == .string("Ship"))
                precondition(payload["maxTokens"] == .number(5000000000))
                result = #"{"task":{"id":"build","team":"dev","status":"in_progress","persist":{"mode":"follow_up","state":"pending","generation":"three","goal":"Ship","maxTokens":5000000000}}}"#
            }
        case "sync":
            result = #"""
                {"next_batch":"1","rooms":{"join":{"!demo":{"state":{"events":[
                  {"type":"m.room.member","state_key":"@me:demo","content":{"membership":"join"}},
                  {"type":"m.room.member","state_key":"@manager:demo","content":{"membership":"join"}}
                ]},"timeline":{"events":[
                  {"event_id":"$a","type":"m.room.message","sender":"@manager:demo","origin_server_ts":1,
                   "content":{"body":"read","msgtype":"m.text","org.agentteams.approval":{"version":1,"runtime":"openclaw",
                   "request_id":"r","tool_name":"read_file","severity":"low","parameters":"test.md","status":"pending"}}},
                  {"event_id":"$b","type":"m.room.message","sender":"@manager:demo","origin_server_ts":2,
                   "content":{"body":"hello","msgtype":"m.text"}}
                ]}}}}}
                """#
        default:
            precondition(request.httpMethod == "PUT" && url.path.contains("/send/m.room.message/"))
            let stream = request.httpBodyStream!
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let count = stream.read(&buffer, maxLength: buffer.count)
            let payload = try! JSONDecoder().decode([String: JSONValue].self, from: Data(buffer.prefix(count)))
            switch url.lastPathComponent {
            case "approve":
                precondition(payload["body"] == .string("@manager /approve r allow-once"))
                precondition(payload["com.agentteams.answer"]?.object?["confirmation_id"] == .string("r"))
            case "reject": precondition(payload["body"] == .string("@manager /approve r deny"))
            case "reply":
                precondition(payload["m.relates_to"]?.object?["m.in_reply_to"]?.object?["event_id"] == .string("$b"))
            case "ask": precondition(payload["com.agentteams.answer"]?.object?["kind"] == .string("ask_user"))
            case "stop", "steer":
                let command = payload["com.agentteams.control"]?.object
                precondition(
                    command?["action"] == .string(url.lastPathComponent) && command?["run_id"] == .string("run"))
            case "voice": precondition(payload["body"] == .string("@manager 查询进度"))
            default: fatalError("unexpected write")
            }
            Self.sends += 1
            result = #"{"event_id":"$sent"}"#
        }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct Checks {
    static func main() async throws {
        let address = try ServerAddress("https://fixture.invalid")
        let session = AccountSession(matrix: address, controller: address, accessToken: "fixture", userID: "@me:demo")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let service = WatchService(api: APIClient(transport: URLSession(configuration: config)), session: session)
        let board = try await service.load()
        precondition(board.destinations.count == 1 && board.pending.count == 1 && board.recent.count == 2)
        let task = board.recent.first { $0.trackedTask != nil }!
        precondition(task.managesTask && task.trackedTask?.persist?.state == "tracking")
        try await service.perform(.persist(task, "off", ""), on: board, transaction: "disable")
        let index = try JSONDecoder().decode(TaskIndex.self, from: Data(#"""
        {"tasks":[
            {"task_id":"build","team_id":"dev","title":"Build","task_kind":"main","status":"paused",
             "persist":{"mode":"follow_up","state":"budget_reached","generation":"two","goal":"Ship","maxTokens":3000000000,"tokensUsed":3000000001}},
            {"task_id":"time","title":"Time","task_kind":"main","status":"in_progress",
             "persist":{"mode":"follow_up","state":"tracking","generation":"time","deadline":"2000-01-01T00:00:00Z"}},
            {"task_id":"usage","title":"Usage","task_kind":"main","status":"in_progress",
             "persist":{"mode":"follow_up","state":"usage_unavailable","generation":"usage"}}
        ]}
        """#.utf8))
        let updated = Board.assemble(MatrixState(), user: session.userID, profile: try JSONDecoder().decode(
            Profile.self, from: Data(#"{"name":"me","permissionLevel":1}"#.utf8)),
            managers: [], workers: [], teams: [], tasks: index.tasks!)
        let paused = updated.recent[0]
        precondition(paused.route.name == "已暂停" && paused.trackedTask?.persist?.paused == true)
        precondition(updated.recent[1].route.name == "已暂停" && updated.recent[1].trackedTask?.persist?.needsDeadline == true)
        precondition(updated.recent[2].trackedTask?.persist?.paused == false)
        try await service.perform(.persist(paused, "follow_up", "", maxTokens: 5000000000),
                                  on: updated, transaction: "resume")
        do {
            try await service.perform(.persist(task, "off", ""), on: updated, transaction: "wrong-generation")
            fatalError("stale disable accepted")
        } catch WatchError.stale {}
        let route = board.destinations[0]
        let a = board.pending[0]
        try await service.perform(.decide(a, true), on: board, transaction: "approve")
        try await service.perform(.decide(a, false), on: board, transaction: "reject")
        try await service.perform(.send(route, "查询进度", nil), on: board, transaction: "voice")
        try await service.perform(.send(route, "继续", board.recent[0]), on: board, transaction: "reply")
        let reviewMessage = ChatMessage(
            id: "$review", sender: route.agent, timestamp: 1, body: "确认任务交付",
            content: [
                "org.agentteams.approval": .object([
                    "version": .number(1), "runtime": .string("task"), "status": .string("pending"),
                    "request_id": .string("task-review-v1:request"), "context_id": .string("v1"),
                    "tool_name": .string("确认任务交付"),
                    "task_id": .string("build"), "reply_format": .string("task_review"),
                    "risk_details": .string("后续步骤可能产生费用"),
                ])
            ])
        let review = Card(
            kind: .approval(Approval(message: reviewMessage, roomID: route.id)!), route: route, event: "$review",
            title: "确认任务交付")
        precondition(review.confirmation(allow: true) == .deliver && review.confirmation(allow: false) == .reject)
        precondition(a.confirmation(allow: true) == .approve && !WatchConfirmation.stop.positive)
        try await service.perform(.decide(review, true), on: Board(cards: [review]), transaction: "review")
        let userID = "@admin:matrix.example:18080"
        precondition(watchDisplayName(userID: userID, profile: " Admin ") == "Admin")
        for label in [nil, " ", userID, "@other:example"] {
            precondition(watchDisplayName(userID: userID, profile: label) == "admin")
        }
        precondition(Board.sampleReview.heading == "手表提醒验证")
        let sample = Board.sample
        let run = sample.active[0]
        let question = sample.pending[1]
        try await service.perform(.answer(question, ["0": ["Web", "iOS"]], [:]), on: sample, transaction: "ask")
        try await service.perform(.control(run, nil), on: sample, transaction: "stop")
        try await service.perform(.control(run, "继续"), on: sample, transaction: "steer")
        for intent in [
            Intent.decide(a, true), .control(run, nil), .send(route, "ok", nil), .answer(question, [:], [:]),
        ] {
            do {
                try await service.perform(intent, on: Board(), transaction: "invalid")
                fatalError("stale action accepted")
            } catch WatchError.stale {}
        }
        for (severity, tool, expiry) in [
            ("HIGH", "read_file", 4_102_444_800_000), ("low", "shell", 4_102_444_800_000), ("low", "read_file", 1),
        ] {
            let message = ChatMessage(
                id: "$x", sender: route.agent, timestamp: 1, body: "approval",
                content: [
                    "org.agentteams.approval": .object([
                        "version": .number(1), "runtime": .string("openclaw"), "status": .string("pending"),
                        "request_id": .string("x"), "tool_name": .string(tool), "severity": .string(severity),
                        "expires_at": .number(Double(expiry)),
                    ])
                ])
            precondition(Approval(message: message, roomID: route.id)?.watchAllowed == false)
        }
        precondition(Stub.sends == 7)
        print("PASS: board, task review, pause and resume, 7 message contracts, 5 stale actions, 3 risk and expiry cases")
    }
}
