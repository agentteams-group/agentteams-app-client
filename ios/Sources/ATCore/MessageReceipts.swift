package struct MessageReader: Identifiable, Sendable {
    package let id: String
    package let name: String
    package let read: Bool
    package let receiptID: String?
    package var acceptedSupplement = false
}

package struct SupplementReceipt: Identifiable, Sendable {
    package enum Status: Equatable, Sendable { case unconfirmed, accepted, rejected(String?) }
    package let id: String
    package let status: Status
    package let receiptID: String?
}

struct MessageReceipts: Sendable {
    struct Evidence: Sendable {
        let sender: String
        let read: Bool
        let run: String?
    }

    var evidence = [String:[String:Evidence]]()
    var rejections = [String:[String:(agent:String,run:String,reason:String?)]]()
    var removed = Set<String>()
    var positions = [String:[String:String]]()

    mutating func ingest(_ event: MatrixEvent, room: String) {
        guard event.state_key == nil, event.room_id == nil || event.room_id == room else { return }
        let content = event.content
        switch event.type {
        case "m.room.redaction":
            if let id = event.redacts ?? content["redacts"]?.string { removed.insert(id) }
        case "m.receipt":
            guard event.event_id == nil, event.sender == nil else { return }
            for (id, types) in content where id.hasPrefix("$") {
                for (user, position) in types.object?["m.read"]?.object ?? [:] {
                    guard let fields = position.object else { continue }
                    positions[user,default:[:]][fields["thread_id"]?.string ?? ""] = id
                }
            }
        case "com.agentteams.session_receipt", "com.agentteams.group_control_ack":
            guard let id = event.event_id, id.hasPrefix("$") else { return }
            if event.unsigned?.redacted_because != nil { removed.insert(id); return }
            guard content["version"] == .number(1), let sender = event.sender, sender.hasPrefix("@"),
                  let status = content["status"]?.string else { return }
            if event.type == "com.agentteams.session_receipt" {
                guard status == "received" || status == "read", let relation = content["m.relates_to"]?.object,
                      relation["rel_type"] == .string(event.type), let target = relation["event_id"]?.string,
                      target.hasPrefix("$") else { return }
                evidence[target,default:[:]][id] = Evidence(sender:sender,read:status == "read",run:nil)
            } else {
                guard let target = content["request_event_id"]?.string, target.hasPrefix("$"),
                      let run = content["run_id"]?.string, !run.isEmpty else { return }
                if status == "rejected" {
                    rejections[target,default:[:]][id] = (sender,run,content["reason"]?.string)
                }
                if status == "accepted" { evidence[target,default:[:]][id] = Evidence(sender:sender,read:true,run:run) }
            }
        default: break
        }
    }
}

extension ChatRoom {
    private func supplementTargets(for message: ChatMessage) -> [(agent:String,run:String)] {
        guard let request = events[message.id], request.type == "com.agentteams.group_control",
              request.state_key == nil, request.room_id == nil || request.room_id == id,
              request.sender == message.sender, request.unsigned?.redacted_because == nil,
              message.latestID == message.id, !messageReceipts.removed.contains(message.id),
              request.content["version"] == .number(1), request.content["action"] == .string("steer"),
              request.content["body"]?.string?.contains(where:{ !$0.isWhitespace }) == true,
              case .array(let targets) = request.content["targets"] else { return [] }
        var seen = Set<String>()
        var valid = [(agent:String,run:String)]()
        for target in targets {
            guard let agent = target.object?["agent_id"]?.string, agent.hasPrefix("@"), agent.contains(":"),
                  agent != message.sender, seen.insert(agent).inserted,
                  let run = target.object?["run_id"]?.string, run.contains(where:{ !$0.isWhitespace }) else { return [] }
            valid.append((agent,run))
        }
        return valid
    }

    package func supplementReceipts(for message: ChatMessage) -> [SupplementReceipt] {
        supplementTargets(for:message).map { agent, run in
            let accepted = messageReceipts.evidence[message.id]?.first { key, proof in
                proof.run == run && proof.sender == agent && !messageReceipts.removed.contains(key)
            }
            let rejected = messageReceipts.rejections[message.id]?.first { key, proof in
                proof.run == run && proof.agent == agent && !messageReceipts.removed.contains(key)
            }
            if let rejected {
                return SupplementReceipt(id:agent,status:.rejected(rejected.value.reason),receiptID:rejected.key)
            }
            return SupplementReceipt(id:agent,status:accepted == nil ? .unconfirmed : .accepted,receiptID:accepted?.key)
        }
    }

