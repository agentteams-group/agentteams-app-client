import Foundation

// Execution state belongs to a turn. A fold or an inline segment owns
// live UI only when it is the last visible process in that turn.
struct RunPresentation: Sendable {
    var status: String?
    var ownsLive = true

    func apply(to process: inout RunProcess) {
        if let status, !process.isTerminal {
            process.status = status
        }
        if !ownsLive && !process.isTerminal {
            process.continued = true
            process.status = nil
        }
    }
}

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
    public fileprivate(set) var continued = false
    var isTerminal: Bool { status.flatMap { Execution.phases[$0] } == 2 }
    public var active: Bool {
        guard !continued else { return false }
        if let status { return status == "running" }
        return steps.last?.data["activity_only"] == .bool(true) || steps.contains(where: \.running)
    }
    public var showsLiveSteps: Bool { !continued && !isTerminal }
    public private(set) var calls = 0
    public private(set) var failures = 0
    public var current: [String: JSONValue] {
        (steps.last(where: \.running) ?? steps.last)?.data ?? [:]
    }

    public static func hidesReasoningActivity(_ block: [String:JSONValue], streaming: Bool) -> Bool {
        guard block["type"] == .string("thinking") else { return false }
        if block["content"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines) == "推理已结束" { return true }
        return block["activity_only"] == .bool(true) && block["isStreaming"] != .bool(true) && !streaming
    }

    // This is the gap before a standalone thought, not model inference time.
    public static func thoughtInterval(after steps: some BidirectionalCollection<[String:JSONValue]>, at timestamp: Double) -> JSONValue? {
        guard let last = steps.last, last["type"] == .string("tool_call"),
              case .number(let start) = last["started_at"], case .number(let end) = last["finished_at"],
              start > 0, end > start, timestamp > end else { return nil }
        for prior in steps.dropLast() where prior["type"] == .string("tool_call") {
            if case .number(let finish) = prior["finished_at"], finish > start { return nil }
            if ["running","in_progress","pending"].contains(prior["status"]?.string ?? "") { return nil }
        }
        return .number(timestamp - end)
    }

    private var indices: [String: Int] = [:]
    fileprivate mutating func append(_ step: Step) {
        if let index = indices[step.id] {
            if step.running && !steps[index].running && steps[index].data["status"] != nil { return }
            if steps[index].failed { failures -= 1 }
            if !steps[index].thinking { calls -= 1 }
            steps[index].data.merge(step.data) { _, new in new }
            if steps[index].failed { failures += 1 }
            if !steps[index].thinking { calls += 1 }
        } else {
            indices[step.id] = steps.count
            steps.append(step)
            if step.failed { failures += 1 }
            if !step.thinking { calls += 1 }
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
            if RunProcess.hidesReasoningActivity(block,streaming:streaming) { continue }
            if let end = RunEnd(block) {
                for index in result.indices { result[index].process?.status = end.status }
                if end.status == "completed" { continue }
            }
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
        var presentation = inlineRunPresentation
        for index in result.indices.reversed() where result[index].process != nil {
            presentation.apply(to:&result[index].process!)
            presentation.ownsLive = false
        }
        return result
    }
}

public struct ConversationRow: Identifiable, Sendable {
    public fileprivate(set) var message: ChatMessage
    public var id: String { progressStart?.id ?? processOrigin?.id ?? message.id }
    // A continued card follows its latest activity, retaining its identity and start time.
    package fileprivate(set) var progressStart: ChatMessage?
    public fileprivate(set) var eventIDs: Set<String>
    public fileprivate(set) var process: RunProcess?
    public fileprivate(set) var relatedAttachments: [ChatMessage] = []
    package fileprivate(set) var processOrigin: ChatMessage?
}

private extension ChatMessage {
    var attachmentParentID: String? {
        guard attachment != nil, let relation = content["m.relates_to"]?.object,
              ["com.agentteams.attachment", "org.agentteams.attachment"].contains(relation["rel_type"]?.string ?? "") else { return nil }
        return relation["event_id"]?.string
    }
}

extension ChatRoom {
    struct RunKey: Hashable {
        let sender, run: String
        let thread: String?
    }

