import Foundation

public struct Execution: Equatable, Sendable, Identifiable {
    fileprivate static let phases = ["running":0, "stopping":1, "stopped":2, "completed":2, "failed":2, "unavailable":2]
    public let agent, run, status: String
    public let group, steer, stop, media: Bool
    fileprivate var messageRunID: String?
    fileprivate var startedAt: Double?
    public var id: String { agent + "/" + run }

    package func matches(_ message: ChatMessage, room: String) -> Bool {
        guard message.sender == agent else { return false }
        if let notice = message.execution { return notice["run_id"] == .string(run) }
        guard let id = message.runID, !id.isEmpty else { return false }
        return id == run || id == messageRunID || id == "codex:message:\(room):\(run)"
    }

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
    private var lastStart: Double?
    public init() {}

    public mutating func consume(_ execution: Execution?, for agent: String) -> Bool {
        guard let execution, !execution.group, execution.agent == agent, execution.status == "completed",
              last != execution.id else { return false }
        last = execution.id
        lastStart = execution.startedAt
        return true
    }

    package mutating func consume(_ execution: Execution, waitingFor queued: Execution, room: ChatRoom,
                                  user: String, assistant: String?) -> Bool {
        guard execution.status == "completed", execution.agent == queued.agent,
              room.canQueue(execution,user:user,assistant:assistant), execution.id != last else { return false }
        // A late terminal event alone cannot establish ownership after a limited sync.
        if execution.id != queued.id || last != nil {
            guard let start = execution.startedAt, let original = queued.startedAt,
                  start >= original, lastStart.map({ start > $0 }) ?? true else { return false }
        }
        last = execution.id
        lastStart = execution.startedAt ?? queued.startedAt
        return true
    }
}

public enum RunEnd: String, Sendable {
    case completed, quiet, cancelled, failed

    public init?(_ block: [String:JSONValue]) {
        // Older Harness versions used error for quiet, cancelled and failed endings.
        guard let kind = (block["kind"] ?? block["payload"]?.object?["kind"])?.string,
              block["type"] == .string("end") || (block["type"] == .string("error") && kind != "completed") else { return nil }
        self.init(rawValue:kind)
    }

    public var status: String {
        switch self {
        case .completed, .quiet: return "completed"
        case .cancelled: return "stopped"
        case .failed: return "failed"
        }
    }
}

