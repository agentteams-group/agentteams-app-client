import Foundation

enum WatchError: LocalizedError {
    case stale, credentials, blank
    var errorDescription: String? {
        switch self {
        case .stale: return "权限或内容已变化，请刷新后确认。"
        case .credentials: return "无法保存登录信息，请解锁手表。"
        case .blank: return "请先填写内容。"
        }
    }
}

enum Intent {
    case persist(Card, String, String, deadline: Date? = nil, maxTokens: Int64? = nil)
    case send(Destination, String, Card?)
    case decide(Card, Bool)
    case answer(Card, [String: Set<String>], [String: String])
    case control(Card, String?)
}

extension Board {
    static func assemble(
        _ matrix: MatrixState, user: String, profile: Profile, managers: [Assistant],
        workers: [Assistant], teams: [Team], tasks: [TaskRecord]
    ) -> Board {
        var board = Board(health: ModelHealthNotice.collect(managers, user: user))
        let known = managers + workers + teams.flatMap { $0.workerMembers ?? [] }
        let agents = Set(known.compactMap(\.matrixUserID)).subtracting([user])
        let joined = Set(matrix.rooms.keys)
        let reserved = Set(
            managers.flatMap { [$0.roomID, $0.leaderDMRoomID].compactMap { $0 } } + teams.compactMap(\.leaderDMRoomID))
        func add(_ id: String, _ name: String, _ agent: String?) {
            guard let agent, let room = matrix.rooms[id], room.canPostMessage(user: user),
                room.members[agent] != nil, !board.destinations.contains(where: { $0.id == id })
            else { return }
            board.destinations.append(Destination(id: id, name: name, agent: agent))
        }
        if profile.permissionLevel == 1 {
            for manager in managers where !teams.contains(where: { $0.leaderName == manager.name }) {
                for id in [manager.roomID, manager.leaderDMRoomID].compactMap({ $0 })
                where !teams.contains(where: { $0.leaderDMRoomID == id }) {
                    add(id, "Teami", manager.matrixUserID)
                }
            }
        }
        for team in teams {
            if let id = team.leaderRoom(name: profile.name, userID: user, joined: joined) {
                let leader = known.first { $0.name == team.leaderName && ($0.team == nil || $0.team == team.name) }
                add(id, team.title, leader?.matrixUserID)
            }
        }
        for room in matrix.rooms.values.sorted(by: { $0.lastActivity > $1.lastActivity }) {
            let direct = board.destinations.first { $0.id == room.id }
            guard room.canPostMessage(user: user), !reserved.contains(room.id) || direct != nil else { continue }
            func route(_ sender: String) -> Destination {
                let agentName = managers.first?.matrixUserID == sender ? "Teami" : known.first { $0.matrixUserID == sender }?.name
                let name = direct?.name ?? agentName ?? room.members[sender] ?? sender
                return Destination(id: room.id, name: name, agent: sender)
            }
            let messages = room.messages
            let mention = room.latestMention(for: user)
            let reminders = Set(room.reminders(for: user).map(\.id))
            for m in messages.reversed() where m.sender != user && room.members[m.sender] != nil {
                let target = route(m.sender)
                if agents.contains(m.sender) {
                    if let a = Approval(message: m, roomID: room.id) {
                        let recipients = m.content["m.mentions"]?.object?["user_ids"]?.strings ?? []
                        guard recipients.isEmpty ? a.taskID == nil : recipients.contains(user) else { continue }
                        if a.status(in: messages, user: user) == .pending {
                            board.cards.append(
                                Card(
                                    kind: .approval(a), route: target, event: m.id,
                                    title: a.taskID == nil ? a.tool : m.body,
                                    reason: a.taskID == nil && m.body != a.tool && !m.body.isEmpty ? m.body : nil))
                        }
                        continue
                    }
                    let questions = QuestionRequest.parse(m, roomID: room.id)
                    let teamName = known.first { $0.matrixUserID == m.sender }?.team
                    let admin = teams.contains { $0.name == teamName && $0.isAdmin(name: profile.name, userID: user) }
                    for q in questions
                    where q.canAnswer(user: user, admin: admin)
                        && q.responseDeadline > Date.now.timeIntervalSince1970 * 1000
                        && q.status(in: messages, user: user) == .pending
                    {
                        board.cards.append(
                            Card(kind: .question(q), route: target, event: m.id, title: q.questions[0].text))
                    }
                    if !questions.isEmpty { continue }
                }
                if reminders.contains(m.id) && agents.contains(m.sender) || m.id == mention {
                    board.cards.append(
                        Card(
                            kind: reminders.contains(m.id) ? .reminder : .mention, route: target, event: m.id,
                            title: m.body))
                } else if let direct, direct.agent == m.sender, m.id == messages.last?.id, !m.body.isEmpty,
                    m.execution == nil, m.content["org.agentteams.approval"] == nil
                {
                    board.cards.append(Card(kind: .message, route: direct, event: m.id, title: m.body))
                }
            }
            for run in room.executions(user: user, agents: agents)
            where room.stopRequest(run, user: user) != .waiting
                && room.canSendEvent(run.group ? "com.agentteams.group_control" : "m.room.message", user: user)
            {
                let summary = messages.last { run.matches($0, room: room.id) && !$0.body.isEmpty }?.body
                board.cards.append(
                    Card(kind: .run(run), route: route(run.agent), event: run.id, title: summary ?? room.name))
            }
        }
        for task in tasks.prefix(40) {
            guard let status = task.status, let title = task.title, task.task_kind != "execution",
                [.completed, .blocked, .active, .review, .paused].contains(TaskStage(status: status)) || ["assigned","planned"].contains(status)
            else { continue }
            let phase = TaskPersist.taskStatus(status, watch: task.persist)
            let route = Destination(id: task.team_id ?? "", name: TaskStage.label(phase), agent: "")
            board.cards.append(
                Card(kind: .task, route: route, event: (task.project_id ?? "") + "/" + task.task_id, title: title,
                     trackedTask: task.task_kind == "main" && (["planned","assigned","in_progress","submitted"].contains(status) || task.persist != nil) ? task : nil,
                     managesTask: TaskRecord.merge([task], workflow: []).first?.mayManageTask(profile: profile, userID: user, teams: teams) == true))
        }
        return board
    }
}

