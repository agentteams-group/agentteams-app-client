import Foundation
import Testing
import ATCore

// Only read existing requests and receipts. Never reply to a live approval.
@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_APPROVAL_HISTORY"] == "1"))
func localApprovalHistory() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let managers = try await api.managers(s).managers ?? []
        let workers = try await api.workers(s).workers ?? []
        let agents = Set((managers + workers).compactMap(\.matrixUserID))
        var state = MatrixState()
        state.apply(try await api.sync(s,since:nil),userID:s.userID)
        var seen = 0, resolved = 0, folded = 0
        for (id,var room) in state.rooms where !room.encrypted {
            var cursor = room.previousBatch
            for _ in 0..<3 {
                guard let from = cursor else { break }
                let page = try await api.messages(s,room:id,from:from)
                room.ingest(page.chunk ?? [])
                guard let end = page.end, end != from, !(page.chunk ?? []).isEmpty else { break }
                cursor = end
            }
            let messages = room.messages
            let rows = room.conversation(agents:agents)
            for message in messages where agents.contains(message.sender) {
                guard let data = message.content["org.agentteams.approval"]?.object else { continue }
                guard data["status"] == .string("pending") else { continue }
                let card = try #require(Approval(message:message,roomID:id))
                let row = try #require(rows.first(where:{ $0.id == message.id }))
                seen += 1
                let receipts = messages.filter { candidate in
                    guard candidate.sender == message.sender, let receipt = candidate.content["org.agentteams.approval"]?.object else { return false }
                    return receipt["runtime"] == data["runtime"] && receipt["request_id"] == data["request_id"]
                        && receipt["context_id"] == data["context_id"] && receipt["status"] != .string("pending")
                }
                if let receipt = receipts.last {
                    resolved += 1
                    #expect(card.status(in:messages,user:s.userID).rawValue == receipt.content["org.agentteams.approval"]?.object?["status"]?.string)
                    if row.eventIDs.contains(receipt.id) { folded += 1 }
                }
            }
        }
        print("Approval history: \(seen) requests, \(resolved) receipts, \(folded) matched cards")
        try #require(seen > 0 && resolved > 0)
        #expect(folded == resolved)
    } catch { try? await api.logout(s);throw error }
    try await api.logout(s)
}
