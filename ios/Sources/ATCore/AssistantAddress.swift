import Foundation

extension ChatRoom {
    // Only a directory-backed, two-party Worker room may gain an implicit mention.
    package func workerRecipient(user: String, directory: [(room: String?, agent: String?)]) -> String? {
        guard !id.isEmpty, !user.isEmpty, members.count == 2, members[user] != nil else { return nil }
        let matches = directory.filter { $0.room == id }
        guard matches.count == 1, let agent = matches.first?.agent, agent.hasPrefix("@"),
              agent != user, members[agent] != nil else { return nil }
        return agent
    }
}

extension MatrixState {
    package func usesGroupReadStatus(room: String, assistant: Bool) -> Bool {
        !assistant && ((rooms[room]?.members.count ?? 0) > 2 ||
            !directRooms.values.contains { $0.contains(room) })
    }
}

extension ChatMessage {
    package func redundantAssistantRecipient(user: String?, peer: String?) -> String? {
        guard let user,let peer,!peer.isEmpty,peer != user else { return nil }
        if sender == user { return peer }
        if sender == peer { return user }
        return nil
    }

    package func hidingAssistantAddress(in text: String, recipient: String?) -> String {
        guard let recipient,let split = text.firstIndex(where:{ $0 == " " || $0 == "\t" }) else { return text }
        let ids = Set(content["m.mentions"]?.object?["user_ids"]?.strings ?? [])
        guard ids.contains(recipient) else { return text }
        let token = text[..<split]
        if token != recipient {
            let short = recipient.prefix { $0 != ":" }
            guard token == short,ids.filter({ $0.prefix { $0 != ":" } == short }).count == 1 else { return text }
        }
        let remaining = text[split...].drop(while:{ $0 == " " || $0 == "\t" })
        return remaining.isEmpty ? text : String(remaining)
    }
}
