import Foundation

public struct Execution: Equatable, Sendable, Identifiable {
    public let agent, run, status: String
    public let group, steer, stop, media: Bool
    public var id: String { agent + "/" + run }

    public func control(stop: Bool, transaction: String) -> [String: JSONValue] {
        var target: [String: JSONValue] = ["agent_id": .string(agent), "run_id": .string(run)]
        let action = JSONValue.string(stop ? "stop" : "steer")
        if group {
            return ["version": .number(1), "action": action, "targets": .array([.object(target)]),
                    "transaction_id": .string(transaction.replacingOccurrences(of: "-", with: "").lowercased())]
        }
        target["action"] = action
        return ["com.agentteams.control": .object(target)]
    }
}

/// One value per room and signed-in session. Reserve the receipt before awaiting HTTP delivery.
public struct QueueRelease: Sendable {
    private var last: String?
    public init() {}

    public mutating func consume(_ execution: Execution?, for agent: String) -> Bool {
        guard let execution, !execution.group, execution.agent == agent, execution.status == "completed",
              last != execution.id else { return false }
        last = execution.id
        return true
    }
}

extension ChatMessage {
    public var assistantWake: Bool {
        guard content["msgtype"] == .string("m.notice"),
              let meta = content["org.agentteams.coordination"]?.object?["channel_meta"]?.object else { return false }
        return meta["sender_id"]?.string == sender && meta["agent_matrix_user_id"]?.string == sender &&
            meta["teamharness_coordination"]?.object?["kind"] == .string("assistant_digest")
    }

