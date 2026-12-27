import Foundation
import ATCore

extension ChatRoom {
    // Some ATCore versions keep only message events. macOS also needs the
    // original avatar URLs and the sender, target and status of each receipt.
    mutating func retainRoomDetails(_ incoming: [MatrixEvent]) {
        for event in incoming {
            guard let id = event.event_id,events[id] == nil else { continue }
            switch event.type {
            case "m.room.avatar","m.room.member","m.room.power_levels","com.agentteams.session_receipt","com.agentteams.group_control_ack":
                events[id] = event
            default: break
            }
        }
    }

    mutating func ingestMac(_ incoming: [MatrixEvent]) {
        ingest(incoming)
        retainRoomDetails(incoming)
    }
}

private struct RunKey: Hashable {
    let sender: String
    let run: String
    let thread: String?
    let supplement: String?
    var wholeRun: Self { .init(sender:sender,run:run,thread:thread,supplement:nil) }
}

extension MatrixEvent {
    var isTimelineEvent: Bool {
        ["m.room.message","m.room.redaction","com.agentteams.group_control",
         "com.agentteams.group_control_ack","com.agentteams.session_receipt"].contains(type)
    }
    // A group supplement has its own Matrix event type. Preserve the original event
    // for control checks, but also let the message renderer display the supplement.
    var displayEvent: MatrixEvent? {
        if type == "m.room.message" { return self }
        guard type == "com.agentteams.group_control",content["version"] == .number(1),
              content.text("action") == "steer" else { return nil }
        return message(with:content)
    }

    func message(with content:Object) -> MatrixEvent? {
        guard let event_id,let sender else { return nil }
        let record: Object = ["event_id":.string(event_id),"origin_server_ts":.number(timestamp),
                              "sender":.string(sender),"type":.string("m.room.message"),"content":.object(content)]
        return try? JSONDecoder().decode(MatrixEvent.self,from:JSONEncoder().encode(record))
    }

    static func earlier(_ a: MatrixEvent,_ b: MatrixEvent) -> Bool {
        a.timestamp == b.timestamp ? (a.event_id ?? "") < (b.event_id ?? "") : a.timestamp < b.timestamp
    }
}

extension ChatMessage {
    var attachmentParentID:String? {
        guard media != nil, let relation = content["m.relates_to"]?.object,
              ["com.agentteams.attachment","org.agentteams.attachment"].contains(relation.text("rel_type")) else { return nil }
        return relation["event_id"]?.string
    }

    var runKey: String {
        content["org.agentteams.run"]?.object?["run_id"]?.string ?? content.text("org.agentteams.run_id")
    }
    func visibleReply(agent:Bool) -> String? {
        guard let ref = content.explicitReply else { return nil }
        let automatic = !runKey.isEmpty || content.text("org.agentteams.reply_txn").hasPrefix("matrix-reply:")
        if agent && automatic && content.thread == nil && !content.text("body").hasPrefix("> <@")
            && !content.text("formatted_body").hasPrefix("<mx-reply>") { return nil }
        return ref
    }
    var answerPreview: Bool { streaming && content["org.agentteams.answer_preview"] == .bool(true) }
    var ending: RunEnd? {
        blocks.reversed().lazy.compactMap { RunEnd($0) }.first
    }
    var processOnly: Bool {
        let steps = blocks
        guard !steps.isEmpty,media == nil,taskArtifact == nil,content["org.agentteams.approval"] == nil else { return false }
        let progress = content["org.agentteams.progress_only"] == .bool(true)
        return steps.allSatisfy {
            RunEnd($0) != nil || (progress && ["tool_call","tool_result","thinking","error"].contains($0.text("type")))
        }
    }
}

struct ChatBubble: Identifiable {
    let id: String
    let message: ChatMessage
    let text: String
    let streaming: Bool
    var relatedAttachments:[ChatMessage] = []
}

enum RunPhase:String {
    case running,stopping,stopped,completed,failed,unavailable
    var ended:Bool { self == .completed || self == .failed || self == .stopped || self == .unavailable }
}

