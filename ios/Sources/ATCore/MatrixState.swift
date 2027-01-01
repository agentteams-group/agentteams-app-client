import Foundation

public struct MatrixEvent: Codable, Sendable {
    public let event_id: String?
    public let sender: String?
    public let type: String
    public let origin_server_ts: Double?
    public let state_key: String?
    public let redacts: String?
    public let content: [String: JSONValue]
    public var room_id: String? = nil
    struct Unsigned: Codable, Sendable {
        let transaction_id: JSONValue?
        var redacted_because: JSONValue? = nil
    }
    var unsigned: Unsigned? = nil

    package func confirmsSend(_ transaction: String, in room: String, sender user: String, group: Bool) -> Bool {
        guard sender == user, room_id == nil || room_id == room, state_key == nil,
              event_id?.hasPrefix("$") == true, !transaction.isEmpty,
              type == (group ? "com.agentteams.group_control" : "m.room.message"),
              let id = unsigned?.transaction_id?.string else { return false }
        return id == (group ? APIClient.groupTransactionID(transaction) : transaction)
    }

    package func reminderPrefix(in room: String, recipient: String) -> String? {
        guard type == "m.room.message", state_key == nil, replacementID == nil, room_id == nil || room_id == room,
              unsigned?.redacted_because == nil, let sender, sender != recipient, sender.hasPrefix("@"),
              sender.count > 1, !sender.contains(where:{ $0.isWhitespace || $0 == "<" || $0 == ">" }),
              content["msgtype"] == .string("m.text"), let text = content["body"]?.string,
              let marker = content["org.agentteams.assistant_reminder"]?.object,
              marker["recipient"] == .string(recipient), marker["requestId"]?.string?.isEmpty == false else { return nil }
        // Dashboard limits the original text before normalizing line endings.
        var units = text.utf16.prefix(12_000)
        if let last = units.last, (0xD800...0xDBFF).contains(last) { units = units.dropLast() }
        let quote = String(decoding:units,as:UTF16.self).replacingOccurrences(of:"\r\n",with:"\n")
            .replacingOccurrences(of:"\r",with:"\n").replacingOccurrences(of:"\n",with:"\n> ")
        return "> <\(sender)> \(quote)\n\n"
    }

    public var timestamp: Double { origin_server_ts ?? 0 }
    public var replacementID: String? {
        let relation = content["m.relates_to"]?.object
        return relation?["rel_type"]?.string == "m.replace" ? relation?["event_id"]?.string : nil
    }
}

public struct SyncResponse: Decodable, Sendable {
    package func avatarChanged(for user: String, current: String?) -> Bool {
        func changed(_ event: MatrixEvent) -> Bool {
            event.type == "m.room.member" && event.state_key == user &&
                event.content["membership"] == .string("join") && event.content["avatar_url"]?.string != current
        }
        return rooms?.join?.values.contains { room in
            room.state?.events?.contains(where:changed) == true || room.timeline?.events?.contains(where:changed) == true
        } == true
    }

    public let next_batch: String
    public let rooms: Rooms?
    public let account_data: EventBatch?
    public struct Rooms: Decodable, Sendable {
        public let join: [String: JoinedRoom]?
        public let invite: [String: Invite]?
        public let leave: [String: JSONValue]?
    }
    public struct Invite: Decodable, Sendable { public let invite_state: EventBatch? }
    public struct JoinedRoom: Decodable, Sendable {
        public let state: EventBatch?
        public let timeline: Timeline?
        public let ephemeral: EventBatch?
        public let account_data: EventBatch?
        public let unread_notifications: Unread?
    }
    public struct Timeline: Decodable, Sendable {
        public let events: [MatrixEvent]?
        public let prev_batch: String?
        public let limited: Bool?
    }
    public struct Unread: Decodable, Sendable {
        public let notification_count: Int?
        public let highlight_count: Int?
    }
}

public struct EventBatch: Decodable, Sendable { public let events: [MatrixEvent]? }
public struct MessagePage: Decodable, Sendable {
    public let chunk: [MatrixEvent]?
    public let end: String?
    public let state: [MatrixEvent]?
}

