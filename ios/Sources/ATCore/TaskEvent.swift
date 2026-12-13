import Foundation

public struct TaskEvent: Identifiable, Sendable {
    public let nodeID: String?
    public let date: Date
    public let label: String
    public let actor, note: String?
    private let index, order: Int
    public var id: String { "\(nodeID ?? "")/\(index)" }

    public static func date(_ value: JSONValue?) -> Date? {
        switch value {
        case let .number(ms) where ms.isFinite && ms > 0:
            return Date(timeIntervalSince1970:ms / 1000)
        case let .string(text):
            let date = (try? Date(text,strategy:.iso8601)) ??
                (try? Date(text,strategy:.iso8601.time(includingFractionalSeconds:true)))
            return (date?.timeIntervalSince1970 ?? 0) > 0 ? date : nil
        default: return nil
        }
    }

    public static func timeline(root: [String:JSONValue], nodes: [String:[String:JSONValue]]) -> [Self] {
        var result = events(root,node:nil)
        for (id, meta) in nodes { result += events(meta,node:id) }
        return result.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.nodeID != $1.nodeID { return ($0.nodeID ?? "") < ($1.nodeID ?? "") }
            if $0.order != $1.order { return $0.order > $1.order }
            return $0.index > $1.index
        }
    }

    private static func events(_ meta: [String:JSONValue], node: String?) -> [Self] {
        var result: [Self] = []
        var created = false
        var completed = false
        if case let .array(history) = meta["history"] {
            for (index, entry) in history.enumerated() {
                guard let fields = entry.object, let time = date(fields["ts"]) else { continue }
                let action = fields["action"]?.string ?? ""
                let to = fields["to"]?.string ?? ""
                let unchanged = fields["from"] == fields["to"]
                let label: String
                if action == "create_task" || action == "task_created" { label = "任务创建"; created = true }
                else if action == "report_progress" { label = "汇报进度" }
                else if action == "request_attention" { label = "请求协助" }
                else if action.hasPrefix("amend:") && unchanged { label = "补充任务" }
                else if ["in_progress","in-progress","running"].contains(to) { label = unchanged ? "更新执行状态" : "开始执行" }
                else if to == "prepared" { label = "准备执行" }
                else if to == "submitted" { label = "提交结果" }
                else if to == "blocked" && action == "review_task" { label = "验收未通过 · 阻塞" }
                else if to == "revision" { label = "要求返工" }
                else if to == "completed" && action == "review_task" { label = "验收通过" }
                else { label = TaskStage(status:to) == .unknown ? "任务更新" : TaskStage.label(to) }
                if to == "completed" { completed = true }
                var note = fields["note"]?.string
                if (note ?? "").isEmpty, to == "cancelled" { note = meta["cancel_reason"]?.string }
                if (note ?? "").isEmpty, action.hasPrefix("amend:") {
                    note = String(action.dropFirst(6)).trimmingCharacters(in:.whitespacesAndNewlines)
                }
                var order = index + 1
                if case let .number(seq) = fields["seq"], let n = Int(exactly:seq), n > 0 { order = n }
                result.append(Self(nodeID:node,date:time,label:label,actor:fields["actor"]?.string,note:note,index:index,order:order))
            }
        }
        if !created, let start = date(meta["created_at"]) {
            result.append(Self(nodeID:node,date:start,label:"任务创建",actor:nil,note:nil,index:-1,order:0))
        }
        if !completed, let end = date(meta["completed_at"]) {
            result.append(Self(nodeID:node,date:end,label:"已完成",actor:nil,note:nil,index:-2,order:Int.max))
        }
        return result
    }
}

extension APIClient {
    package func taskMetadata(_ s: AccountSession, task: BoardTask, node: String? = nil) async throws -> [String:JSONValue] {
        let fields = try await detail([String:JSONValue].self,s,task:task,part:"meta",node:node)
        func matches(_ key: String, _ expected: String?) -> Bool {
            guard let value = fields[key]?.string, !value.isEmpty else { return true }
            return value == expected
        }
        guard matches("task_id",node ?? task.taskID), matches("team_id",task.teamID),
              matches("project_id",task.projectID), node == nil || matches("main_task_id",task.taskID)
        else { throw APIError.invalidResponse }
        return fields
    }

    // Keep independent node failures out of the successful history, so only missing nodes need retrying.
    package func nodeHistory(_ s: AccountSession, task: BoardTask, ids: [String],
                             attempts: [TaskAttempt] = []) async -> [String:[String:JSONValue]] {
        await withTaskGroup(of:(String,[String:JSONValue]?).self) { group in
            var result = [String:[String:JSONValue]]()
            var pending = Set(ids).makeIterator()
            func enqueue() {
                guard !Task.isCancelled, let id = pending.next() else { return }
                group.addTask { (id,try? await self.taskMetadata(s,task:task,node:id)) }
            }
            for _ in 0..<4 { enqueue() }
            for await (id, fields) in group {
                if let fields, attempts.first(where:{ $0.id == id })?.matches(fields,task:task) != false {
                    result[id] = fields
                }
                enqueue()
            }
            return result
        }
    }
}