// Keep each original bubble at its original position. A receipt, in contrast,
// follows the newest effective event even when that event edits an earlier row.
struct RoomFeed {
    private(set) var messages: [ChatMessage] = []
    private(set) var bubbles: [ChatBubble] = []
    private(set) var stopped: Set<String> = []
    private(set) var phases:[String:RunPhase] = [:]
    private(set) var continued = Set<String>()
    private var elapsed:[String:Int] = [:]
    func elapsedLabel(for id:String) -> String? {
        guard let seconds = elapsed[id] else { return nil }
        return seconds == 0 ? "用时不到 1 秒" : "用时 \(seconds) 秒"
    }
    private(set) var process: [String:[Object]] = [:]
    private(set) var owner: [String:String] = [:]
    private(set) var receipt: String?
    private(set) var latestID: [String:String] = [:]
    private(set) var evidence: [String:[MatrixEvent]] = [:]
    private(set) var lastActivity: Double = 0
    private(set) var missing: Set<String> = []

    func matchesTool(_ id:String,query:String) -> Bool {
        guard !query.isEmpty,let tools = process[id] else { return false }
        return tools.enumerated().contains { ToolActivity($0.element,index:$0.offset).matches(query) }
    }

    func controlAnchor(_ run:Execution) -> String? {
        let rows = bubbles.filter { row in
            let item = row.message
            guard item.sender == run.agent else { return false }
            if !run.messageRunID.isEmpty { return item.runKey == run.messageRunID || item.id == run.messageRunID }
            return item.runKey == run.id || item.id == run.id
        }
        return (rows.last { process[$0.message.id] != nil } ?? rows.last)?.id
    }

    func groups(_ next:ChatBubble,after previous:ChatBubble,user:String) -> Bool {
        let a = previous.message,b = next.message
        guard a.sender == b.sender,b.sender != user,a.runKey == b.runKey,
              a.content.thread == b.content.thread,(0..<120000).contains(b.timestamp - a.timestamp) else { return false }
        return [previous,next].allSatisfy { bubble in
            let item = bubble.message
            return !bubble.streaming && !bubble.text.isEmpty && item.reply == nil && item.media == nil &&
                process[item.id] == nil && phases[item.id] == nil && !stopped.contains(bubble.id) &&
                item.blocks.isEmpty && item.notice(for:user) == nil &&
                item.content.keys.allSatisfy { ["body","msgtype","formatted_body","format","m.relates_to",
                                               "org.agentteams.run_id","org.agentteams.run"].contains($0) }
        }
    }