extension Dictionary where Key == String, Value == JSONValue {
    package var explicitReply: String? {
        guard let relation = self["m.relates_to"]?.object, relation["is_falling_back"] != .bool(true),
              relation["rel_type"] != .string("m.replace"),
              let event = relation["m.in_reply_to"]?.object?["event_id"]?.string, event.hasPrefix("$") else { return nil }
        return event
    }

    var replyDisplayBody: String {
        let body = self["body"]?.string ?? ""
        guard body.hasPrefix("> <@"), explicitReply != nil else { return body }
        return body.replacingOccurrences(of:#"^(?:> [^\r\n]*\r?\n)+\r?\n"#,with:"",options:.regularExpression)
    }
}

public struct ChatMessage: Identifiable, Sendable {
    package func isHomeReminder(for user: String) -> Bool {
        guard let marker = content["org.agentteams.assistant_reminder"]?.object else { return false }
        return sender != user && !sender.isEmpty && marker["recipient"]?.string == user &&
            marker["title"]?.string != nil && !body.isEmpty
    }
    public let id: String
    public let sender: String
    public let timestamp: Double
    public let body: String
    public var latestID: String = ""
    public var updatedAt: Double = 0
    public var stopped = false
    var previewEnded = false
    package var hasSeparateRunStatus = false
    var inlineRunPresentation = RunPresentation()
    var recoveredTiming = [Int:[String:JSONValue]]()
    public static func editContent(event: String, text: String) -> [String: JSONValue] {
        ["m.relates_to": .object(["rel_type": .string("m.replace"), "event_id": .string(event)]),
         "m.new_content": .object(["msgtype": .string("m.text"), "body": .string(text)])]
    }

    public var replyID: String? { content["m.relates_to"]?.object?["m.in_reply_to"]?.object?["event_id"]?.string }
    public var threadID: String? {
        let relation = content["m.relates_to"]?.object
        return relation?["rel_type"]?.string == "m.thread" ? relation?["event_id"]?.string : nil
    }
    public let content: [String: JSONValue]
}

public struct ChatRoom: Identifiable, Sendable {
    public var typingUntil: [String:Date] = [:]
    public let id: String
    public var name: String
    public var avatarURL: String?
    public var memberAvatars: [String: String] = [:]
    public var members: [String: String] = [:]

    /// Normalize stale profile names for display only, preserving membership and routing.
    public func displayingTeami(_ managerID: String?) -> ChatRoom {
        guard let managerID, let name = members[managerID], name != "Teami" else { return self }
        var room = self
        room.members[managerID] = "Teami"
        return room
    }

    public var encrypted = false
    package private(set) var accessRevision = 0
    private var powerLevels: [String:JSONValue] = [:]

    public func canPostMessage(user: String) -> Bool {
        canSendEvent("m.room.message",user:user)
    }

    package func canSendEvent(_ type: String, user: String) -> Bool {
        guard !encrypted, members[user] != nil else { return false }
        func level(_ value: JSONValue?) -> Int? {
            guard let value else { return 0 }
            if case .number(let number) = value { return Int(exactly:number) }
            return value.string.flatMap(Int.init)
        }
        guard let userLevel = level(powerLevels["users"]?.object?[user] ?? powerLevels["users_default"]),
              let required = level(powerLevels["events"]?.object?[type] ?? powerLevels["events_default"]) else { return false }
        return userLevel >= required
    }

    public var unread = 0
    public var highlights = 0
    // Stable across edits and pagination, renewed when sync replaces the window.
    package var historyWindow = UUID()
    public var previousBatch: String?
    package var historyExhausted = false
    package var pendingHistory: CachedHistory?
    // Roots fetched by /event can render a reply, but cannot prove timeline continuity.
    package var detachedRoots = Set<String>()
    // A page may straddle the local history limit. Replay it from its opaque Matrix cursor.
    package var historyCursors = [String:String]()

    public mutating func prepend(_ page: MessagePage, from cursor: String) {
        prepend(page.chunk ?? [],end:page.end,from:cursor)
    }