    private struct ProcessScope: Hashable {
        let turn: RunKey
        let supplement: String?

        init(_ message: ChatMessage, run: String) {
            turn = RunKey(sender:message.sender,run:run,thread:message.threadID)
            supplement = message.content["org.agentteams.run"]?.object?["supplement_event_id"]?.string
        }
    }

    public func conversation(agents: Set<String>, thread: String? = nil, combineSupplements: Bool = false) -> [ConversationRow] {
        let (messages,sources) = visibleMessages(mergeTools: false)
        let visible = messages.filter { thread == nil || $0.id == thread || $0.threadID == thread }
        let visibleSenders = Dictionary(uniqueKeysWithValues:visible.map { ($0.id,$0.sender) })
        let scopedMessages = thread == nil ? visible : messages.filter {
            visibleSenders[$0.id] != nil || $0.attachmentParentID.flatMap { visibleSenders[$0] } == $0.sender
        }
        var rows = [ConversationRow]()
        var lastProcessRow = [RunKey:Int]()
        var phases = [RunKey:String]()
        var lastFold = [ProcessScope:Int]()
        var owners = [ProcessScope:[String:Int]]()
        var notices = [ChatMessage]()
        var endings = [ProcessScope:RunEnd]()
        var endingIDs = [ProcessScope:Set<String>]()
        var terminalRuns = [RunKey:RunEnd]()
        var delivered = [RunKey:Int]()
        var latestSupplement = [RunKey:String]()
        var approvals = [(Int, Approval)]()
        var questions = [(Int, QuestionRequest)]()
        for message in scopedMessages {
            var ids: Set = [message.id, message.latestID]
            if let segments = sources[message.id] { ids.formUnion(segments) }
            if let run = message.runID, !run.isEmpty, agents.contains(message.sender) {
                let scope = ProcessScope(message,run:run)
                if let supplement = scope.supplement { latestSupplement[scope.turn] = supplement }
                // The durable answer can precede its end event or be the only
                // closure evidence in the cached window. Plain progress prose,
                // tool successes and another speaker never close a turn.
                if message.publishedRunReply { delivered[scope.turn] = rows.count }
                if let end = message.blocks.compactMap(RunEnd.init).last {
                    endings[scope] = end
                    terminalRuns[scope.turn] = end
                    if end.status == "completed", message.blocks.count == 1, message.attachment == nil {
                        endingIDs[scope,default:[]].formUnion(ids)
                        continue
                    }
                }
            }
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
            if segments.isEmpty && message.content["org.agentteams.progress_only"] == .bool(true)
                && message.blocks.first.map({ RunProcess.hidesReasoningActivity($0,streaming:message.streaming) }) == true { continue }
            guard segments.count == 1, let process = segments[0].process,
                  let run = message.runID, !run.isEmpty else {
                rows.append(plain)
                continue
            }
            var scope = ProcessScope(message,run:run)
            // QwenPaw threads thoughts under a notice, posts tool calls in the room
            // and edits that same notice into the answer. Keep its original row ID.
            if run.hasPrefix("qwenpaw:"), message.content["org.agentteams.progress_only"] == .bool(true),
               let root = rows.last?.message, root.sender == message.sender, root.runID == run,
               root.threadID == nil, message.threadID == nil || message.threadID == root.id,
               root.attachment == nil, root.execution == nil, root.content["org.agentteams.approval"] == nil,
               let original = events[root.id]?.content, original["msgtype"] == .string("m.notice"),
               original["org.agentteams.progress_only"] == .bool(true), original["org.agentteams.run_id"] == .string(run),
               root.blocks.allSatisfy({ $0["type"] == .string("text") }),
               root.latestID == root.id || (root.content["msgtype"] == .string("m.text") && !root.streaming && !root.stopped && !root.body.isEmpty),
               scope.supplement == ProcessScope(root,run:run).supplement {
                scope = ProcessScope(root,run:run)
                let index = rows.count - 1
                if rows[index].process == nil {
                    lastFold[scope] = index
                    lastProcessRow[scope.turn] = index
                    rows[index].process = RunProcess()
                    if root.latestID != root.id {
                        rows[index].processOrigin = root
                        rows[index].process?.status = "completed"
                    }
                }
            }
            // A receipt can follow a user reply or a different tool. Update its first visible card.
            var destination: Int?
            for var step in process.steps {
                let index: Int
                if let owner = owners[scope]?[step.id] {
                    index = owner
                } else {
                    if lastFold[scope] != rows.count - 1 {
                        lastFold[scope] = rows.count
                        lastProcessRow[scope.turn] = rows.count
                        rows.append(ConversationRow(message:message,eventIDs:ids,process:RunProcess()))
                    }
                    index = rows.count - 1
                    owners[scope,default:[:]][step.id] = index
                }
                if step.thinking, message.blocks.count == 1, step.data["started_at"] == nil,
                   let previous = rows[index].process?.steps {
                    step.data["step_interval_ms"] = RunProcess.thoughtInterval(after:previous.lazy.map(\.data),at:message.timestamp)
                }
                rows[index].process?.append(step)
                destination = max(destination ?? index,index)
            }
            if let destination { rows[destination].eventIDs.formUnion(ids) }
        }
        // Mixed content stays inline. It participates in the same receipt
        // lookup as folded rows, without moving text or approval controls.
        var inline = Set<String>()
        for index in rows.indices where rows[index].process == nil {
            let message = rows[index].message
            guard let run = message.runID, !run.isEmpty, agents.contains(message.sender),
                  message.blocks.count > 1, message.segments.contains(where:{ $0.process != nil }) else { continue }
            inline.insert(message.id)
            let turn = ProcessScope(message,run:run).turn
            lastProcessRow[turn] = max(index,lastProcessRow[turn] ?? index)
        }
        // Codex uses a room-qualified run ID for blocks and the initiating event ID for control.
        var absorbed = Set<String>()
        var statusOwners = Set<RunKey>()
        for notice in notices {
            guard let data = notice.execution, let run = data["run_id"]?.string else { continue }
            let candidates = [data["message_run_id"]?.string, run, "codex:message:\(id):\(run)"]
            for candidate in candidates.compactMap({ $0 }) {
                statusOwners.insert(RunKey(sender:notice.sender,run:candidate,thread:notice.threadID))
            }
            if let turn = candidates.compactMap({ $0 }).map({
                RunKey(sender:notice.sender,run:$0,thread:notice.threadID)
            }).first(where:{ lastProcessRow[$0] != nil }), let last = lastProcessRow[turn] {
                if let status = data["status"]?.string, let next = Execution.phases[status],
                   next > (phases[turn].flatMap { Execution.phases[$0] } ?? -1) {
                    phases[turn] = status
                }
                rows[last].eventIDs.formUnion([notice.id, notice.latestID])
            } else if data["status"] == .string("running") || data["status"] == .string("stopping"),
                      let reply = candidates.compactMap({ $0 }).compactMap({
                          delivered[RunKey(sender:notice.sender,run:$0,thread:notice.threadID)]
                      }).first {
                rows[reply].eventIDs.formUnion([notice.id,notice.latestID])
            } else if data["status"] == .string("completed"), let id = data["message_id"]?.string,
                      let index = rows.lastIndex(where: { $0.eventIDs.contains(id) }),
                      rows[index].message.sender == notice.sender, rows[index].message.threadID == notice.threadID,
                      rows[index].message.execution == nil, !rows[index].message.streaming,
                      !rows[index].message.body.isEmpty, let answerRun = rows[index].message.runID,
                      candidates.contains(answerRun) {
                rows[index].eventIDs.formUnion([notice.id,notice.latestID])
            } else if data["status"] == .string("running") || data["status"] == .string("stopping"),
                      let scope = candidates.compactMap({ $0 }).map({ ProcessScope(notice,run:$0) }).first(where:{ endings[$0] != nil }) {
                endingIDs[scope,default:[]].formUnion([notice.id,notice.latestID])
            } else if data["status"] != .string("completed") || notice.content["org.agentteams.progress_only"] != .bool(true) ||
                        notice.content["msgtype"] != .string("m.notice") || data["message_id"] != nil {
                continue
            }
            absorbed.insert(notice.id)
        }
        rows.removeAll { absorbed.contains($0.id) }
        var liveAnswers = [ProcessScope:Int]()
        var pending = [ProcessScope:[Int]]()
        var joined = Set<Int>()
        for index in rows.indices {
            let message = rows[index].message
            guard let run = message.runID, !run.isEmpty else { continue }
            let scope = ProcessScope(message,run:run)
            if let ids = endingIDs.removeValue(forKey:scope) { rows[index].eventIDs.formUnion(ids) }
            let continued = latestSupplement[scope.turn].map { $0 != scope.supplement } ?? false
            rows[index].process?.continued = continued
            if let end = endings[scope] ?? terminalRuns[scope.turn], let process = rows[index].process,
               process.status != "failed", process.status != "stopped" {
                rows[index].process?.status = end.status
            }
            if rows[index].process != nil && message.content["org.agentteams.progress_only"] == .bool(true) {
                pending[scope,default:[]].append(index)
                continue
            }
            if agents.contains(message.sender), message.streaming,
               message.content["org.agentteams.answer_preview"] == .bool(true),
               message.content["org.agentteams.answer_segment"] == .bool(true),
               message.attachment == nil, message.blocks.count == 1, message.blocks.first?["type"] == .string("text") {
                rows[index].message.previewEnded = terminalRuns[scope.turn] != nil
                liveAnswers[scope] = index
                continue
            }
            guard let matching = pending.removeValue(forKey:scope), message.publishedRunReply, let first = matching.first else { continue }
            var process = RunProcess()
            process.continued = continued
            for source in matching {
                guard let existing = rows[source].process else { continue }
                for step in existing.steps { process.append(step) }
                process.status = existing.status ?? process.status
                rows[index].eventIDs.formUnion(rows[source].eventIDs)
            }
            rows[index].processOrigin = rows[first].message
            rows[index].process = process
            joined.formUnion(matching)
        }
        // Steps can arrive on both sides of a live answer, even with another
        // speaker between them. Reuse the first step ID through final delivery.
        for (scope,index) in liveAnswers {
            guard let matching = pending[scope], let first = matching.first else { continue }
            var process = RunProcess()
            for source in matching {
                guard let existing = rows[source].process else { continue }
                for step in existing.steps { process.append(step) }
                process.status = existing.status ?? process.status
                process.continued = existing.continued
                rows[index].eventIDs.formUnion(rows[source].eventIDs)
            }
            rows[index].processOrigin = rows[first].message
            rows[index].process = process
            joined.formUnion(matching)
        }
        // Legacy QwenPaw posted a threaded file URI just before the unthreaded upload.
        var markers = [String:Int]()
        for index in rows.indices {
            let item = rows[index].message
            guard agents.contains(item.sender) else { continue }
            if item.body.hasPrefix("[File: file:///"), item.body.hasSuffix("]"), !item.body.contains("\n"),
               item.runID != nil, item.content["msgtype"] == .string("m.text"), item.blocks.isEmpty,
               let name = item.body.dropLast().split(separator:"/").last?.removingPercentEncoding {
                markers[item.sender + "/" + name] = index
            } else if let file = item.attachment,
                      let marker = markers.removeValue(forKey:item.sender + "/" + file.name),
                      item.timestamp - rows[marker].message.timestamp <= 30_000 {
                rows[index].eventIDs.formUnion(rows[marker].eventIDs)
                joined.insert(marker)
            }
        }
        var replyRows = [String:Int]()
        for index in rows.indices where !joined.contains(index) {
            let row = rows[index]
            if row.message.attachment == nil, !row.message.body.isEmpty {
                for id in row.eventIDs.union([row.message.id]) { replyRows[id] = index }
            }
        }
        for index in rows.indices where !joined.contains(index) {
            let attachment = rows[index].message
            guard let target = attachment.attachmentParentID, let parent = replyRows[target],
                  rows[parent].message.sender == attachment.sender else { continue }
            rows[parent].relatedAttachments.append(attachment)
            rows[parent].eventIDs.formUnion(rows[index].eventIDs)
            joined.insert(index)
        }
        // Parallel turns alternate their progress events. Keep a stable card
        // per controlled run until actual chat or an interactive row intervenes.
        var progressCards = [ProcessScope:Int]()
        for index in rows.indices where !joined.contains(index) {
            let row = rows[index]
            // A task receipt has its own row but is not a new conversation turn.
            // Keep only the addressed agent's progress eligible across the receipt.
            if agents.contains(row.message.sender), row.message.blocks.isEmpty,
               row.message.attachment == nil, row.message.content["org.agentteams.approval"] == nil,
               let meta = row.message.content["org.agentteams.coordination"]?.object?["channel_meta"]?.object,
               meta["sender_id"]?.string == row.message.sender,
               let recipient = meta["agent_matrix_user_id"]?.string,
               meta["teamharness_coordination"]?.object?["kind"] == .string("task_submitted") {
                progressCards = progressCards.filter { $0.key.turn.sender == recipient && $0.key.turn.thread == row.message.threadID }
                continue
            }
            guard let process = row.process, row.processOrigin == nil,
                  row.relatedAttachments.isEmpty, let run = row.message.runID,
                  row.message.content["org.agentteams.progress_only"] == .bool(true)
            else { progressCards.removeAll(keepingCapacity:true); continue }
            let scope = ProcessScope(row.message,run:run)
            // Paged task history may not contain the start notice or final
            // receipt. The task run already identifies this execution attempt.
            guard run.hasPrefix("task:") || statusOwners.contains(scope.turn) || terminalRuns[scope.turn] != nil
            else { continue }
            guard let first = progressCards[scope] else { progressCards[scope] = index; continue }
            for step in process.steps { rows[first].process?.append(step) }
            rows[first].eventIDs.formUnion(row.eventIDs)
            joined.insert(index)
        }
        if combineSupplements {
            // Merge execution steps only. Preserve the positions of receipts and replies.
            var anchors = [RunKey:Int]()
            for index in rows.indices where !joined.contains(index) {
                let row = rows[index]
                let origin = row.processOrigin ?? row.message
                guard let run = origin.runID, !run.isEmpty else { continue }
                let scope = ProcessScope(origin,run:run)
                guard let anchor = anchors[scope.turn], scope.supplement?.hasPrefix("$") == true else {
                    if row.process != nil { anchors[scope.turn] = index }
                    continue
                }
                rows[anchor].process?.continued = false
                guard let next = row.process else {
                    if row.message.publishedRunReply && !row.message.streaming {
                        rows[anchor].process?.status = terminalRuns[scope.turn]?.status ?? "completed"
                    }
                    continue
                }
                for step in next.steps { rows[anchor].process?.append(step) }
                rows[anchor].process?.status = terminalRuns[scope.turn]?.status ?? next.status
                if row.processOrigin != nil || !row.relatedAttachments.isEmpty {
                    rows[index].process = nil
                    rows[index].processOrigin = nil
                } else {
                    rows[anchor].eventIDs.formUnion(row.eventIDs)
                    joined.insert(index)
                }
            }
        } else if !latestSupplement.isEmpty {
            // Group control and other speakers interrupt adjacent folds. Move only
            // progress to the latest fold of the same speaker, run and thread.
            var groups = [RunKey:[Int]]()
            for index in rows.indices where !joined.contains(index) {
                let row = rows[index]
                let origin = row.processOrigin ?? row.message
                guard row.process != nil, let run = origin.runID else { continue }
                let key = RunKey(sender:origin.sender,run:run,thread:origin.threadID)
                guard latestSupplement[key]?.hasPrefix("$") == true else { continue }
                groups[key,default:[]].append(index)
            }
            for (_, indices) in groups where indices.count > 1 {
                guard let last = indices.last, let latest = rows[last].process else { continue }
                let sources = indices.dropLast().filter {
                    rows[$0].processOrigin == nil && rows[$0].relatedAttachments.isEmpty &&
                    rows[$0].message.content["org.agentteams.progress_only"] == .bool(true)
                }
                guard let first = sources.first else { continue }
                var merged = RunProcess()
                for source in sources {
                    guard let process = rows[source].process else { continue }
                    for step in process.steps { merged.append(step) }
                    rows[last].eventIDs.formUnion(rows[source].eventIDs)
                    joined.insert(source)
                }
                for step in latest.steps { merged.append(step) }
                merged.status = latest.status
                rows[last].progressStart = rows[first].message
                rows[last].process = merged
            }
        }
        // A Codex acknowledgement can keep its streaming bit after the next
        // reasoning heartbeat. Preserve its text and order, with one live status
        // owned by the matching execution or process, including supplements.
        var result = rows.enumerated().compactMap { joined.contains($0.offset) ? nil : $0.element }
        // A Human message can split one run into several cards. Decide ownership
        // after joins so a late tool receipt updates its original row without
        // taking live controls back from the latest visible card.
        var visibleRuns = Set<RunKey>()
        for index in result.indices.reversed() {
            let origin = result[index].processOrigin ?? result[index].message
            guard let run = origin.runID, !run.isEmpty,
                  result[index].process != nil || inline.contains(origin.id) else { continue }
            let scope = ProcessScope(origin,run:run)
            let turn = scope.turn
            statusOwners.insert(turn)
            let end = endings[scope] ?? terminalRuns[turn]
            let phase = phases[turn]
            let outcome = end?.status ?? (delivered[turn] == nil ? nil : "completed")
            let terminal = (phase == "failed" || phase == "stopped") ? phase : outcome
            let presentation = RunPresentation(status:terminal ?? phase, ownsLive:visibleRuns.insert(turn).inserted)
            if result[index].process != nil {
                presentation.apply(to:&result[index].process!)
            } else {
                result[index].message.inlineRunPresentation = presentation
            }
        }
        for index in result.indices {
            let message = result[index].message
            guard message.content["org.agentteams.answer_preview"] == .bool(true),
                  agents.contains(message.sender), let run = message.runID,
                  statusOwners.contains(ProcessScope(message,run:run).turn) else { continue }
            result[index].message.hasSeparateRunStatus = true
        }
        return result
    }
}