    init(_ room: ChatRoom,agents: Set<String>) {
        let hidden = Set(room.events.values.filter { $0.type == "m.room.redaction" }
            .compactMap { $0.redacts ?? $0.content["redacts"]?.string })
        let events = room.events.values.filter { !hidden.contains($0.event_id ?? "") }
        for event in events {
            if let target = event.readTarget { evidence[target,default:[]].append(event) }
        }
        let ordered = events.compactMap(\.displayEvent).sorted(by:MatrixEvent.earlier)
        var edits: [String:[MatrixEvent]] = [:]
        var stopTimes: [String:[String:Double]] = [:]
        var stopEvents: [String:Set<String>] = [:]
        var states:[String:[String:RunPhase]] = [:]
        for event in ordered {
            guard let sender = event.sender,let id = event.event_id else { continue }
            if let ref = event.replacementID {
                guard event.content["m.new_content"]?.object != nil,!hidden.contains(ref) else { continue }
                if room.events[ref] == nil { missing.insert(ref); continue }
                if room.events[ref]?.sender == sender { edits[ref,default:[]].append(event) }
            } else if agents.contains(sender),let state = event.content["com.agentteams.execution"]?.object,
                      let phase = RunPhase(rawValue:state.text("status")),!state.text("run_id").isEmpty {
                let run = state.text("run_id")
                let targets = [state.text("message_id"),state.text("message_run_id"),run,"codex:message:\(room.id):\(run)"]
                for target in targets where !target.isEmpty {
                    let prior = states[sender]?[target]
                    if prior?.ended == true || (prior == .stopping && phase == .running) { continue }
                    states[sender,default:[:]][target] = phase
                    if phase == .stopped {
                        stopTimes[sender,default:[:]][target] = event.timestamp
                        stopEvents[id,default:[]].insert(target)
                    }
                }
            }
        }

        var latest: MatrixEvent?
        var matched: [String:Set<String>] = [:]
        for event in ordered where event.replacementID == nil {
            guard let id = event.event_id,let sender = event.sender,!event.content.isDigest(sender) else { continue }
            let run = event.content["org.agentteams.run"]?.object?["run_id"]?.string ?? event.content.text("org.agentteams.run_id")
            phases[id] = states[sender]?[id] ?? states[sender]?[run]
            let stopKey = stopTimes[sender]?[id] != nil ? id : run
            let cutoff = stopTimes[sender]?[stopKey]
            if let cutoff {
                if event.timestamp > cutoff && (event.content["org.agentteams.answer_preview"] == .bool(true)
                    || event.content["org.agentteams.progress_only"] == .bool(true)) { continue }
                stopped.insert(id)
                matched[sender,default:[]].insert(stopKey)
            }
            let edit = edits[id]?.last { $0.timestamp <= (cutoff ?? .infinity) }
            let effective = edit ?? event
            latestID[id] = effective.event_id
            if latest.map({ MatrixEvent.earlier($0,effective) }) ?? true { latest = effective }
            if event.content["com.agentteams.execution"] != nil {
                guard stopEvents[id] != nil else { continue }
                stopped.insert(id)
            }
            // Scope the shared ATCore resolver to one root and its winning edit.
            // Scanning all edits for every bubble is quadratic in long rooms.
            var row = ChatRoom(id:room.id)
            if var content = edit?.content["m.new_content"]?.object,
               content["m.relates_to"] != event.content["m.relates_to"] {
                // A replacement changes the payload but cannot move the original to a new thread.
                content["m.relates_to"] = event.content["m.relates_to"]
                row.ingest([event.message(with:content) ?? event])
            } else {
                row.ingest([event])
                if let edit { row.ingest([edit]) }
            }
            if let message = row.messages.first { messages.append(message) }
        }
        receipt = latest?.event_id
        lastActivity = latest?.timestamp ?? 0
        messages.removeAll { item in
            if agents.contains(item.sender), item.processOnly, !item.blocks.isEmpty,
               item.blocks.allSatisfy({ RunProcess.hidesReasoningActivity($0,streaming:item.streaming) }) { return true }
            if let targets = stopEvents[item.id] { return matched[item.sender]?.isDisjoint(with:targets) == false }
            if let control = room.events[item.id]?.content["com.agentteams.control"]?.object,
               control.text("action") == "stop",
               let confirmed = stopTimes[control.text("agent_id")]?[control.text("run_id")] {
                return item.timestamp <= confirmed
            }
            return false
        }

        var first: [RunKey:String] = [:]
        var roots: [RunKey:String] = [:]
        var calls: [String:[String:Int]] = [:]
        var turns: [RunKey:[ChatMessage]] = [:]
        for item in messages where agents.contains(item.sender) {
            let supplement = item.content["org.agentteams.run"]?.object?["supplement_event_id"]?.string
            var key = RunKey(sender:item.sender,run:item.runKey,thread:item.content.thread,
                             supplement:supplement?.hasPrefix("$") == true ? supplement : nil)
            // QwenPaw edits a progress notice into the answer. Its steps can
            // arrive both in the room and in the thread rooted at that notice.
            if key.run.hasPrefix("qwenpaw:") {
                let roomKey = RunKey(sender:key.sender,run:key.run,thread:nil,supplement:key.supplement)
                if key.thread == nil, item.media == nil, item.content["org.agentteams.approval"] == nil,
                   let original = room.events[item.id]?.content, original.text("msgtype") == "m.notice",
                   original["org.agentteams.progress_only"] == .bool(true), original.text("org.agentteams.run_id") == key.run,
                   item.blocks.allSatisfy({ $0.text("type") == "text" }),
                   latestID[item.id] == item.id || (item.content.text("msgtype") == "m.text" && !item.streaming && !item.body.isEmpty) {
                    roots[key] = item.id
                } else if item.processOnly, item.content["org.agentteams.progress_only"] == .bool(true),
                          let root = roots[roomKey], key.thread == nil || key.thread == root {
                    key = roomKey
                    first[key] = root
                }
            }
            if !key.run.isEmpty { turns[key,default:[]].append(item) }
            let tools = item.blocks.filter {
                if let end = RunEnd($0) { return end == .failed }
                return ["tool_call","tool_result","thinking","error"].contains($0.text("type"))
                    && !RunProcess.hidesReasoningActivity($0,streaming:item.streaming)
            }
            guard !tools.isEmpty else { continue }
            var parent = item.id
            if !item.runKey.isEmpty && item.processOnly {
                if let anchor = first[key] { parent = anchor; owner[item.id] = anchor }
                else { first[key] = item.id }
            }
            for var tool in tools {
                let call = tool.text("tool_call_id")
                if !call.isEmpty && ["tool_call","tool_result"].contains(tool.text("type")) {
                    if let original = room.events[item.id],let versions = edits[item.id],
                       let winning = latestID[item.id],let edit = versions.last(where:{ $0.event_id == winning }) {
                        ToolActivity.recoverTiming(&tool,run:item.runKey,original:original,edits:versions,winning:edit)
                    }
                    if let index = calls[parent]?[call],let prior = process[parent]?[index] {
                        var combined = prior.merging(tool) { _,value in value }
                        combined["type"] = .string("tool_call")
                        process[parent]?[index] = combined
                        continue
                    }
                    calls[parent,default:[:]][call] = process[parent]?.count ?? 0
                }
                if tool.text("type") == "thinking", item.blocks.count == 1, tool["started_at"] == nil,
                   let previous = process[parent] {
                    tool["step_interval_ms"] = RunProcess.thoughtInterval(after:previous,at:item.timestamp)
                }
                process[parent,default:[]].append(tool)
            }
        }
        projectAnswers(turns)
        foldApprovalReceipts(roomID:room.id,agents:agents)
    }

