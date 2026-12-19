import ATCore

struct RoomNotice: Identifiable {
    let message: ChatMessage
    let reminder: String?
    let isMention: Bool
    var id: String { message.id }
    var title: String { reminder.map { "主动提醒 · " + $0 } ?? "@你" }
}

extension ChatMessage {
    func notice(for user: String) -> RoomNotice? {
        guard !user.isEmpty,sender != user else { return nil }
        let marker = content["org.agentteams.assistant_reminder"]?.object
        let title = marker?.text("recipient") == user && content["body"]?.string != nil ? marker?["title"]?.string : nil
        let mention = content["m.mentions"]?.object?["user_ids"]?.strings.contains(user) == true
        guard title != nil || mention else { return nil }
        return RoomNotice(message:self,reminder:title,isMention:mention)
    }
}

extension RoomFeed {
    func notices(for user: String) -> [RoomNotice] {
        bubbles.reversed().compactMap { $0.message.notice(for:user) }
    }
    func unreadNotices(for user: String,after marker: String?,in room: ChatRoom) -> [RoomNotice] {
        let boundary = [marker,room.fullyRead,room.receipts[user]].compactMap { id in
            id.flatMap { room.events[$0]?.timestamp }
        }.max()
        guard let boundary else {
            return Array(notices(for:user).filter(\.isMention).prefix(room.highlights))
        }
        return notices(for:user).filter { notice in
            guard let event = room.events[latestID[notice.id] ?? notice.id] else { return false }
            return event.timestamp > boundary
        }
    }

    func root(for event: String,in room: ChatRoom) -> String? {
        guard let source = room.events[event] else { return nil }
        let id = source.replacementID ?? event
        guard let original = room.events[id],original.sender == source.sender else { return nil }
        let target = owner[id] ?? id
        if bubbles.contains(where:{ $0.id == target }) { return target }
        // A room marker may point to a hidden control event.
        if source.content["com.agentteams.execution"] != nil || messages.contains(where:{ $0.id == id && $0.ending?.status == "completed" }) {
            return bubbles.last(where:{ $0.message.timestamp <= source.timestamp })?.id
        }
        return nil
    }
}

enum ReminderScope: Hashable {
    case manager(String), team(String)
    var query: [String:String] {
        switch self {
        case .manager(let name): return ["manager":name]
        case .team(let name): return ["team":name]
        }
    }
}

struct ReminderContext {
    let owner:String
    let revision:String
    let enabled:Bool
    let seconds:Int

    func changes(enabled:Bool,minutes:Double) -> Object? {
        guard (0.5...525600).contains(minutes) else { return nil }
        return ["owner":.string(owner),"revision":.string(revision),"enabled":.bool(enabled),
                "everySeconds":.number((minutes * 60).rounded())]
    }
}

extension APIClient {
    func reminders(_ s:AccountSession,scope:ReminderScope,room:String,changes:Object? = nil) async throws -> ReminderContext {
        let info = try await controllerJSON(s,["assistant","context"],query:scope.query,
                                            method:changes == nil ? "GET" : "PUT",body:changes)
        guard !room.isEmpty,info.text("roomId") == room,info.text("recipient") == s.userID,
              !info.text("owner").isEmpty,let revision = info["revision"]?.string,
              let context = info["context"]?.object,case .bool(let enabled) = context["enabled"],
              let seconds = context["everySeconds"]?.bytes,(30...31536000).contains(seconds)
        else { throw APIError.invalidResponse }
        if let changes {
            guard changes["owner"] == info["owner"],changes["enabled"] == context["enabled"],
                  changes["everySeconds"] == context["everySeconds"] else { throw APIError.invalidResponse }
        }
        return ReminderContext(owner:info.text("owner"),revision:revision,enabled:enabled,seconds:seconds)
    }
}