    public var runID: String? { content["org.agentteams.run"]?.object?["run_id"]?.string ?? content["org.agentteams.run_id"]?.string }
    public var blocks: [[String: JSONValue]] {
        guard let run = content["org.agentteams.run"]?.object, run["version"] == .string("1"),
              case .array(let blocks) = run["blocks"] else { return [] }
        return blocks.compactMap(\.object)
    }
    public var assignment: String? {
        let text = body.replacingOccurrences(of: #"^(?:@\S+\s+)+"#, with: "", options: .regularExpression)
        if let range = text.range(of: #"^TASK_(COMPLETED|ASSIGNED|REVISION_NEEDED|BLOCKED|INTERRUPTED):\s*"#, options: .regularExpression) {
            return text[range.upperBound...].split(whereSeparator: \.isWhitespace).first.map(String.init)
        }
        let parts = text.components(separatedBy: "**")
        return parts.count > 2 && parts[0] == "You are assigned task " && parts[2].hasPrefix(":") ? parts[1] : nil
    }

    fileprivate var finalAnswer: Bool {
        guard !streaming, threadID == nil, content["org.agentteams.answer_preview"] != .bool(true) else { return false }
        if content["org.agentteams.progress_only"] != .bool(true) { return !body.isEmpty }
        guard content["msgtype"] == .string("m.text") else { return false }
        if replyID != nil && content["org.agentteams.reply_txn"]?.string?.hasPrefix("matrix-reply:") == true { return true }
        return blocks.contains {
            $0["type"] == .string("text") && $0["isStreaming"] != .bool(true) &&
                $0["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    public var streaming: Bool {
        guard !stopped else { return false }
        if ["org.agentteams.streaming", "m.streaming", "streaming"].contains(where: { content[$0] == .bool(true) }) { return true }
        if let live = content["org.matrix.msc4357.live"], live != .null { return true }
        return ["streaming", "in_progress"].contains((content["org.agentteams.status"] ?? content["status"])?.string ?? "")
    }
    public var execution: [String: JSONValue]? { content["com.agentteams.execution"]?.object }
}

extension ChatRoom {
    public func executions(user: String, agents: Set<String>) -> [Execution] {
        latestExecutions(user: user, agents: agents).filter { $0.status == "running" }
    }

    public func latestExecutions(user: String, agents: Set<String>) -> [Execution] {
        guard members[user] != nil else { return [] }
        var starts = [String: String]()
        var last = [String: String]()
        var byRun = [String: Execution]()
        let phases = ["running":0, "stopping":1, "stopped":2, "completed":2, "failed":2, "unavailable":2]
        for m in messages where agents.contains(m.sender) && m.sender != user && members[m.sender] != nil {
            guard let data = m.execution, let run = data["run_id"]?.string, !run.isEmpty,
                  let status = data["status"]?.string, let phase = phases[status], let caps = data["capabilities"]?.strings else { continue }
            let group = (caps.contains("group_stop") || caps.contains("group_steer")) && data["message_run_id"]?.string?.isEmpty == false && data["controllers"]?.strings.contains(user) == true
            let prefix = group ? "group_" : ""
            let steer = caps.contains(prefix + "steer"), stop = caps.contains(prefix + "stop")
            guard group ? (steer || stop) : (members.count == 2 && steer && stop) else { continue }
            let item = Execution(agent: m.sender, run: run, status: status, group: group, steer: steer,
                                 stop: stop, media: caps.contains(prefix + "steer_media"))
            if status == "running" && byRun[item.id] == nil { starts[m.sender] = item.id }
            last[m.sender] = item.id
            if let prior = byRun[item.id], let previous = phases[prior.status], phase <= previous { continue }
            byRun[item.id] = item
        }
        return last.keys.sorted().compactMap { agent in
            guard let key = starts[agent] ?? last[agent] else { return nil }
            return byRun[key]
        }
    }

    public var lastDisplayMessage: ChatMessage? {
        timeline.last { message in
            guard !message.body.isEmpty, message.execution == nil else { return false }
            if message.content["org.agentteams.progress_only"] != .bool(true) || message.attachment != nil ||
                message.content["org.agentteams.assistant_reminder"] != nil { return true }
            if message.blocks.isEmpty { return message.content["msgtype"] == .string("m.text") }
            return message.blocks.contains { $0["type"] == .string("text") || $0["type"] == .string("confirmation") }
        }
    }

    public var timeline: [ChatMessage] { visibleMessages(mergeTools: true) }

    func visibleMessages(mergeTools: Bool) -> [ChatMessage] {
        let all = messages
        var wakes: [String: String] = [:]
        for m in all where m.assistantWake { wakes["codex:message:\(id):\(m.id)"] = m.sender }
        var tools = Set<String>()
        let finals = Set(all.compactMap { m in m.runID.flatMap { m.finalAnswer ? m.sender + "/" + $0 : nil } })
        var previews = Set<String>(), notices = Set<String>()
        let visible = all.reversed().filter { m in
            if m.assistantWake { return false }
            if let run = m.runID, wakes[run] == m.sender, m.content["org.agentteams.progress_only"] == .bool(true),
               m.content["org.agentteams.assistant_reminder"] == nil { return false }
            if m.body.isEmpty && m.blocks.isEmpty && m.execution == nil && m.attachment == nil &&
                m.content["org.agentteams.approval"] == nil && m.content["org.agentteams.answer_preview"] == nil { return false }
            if m.content["com.agentteams.control"]?.object?["action"] == .string("stop") { return false }
            if let run = m.execution?["run_id"]?.string { return notices.insert(m.sender + "/" + run).inserted }
            guard let run = m.runID else { return true }
            let key = m.sender + "/" + run
            if m.blocks.count == 1, let block = m.blocks.first {
                if block["type"] == .string("error"), block["payload"]?.object?["kind"] == .string("quiet"), finals.contains(key) { return false }
                if mergeTools, block["type"] == .string("tool_call"), let call = block["tool_call_id"]?.string, !call.isEmpty {
                    return tools.insert(key + "/" + call).inserted
                }
            }
            if m.content["org.agentteams.answer_preview"] == .bool(true) {
                return !finals.contains(key) && previews.insert(key).inserted
            }
            return true
        }
        return visible.reversed()
    }
}

extension JSONValue {
    public var display: String {
        if let string { return string }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
