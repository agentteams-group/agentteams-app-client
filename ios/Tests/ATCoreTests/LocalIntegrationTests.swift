import Foundation
import Testing
import ATCore

// Opt-in only. This sends one message to the local Manager in a verified two-person room.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_LOCAL_DM"] == "1"))
func localManagerConversation() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix: address, controller: address,
                                      username: #require(env["AT_IOS_USER"]), password: #require(env["AT_IOS_PASSWORD"]))
    do {
        let manager = try await api.managers(session).managers?.first { $0.name == "default" }
        let room = try #require(manager?.roomID)
        let target = try #require(manager?.matrixUserID)
        var state = MatrixState()
        state.apply(try await api.sync(session, since: nil))
        var chat = try #require(state.rooms[room])
        chat.ingest(try await api.roomState(session, room: room))
        try #require(!chat.encrypted && Set(chat.members.keys) == [session.userID, target])
        if let cursor = chat.previousBatch {
            _ = try await api.messages(session, room: room, from: cursor)
        }
        let transaction = UUID().uuidString
        let event = try await api.send(session, room: room, body: "@manager iOS 本地收发测试，只回复 IOS_OK，不调用工具。",
                                       transactionID: transaction, mention: target)
        for _ in 0..<20 {
            state.apply(try await api.sync(session, since: state.nextBatch))
            let timeline = state.rooms[room]?.messages ?? []
            if let outgoing = timeline.first(where: { $0.id == event }),
               let reply = timeline.first(where: { $0.sender == target && $0.timestamp >= outgoing.timestamp &&
                   $0.body.contains("IOS_OK") && $0.content["org.agentteams.progress_only"] != .bool(true) }) {
                try await api.markRead(session, room: room, event: reply.latestID)
                try await api.logout(session)
                return
            }
        }
        Issue.record("未在增量同步中收到本次发送及最终答复")
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}
