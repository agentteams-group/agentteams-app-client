import Foundation

public struct RunProcess: Sendable {
    public struct Step: Identifiable, Sendable {
        public let id: String
        public var data: [String: JSONValue]
        public var thinking: Bool { data["type"] == .string("thinking") }
        public var failed: Bool {
            ["error", "failed"].contains(data["status"]?.string ?? "") ||
                data["result"]?.object?["isError"] == .bool(true) || harnessReceipt?["ok"] == .bool(false)
        }
        public var failureReason: String? {
            guard failed else { return nil }
            let receipt = harnessReceipt ?? data["result"]?.object ?? [:]
            let error = (data["error"] ?? receipt["error"])
            return [receipt["message"], error?.object?["message"], error, receipt["reason"], error?.object?["code"]]
                .compactMap { $0?.string }.first { !$0.isEmpty }
        }

        package var taskReceipt: [String: JSONValue]? {
            guard let name = data["tool_name"]?.string?.lowercased(),
                  ["teamharness.task", "mcp__teamharness__task"].contains(name) else { return nil }
            return harnessReceipt
        }

        package var harnessReceipt: [String: JSONValue]? {
            guard let name = data["tool_name"]?.string?.lowercased(),
                  ["teamharness.task","mcp__teamharness__task","teamharness.artifact","mcp__teamharness__artifact",
                   "teamharness.message","mcp__teamharness__message"].contains(name) else { return nil }
            func record(_ value: JSONValue?) -> [String: JSONValue]? {
                if let text = value?.string { return try? JSONDecoder().decode([String: JSONValue].self, from: Data(text.utf8)) }
                return value?.object
            }
            guard let outer = record(data["result"]) else { return nil }
            let result = outer["truncated"] == .bool(false) ? record(outer["preview"]) ?? outer : outer
            if outer["isError"] == .bool(true) || result["isError"] == .bool(true) {
                var error = result
                error["ok"] = .bool(false)
                return error
            }
            if let structured = record(result["structuredContent"]) { return structured }
            if case .array(let content) = result["content"],
               let text = content.compactMap(\.object).first(where: { $0["type"] == .string("text") })?["text"] {
                return record(text) ?? result
            }
            return result
        }
        public var running: Bool { ["running", "in_progress"].contains(data["status"]?.string ?? "") }
    }

    public private(set) var steps: [Step] = []
    public fileprivate(set) var status: String?
    public var calls: Int { steps.lazy.filter { !$0.thinking }.count }
    public var failures: Int { steps.lazy.filter(\.failed).count }
    public var current: [String: JSONValue] {
        (steps.last(where: \.running) ?? steps.last)?.data ?? [:]
    }

    private var indices: [String: Int] = [:]
    fileprivate mutating func append(_ step: Step) {
        if let index = indices[step.id] {
            if step.running && !steps[index].running && steps[index].data["status"] != nil { return }
            steps[index].data.merge(step.data) { _, new in new }
        } else {
            indices[step.id] = steps.count
            steps.append(step)
        }
    }
}

public struct RunSegment: Identifiable, Sendable {
    public let id: Int
    public let block: [String: JSONValue]
    public fileprivate(set) var process: RunProcess?
}

extension ChatMessage {
    // Use the validated edit's original event only for display timing. Keep the wire snapshot intact.
    mutating func recoverToolTiming(from original: MatrixEvent) {
        guard timestamp > 0, updatedAt > timestamp, let runID, !runID.isEmpty,
              let prior = original.content["org.agentteams.run"]?.object, prior["version"] == .string("1"), prior["run_id"] == .string(runID),
              case .array(let steps) = prior["blocks"] else { return }
        func timed(_ block: [String:JSONValue]) -> Bool {
            guard case .number(let start) = block["started_at"], case .number(let end) = block["finished_at"] else { return false }
            return end > start
        }
        for (offset,block) in blocks.enumerated() where block["type"] == .string("tool_call") && !timed(block) {
            guard block["status"] == .string("succeeded") || block["status"] == .string("failed"),
                  let call = block["tool_call_id"]?.string, !call.isEmpty,
                  let old = steps.lazy.compactMap(\.object).first(where: {
                      $0["type"] == .string("tool_call") && $0["tool_call_id"] == .string(call)
                  }) else { continue }
            if timed(old) {
                recoveredTiming[offset] = old.filter { ["started_at","finished_at","timing_estimated"].contains($0.key) }
            } else if old["status"] == .string("running") || old["status"] == .string("pending") {
                recoveredTiming[offset] = ["started_at":.number(timestamp), "finished_at":.number(updatedAt),
                                         "timing_estimated":.bool(true)]
            }
        }
    }