    package mutating func prepend(_ chunk: [MatrixEvent], end: String?, from cursor: String) {
        guard previousBatch == cursor else { return }
        if let first = chunk.first(where:{ $0.type == "m.room.message" && $0.replacementID == nil })?.event_id {
            historyCursors[first] = cursor
        }
        ingest(chunk.filter { $0.state_key == nil })
        previousBatch = end == cursor ? nil : end
        historyExhausted = previousBatch == nil
        // A separately fetched /event root cannot prove timeline continuity.
        if let history = pendingHistory {
            if !encrypted, history.overlaps(chunk) {
                restoreHistory(history,timeline:chunk)
            } else if encrypted || historyExhausted || messages.count >= Self.cacheLimit {
                pendingHistory = nil
            }
        }
    }
    // Commit only the prepared timeline. Preserve receipts, member state and any
    // other room metadata updated by sync while the history request was in flight.
    package mutating func applyPreparedHistory(_ page:ChatRoom,revision:UUID,from cursor:String) -> Bool {
        guard id == page.id, previousBatch == cursor, messageRevision == revision,
              !encrypted, !page.encrypted, pendingHistory == nil, page.pendingHistory == nil else { return false }
        detachedRoots = page.detachedRoots
        events = page.events
        cachedMessages = page.cachedMessages
        previousBatch = page.previousBatch
        historyExhausted = page.historyExhausted
        historyCursors = page.historyCursors
        return true
    }

    package fileprivate(set) var hasMemberState = false
    package mutating func ingestRoomState(_ state: [MatrixEvent]) {
        // The initial sync lazy-loads members. Only /state supplies a complete send-time audience.
        hasMemberState = state.contains { $0.type == "m.room.member" && $0.content["membership"] == .string("join") }
        if hasMemberState {
            members.removeAll()
            memberAvatars.removeAll()
        }
        ingest(state)
    }

    var messageReceipts = MessageReceipts()
    public var receipts: [String: String] = [:]
    public var receivedBy: [String: Set<String>] = [:]
    public var fullyRead: String?
    public var events: [String: MatrixEvent] = [:] { didSet { cachedMessages = nil } }
    private var cachedMessages: (revision:UUID, messages:[ChatMessage])?
    // Room copies can ingest different pages or edits independently.
    package var messageRevision: UUID? { cachedMessages?.revision }

    public init(id: String, name: String? = nil) { self.id = id; self.name = name ?? id }

    public mutating func ingest(_ incoming: [MatrixEvent]) {
        for event in incoming {
            if event.type == "m.room.power_levels", event.state_key == "", powerLevels != event.content {
                powerLevels = event.content
                accessRevision += 1
            }
            if event.type == "m.room.avatar" { avatarURL = event.content["url"]?.string }
            if event.type == "m.room.name", let value = event.content["name"]?.string { name = value }
            if event.type == "m.room.encryption" { encrypted = true }
            if event.type == "m.room.member", let userID = event.state_key {
                let joined = event.content["membership"]?.string == "join"
                if joined != (members[userID] != nil) { accessRevision += 1 }
                if joined {
                    memberAvatars[userID] = event.content["avatar_url"]?.string
                    members[userID] = event.content["displayname"]?.string ?? userID
                } else { members.removeValue(forKey: userID); memberAvatars.removeValue(forKey: userID) }
            }
            if event.type == "m.room.encrypted" { encrypted = true }
            if event.type == "m.fully_read" { fullyRead = event.content["event_id"]?.string }
            messageReceipts.ingest(event,room:id)
            if event.type == "com.agentteams.session_receipt", event.content["version"] == .number(1),
               ["received", "read"].contains(event.content["status"]?.string ?? ""),
               let relation = event.content["m.relates_to"]?.object, relation["rel_type"]?.string == event.type,
               let target = relation["event_id"]?.string, let sender = event.sender {
                receivedBy[target, default: []].insert(sender)
            }
            if event.type == "m.receipt" {
                for (id, types) in event.content {
                    for (user, _) in types.object?["m.read"]?.object ?? [:] { receipts[user] = id }
                }
            }
            if let key = event.event_id, ["m.room.message", "m.room.redaction", "com.agentteams.group_control"].contains(event.type) {
                detachedRoots.remove(key)
                events[key] = event
            }
        }
        if cachedMessages == nil { cachedMessages = (UUID(),messages) }
    }