    private mutating func foldApprovalReceipts(roomID:String,agents:Set<String>) {
        // Keep the full messages for decisions, but anchor canonical receipts to the loaded card.
        var cards = [[String]:(ChatMessage,Approval)]()
        var foldedReceipts = Set<String>()
        for row in bubbles where agents.contains(row.message.sender) {
            let item = row.message
            guard let data = item.content["org.agentteams.approval"]?.object,
                  data.text("runtime") == "antigravity", data["version"] == .number(1) else { continue }
            let request = [item.sender,data.text("context_id"),data.text("request_id")]
            if let card = Approval(message:item,roomID:roomID), card.structuredReply {
                cards[request] = (item,card)
                continue
            }
            let status = data.text("status")
            guard let (source,card) = cards[request],
                  source.content.thread == item.content.thread,
                  card.tool == data.text("tool_name"),
                  ["approved","rejected","expired","cancelled"].contains(status),
                  item.body == card.tool + " · " + status, item.blocks.isEmpty,
                  row.relatedAttachments.isEmpty, item.media == nil, item.taskArtifact == nil, item.content["url"] == nil else { continue }
            owner[item.id] = source.id
            foldedReceipts.insert(item.id)
        }
        bubbles.removeAll { foldedReceipts.contains($0.id) }
    }

