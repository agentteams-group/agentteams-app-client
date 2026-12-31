import Foundation

extension Array where Element == BoardTask {
    // Matrix may have supplied a generated room name before the board loaded.
    public func chatTitle(room: String, fallback: String) -> String {
        let raw = fallback.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let match = raw.wholeMatch(of: #/(?i:TASK)[:：]\s*(\S+)/#) else { return fallback }
        let id = String(match.1)
        let matches = filter { $0.roomID == room && $0.taskID == id }
        guard matches.count == 1, let task = matches.first else { return "任务会话" }
        let title = task.title.trimmingCharacters(in:.whitespacesAndNewlines)
        return title.isEmpty || title == raw || title == id ? "任务会话" : title
    }
}

public struct TaskDelivery: Sendable {
    public let taskID, path: String

    public func resolve(room: String, index: [TaskRecord], tasks: [BoardTask]) -> (task: BoardTask, node: String?)? {
        let matches = index.filter {
            $0.task_id == taskID && ($0.room_id == room || $0.room_id == "room:" + room)
        }
        guard matches.count == 1, let record = matches.first else { return nil }
        let execution = record.task_kind == "execution"
        let main = execution ? record.main_task_id : record.task_id
        let candidates = tasks.filter {
            $0.taskID == main && $0.teamID == record.team_id && $0.roomID == room
        }
        guard candidates.count == 1, let task = candidates.first else { return nil }
        return (task, execution ? record.title ?? taskID : nil)
    }
}

extension ChatMessage {
    public var delivery: TaskDelivery? {
        guard let file = attachment, content["msgtype"] == .string("m.file") || file.isVideo,
              let meta = content["org.agentteams.task_artifact"]?.object, meta["kind"] == .string("output"),
              let task = meta["taskId"]?.string, !task.isEmpty, let path = meta["name"]?.string,
              path.components(separatedBy:"/").last == file.name else { return nil }
        return TaskDelivery(taskID:task,path:path)
    }
}

public struct ReviewReport: Sendable {
    public struct Issue: Identifiable, Sendable {
        public let id, severity, anchor: String
        public let repro, owner: String?
    }

    public let round: Double
    public let verdict, title: String
    public let summary, projectID: String?
    public let issues: [Issue]
    public var blockers: Int { issues.filter { $0.severity == "阻断" }.count }
    public var roundLabel: String { "第 " + (Int(exactly:round).map(String.init) ?? String(round)) + " 轮" }

    public init?(_ payload: [String:JSONValue]) {
        guard case .number(let round) = payload["round"], round.isFinite, round >= 1,
              let key = payload["verdict"]?.string,
              let verdict = ["pass":"审查通过","revision_needed":"需修订","blocked":"阻塞"][key],
              case .array(let values) = payload["issues"] else { return nil }
        func text(_ value: JSONValue?) -> String? {
            guard let string = value?.string, !string.isEmpty else { return nil }
            return string
        }
        var seen = Set<String>()
        issues = values.compactMap { issue in
            guard let fields = issue.object, let id = text(fields["id"]),
                  let severity = ["blocker":"阻断","suggestion":"建议"][fields["severity"]?.string ?? ""],
                  seen.insert(id).inserted else { return nil }
            return Issue(id:id,severity:severity,anchor:text(fields["anchor"]) ?? id,
                         repro:text(fields["repro"]),owner:text(fields["owner_node"]))
        }
        guard !issues.isEmpty else { return nil }
        self.round = round
        self.verdict = verdict
        title = text(payload["title"]) ?? "审查报告"
        summary = text(payload["summary"])
        projectID = text(payload["project_id"])
    }

    // Legacy controller reviews wrap the entire public note in one issue.
    public func conversationNote(body: String) -> String? {
        guard title == "审查报告", summary == nil, projectID == nil, issues.count == 1,
              let issue = issues.first, issue.repro == nil, issue.owner != nil,
              issue.anchor == body, !body.isEmpty else { return nil }
        return body
    }

    public func repairText(selected: Set<String>, event: String) -> String? {
        let picked = issues.filter { selected.contains($0.id) }
        guard !picked.isEmpty else { return nil }
        var lines = ["【修复派单 · \(roundLabel)】", "请处理以下 \(picked.count) 个审查问题（原报告事件 \(event)）：", ""]
        for (index, issue) in picked.enumerated() {
            lines.append("\(index+1). [\(issue.severity)] \(issue.anchor)")
            if let repro = issue.repro { lines.append("   复现：" + repro) }
            if let owner = issue.owner { lines.append("   责任节点：" + owner) }
        }
        return lines.joined(separator:"\n")
    }
}
