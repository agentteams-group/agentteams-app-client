import Foundation
import ATCore

struct ReaderKey: Hashable {
    let user: String
    let thread: String?
}
struct ReadPosition {
    let event: String
    let ts: Double
    static func latest(_ a: Self,_ b: Self) -> Self { a.ts > b.ts ? a : b }
}
typealias ReadPositions = [ReaderKey:ReadPosition]

struct MessageReader: Identifiable {
    let id: String
    let name: String
    let read: Bool
}

extension MatrixEvent {
    var readTarget: String? {
        guard content["version"] == .number(1) else { return nil }
        switch type {
        case "com.agentteams.session_receipt":
            guard ["received","read"].contains(content.text("status")),
                  let relation = content["m.relates_to"]?.object,relation.text("rel_type") == type else { return nil }
            return relation["event_id"]?.string
        case "com.agentteams.group_control_ack":
            guard content.text("status") == "accepted",!content.text("run_id").isEmpty else { return nil }
            return content["request_event_id"]?.string
        default: return nil
        }
    }
}

private extension ChatMessage {
    func recipients(_ audience: [Object]) -> Set<String>? {
        if let mentions = content["m.mentions"]?.object {
            let ids = mentions["user_ids"]?.strings ?? []
            return mentions["room"] == .bool(true) || ids.isEmpty ? nil : Set(ids)
        }
        var ids: Set<String> = []
        for word in body.split(whereSeparator:\.isWhitespace).prefix(while:{ $0.hasPrefix("@") }) {
            guard word != "@room" else { return nil }
            let matches = audience.filter { member in
                let id = member.text("user_id")
                return id == word || id.split(separator:":").first == word || "@" + member.text("display_name") == word
            }
            guard matches.count == 1 else { return nil }
            ids.insert(matches[0].text("user_id"))
        }
        return ids.isEmpty ? nil : ids
    }
}

extension RoomFeed {
    func readers(_ item: ChatMessage,in room: ChatRoom,positions: ReadPositions,agents: Set<String>,humans: Set<String>) -> [MessageReader] {
        // Edits have a new receipt target but retain the audience of the original.
        guard let original = room.events[item.id]?.content,
              let audience = original["com.agentteams.read_audience"]?.object,
              audience["version"] == .number(1) else { return [] }
        let members = audience.rows("members")
        let recipients = item.recipients(members)
        let target = latestID[item.id] ?? item.id
        let thread = item.content.thread ?? original.thread ?? "main"
        var agentStates: [String:Bool] = [:]
        for event in evidence[target] ?? [] {
            guard let sender = event.sender else { continue }
            if event.type == "com.agentteams.group_control_ack" {
                guard room.events[item.id]?.type == "com.agentteams.group_control",
                      original.rows("targets").contains(where:{
                          $0.text("agent_id") == sender && $0.text("run_id") == event.content.text("run_id")
                      }) else { continue }
                agentStates[sender] = true
            } else if agentStates[sender] != true { agentStates[sender] = event.content.text("status") == "read" }
        }
        var seen: Set<String> = [item.sender]
        return members.compactMap { member in
            let id = member.text("user_id")
            guard !id.isEmpty,seen.insert(id).inserted,recipients?.contains(id) != false else { return nil }
            let read: Bool
            if let state = agentStates[id] { read = state }
            else {
                guard member.text("kind") != "agent",!agents.contains(id),
                      member.text("kind") == "human" || humans.contains(id) else { return nil }
                // A user may have a thread receipt on one device and a room-wide receipt on another.
                read = [thread,nil].contains { scope in
                    guard let position = positions[ReaderKey(user:id,thread:scope)] else { return false }
                    return position.event == target ||
                        (target == item.id && (room.events[position.event]?.timestamp ?? 0) > item.timestamp)
                }
            }
            let label = member.text("display_name")
            return MessageReader(id:id,name:label.isEmpty ? id : label,read:read)
        }
    }
}

extension APIClient {
    func sessionReceipts(_ s: AccountSession,room: String,target: String) async throws -> [MatrixEvent] {
        struct Page: Decodable {
            let chunk: [MatrixEvent]
            let next_batch: String?
        }
        let type = "com.agentteams.session_receipt"
        var result: [MatrixEvent] = []
        var query = ["limit":"100"]
        var seen: Set<String> = []
        repeat {
            let page = try await request(Page.self,server:s.matrix,
                path:["_matrix","client","v1","rooms",room,"relations",target,type],token:s.accessToken,query:query)
            result += page.chunk.filter { $0.type == type && $0.readTarget == target }
            guard let next = page.next_batch,!next.isEmpty,seen.insert(next).inserted else { break }
            query["from"] = next
        } while !Task.isCancelled
        return result
    }
}