    // Matrix edits update an individual segment. The final reply is often a
    // separate event, with its own reply target, receipt and menu actions.
    private mutating func projectAnswers(_ turns: [RunKey:[ChatMessage]]) {
        var answers: [String:ChatBubble] = [:]
        var hidden: Set<String> = []
        var ended = Set(phases.keys.filter { phases[$0]?.ended == true })
        let terminalRuns = turns.reduce(into: [RunKey:ChatMessage]()) { result, turn in
            guard let end = turn.value.last(where:{ $0.ending != nil }),
                  (result[turn.key.wholeRun]?.updatedAt ?? 0) <= end.updatedAt else { return }
            result[turn.key.wholeRun] = end
        }
        let latestSupplements = turns.reduce(into: [RunKey:(String,Double)]()) { result, turn in
            guard let id = turn.key.supplement, let first = turn.value.first,
                  (result[turn.key.wholeRun]?.1 ?? 0) <= first.timestamp else { return }
            result[turn.key.wholeRun] = (id,first.timestamp)
        }
        for (key, entries) in turns {
            if let latest = latestSupplements[key.wholeRun], key.supplement != latest.0 {
                continued.formUnion(entries.map(\.id))
            }
            if let start = entries.first(where:{ $0.processOnly || $0.answerPreview }),
               let answer = entries.last(where:{ !$0.streaming && !$0.processOnly && !$0.answerPreview &&
                   $0.content.text("msgtype") == "m.text" && !$0.body.isEmpty && $0.content["org.agentteams.approval"] == nil }),
               !stopped.contains(answer.id),start.timestamp > 0,answer.updatedAt > start.timestamp,
               let seconds = Int(exactly:floor((answer.updatedAt - start.timestamp)/1000)) {
                elapsed[answer.id] = seconds
            }
            let terminal = entries.last { $0.ending != nil } ?? terminalRuns[key.wholeRun]
            if let end = terminal?.ending {
                let anchor = entries.first { process[$0.id] != nil }
                for row in entries {
                    ended.insert(row.id)
                    if phases[row.id]?.ended != true { phases[row.id] = RunPhase(rawValue:end.status) }
                    guard let marker = row.ending,row.processOnly,process[row.id] == nil,owner[row.id] == nil else { continue }
                    if let anchor { owner[row.id] = anchor.id }
                    else if marker == .cancelled { stopped.insert(row.id) }
                    else { hidden.insert(row.id) }
                }
            }
            let previews = entries.filter(\.answerPreview)
            guard let first = previews.first,let last = previews.last else { continue }
            let final = entries.last {
                $0.timestamp >= first.timestamp && !$0.streaming && !$0.processOnly && $0.content.text("msgtype") == "m.text"
                    && ($0.content["org.agentteams.progress_only"] != .bool(true) || $0.publishedRunReply) && !$0.body.isEmpty
                    && $0.content["org.agentteams.approval"] == nil && $0.media == nil
            }
            if final == nil,let terminal,terminal.ending?.status != "completed" {
                for row in previews { owner[row.id] = owner[terminal.id] ?? terminal.id }
                continue
            }
            for row in previews.dropFirst() { owner[row.id] = first.id }
            let text: String
            if let final {
                text = final.body
                owner[final.id] = first.id
                // If the preview arrived first, the completed turn still shows its trace above the answer.
                if let origin = entries.drop(while:{ $0.id != first.id }).dropFirst()
                    .prefix(while:{ $0.id != final.id }).first(where:{ $0.processOnly && process[$0.id] != nil }),
                   let steps = process.removeValue(forKey:origin.id) {
                    owner[origin.id] = first.id
                    for entry in entries where owner[entry.id] == origin.id { owner[entry.id] = first.id }
                    process[final.id,default:[]].insert(contentsOf:steps,at:0)
                    if ended.contains(origin.id) { ended.insert(final.id) }
                }
            } else if last.content["org.agentteams.answer_segment"] == .bool(true) {
                text = ChatMessage.previewText(previews.filter { $0.content["org.agentteams.answer_segment"] == .bool(true) }.map(\.body))
                // The preview owns the visible slot, while tool lookup uses the latest message.
                for origin in entries where origin.processOnly && origin.id != last.id {
                    guard let steps = process.removeValue(forKey:origin.id) else { continue }
                    process[last.id,default:[]].append(contentsOf:steps)
                    owner[origin.id] = first.id
                    for entry in entries where owner[entry.id] == origin.id { owner[entry.id] = first.id }
                    if phases[last.id] == nil { phases[last.id] = phases[origin.id] }
                    if ended.contains(origin.id) { ended.insert(last.id) }
                }
            } else { text = last.body }
            answers[first.id] = ChatBubble(id:first.id,message:final ?? last,text:text,streaming:final == nil && !ended.contains(last.id))
        }
        for entries in turns.values {
            guard let index = entries.firstIndex(where:\.publishedRunReply) else { continue }
            let reply = entries[index]
            let preceding = entries[..<index]
            guard !stopped.contains(reply.id),
                  let start = preceding.firstIndex(where:{ $0.processOnly && process[$0.id] != nil }),
                  preceding[start...].allSatisfy({ $0.processOnly || $0.answerPreview }),
                  let steps = process.removeValue(forKey:entries[start].id) else { continue }
            let origin = entries[start].id
            let anchor = owner[reply.id] ?? origin
            if owner[reply.id] == nil {
                owner[reply.id] = anchor
                answers[reply.id] = ChatBubble(id:anchor,message:reply,text:reply.body,streaming:false)
            }
            if anchor != origin {
                owner[origin] = anchor
                for entry in entries where owner[entry.id] == origin { owner[entry.id] = anchor }
            }
            hidden.insert(origin)
            process[reply.id,default:[]].insert(contentsOf:steps,at:0)
            if phases[reply.id] == nil { phases[reply.id] = phases[origin] }
            if ended.contains(origin) { ended.insert(reply.id) }
        }
        // Keep the latest slot for continued work, without reordering anyone's text.
        if !latestSupplements.isEmpty {
            var groups = [RunKey:[ChatMessage]]()
            for item in messages where process[item.id] != nil && !hidden.contains(item.id) {
                let key = RunKey(sender:item.sender,run:item.runKey,thread:item.content.thread,supplement:nil)
                if latestSupplements[key] != nil { groups[key,default:[]].append(item) }
            }
            for entries in groups.values where entries.count > 1 {
                guard let target = entries.last else { continue }
                let anchor = owner[target.id] ?? target.id
                var steps = [Object]()
                for row in entries.dropLast() where row.processOnly {
                    guard let earlier = process.removeValue(forKey:row.id) else { continue }
                    steps += earlier
                    owner[row.id] = anchor
                    hidden.insert(row.id)
                }
                process[target.id,default:[]].insert(contentsOf:steps,at:0)
            }
        }
        // A stopped turn need not send a result for every outstanding call.
        // Keep observed outcomes and let missing ones use the unconfirmed label.
        for id in ended {
            guard var steps = process[id] else { continue }
            for i in steps.indices where ["running","in_progress","pending","waiting_approval","waiting_user"].contains(steps[i].text("status")) {
                steps[i]["status"] = nil
            }
            process[id] = steps
        }
        for item in messages where !hidden.contains(item.id) {
            if let row = answers[item.id] { bubbles.append(row) }
            else if owner[item.id] == nil {
                bubbles.append(ChatBubble(id:item.id,message:item,text:item.body,streaming:item.streaming && !ended.contains(item.id)))
            }
        }
        var reportRows = [String:Int]()
        for index in bubbles.indices {
            let row = bubbles[index]
            if row.message.media == nil, !row.text.isEmpty {
                reportRows[row.id] = index
                reportRows[row.message.id] = index
            }
        }
        var grouped = Set<String>()
        for row in bubbles {
            guard let target = row.message.attachmentParentID,
                  let parent = reportRows[owner[target] ?? target],
                  bubbles[parent].message.sender == row.message.sender else { continue }
            bubbles[parent].relatedAttachments.append(row.message)
            owner[row.id] = bubbles[parent].id
            grouped.insert(row.id)
        }
        bubbles.removeAll { grouped.contains($0.id) }
    }
}
