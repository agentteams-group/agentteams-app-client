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

// This test only mutates its own messages in a new, unlisted room with no invitees.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_LOCAL_SELF"] == "1"))
func localMatrixEditsAndReceipts() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix: address, controller: address, username: #require(env["AT_IOS_USER"]),
                                      password: #require(env["AT_IOS_PASSWORD"]))
    let base = ["_matrix","client","v3"]
    var created: String?
    func leave() async throws {
        guard let room = created else { return }
        _ = try await api.request([String: JSONValue].self, server: address, path: base + ["rooms",room,"leave"],
                                  token: session.accessToken, method: "POST", body: [:])
        created = nil
    }
    do {
        var state = MatrixState()
        state.apply(try await api.sync(session, since: nil))
        let response = try await api.request([String: JSONValue].self, server: address, path: base + ["createRoom"],
            token: session.accessToken, method: "POST", body: ["preset":.string("private_chat"), "visibility":.string("private")])
        let room = try #require(response["room_id"]?.string)
        created = room
        var check = ChatRoom(id: room)
        check.ingest(try await api.roomState(session, room: room))
        try #require(!check.encrypted && Set(check.members.keys) == [session.userID])

        func waitFor(line: Int = #line, _ condition: (ChatRoom) -> Bool) async throws {
            for _ in 0..<8 {
                let cursor = try #require(state.nextBatch)
                let update = try await api.request(SyncResponse.self, server: address, path: base + ["sync"],
                    token: session.accessToken, query: ["since":cursor, "timeout":"1000"])
                state.apply(update)
                if let chat = state.rooms[room], condition(chat) { return }
            }
            Issue.record("未能通过增量同步确认第 \(line) 行的预期结果")
            throw APIError.invalidResponse
        }

        let transaction = UUID().uuidString
        let root = try await api.send(session, room: room, body: "iOS 原文", transactionID: transaction)
        let retried = try await api.send(session, room: room, body: "iOS 原文", transactionID: transaction)
        #expect(retried == root)
        try await waitFor { $0.timeline.map(\.id) == [root] }

        let replacement = try await api.send(session, room: room, body: "* iOS 修订", transactionID: UUID().uuidString,
                                              extra: ChatMessage.editContent(event: root, text: "iOS 修订"))
        try await waitFor { $0.timeline.first?.latestID == replacement }
        #expect(state.rooms[room]?.timeline.map(\.body) == ["iOS 修订"])
        let reply = try await api.send(session, room: room, body: "引用修订", transactionID: UUID().uuidString,
            extra: ["m.relates_to":.object(["m.in_reply_to":.object(["event_id":.string(root)])])])
        try await waitFor { $0.timeline.last?.id == reply && $0.timeline.last?.replyID == root }
        try await api.markRead(session, room: room, event: reply)
        try await waitFor { $0.fullyRead == reply }
        try await api.redact(session, room: room, event: root, transactionID: UUID().uuidString)
        try await waitFor { $0.timeline.map(\.id) == [reply] }
        try await api.redact(session, room: room, event: reply, transactionID: UUID().uuidString)
        try await waitFor { $0.timeline.isEmpty }
        if env["AT_IOS_SELF_REF"] == "1" {
            let linked = try await api.connectDashboard(session, password:#require(env["AT_IOS_PASSWORD"]))
            do {
                let teams = try await api.teams(linked).teams ?? []
                var reference: TeamFile?
                for team in teams {
                    let root = try await api.teamFiles(linked,team:team,folder:[])
                    guard let folder = root.first(where:{ $0.directory && $0.name == SaveDirectory.chat.rawValue }) else { continue }
                    let entries = try await api.teamFiles(linked,team:team,folder:folder.components)
                    if let first = entries.first(where:{ !$0.directory }) { reference = first; break }
                }
                let file = try #require(reference)
                let id = try await api.send(session,room:room,body:TeamFile.body("引用验证",references:[file]),
                    transactionID:UUID().uuidString,extra:[TeamFile.contentKey:TeamFile.payload([file])])
                try await waitFor { $0.timeline.last?.id == id }
                let message = try #require(state.rooms[room]?.timeline.last)
                let refs = TeamFile.references(message.content[TeamFile.contentKey],teams:teams)
                #expect(refs == [file])
                #expect(TeamFile.displayBody(message.body,references:refs) == "引用验证")
                try await api.redact(session,room:room,event:id,transactionID:UUID().uuidString)
                try await waitFor { $0.timeline.isEmpty }
            } catch {
                await api.logoutDashboard(linked)
                throw error
            }
            await api.logoutDashboard(linked)
        }
        try await leave()
        try await api.logout(session)
    } catch {
        try? await leave()
        try? await api.logout(session)
        throw error
    }
}

// No file writes. Passwords are supplied only to the loopback login endpoints.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_DASHBOARD"] == "1"))
func localDashboardFilesAndAvatars() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let password = try #require(env["AT_IOS_PASSWORD"])
    var session = try await api.login(matrix:address, controller:address, username:#require(env["AT_IOS_USER"]), password:password)
    do {
        session = try await api.connectDashboard(session, password:password)
        let profile = try await api.me(session)
        let human = try await api.dashboardAvatar(session, name:profile.name, agent:false)
        let agent = try await api.dashboardAvatar(session, name:"default", agent:true)
        #expect(!human.isEmpty && !agent.isEmpty)
        let teams = try await api.teams(session).teams ?? []
        try #require(!teams.isEmpty)
        var verifiedDownload = false
        for team in teams {
            let root = try await api.teamFiles(session, team:team, folder:[])
            var files = root
            for directory in root where directory.directory {
                let children = try await api.teamFiles(session, team:team, folder:directory.components)
                #expect(children.allSatisfy { $0.components.dropLast() == directory.components[...] })
                files += children
            }
            if let small = files.first(where: { !$0.directory && ($0.size ?? 0) > 0 && ($0.size ?? 0) < 100_000 }) {
                let data = try await api.teamData(session, file:small)
                let local = try await api.localFile(session,file:small)
                #expect(try Data(contentsOf:local.url) == data)
                #expect(local.size == small.size)
                #expect(Int64(data.count) == small.size)
                verifiedDownload = true
            }
        }
        #expect(verifiedDownload)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}
