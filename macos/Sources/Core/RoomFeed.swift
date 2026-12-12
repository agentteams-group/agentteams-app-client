import Foundation
import ATCore

private struct RunKey: Hashable {
    let sender: String
    let run: String
    let thread: String?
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
              content.text("action") == "steer",let event_id,let sender else { return nil }
        let record: Object = ["event_id":.string(event_id),"origin_server_ts":.number(timestamp),
                              "sender":.string(sender),"type":.string("m.room.message"),"content":.object(content)]
        return try? JSONDecoder().decode(MatrixEvent.self,from:JSONEncoder().encode(record))
    }

    static func earlier(_ a: MatrixEvent,_ b: MatrixEvent) -> Bool {
        a.timestamp == b.timestamp ? (a.event_id ?? "") < (b.event_id ?? "") : a.timestamp < b.timestamp
    }
}

extension ChatMessage {
    var runKey: String {
        content["org.agentteams.run"]?.object?["run_id"]?.string ?? content.text("org.agentteams.run_id")
    }
    var processOnly: Bool {
        content["org.agentteams.progress_only"] == .bool(true) &&
            !blocks.isEmpty && blocks.allSatisfy { ["tool_call","tool_result","thinking","error"].contains($0.text("type")) }
            && media == nil && content["org.agentteams.task_artifact"] == nil && content["org.agentteams.approval"] == nil
    }
}

// Keep each original bubble at its original position. A receipt, in contrast,
// follows the newest effective event even when that event edits an earlier row.
struct RoomFeed {
    private(set) var messages: [ChatMessage] = []
    private(set) var stopped: Set<String> = []
    private(set) var process: [String:[Object]] = [:]
    private(set) var owner: [String:String] = [:]
    private(set) var receipt: String?
    private(set) var latestID: [String:String] = [:]
    private(set) var evidence: [String:[MatrixEvent]] = [:]
    private(set) var lastActivity: Double = 0
    private(set) var missing: Set<String> = []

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
        var stopEvents: [String:String] = [:]
        for event in ordered {
            guard let sender = event.sender,let id = event.event_id else { continue }
            if let ref = event.replacementID {
                guard event.content["m.new_content"]?.object != nil,!hidden.contains(ref) else { continue }
                if room.events[ref] == nil { missing.insert(ref); continue }
                if room.events[ref]?.sender == sender { edits[ref,default:[]].append(event) }
            } else if agents.contains(sender),let state = event.content["com.agentteams.execution"]?.object,
                      state.text("status") == "stopped",!state.text("run_id").isEmpty {
                let target = state["message_id"]?.string ?? state["message_run_id"]?.string ?? state.text("run_id")
                if !target.isEmpty && stopTimes[sender]?[target] == nil {
                    stopTimes[sender,default:[:]][target] = event.timestamp
                    stopEvents[id] = target
                }
            }
        }

        var latest: MatrixEvent?
        var matched: [String:Set<String>] = [:]
        for event in ordered where event.replacementID == nil {
            guard let id = event.event_id,let sender = event.sender,!event.content.isDigest(sender) else { continue }
            let run = event.content["org.agentteams.run"]?.object?["run_id"]?.string ?? event.content.text("org.agentteams.run_id")
            let stopKey = stopTimes[sender]?[id] != nil ? id : run
            let cutoff = stopTimes[sender]?[stopKey]
            if cutoff != nil {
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
            row.ingest([event])
            if let edit { row.ingest([edit]) }
            if let message = row.messages.first { messages.append(message) }
        }
        receipt = latest?.event_id
        lastActivity = latest?.timestamp ?? 0
        messages.removeAll { item in
            if let target = stopEvents[item.id] { return matched[item.sender]?.contains(target) == true }
            return false
        }

        var first: [RunKey:String] = [:]
        var calls: [String:[String:Int]] = [:]
        for item in messages where agents.contains(item.sender) {
            let tools = item.blocks.filter { ["tool_call","tool_result","thinking","error"].contains($0.text("type")) }
            guard !tools.isEmpty else { continue }
            var parent = item.id
            if !item.runKey.isEmpty && item.processOnly {
                let key = RunKey(sender:item.sender,run:item.runKey,thread:item.content.thread)
                if let anchor = first[key] { parent = anchor; owner[item.id] = anchor }
                else { first[key] = item.id }
            }
            for tool in tools {
                let call = tool.text("tool_call_id")
                if !call.isEmpty && ["tool_call","tool_result"].contains(tool.text("type")) {
                    if let index = calls[parent]?[call],let prior = process[parent]?[index] {
                        var combined = prior.merging(tool) { _,value in value }
                        combined["type"] = .string("tool_call")
                        process[parent]?[index] = combined
                        continue
                    }
                    calls[parent,default:[:]][call] = process[parent]?.count ?? 0
                }
                process[parent,default:[]].append(tool)
            }
        }
    }
}
