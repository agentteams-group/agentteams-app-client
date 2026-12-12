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

extension ChatMessage {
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

    public var streaming: Bool {
        if ["org.agentteams.streaming", "m.streaming", "streaming"].contains(where: { content[$0] == .bool(true) }) { return true }
        if let live = content["org.matrix.msc4357.live"], live != .null { return true }
        return ["streaming", "in_progress"].contains((content["org.agentteams.status"] ?? content["status"])?.string ?? "")
    }
    public var execution: [String: JSONValue]? { content["com.agentteams.execution"]?.object }
}

extension ChatRoom {
    public func executions(user: String, agents: Set<String>) -> [Execution] {
        guard members[user] != nil else { return [] }
        var latest: [String: Execution] = [:]
        var ended = Set<String>()
        for m in messages where agents.contains(m.sender) && m.sender != user && members[m.sender] != nil {
            guard let data = m.execution, let run = data["run_id"]?.string, !run.isEmpty,
                  let status = data["status"]?.string, let caps = data["capabilities"]?.strings else { continue }
            let group = (caps.contains("group_stop") || caps.contains("group_steer")) && data["message_run_id"]?.string != nil && data["controllers"]?.strings.contains(user) == true
            let prefix = group ? "group_" : ""
            let steer = caps.contains(prefix + "steer"), stop = caps.contains(prefix + "stop")
            guard group ? (steer || stop) : (members.count == 2 && steer && stop) else { continue }
            let item = Execution(agent: m.sender, run: run, status: status, group: group, steer: steer,
                                 stop: stop, media: caps.contains(prefix + "steer_media"))
            if status == "running" { latest[m.sender] = item }
            if ["stopping","stopped","completed","failed","unavailable"].contains(status) { ended.insert(item.id) }
        }
        return latest.values.filter { !ended.contains($0.id) }.sorted { $0.agent < $1.agent }
    }

    public var timeline: [ChatMessage] {
        let all = messages
        var tools = Set<String>()
        var finals = Set<String>(), previews = Set<String>(), notices = Set<String>()
        let visible = all.reversed().filter { m in
            if m.content["com.agentteams.control"]?.object?["action"] == .string("stop") { return false }
            if let run = m.execution?["run_id"]?.string { return notices.insert(m.sender + "/" + run).inserted }
            guard let run = m.runID else { return true }
            let key = m.sender + "/" + run
            if m.blocks.count == 1, let block = m.blocks.first {
                if block["type"] == .string("error"), block["payload"]?.object?["kind"] == .string("quiet"), finals.contains(key) { return false }
                if block["type"] == .string("tool_call"), let call = block["tool_call_id"]?.string, !call.isEmpty {
                    return tools.insert(key + "/" + call).inserted
                }
            }
            if m.content["org.agentteams.answer_preview"] == .bool(true) {
                return !finals.contains(key) && previews.insert(key).inserted
            }
            if m.content["org.agentteams.progress_only"] != .bool(true) && !m.streaming { finals.insert(key) }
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