// The native clients receive both qualified tool names and MCP wire names.
// Keep a team-qualified GitHub source intact, including in release aliases.
package enum ToolProduct: String {
    case github = "gh", a2a, mcp, bot = "Bot", harness = "AT"

    package static func isGitHub(_ source: String) -> Bool {
        let key = source.lowercased().replacingOccurrences(of:"_",with:"-")
        return key == "github" || key == "release-github" || (key.hasPrefix("github-") && key.count > 7)
    }

    package static func identify(_ name: String, subagent: Bool) -> Self? {
        if subagent { return .bot }
        let raw = name.lowercased()
        if ["a2a_discover","a2a_invoke","teamharness.a2a","mcp__teamharness__a2a"].contains(raw) { return .a2a }
        let mcp = raw.hasPrefix("mcp__")
        let base = mcp ? String(raw.dropFirst(5)) : raw
        guard let split = base.range(of:mcp ? "__" : ".",options:.backwards),
              split.lowerBound > base.startIndex, split.upperBound < base.endIndex else { return nil }
        let source = String(base[..<split.lowerBound])
        if isGitHub(source) { return .github }
        if source == "a2a" { return .a2a }
        if source == "teamharness" { return .harness }
        return mcp ? .mcp : nil
    }

    package static func githubNumber(_ arguments: [String:JSONValue]) -> String? {
        for key in ["pull_number","pullNumber","issue_number","issueNumber"] {
            switch arguments[key] {
            case .number(let n):
                if let number = Int(exactly:n), number > 0 { return "#\(number)" }
            case .string(let text):
                if let number = Int(text), number > 0 { return "#\(number)" }
            default: break
            }
        }
        return nil
    }

    package static func a2aOperation(_ name: String, action: String?) -> String {
        let operation = name.lowercased().components(separatedBy:"__").last?.components(separatedBy:".").last
        switch operation == "a2a" ? action : operation {
        case "discover","a2a_discover": return "发现智能体"
        case "invoke","a2a_invoke": return "调用智能体"
        default: return operation ?? "协作"
        }
    }
}
