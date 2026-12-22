import Foundation

struct Destination: Identifiable, Equatable {
    let id: String
    let name: String
    let agent: String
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
    var id: String {
        if case .question(let q) = kind { return "question/" + q.id + "/" + event }
        return label + "/" + route.id + "/" + event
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
    var destinations: [Destination] = []
    var cards: [Card] = []
    var pending: [Card] { cards.filter(\.pending) }
    var active: [Card] { cards.filter(\.active) }
    var recent: [Card] { cards.filter { !$0.pending && !$0.active } }
}

#if DEBUG
    extension Board {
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