    /// A question, attachment or answer always interrupts the fold.
    public var segments: [RunSegment] {
        var result = [RunSegment]()
        for (offset, block) in blocks.enumerated() {
            let type = block["type"]?.string
            let payload = block["payload"]?.object
            if type == "thinking" || type == "tool_call" ||
                (type == "card" && (payload?["type"] == .string("tool_call") || payload?["tool_name"]?.string != nil)) {
                var data = block.merging(payload ?? [:]) { _, new in new }
                let call = data["tool_call_id"]?.string ?? ""
                if let timing = recoveredTiming[offset] { data.merge(timing) { _, new in new } }
                let key = call.isEmpty || type == "thinking" ? "event:\(id):\(offset)" : "call:\(call)"
                if result.last?.process == nil {
                    result.append(RunSegment(id: offset, block: [:], process: RunProcess()))
                }
                result[result.count - 1].process?.append(.init(id: key, data: data))
            } else {
                result.append(RunSegment(id: offset, block: block))
            }
        }
        return result
    }
}

public struct ConversationRow: Identifiable, Sendable {
    public let message: ChatMessage
    public var id: String { message.id }
    public fileprivate(set) var eventIDs: Set<String>
    public fileprivate(set) var process: RunProcess?
}

extension ChatRoom {
    struct RunKey: Hashable {
        let sender, run: String
        let thread: String?
    }

    public func conversation(agents: Set<String>, thread: String? = nil) -> [ConversationRow] {
        let (messages,sources) = visibleMessages(mergeTools: false)
        let visible = messages.filter { thread == nil || $0.id == thread || $0.threadID == thread }
        var rows = [ConversationRow]()
        var folds = [RunKey:[Int]]()
        var owners = [RunKey:[String:Int]]()
        var notices = [ChatMessage]()
        var approvals = [(Int, Approval)]()
        var questions = [(Int, QuestionRequest)]()
        for message in visible {
            var ids: Set = [message.id, message.latestID]
            if let segments = sources[message.id] { ids.formUnion(segments) }
            let plain = ConversationRow(message: message, eventIDs: ids)
            guard agents.contains(message.sender) else {
                rows.append(plain)
                continue
            }
            if let approval = Approval(message: message, roomID: id) {
                approvals.append((rows.count, approval))
                rows.append(plain)
                continue
            }
            if let status = message.content["org.agentteams.approval"]?.object?["status"]?.string,
               ["approved","rejected","expired","cancelled"].contains(status),
               message.attachment == nil, message.blocks.isEmpty,
               let (index, _) = approvals.last(where: { $0.1.matches(message) }) {
                rows[index].eventIDs.formUnion(ids)
                continue
            }
            if message.blocks.contains(where: { $0["type"] == .string("confirmation") }) {
                if message.attachment == nil, message.blocks.count == 1,
                   let (index, _) = questions.last(where: { $0.1.resolved(in: [message]) }) {
                    rows[index].eventIDs.formUnion(ids)
                    continue
                }
                questions += QuestionRequest.parse(message, roomID: id).map { (rows.count, $0) }
                rows.append(plain)
                continue
            }
            guard message.attachment == nil, message.content["org.agentteams.approval"] == nil else {
                rows.append(plain)
                continue
            }
            if let execution = message.execution, let run = execution["run_id"]?.string, !run.isEmpty,
               message.blocks.isEmpty {
                notices.append(message)
                rows.append(plain)
                continue
            }
            let segments = message.segments
            guard segments.count == 1, let process = segments[0].process,
                  let run = message.runID, !run.isEmpty else {
                rows.append(plain)
                continue
            }
            let key = RunKey(sender:message.sender,run:run,thread:message.threadID)
            // A receipt can follow a user reply or a different tool. Update its first visible card.
            var destination: Int?
            for step in process.steps {
                let index: Int
                if let owner = owners[key]?[step.id] {
                    index = owner
                } else {
                    if folds[key]?.last != rows.count - 1 {
                        folds[key,default:[]].append(rows.count)
                        rows.append(ConversationRow(message:message,eventIDs:ids,process:RunProcess()))
                    }
                    index = rows.count - 1
                    owners[key,default:[:]][step.id] = index
                }
                rows[index].process?.append(step)
                destination = max(destination ?? index,index)
            }
            if let destination { rows[destination].eventIDs.formUnion(ids) }
        }
        // Codex uses a room-qualified run ID for blocks and the initiating event ID for control.
        var absorbed = Set<String>()
        for notice in notices {
            guard let data = notice.execution, let run = data["run_id"]?.string else { continue }
            let candidates = [data["message_run_id"]?.string, run, "codex:message:\(id):\(run)"]
            if let indices = candidates.compactMap({ $0 }).compactMap({
                folds[RunKey(sender:notice.sender,run:$0,thread:notice.threadID)]
            }).first, let last = indices.last {
                for index in indices { rows[index].process?.status = data["status"]?.string }
                rows[last].eventIDs.formUnion([notice.id, notice.latestID])
            } else if data["status"] == .string("completed"), let id = data["message_id"]?.string,
                      let index = rows.lastIndex(where: { $0.eventIDs.contains(id) }),
                      rows[index].message.sender == notice.sender, rows[index].message.threadID == notice.threadID,
                      rows[index].message.execution == nil, !rows[index].message.streaming,
                      !rows[index].message.body.isEmpty, let answerRun = rows[index].message.runID,
                      candidates.contains(answerRun) {
                rows[index].eventIDs.formUnion([notice.id,notice.latestID])
            } else { continue }
            absorbed.insert(notice.id)
        }
        return rows.filter { !absorbed.contains($0.id) }
    }
}