struct WatchService {
    let api: APIClient
    let session: AccountSession

    func load() async throws -> Board {
        let profile = try await api.me(session)
        async let managers = profile.permissionLevel == 1 ? api.managers(session).managers ?? [] : []
        async let teams = api.teams(session)
        async let workers = api.workers(session)
        async let archived = api.archived(session)
        async let tasks = try? api.tasks(session)
        // A bounded timeline with full membership avoids mistaking a lazy-loaded group for a DM.
        let filter =
            #"{"room":{"timeline":{"limit":50},"state":{"types":["m.room.name","m.room.member","m.room.encryption","m.room.power_levels"]}},"presence":{"types":[]}}"#
        let sync = try await api.request(
            SyncResponse.self, server: session.matrix, path: ["_matrix", "client", "v3", "sync"],
            token: session.accessToken, query: ["timeout": "0", "filter": filter])
        var matrix = MatrixState()
        matrix.apply(sync, userID: session.userID)
        for room in try await archived { matrix.rooms.removeValue(forKey: room.id) }
        return try await Board.assemble(
            matrix, user: session.userID, profile: profile, managers: managers,
            workers: workers.workers ?? [], teams: teams.teams ?? [], tasks: tasks?.tasks ?? [])
    }

    func perform(_ intent: Intent, on fresh: Board, transaction: String) async throws {
        let user = session.userID
        func post(_ route: Destination, _ body: String, _ extra: [String: JSONValue], mention: Bool = true) async throws
        {
            let prefix = mention ? "@" + route.agent.dropFirst().prefix(while: { $0 != ":" }) + " " : ""
            _ = try await api.send(
                session, room: route.id, body: String(prefix) + body, transactionID: transaction,
                mention: mention ? route.agent : nil, extra: extra)
        }
        switch intent {
        case .persist(let card, let mode, let target, let deadline, let maxTokens):
            guard fresh.recent.contains(card), card.managesTask, let record = card.trackedTask,
                  let task = TaskRecord.merge([record], workflow: []).first else { throw WatchError.stale }
            _ = try await api.setPersist(session, task: task, mode: mode, goal: target,
                                         current: record.persist, deadline: deadline, maxTokens: maxTokens)
        case .send(let route, let text, let parent):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WatchError.blank }
            if let parent {
                guard fresh.recent.contains(parent), parent.route == route, !route.agent.isEmpty else {
                    throw WatchError.stale
                }
                try await post(
                    route, text,
                    ["m.relates_to": .object(["m.in_reply_to": .object(["event_id": .string(parent.event)])])])
            } else {
                guard fresh.destinations.contains(route) else { throw WatchError.stale }
                try await post(route, text, [:])
            }
        case .decide(let card, let allow):
            guard fresh.pending.contains(card), case .approval(let a) = card.kind, a.watchAllowed else {
                throw WatchError.stale
            }
            if a.taskID != nil {
                try await api.decideTask(session, approval: a, allow: allow)
            } else {
                try await post(card.route, a.command(approve: allow), a.answerContent(approve: allow, actor: user))
            }
        case .answer(let card, let selection, let custom):
            guard fresh.pending.contains(card), case .question(let q) = card.kind,
                q.responseDeadline > Date.now.timeIntervalSince1970 * 1000
            else { throw WatchError.stale }
            guard let (body, content) = q.response(selected: selection, custom: custom, actor: user) else {
                throw WatchError.blank
            }
            try await post(card.route, body, content)
        case .control(let card, let text):
            guard fresh.active.contains(card), case .run(let run) = card.kind, text == nil ? run.stop : run.steer else {
                throw WatchError.stale
            }
            if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw WatchError.blank }
            var content = run.control(stop: text == nil, transaction: transaction)
            let body = text ?? "停止执行"
            if run.group {
                content["body"] = .string(body)
                try await api.groupControl(session, room: card.route.id, transactionID: transaction, content: content)
            } else {
                try await post(card.route, body, content, mention: false)
            }
        }
    }
}