    package func readers(of message: ChatMessage, agents: Set<String> = [], humans: Set<String> = [],
                         includeUnconfirmed: Bool = false) -> [MessageReader] {
        let target = message.latestID.isEmpty ? message.id : message.latestID
        guard let original = events[message.id], original.unsigned?.redacted_because == nil,
              original.room_id == nil || original.room_id == id,
              !messageReceipts.removed.contains(message.id), !messageReceipts.removed.contains(target) else { return [] }
        let content = original.content
        let supplements = supplementTargets(for:message)
        var states = [String:MessageReader]()
        for (key, proof) in messageReceipts.evidence[target] ?? [:] {
            let user = proof.sender
            guard !messageReceipts.removed.contains(key), user != message.sender else { continue }
            var accepted = false
            if let run = proof.run {
                guard supplements.contains(where:{ $0.agent == user && $0.run == run }) else { continue }
                accepted = supplements.count == 1
            }
            if accepted || states[user]?.read != true {
                states[user] = MessageReader(id:user,name:members[user] ?? user,read:proof.read,receiptID:key,acceptedSupplement:accepted)
            }
        }

        func position(_ user: String) -> String? {
            let positions = messageReceipts.positions[user]
            return positions?[message.threadID ?? "main"] ?? positions?[""]
        }
        // Without an audience, show only explicit evidence. A later marker could belong to a new member.
        guard let snapshot = content["com.agentteams.read_audience"] else {
            for user in humans where user != message.sender && !agents.contains(user) && states[user] == nil && position(user) == target {
                states[user] = MessageReader(id:user,name:members[user] ?? user,read:true,receiptID:nil)
            }
            return states.values.sorted { $0.id < $1.id }
        }
        guard snapshot.object?["version"] == .number(1), case .array(let list) = snapshot.object?["members"] else { return [] }
        let audience = list.compactMap(\.object)
        let targets = addressedUsers(content,audience:audience)
        var seen = Set<String>()
        return audience.compactMap { member in
            guard let user = member["user_id"]?.string, user.hasPrefix("@"), user != message.sender,
                  targets.isEmpty || targets.contains(user), seen.insert(user).inserted else { return nil }
            let name = member["display_name"]?.string ?? members[user] ?? user
            if let state = states[user] {
                return MessageReader(id:user,name:name,read:state.read,receiptID:state.receiptID,acceptedSupplement:state.acceptedSupplement)
            }
            let tracksMatrixReads = member["kind"] != .string("agent") && !agents.contains(user) &&
                (member["kind"] == .string("human") || humans.contains(user))
            if !tracksMatrixReads {
                return includeUnconfirmed ? MessageReader(id:user,name:name,read:false,receiptID:nil) : nil
            }
            let marker = position(user)
            let later = marker.flatMap { events[$0]?.origin_server_ts } ?? 0
            let read = marker == target || (target == message.id && later > message.timestamp)
            return MessageReader(id:user,name:name,read:read,receiptID:nil)
        }
    }

    private func addressedUsers(_ content: [String:JSONValue], audience: [[String:JSONValue]]) -> Set<String> {
        if let mentions = content["m.mentions"]?.object {
            return mentions["room"] == .bool(true) ? [] : Set(mentions["user_ids"]?.strings ?? [])
        }
        var users = Set<String>()
        for word in (content["body"]?.string ?? "").split(whereSeparator:\.isWhitespace) {
            guard word.hasPrefix("@") else { break }
            if word == "@room" { return [] }
            let matches = audience.compactMap { member -> String? in
                guard let user = member["user_id"]?.string else { return nil }
                return word == user || word == user.prefix(while:{ $0 != ":" }) ||
                    String(word.dropFirst()) == member["display_name"]?.string ? user : nil
            }
            guard matches.count == 1 else { return [] }
            users.insert(matches[0])
        }
        return users
    }
}