extension ChatMessage {
    public var modelHealthTitle: String? {
        guard content["msgtype"] == .string("m.notice"), content["org.agentteams.run"] == nil,
              content["org.agentteams.progress_only"] != .bool(true),
              let match = body.trimmingCharacters(in:.whitespacesAndNewlines).wholeMatch(of:
                #/AgentTeams Harness model check failed \(([a-z_]+)\)\. Check the Harness model configuration and gateway connectivity\. Diagnostic status: model-health\.json\./#)
        else { return nil }
        return match.1 == "upstream_unavailable" ? "模型连接检查失败" : "模型健康检查失败"
    }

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
        guard !streaming, content["org.agentteams.answer_preview"] != .bool(true) else { return false }
        if content["org.agentteams.progress_only"] != .bool(true) {
            return !body.isEmpty && (blocks.isEmpty || blocks.contains { RunEnd($0) == nil })
        }
        guard content["msgtype"] == .string("m.text") else { return false }
        if replyID != nil && content["org.agentteams.reply_txn"]?.string?.hasPrefix("matrix-reply:") == true { return true }
        return blocks.contains {
            $0["type"] == .string("text") && $0["isStreaming"] != .bool(true) &&
                $0["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    package var publishedRunReply: Bool {
        guard let transaction = content["org.agentteams.reply_txn"]?.string,
              transaction.hasPrefix("task-reply:") || transaction.hasPrefix("matrix-reply:") else { return false }
        return finalAnswer && !stopped && !body.isEmpty && attachment == nil && execution == nil &&
            content["msgtype"] == .string("m.text") && content["org.agentteams.approval"] == nil &&
            blocks.allSatisfy { $0["type"] == .string("text") || RunEnd($0)?.status == "completed" }
    }

    public var streaming: Bool {
        guard !stopped, !previewEnded else { return false }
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
        for m in messages where agents.contains(m.sender) && m.sender != user && members[m.sender] != nil {
            guard let data = m.execution, let run = data["run_id"]?.string, !run.isEmpty,
                  let status = data["status"]?.string, let phase = Execution.phases[status], let caps = data["capabilities"]?.strings else { continue }
            let group = (caps.contains("group_stop") || caps.contains("group_steer")) && data["message_run_id"]?.string?.isEmpty == false && data["controllers"]?.strings.contains(user) == true
            let prefix = group ? "group_" : ""
            let steer = caps.contains(prefix + "steer"), stop = caps.contains(prefix + "stop")
            guard group ? (steer || stop) : (members.count == 2 && steer && stop) else { continue }
            let item = Execution(agent: m.sender, run: run, status: status, group: group, steer: steer,
                                 stop: stop, media: caps.contains(prefix + "steer_media"),
                                 messageRunID: data["message_run_id"]?.string,
                                 startedAt: status == "running" ? m.timestamp : byRun[m.sender + "/" + run]?.startedAt)
            if status == "running" && byRun[item.id] == nil { starts[m.sender] = item.id }
            last[m.sender] = item.id
            if let prior = byRun[item.id], let previous = Execution.phases[prior.status], phase <= previous { continue }
            byRun[item.id] = item
        }
        return last.keys.sorted().compactMap { agent in
            guard let key = starts[agent] ?? last[agent] else { return nil }
            return byRun[key]
        }
    }

    package enum StopRequest { case none, waiting, rejected }

    // A request from another device suppresses repeated actions but cannot end the run.
    package func stopRequest(_ execution: Execution, user: String, pendingID: String? = nil) -> StopRequest {
        if execution.status == "stopping" { return .waiting }
        guard execution.status == "running", execution.stop else { return .none }
        let removed = messageReceipts.removed
        var requests = Set<String>()
        if let pendingID, events[pendingID] == nil, !removed.contains(pendingID) { requests.insert(pendingID) }
        for (key,event) in events where event.sender == user && key.hasPrefix("$") && !removed.contains(key) {
            guard event.state_key == nil, event.room_id == nil || event.room_id == id,
                  event.unsigned?.redacted_because == nil, event.replacementID == nil,
                  event.timestamp >= (execution.startedAt ?? 0) else { continue }
            let target: [String:JSONValue]?
            if execution.group {
                guard event.type == "com.agentteams.group_control", event.content["version"] == .number(1),
                      event.content["action"] == .string("stop"),
                      case .array(let targets) = event.content["targets"], targets.count == 1 else { continue }
                target = targets.first?.object
            } else {
                guard event.type == "m.room.message" else { continue }
                target = event.content["com.agentteams.control"]?.object
                guard target?["action"] == .string("stop") else { continue }
            }
            if target?["agent_id"] == .string(execution.agent), target?["run_id"] == .string(execution.run) {
                requests.insert(key)
            }
        }
        guard !requests.isEmpty else { return .none }
        guard execution.group else { return .waiting }
        let rejected = requests.allSatisfy { request in
            messageReceipts.rejections[request]?.contains { key, proof in
                !removed.contains(key) && proof.agent == execution.agent && proof.run == execution.run
            } == true
        }
        return rejected ? .rejected : .waiting
    }

    package func canQueue(_ execution: Execution, user: String, assistant: String?) -> Bool {
        !encrypted && user != execution.agent && members.count == 2 &&
        members[user] != nil && members[execution.agent] != nil &&
        (!execution.group || (execution.steer && assistant == execution.agent))
    }

    package func controlTarget(_ active: [Execution], mention: String?, reply: String?, single: Bool) -> Execution? {
        if let mention { return active.first { $0.agent == mention } }
        if let direct = active.first(where:{ !$0.group }) { return direct }
        if let reply {
            guard let source = messages.first(where:{ $0.id == reply || $0.latestID == reply }) else { return nil }
            return active.first { run in
                guard run.agent == source.sender, let target = run.messageRunID else { return false }
                return target == source.runID || target == source.id || target == source.latestID
            }
        }
        guard active.count == 1, single || members.count == 2 else { return nil }
        return active.first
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

    public var timeline: [ChatMessage] { visibleMessages(mergeTools: true).messages }

    func visibleMessages(mergeTools: Bool) -> (messages:[ChatMessage], sources:[String:Set<String>]) {
        struct AnswerKey: Hashable {
            let turn: RunKey
            let supplement: String?

            init(_ message: ChatMessage, _ run: String) {
                turn = RunKey(sender:message.sender,run:run,thread:message.threadID)
                let target = message.content["org.agentteams.run"]?.object?["supplement_event_id"]?.string
                supplement = target?.hasPrefix("$") == true ? target : nil
            }
        }
        let all = messages
        var wakes: [String: String] = [:]
        var notices = [String:(phase:Int, id:String)]()
        // Supplements split live text, but the persisted answer closes the entire turn.
        var finals = [RunKey:String]()
        var segments = [AnswerKey:[ChatMessage]]()
        for m in all {
            if let run = m.runID, !run.isEmpty {
                if m.finalAnswer {
                    finals[RunKey(sender:m.sender,run:run,thread:m.threadID)] = m.id
                } else if m.content["org.agentteams.answer_segment"] == .bool(true),
                          m.content["org.agentteams.answer_preview"] == .bool(true), m.streaming,
                          m.attachment == nil, m.blocks.count == 1, m.blocks.first?["type"] == .string("text") {
                    segments[AnswerKey(m,run),default:[]].append(m)
                }
            }
            if m.assistantWake { wakes["codex:message:\(id):\(m.id)"] = m.sender }
            guard let data = m.execution, let run = data["run_id"]?.string else { continue }
            let key = m.sender + "/" + run
            let phase = Execution.phases[data["status"]?.string ?? ""] ?? -1
            if let prior = notices[key], prior.phase >= phase { continue }
            notices[key] = (phase,m.id)
        }
        var tools = Set<String>()
        var previews = Set<AnswerKey>()
        let visible = all.reversed().filter { m in
            if m.assistantWake { return false }
            if let run = m.runID, wakes[run] == m.sender, m.content["org.agentteams.progress_only"] == .bool(true),
               m.content["org.agentteams.assistant_reminder"] == nil { return false }
            if m.body.isEmpty && m.blocks.isEmpty && m.execution == nil && m.attachment == nil &&
                m.content["org.agentteams.approval"] == nil && m.content["org.agentteams.answer_preview"] == nil { return false }
            if m.content["com.agentteams.control"]?.object?["action"] == .string("stop") { return false }
            if let run = m.execution?["run_id"]?.string { return notices[m.sender + "/" + run]?.id == m.id }
            guard let run = m.runID, !run.isEmpty else { return true }
            if m.blocks.count == 1, let block = m.blocks.first {
                // The conversation fold consumes these markers to close the matching progress row.
                if mergeTools, RunEnd(block)?.status == "completed", m.attachment == nil { return false }
                if mergeTools, block["type"] == .string("tool_call"), let call = block["tool_call_id"]?.string, !call.isEmpty {
                    return tools.insert(m.sender + "/" + run + "/" + call).inserted
                }
            }
            if m.content["org.agentteams.answer_preview"] == .bool(true) {
                let key = AnswerKey(m,run)
                return finals[key.turn] == nil && previews.insert(key).inserted
            }
            return true
        }
        // Matrix edits are already resolved. Join only explicit native answer segments, never acknowledgements.
        var sources = [String:Set<String>]()
        var joined = [String:ChatMessage]()
        for (key,parts) in segments {
            guard let last = parts.last else { continue }
            let target = finals[key.turn] ?? last.id
            sources[target,default:[]].formUnion(parts.flatMap { [$0.id,$0.latestID] })
            guard finals[key.turn] == nil, parts.count > 1, var run = last.content["org.agentteams.run"]?.object else { continue }
            let body = ChatMessage.previewText(parts.map(\.body))
            var content = last.content
            run["blocks"] = .array([.object(["type":.string("text"),"text":.string(body)])])
            content["org.agentteams.run"] = .object(run)
            content["body"] = .string(body)
            joined[last.id] = ChatMessage(id:last.id,sender:last.sender,timestamp:last.timestamp,body:body,
                                          latestID:last.latestID,updatedAt:last.updatedAt,content:content)
        }
        return (visible.reversed().map { joined[$0.id] ?? $0 },sources)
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

extension ChatMessage {
    // Only adjust segment seams. Internal Markdown, including indented code, is verbatim.
    package static func previewText(_ parts: [String]) -> String {
        var text = ""
        let newlines = CharacterSet.newlines
        for part in parts where !part.isEmpty {
            if !text.isEmpty {
                let paragraph = text.last?.isNewline == true || part.first?.isNewline == true
                while text.last?.isNewline == true { text.removeLast() }
                text += paragraph ? "\n\n" : "\n"
            }
            text += part.drop(while:{ $0.isNewline })
        }
        return text.trimmingCharacters(in:newlines)
    }
}
