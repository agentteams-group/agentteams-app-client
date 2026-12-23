import Foundation

struct Destination: Identifiable, Equatable {
    let id: String
    let name: String
    let agent: String
}

func watchDisplayName(userID: String, profile: String?) -> String {
    let label = profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !label.isEmpty && label != userID && !(label.hasPrefix("@") && label.contains(":")) {
        return label
    }
    let local = userID.hasPrefix("@") ? userID.dropFirst() : userID[...]
    return String(local.prefix { $0 != ":" })
}

enum WatchConfirmation: String, Identifiable {
    case approve, deliver, reject, stop
    var id: String { rawValue }
    var positive: Bool { self == .approve || self == .deliver }
    var title: String {
        switch self {
        case .approve: return "确认批准一次"
        case .deliver: return "确认批准交付"
        case .reject: return "确认拒绝"
        case .stop: return "确认停止执行"
        }
    }
}

struct Card: Identifiable, Equatable {
    enum Kind: Equatable {
        case approval(Approval)
        case question(QuestionRequest)
        case run(Execution)
        case reminder, mention, task, message
    }
    let kind: Kind
    let route: Destination
    let event: String
    let title: String
    var reason: String? = nil
    var trackedTask: TaskRecord? = nil
    var managesTask = false
    var id: String {
        if case .question(let q) = kind { return "question/" + q.id + "/" + event }
        return label + "/" + route.id + "/" + event
    }
    var heading: String {
        let suffix = " · 待你确认"
        if case .approval(let a) = kind, a.taskID != nil, title.hasSuffix(suffix) {
            return String(title.dropLast(suffix.count))
        }
        return title
    }
    func confirmation(allow: Bool) -> WatchConfirmation {
        guard allow else { return .reject }
        if case .approval(let a) = kind, a.taskID != nil { return .deliver }
        return .approve
    }
    var pending: Bool {
        switch kind {
        case .approval, .question: return true
        default: return false
        }
    }
    var active: Bool {
        if case .run = kind { return true }
        return false
    }
    var label: String {
        switch kind {
        case .approval: return "审批"
        case .question: return "提问"
        case .run: return "执行中"
        case .reminder: return "提醒"
        case .mention: return "@我"
        case .task: return "任务"
        case .message: return "消息"
        }
    }
}

struct Board {
    var health: [ModelHealthNotice] = []
    var destinations: [Destination] = []
    var cards: [Card] = []
    var pending: [Card] { cards.filter(\.pending) }
    var active: [Card] { cards.filter(\.active) }
    var recent: [Card] { cards.filter { !$0.pending && !$0.active } }
}

#if DEBUG
    extension Board {
        static var sampleReview: Card {
            let agent = Destination(id: "!dev", name: "Engineer", agent: "@dev:demo")
            let message = ChatMessage(
                id: "$review", sender: agent.agent, timestamp: 1, body: "手表提醒验证 · 待你确认",
                content: ["org.agentteams.approval": .object([
                    "version": .number(1), "runtime": .string("task"), "status": .string("pending"),
                    "request_id": .string("task-review-v1:demo"), "context_id": .string("v1"),
                    "tool_name": .string("确认任务交付"), "parameters": .string("执行节点 demo"),
                    "task_id": .string("demo"), "reply_format": .string("task_review"),
                    "risk_details": .string("队长验收通过后将启动后续步骤，可能产生费用。拒绝会暂停后续执行。")
                ])])
            return Card(kind: .approval(Approval(message: message, roomID: agent.id)!), route: agent,
                        event: message.id, title: message.body)
        }

        static var sample: Board {
            let route = Destination(id: "!demo", name: "Manager", agent: "@manager:demo")
            let agent = Destination(id: "!dev", name: "Engineer", agent: "@dev:demo")
            let msg = ChatMessage(
                id: "$test", sender: agent.agent, timestamp: Date.now.timeIntervalSince1970 * 1000,
                body: "读取测试报告",
                content: [
                    "org.agentteams.approval": .object([
                        "version": .number(1), "runtime": .string("openclaw"), "status": .string("pending"),
                        "request_id": .string("example"), "tool_name": .string("read_file"), "severity": .string("low"),
                        "parameters": .string("test-report.md"),
                    ])
                ])
            let approval = Approval(message: msg, roomID: agent.id)!
            let q = ChatMessage(
                id: "$q", sender: route.agent, timestamp: msg.timestamp, body: "选择测试范围",
                content: [
                    "org.agentteams.run": .object([
                        "version": .string("1"),
                        "blocks": .array([
                            .object([
                                "type": .string("confirmation"), "confirmation_id": .string("q"),
                                "question": .string("需要测试哪些端？"), "multi_select": .bool(true),
                                "options": .array(
                                    ["Web", "iOS", "Android"].map {
                                        .object(["id": .string($0), "label": .string($0)])
                                    }),
                            ])
                        ]),
                    ])
                ])
            var room = ChatRoom(id: agent.id)
            room.members = [agent.agent: agent.name, "@me:demo": "Me"]
            room.ingest([
                MatrixEvent(
                    event_id: "$run", sender: agent.agent, type: "m.room.message",
                    origin_server_ts: msg.timestamp, state_key: nil, redacts: nil,
                    content: [
                        "body": .string("正在分析日志"), "msgtype": .string("m.text"),
                        "com.agentteams.execution": .object([
                            "run_id": .string("run"), "status": .string("running"),
                            "capabilities": .array([.string("steer"), .string("stop")]),
                        ]),
                    ])
            ])
            var board = Board(destinations: [route, agent])
            board.cards.append(Card(kind: .approval(approval), route: agent, event: msg.id, title: "读取测试报告",
                reason: "核对登录失败的测试用例，定位报错原因。"))
            if let question = QuestionRequest.parse(q, roomID: route.id).first {
                board.cards.append(Card(kind: .question(question), route: route, event: q.id, title: q.body))
            }
            if let run = room.executions(user: "@me:demo", agents: [agent.agent]).first {
                board.cards.append(Card(kind: .run(run), route: agent, event: "$run", title: "排查登录失败的原因"))
            }
            board.cards.append(Card(kind: .reminder, route: route, event: "$reminder", title: "周报已整理好，请确认。"))
            return board
        }
    }
#endif