    private var removedIDs: Set<String> {
        Set(events.values.filter { $0.type == "m.room.redaction" }
            .compactMap { $0.redacts ?? $0.content["redacts"]?.string })
    }

    package func wasRedacted(_ id: String) -> Bool {
        removedIDs.contains(id) || (events[id]?.type == "m.room.message" && events[id]?.content.isEmpty == true)
    }

    private var missingOriginals: [String:Set<String>] {
        let removed = removedIDs
        var roots = [String:Set<String>]()
        for event in events.values where event.type == "m.room.message" {
            guard let root = event.replacementID, root.hasPrefix("$"), events[root] == nil,
                  let sender = event.sender, let revision = event.event_id,
                  event.content["m.new_content"]?.object != nil,
                  !removed.contains(root), !removed.contains(revision) else { continue }
            roots[root,default:[]].insert(sender)
        }
        return roots
    }

    public var missingEditRoots: [String] { missingOriginals.keys.sorted() }

    // Recheck after the network round trip. A sync gap, redaction or page may have changed the room.
    public mutating func restoreOriginals(_ originals: [MatrixEvent]) {
        guard !originals.isEmpty else { return }
        let pending = missingOriginals
        let recovered = originals.filter { event in
            guard let key = event.event_id, let sender = event.sender else { return false }
            return (event.room_id == nil || event.room_id == id) && event.type == "m.room.message" &&
                event.replacementID == nil && event.state_key == nil && !event.content.isEmpty &&
                pending[key]?.contains(sender) == true
        }
        ingest(recovered)
        detachedRoots.formUnion(recovered.compactMap(\.event_id))
    }

    public func canonicalID(_ id: String) -> String? {
        guard let event = events[id] else { return nil }
        let root = event.replacementID ?? id
        if root != id {
            guard event.type == "m.room.message", event.sender != nil, event.sender == events[root]?.sender,
                  event.content["m.new_content"]?.object != nil, !removedIDs.contains(id) else { return nil }
        }
        return messages.contains { $0.id == root } ? root : nil
    }

