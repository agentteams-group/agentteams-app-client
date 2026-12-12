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
        guard let marker,let boundary = room.events[marker] else { return [] }
        return notices(for:user).filter { notice in
            guard let event = room.events[latestID[notice.id] ?? notice.id] else { return false }
            return event.timestamp > boundary.timestamp
        }
    }

    func root(for event: String,in room: ChatRoom) -> String? {
        guard let source = room.events[event] else { return nil }
        let id = source.replacementID ?? event
        guard let original = room.events[id],original.sender == source.sender else { return nil }
        let target = owner[id] ?? id
        if bubbles.contains(where:{ $0.id == target }) { return target }
        // A room marker may point to a hidden control event.
        if source.content["com.agentteams.execution"] != nil || messages.contains(where:{ $0.id == id && $0.ending == "quiet" }) {
            return bubbles.last(where:{ $0.message.timestamp <= source.timestamp })?.id
        }
        return nil
    }
}
