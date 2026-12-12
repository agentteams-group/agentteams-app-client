import SwiftUI
import ATCore

enum SectionID: String, CaseIterable {
    case assistant = "助手", teams = "我的团队", work = "工作台"
    var symbol: String {
        switch self {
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

struct Draft {
    var text = ""
    var target = ""
    var quote: ChatMessage?
    var edit: ChatMessage?
    var thread: String?
    var transaction = UUID().uuidString
}

@MainActor @Observable final class Workspace {
    let api = APIClient()
    private let vault = SessionVault()
    var signed: LoginSession?
    var session: AccountSession? { signed?.account }
    let portraits = PortraitCache()
    let temporary: Bool
    var profile: Profile?
    var matrix = MatrixState()
    var managers: [Object] = []
    var workers: [Object] = []
    var teams: [Object] = []
    var tasks: [Object] = []
    var archived: [Object] = []
    var work = WorkSelection()
    var preview: WorkFile?
    var records: [WorkItemRecord] { tasks.map(WorkItemRecord.init) }
    func openRoom(_ id: String) {
        guard let row = conversations.first(where:{ $0.id == id }) else { error = "尚未加入该房间，或房间已不可用。"; return }
        section = row.assistant ? .assistant : .teams
        selected = id
    }
    func openTask(_ item: WorkItemRecord) {
        work.page = .tasks
        if !item.matches(work.query) { work.query = "" }
        if !work.project.isEmpty && work.project != item.group { work.project = item.group }
        work.archive = archived.contains { $0.text("room_id") == item.room }
        work.task = item.id
        section = .work
    }
    var section = SectionID.assistant
    var selections: [SectionID:String] = [:]
    var drafts: [String:Draft] = [:]
    var sending: Set<String> = []
    var hydrating: Set<String> = []
    var hydrated: Set<String> = []
    var submitted: Set<String> = []
    var submitting: Set<String> = []
    var attempts: [String:(Object,String)] = [:]
    var resourceError: String?
    var syncError: String?
    var error: String?
    var loading = false
    var search = ""
    init(restore:Bool = true) {
        temporary = !restore
        guard restore else { return }
        do { signed = try vault.load() }
        catch { self.error = error.localizedDescription }
    }

    var user: String { session?.userID ?? "" }
    var agentIDs: Set<String> { Set((managers + workers).compactMap { $0["matrixUserID"]?.string }) }
    var selected: String? {
        get { selections[section] }
        set { selections[section] = newValue }
    }
    var room: ChatRoom? { selected.flatMap { matrix.rooms[$0] } }

    var conversations: [Conversation] {
        var result: [Conversation] = []
        var used: Set<String> = []
        func add(_ id: String, _ title: String, _ subtitle: String, _ assistant: Bool = false) {
            guard !id.isEmpty, matrix.rooms[id] != nil, used.insert(id).inserted else { return }
            result.append(Conversation(id:id,title:title,subtitle:subtitle,assistant:assistant))
        }
        for team in teams where team["admin"]?.object?.text("name") == profile?.name {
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
        let times = matrix.rooms.mapValues { $0.lastActivity }
        return result.sorted { (times[$0.id] ?? 0) > (times[$1.id] ?? 0) }
    }

    func login(matrix: String, controller: String, user: String, password: String) async {
        loading = true
        defer { loading = false }
        do {
            let server = try ServerAddress(matrix)
            let controller = try ServerAddress(controller)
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
            signed = result
        } catch { self.error = error.localizedDescription }
    }

    func logout(expired: Bool = false) async {
        guard let previous = signed else { return }
        do { if !temporary { try vault.clear() } } catch { self.error = error.localizedDescription; return }
        signed = nil
        portraits.clear()
        matrix = MatrixState()
        profile = nil
        selections = [:]; drafts = [:]; managers = []; workers = []; teams = []; tasks = []
        submitted = []; hydrated = []; hydrating = []; sending = []
        submitting = []; attempts = [:]
        archived = []; work = WorkSelection(); preview = nil
        resourceError = nil; syncError = nil; search = ""; section = .assistant
        if expired { error = "登录已失效，请重新登录。" }
        await Dashboard.logout(previous)
    }

    func connect(_ s: AccountSession) async {
        async let resources: Void = refreshLoop(s)
        while !Task.isCancelled && s.id == session?.id {
            do {
                let sync = try await api.sync(s,since:matrix.nextBatch)
                guard !Task.isCancelled, s.id == session?.id else { break }
                matrix.apply(sync)
                syncError = nil
                for id in sync.rooms?.leave?.keys.map({$0}) ?? [] {
                    drafts[id] = nil; hydrated.remove(id)
                    selections = selections.filter { $0.value != id }
                }
                selectInitial()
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
        for (key,path) in [("managers",\Workspace.managers),("teams",\Workspace.teams),
                           ("workers",\Workspace.workers),("tasks",\Workspace.tasks)] {
            do {
                let value = try await api.list(s,key)
                guard session?.id == s.id else { return }
                self[keyPath:path] = value
            } catch {
                guard session?.id == s.id else { return }
                if case APIError.http(403,_) = error { self[keyPath:path] = [] }
                failures.append("\(key) · \(error.localizedDescription)")
            }
        }
        if let list = try? await api.controllerJSON(s,["task-rooms","archived"]), session?.id == s.id {
            archived = list.rows("rooms")
        }
        guard session?.id == s.id else { return }
        resourceError = failures.isEmpty ? nil : failures.joined(separator:"\n")
        selectInitial()
    }

    func selectInitial() {
        if section != .work, selected == nil {
            selected = conversations.first { $0.assistant == (section == .assistant) }?.id
        }
    }

    func perform(_ operation: (AccountSession) async throws -> Void) async {
        guard let s = session else { return }
        do { try await operation(s) }
        catch {
            guard s.id == session?.id, !Task.isCancelled else { return }
            if (error as? APIError)?.isUnauthorized == true { await logout(expired:true) }
            else { self.error = error.localizedDescription }
        }
    }

    func loadState(_ id: String) async {
        guard !hydrated.contains(id), hydrating.insert(id).inserted else { return }
        defer { hydrating.remove(id) }
        await perform { s in
            let events = try await api.roomState(s,room:id)
            guard s.id == session?.id, matrix.rooms[id] != nil else { return }
            matrix.rooms[id]?.ingest(events)
            hydrated.insert(id)
        }
    }

    func older(_ id: String) async {
        guard let cursor = matrix.rooms[id]?.previousBatch else { return }
        await perform { s in
            let page = try await api.messages(s,room:id,from:cursor)
            guard s.id == session?.id, cursor == matrix.rooms[id]?.previousBatch else { return }
            matrix.rooms[id]?.ingest((page.chunk ?? []).filter { ["m.room.message","m.room.redaction"].contains($0.type) })
            matrix.rooms[id]?.previousBatch = page.end == cursor ? nil : page.end
        }
    }

    func markRead(_ id: String, event: String) async {
        guard let s = session, selected == id, NSApp.isActive, NSApp.keyWindow != nil else { return }
        do {
            try await api.markRead(s,room:id,event:event)
            guard session?.id == s.id, let room = matrix.rooms[id], let last = room.messages.last,
                  room.receipt(for:last) == event else { return }
            matrix.rooms[id]?.unread = 0; matrix.rooms[id]?.highlights = 0
        } catch { /* Preserve unread state until a successful receipt. */ }
    }

    func send(_ id: String, run: Execution? = nil, stop: Bool = false) async {
        guard let room = matrix.rooms[id], !room.encrypted, let s = session, sending.insert(id).inserted else { return }
        defer { sending.remove(id) }
        let draft = drafts[id] ?? Draft()
        let transaction = stop ? UUID().uuidString : draft.transaction
        var body = stop ? "停止" : draft.text
        guard !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        var extra: Object = [:]
        if let run {
            guard Execution.active(room,user:user,agents:agentIDs).contains(run),
                  stop ? run.stop : run.steer else { error = "运行状态已改变，请检查后重试。"; return }
            extra = run.control(stop ? "stop" : "steer",transaction:transaction)
        }
        if let edit = draft.edit, !stop {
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
        await perform { _ in
            let target = draft.target.isEmpty ? nil : draft.target
            _ = try await api.send(s,room:id,body:body,transactionID:transaction,mention:target,extra:extra)
            guard session?.id == s.id, !stop, drafts[id]?.transaction == transaction else { return }
            var next = Draft()
            next.thread = draft.thread
            drafts[id] = next
        }
    }
}