    public var messages: [ChatMessage] {
        if let cachedMessages { return cachedMessages.messages }
        let redacted = removedIDs
        var stops: [String: Double] = [:]
        var stoppedEvents: [String: Double] = [:]
        for event in events.values where !redacted.contains(event.event_id ?? "") {
            guard event.type == "m.room.message", let execution = event.content["com.agentteams.execution"]?.object,
                  event.replacementID == nil, execution["status"] == .string("stopped"),
                  let run = execution["run_id"]?.string, !run.isEmpty, let sender = event.sender else { continue }
            // A receipt may identify the answer or one of its edits, even without run metadata on the text.
            if let target = (execution["message_id"] ?? execution["message_run_id"])?.string,
               let source = events[target], source.type == "m.room.message", source.sender == sender,
               !redacted.contains(target) {
                let root = source.replacementID ?? target
                if events[root]?.sender == sender {
                    stoppedEvents[root] = min(stoppedEvents[root] ?? event.timestamp, event.timestamp)
                }
            }
            for key in [run, execution["message_run_id"]?.string, "codex:message:\(id):\(run)"].compactMap({ $0 }) {
                stops[sender + "/" + key] = min(stops[sender + "/" + key] ?? event.timestamp, event.timestamp)
            }
        }
        func stopTime(_ event: MatrixEvent) -> Double? {
            if let root = event.replacementID ?? event.event_id, let stop = stoppedEvents[root] { return stop }
            if stops.isEmpty { return nil }
            let content = event.content["m.new_content"]?.object ?? event.content
            guard let run = content["org.agentteams.run"]?.object?["run_id"]?.string ?? content["org.agentteams.run_id"]?.string else { return nil }
            return stops[(event.sender ?? "") + "/" + run]
        }
        var edits: [String: MatrixEvent] = [:]
        for event in events.values {
            guard let root = event.replacementID, let id = event.event_id, !redacted.contains(id),
                  event.type == "m.room.message", let sender = event.sender, sender == events[root]?.sender,
                  event.content["m.new_content"]?.object != nil else { continue }
            if let stop = stopTime(event) ?? events[root].flatMap(stopTime), event.timestamp > stop { continue }
            if let prior = edits[root], (prior.timestamp, prior.event_id ?? "") >= (event.timestamp, id) { continue }
            edits[root] = event
        }
        return events.values.compactMap { event -> ChatMessage? in
            guard let id = event.event_id, !redacted.contains(id), event.replacementID == nil,
                  event.type == "m.room.message" || (event.type == "com.agentteams.group_control" && event.content["action"]?.string == "steer"),
                  !event.content.isEmpty else { return nil }
            let edit = edits[id]
            var content = edit?.content["m.new_content"]?.object ?? event.content
            content["m.relates_to"] = event.content["m.relates_to"]
            var message = ChatMessage(id:id, sender:event.sender ?? "", timestamp:event.timestamp,
                                      body:content.replyDisplayBody, latestID:edit?.event_id ?? id,
                                      updatedAt:edit?.timestamp ?? event.timestamp, content:content)
            if edit != nil { message.recoverToolTiming(from:event) }
            if let stop = stopTime(edit ?? event) ?? stopTime(event) {
                if event.timestamp > stop, message.streaming || content["org.agentteams.answer_preview"] == .bool(true) {
                    return nil
                }
                message.stopped = true
            }
            return message
        }.sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
    }

    public var latestEventID: String? { messages.max { $0.updatedAt < $1.updatedAt }?.latestID }
    // A room receipt cannot point at an m.thread reply. The private marker can.
    // Public room receipts must stay on the main timeline and never pass the jump target.
    package func receiptThrough(_ event: String) -> String? {
        guard let target = events[event] else { return nil }
        guard target.content["m.relates_to"]?.object?["rel_type"]?.string == "m.thread" else { return event }
        return messages.filter { $0.updatedAt <= target.timestamp && $0.threadID == nil }
            .max { $0.updatedAt < $1.updatedAt }?.latestID
    }

    public var receiptEventID: String? {
        messages.filter { $0.threadID == nil || $0.latestID != $0.id }
            .max { $0.updatedAt < $1.updatedAt }?.latestID ?? latestEventID
    }

    public func firstUnreadRow(agents: Set<String>) -> String? {
        guard let marker = fullyRead, marker != latestEventID, let read = events[marker],
              let root = canonicalID(marker) else { return nil }
        let rows = conversation(agents:agents)
        guard let index = rows.firstIndex(where:{ $0.eventIDs.contains(root) }) else { return nil }
        // An edit of an earlier bubble can postdate messages below it.
        return rows.dropFirst(index + 1).first { $0.message.timestamp >= read.timestamp }?.id
    }

    private func isUnread(_ message: ChatMessage, for user: String) -> Bool {
        guard !user.isEmpty, message.sender != user, !message.sender.isEmpty else { return false }
        guard let marker = fullyRead, let read = events[marker] else { return true }
        return message.updatedAt > read.timestamp
    }

    public func reminders(for user: String) -> [ChatMessage] {
        guard unread > 0 else { return [] }
        return messages.filter { item in
            item.isHomeReminder(for:user) && isUnread(item,for:user)
        }
    }

    private func mentionBoundary(for user: String) -> Double? {
        [fullyRead, receipts[user]].compactMap { $0.flatMap { events[$0]?.timestamp } }.max()
    }

    package func unreadMentions(for user: String) -> [ChatMessage] {
        guard highlights > 0, !user.isEmpty else { return [] }
        let boundary = mentionBoundary(for:user)
        return messages.filter {
            $0.sender != user && !$0.sender.isEmpty && $0.updatedAt > (boundary ?? -.infinity) &&
                $0.content["m.mentions"]?.object?["user_ids"]?.strings.contains(user) == true
        }
    }

