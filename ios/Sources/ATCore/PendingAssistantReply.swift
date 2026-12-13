import Foundation

extension ChatRoom {
    package func awaitingAssistantReply(in messages: [ChatMessage], user: String, agents: Set<String>) -> ChatMessage? {
        guard let index = messages.lastIndex(where:{ $0.sender == user }),
              messages[index].content["msgtype"]?.string == "m.text",
              messages[index].content["com.agentteams.answer"] == nil else { return nil }
        let outgoing = messages[index]
        let acknowledged = Set(readers(of:outgoing,agents:agents).filter { $0.read && agents.contains($0.id) }.map(\.id))
        guard !acknowledged.isEmpty else { return nil }
        let started = messages.dropFirst(index + 1).contains { message in
            guard acknowledged.contains(message.sender),message.threadID == outgoing.threadID,
                  message.replyID == nil || message.replyID == outgoing.id else { return false }
            if message.content["com.agentteams.execution"] != nil { return true }
            if message.content["org.agentteams.run"] != nil { return true }
            return message.content["msgtype"]?.string == "m.text" && !message.body.isEmpty
        }
        return started ? nil : outgoing
    }
}

extension ChatMessage {
    package var assistantWaitDeadline: Date { Date(timeIntervalSince1970:timestamp / 1000 + 30) }
}