    // Server highlights may outlive the read marker. Keep the server count only
    // while older pages could still contain mentions we haven't loaded.
    package func mentionSummary(for user: String) -> (count:Int, event:String?) {
        guard highlights > 0, !user.isEmpty else { return (0,nil) }
        let matches = unreadMentions(for:user)
        let partial = previousBatch != nil && mentionBoundary(for:user) == nil
        return (partial ? highlights : min(highlights,matches.count),matches.last?.id)
    }

    public func latestMention(for user: String) -> String? {
        unreadMentions(for:user).last?.id
    }

    public var lastActivity: Double { messages.map(\.updatedAt).max() ?? 0 }
}

public struct MatrixState: Sendable {
    public var rooms: [String: ChatRoom] = [:]
    public var inviters: [String: String] = [:]
    public var invites: [String: String] = [:]
    public var directRooms: [String: [String]] = [:]
    public var nextBatch: String?
    public init() {}

    public mutating func apply(_ response: SyncResponse) {
        apply(response,userID:nil)
    }

    package mutating func apply(_ response: SyncResponse, userID: String?) {
        for event in response.account_data?.events ?? [] where event.type == "m.direct" {
            directRooms = event.content.mapValues(\.strings)
        }
        for (id, invite) in response.rooms?.invite ?? [:] {
            let events = invite.invite_state?.events ?? []
            let members = events.filter { $0.type == "m.room.member" && $0.content["membership"] == .string("invite") }
            let own = members.last { $0.state_key == userID }
            if userID != nil, own == nil, members.contains(where: { $0.state_key != nil }) { continue }
            inviters[id] = (own ?? members.first)?.sender
            let name = events.last { $0.type == "m.room.name" }?.content["name"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines)
            invites[id] = name.flatMap { $0.isEmpty ? nil : $0 } ?? id
        }
        for (id, joined) in response.rooms?.join ?? [:] {
            var room = rooms[id] ?? ChatRoom(id: id)
            if joined.timeline?.limited == true {
                // Keep only roots needed to authenticate replacements across a sync gap.
                let roots = Set((joined.timeline?.events ?? []).compactMap(\.replacementID))
                room.events = room.events.filter { roots.contains($0.key) }
                room.detachedRoots = Set(room.events.keys)
                room.hasMemberState = false
                room.messageReceipts = MessageReceipts()
                room.historyWindow = UUID()
                room.historyExhausted = false
                room.historyCursors = [:]
                room.previousBatch = joined.timeline?.prev_batch
            }
            else if !room.historyExhausted && room.previousBatch == nil { room.previousBatch = joined.timeline?.prev_batch }
            room.ingest(joined.state?.events ?? [])
            room.ingest(joined.timeline?.events ?? [])
            if let cursor = joined.timeline?.prev_batch,
               let first = joined.timeline?.events?.first(where:{ $0.type == "m.room.message" && $0.replacementID == nil })?.event_id {
                room.historyCursors[first] = cursor
            }
            if let typing = joined.ephemeral?.events?.last(where:{ $0.type == "m.typing" }) {
                let deadline = Date().addingTimeInterval(120)
                room.typingUntil = Dictionary(uniqueKeysWithValues:Set(typing.content["user_ids"]?.strings ?? []).map { ($0,deadline) })
            }
            room.ingest(joined.ephemeral?.events ?? [])
            room.ingest(joined.account_data?.events ?? [])
            if let count = joined.unread_notifications?.notification_count { room.unread = count }
            if let count = joined.unread_notifications?.highlight_count { room.highlights = count }
            rooms[id] = room; invites.removeValue(forKey: id); inviters.removeValue(forKey: id)
        }
        for id in response.rooms?.leave?.keys ?? Dictionary<String, JSONValue>().keys {
            rooms.removeValue(forKey: id); invites.removeValue(forKey: id); inviters.removeValue(forKey: id)
        }
        nextBatch = response.next_batch
    }
}
