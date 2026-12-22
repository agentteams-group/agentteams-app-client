import Foundation
import CryptoKit
import Testing
@testable import ATCore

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
        let echo = try #require(state.rooms[room]?.events[root])
        #expect(echo.confirmsSend(transaction, in:room, sender:session.userID, group:false))

        let replacement = try await api.send(session, room: room, body: "* iOS 修订", transactionID: UUID().uuidString,
                                              extra: ChatMessage.editContent(event: root, text: "iOS 修订"))
        try await waitFor { $0.timeline.first?.latestID == replacement }
        #expect(state.rooms[room]?.timeline.map(\.body) == ["iOS 修订"])
        let reply = try await api.send(session, room: room, body: "引用修订", transactionID: UUID().uuidString,
            extra: ["m.relates_to":.object(["m.in_reply_to":.object(["event_id":.string(root)])])])
        try await waitFor { $0.timeline.last?.id == reply && $0.timeline.last?.replyID == root }
        try await api.markRead(session, room: room, event: reply)
        try await waitFor { $0.fullyRead == reply }

        // Replace the first bubble while its reply remains below it. The read marker must track the edit.
        let partial = "收到补充。正在核对"
        var live = ChatMessage.editContent(event:root,text:partial)
        live["m.new_content"] = .object(["msgtype":.string("m.text"),"body":.string(partial),"org.agentteams.streaming":.bool(true)])
        let progress = try await api.send(session,room:room,body:"* fallback",transactionID:UUID().uuidString,extra:live)
        try await waitFor { $0.latestEventID == progress }
        #expect(state.rooms[room]?.timeline.first?.streaming == true)
        #expect(state.rooms[room]?.timeline.first?.body == partial)
        #expect(state.rooms[room]?.fullyRead == reply)
        let final = try await api.send(session,room:room,body:"* fallback",transactionID:UUID().uuidString,
                                       extra:ChatMessage.editContent(event:root,text:"已完成核对"))
        try await waitFor { $0.latestEventID == final }
        let updated = try #require(state.rooms[room])
        #expect(updated.timeline.map(\.id) == [root,reply])
        #expect(updated.timeline.map(\.body) == ["已完成核对","引用修订"])
        #expect(updated.timeline.last?.replyID == root)
        #expect(updated.timeline.first?.streaming == false)
        #expect(updated.receiptEventID == final)
        try await api.markRead(session,room:room,event:final)
        try await waitFor { $0.fullyRead == final }
        try await api.redact(session,room:room,event:final,transactionID:UUID().uuidString)
        try await waitFor { $0.timeline.first?.latestID == progress }
        #expect(state.rooms[room]?.timeline.first?.body == partial)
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
    let session = try await api.login(matrix:address, controller:address, username:#require(env["AT_IOS_USER"]), password:password)
    do {
        let library = AvatarLibrary(api:api,session:session)
        let catalog = try await library.refresh()
        let preset = try #require(catalog.presets.first)
        let image = try await library.image(preset.id)
        #expect(!image.isEmpty)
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
            // Task outputs may be nested under shared/tasks/<task>/artifacts.
            var pending = files.filter { $0.directory && $0.components.count == 2 }
            for _ in 0..<24 {
                if files.contains(where: { !$0.directory && ($0.size ?? 0) > 0 && ($0.size ?? 0) < 100_000 }) { break }
                guard let dir = pending.popLast() else { break }
                let entries = try await api.teamFiles(session, team:team, folder:dir.components)
                files += entries
                pending += entries.filter { $0.directory && $0.components.count < 4 }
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


// Read-only against the developer's existing rooms, including the page immediately before sync.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_HISTORY"] == "1"))
func localMatrixHistoryBoundaries() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        var state = MatrixState()
        state.apply(try await api.sync(s,since:nil))
        var digests = 0, mentions = 0
        for room in state.rooms.values where room.unread == 0 && room.highlights == 0 {
            digests += room.messages.filter {
                $0.content["org.agentteams.assistant_reminder"]?.object?["recipient"]?.string == s.userID
            }.count
            mentions += room.messages.filter {
                $0.content["m.mentions"]?.object?["user_ids"]?.strings.contains(s.userID) == true
            }.count
            #expect(room.reminders(for:s.userID).isEmpty)
            if room.fullyRead == room.latestEventID { #expect(room.latestMention(for:s.userID) == nil) }
        }
        print("Previously read assistant reminders: \(digests), direct mentions: \(mentions)")
        let workers = try await api.workers(s).workers ?? []
        let managers = try await api.managers(s).managers ?? []
        let agents = Set((workers + managers).compactMap(\.matrixUserID))
        var pages = 0, anchored = 0, regrouped = 0
        for team in try await api.teams(s).teams ?? [] {
            guard let id = team.leaderDMRoomID, var room = state.rooms[id], !room.encrypted else { continue }
            var previous: [ConversationRow] = []
            for page in 0...4 {
                for root in room.missingEditRoots {
                    room.restoreOriginals([try await api.originalMessage(s,room:id,event:root)])
                }
                let rows = room.conversation(agents:agents)
                for row in previous.prefix(3) {
                    let matches = rows.filter { $0.eventIDs.contains(row.id) }
                    #expect(matches.count == 1)
                    if let current = matches.first {
                        anchored += 1
                        if current.id != row.id { regrouped += 1 }
                    }
                }
                guard page < 4, let cursor = room.previousBatch else { break }
                previous = rows
                let history = try await api.messages(s,room:id,from:cursor)
                room.prepend(history,from:cursor)
                pages += 1
            }
        }
        print("Team assistant pages: \(pages), retained events: \(anchored), regrouped: \(regrouped)")
        var restored = 0, paged = 0
        for var room in state.rooms.values where !room.encrypted && !room.missingEditRoots.isEmpty {
            let roots = room.missingEditRoots
            for root in roots {
                let original = try await api.originalMessage(s,room:room.id,event:root)
                room.restoreOriginals([original])
                let message = try #require(room.messages.first { $0.id == root })
                #expect(message.latestID != root)
                #expect(message.sender == original.sender)
                #expect(message.body == room.events[message.latestID]?.content["m.new_content"]?.object?["body"]?.string)
                restored += 1
            }
            let agents = Set(room.messages.map(\.sender)).subtracting([s.userID])
            let before = room.conversation(agents:agents)
            let cursor = try #require(room.previousBatch)
            let page = try await api.messages(s,room:room.id,from:cursor)
            let history = (page.chunk ?? []).filter { $0.state_key == nil }
            room.prepend(page,from:cursor)
            room.ingest(history)
            let after = room.conversation(agents:agents)
            let indexes = before.prefix(3).map { row in after.firstIndex { $0.eventIDs.contains(row.id) } ?? -1 }
            #expect(indexes.allSatisfy { $0 >= 0 })
            print("Prepend rows \(before.count) -> \(after.count) preserved at \(indexes)")
            for root in roots {
                #expect(room.messages.filter { $0.id == root }.count == 1)
                if history.contains(where:{ $0.event_id == root }) { paged += 1 }
            }
        }
        print("Restored original events: \(restored), repeated on preceding page: \(paged)")
        try #require(restored > 0, "Local timeline needs an edit crossing the sync boundary")
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}

// Check the specific reminder before and after returning to the latest message on the simulator.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_READ_DIGEST"] != nil))
func localDigestReceipt() async throws {
    let env = ProcessInfo.processInfo.environment
    let title = try #require(env["AT_IOS_READ_DIGEST"])
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        var state = MatrixState()
        state.apply(try await api.sync(s,since:nil))
        let matches = state.rooms.values.compactMap { room -> (ChatRoom,ChatMessage)? in
            guard let message = room.messages.last(where:{ message in
                let marker = message.content["org.agentteams.assistant_reminder"]?.object
                return marker?["recipient"]?.string == s.userID && marker?["title"]?.string == title
            }) else { return nil }
            return (room,message)
        }
        let (room,message) = try #require(matches.max { $0.1.timestamp < $1.1.timestamp })
        if let expected = env["AT_IOS_DIGEST_TIMESTAMP"] {
            try #require(String(Int64(message.updatedAt)) == expected)
        }
        let reminders = room.reminders(for:s.userID)
        if env["AT_IOS_BEFORE_DIGEST"] == "1" {
            try #require(room.unread == 1 && reminders.count == 1)
            try #require(reminders.first?.id == message.id && room.latestEventID == message.latestID)
            print("Single unread digest timestamp \(Int64(message.updatedAt))")
        } else {
            let marker = try #require(room.fullyRead.flatMap { room.events[$0] })
            #expect(marker.timestamp >= message.updatedAt)
            #expect(!reminders.contains { $0.id == message.id })
            if env["AT_IOS_DIGEST_TIMESTAMP"] != nil { #expect(room.unread == 0) }
            print("Latest matching digest covered by read marker: \(marker.timestamp >= message.updatedAt), unread count: \(room.unread)")
        }
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}

// Read invitation and membership snapshots without accepting or declining any invitation.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_MEMBERSHIP"] == "1"))
func localRoomMembership() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:address,controller:address,
                                      username:#require(env["AT_IOS_USER"]),password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let before = Set(try await api.joinedRooms(session))
        var state = MatrixState()
        state.apply(try await api.sync(session,since:nil),userID:session.userID)
        let after = Set(try await api.joinedRooms(session))
        try #require(before == after, "Membership changed during this check")
        #expect(Set(state.rooms.keys) == after)
        #expect(after.isDisjoint(with:state.invites.keys))
        print("Matrix membership: \(after.count) joined, \(state.invites.count) pending, \(state.inviters.count) with sender")
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

// Read-only. Require an existing Agent stop receipt and its visible answer, never send a stop.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_STOP_HISTORY"] == "1"))
func localStoppedReplies() async throws {
    let env = ProcessInfo.processInfo.environment
    let server = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:server,controller:server,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let managers = try await api.managers(session).managers ?? []
        let workers = try await api.workers(session).workers ?? []
        let agents = Set((managers + workers).compactMap(\.matrixUserID))
        let teams = try await api.teams(session).teams ?? []
        let assistants = Set(managers.compactMap(\.roomID) + managers.compactMap(\.leaderDMRoomID) + teams.compactMap(\.leaderDMRoomID))
        var state = MatrixState()
        state.apply(try await api.sync(session,since:nil))
        var verified = 0, restored = 0, groups = 0
        for var room in state.rooms.values where !room.encrypted {
            for _ in 0..<(assistants.contains(room.id) ? 3 : 1) {
                guard let cursor = room.previousBatch else { break }
                room.prepend(try await api.messages(session,room:room.id,from:cursor),from:cursor)
            }
            for notice in room.messages where agents.contains(notice.sender) && notice.execution?["status"] == .string("stopped") {
                guard let run = notice.execution?["message_run_id"]?.string,
                      let preview = room.messages.last(where:{
                          $0.sender == notice.sender && $0.runID == run && $0.updatedAt <= notice.timestamp &&
                          $0.content["org.agentteams.answer_preview"] == .bool(true)
                      }) else { continue }
                let rows = room.conversation(agents:agents)
                let output = try #require(rows.first { $0.id == preview.id }?.message)
                #expect(output.stopped && !output.streaming && output.body == preview.body)
                let receipt = try #require(rows.first { $0.eventIDs.contains(notice.id) })
                #expect(receipt.process?.status == "stopped" || receipt.message.execution?["status"] == .string("stopped"))
                if let runID = notice.execution?["run_id"]?.string,
                   let start = room.messages.first(where:{
                       $0.sender == notice.sender && $0.execution?["run_id"] == .string(runID) &&
                       $0.execution?["status"] == .string("running")
                   }), let request = room.events.values.first(where:{ event in
                       guard event.sender == session.userID, event.timestamp >= start.timestamp,
                             event.timestamp <= notice.timestamp else { return false }
                       if let control = event.content["com.agentteams.control"]?.object {
                           return control["action"] == .string("stop") && control["run_id"] == .string(runID)
                       }
                       guard event.type == "com.agentteams.group_control", event.content["action"] == .string("stop"),
                             case .array(let targets) = event.content["targets"] else { return false }
                       return targets.first?.object?["run_id"] == .string(runID)
                   }) {
                    var replay = ChatRoom(id:room.id)
                    replay.ingestRoomState(try await api.roomState(session,room:room.id))
                    replay.ingest([try #require(room.events[start.id])])
                    let active = try #require(replay.executions(user:session.userID,agents:agents).first)
                    #expect(replay.stopRequest(active,user:session.userID) == .none)
                    replay.ingest([request])
                    #expect(replay.stopRequest(active,user:session.userID) == .waiting)
                    #expect(replay.executions(user:session.userID,agents:agents).first?.status == "running")
                    replay.ingest([try #require(room.events[notice.id])])
                    #expect(replay.latestExecutions(user:session.userID,agents:agents).first?.status == "stopped")
                    restored += 1
                    if active.group { groups += 1 }
                }
                verified += 1
            }
        }
        print("Verified \(verified) stopped previews and matching execution receipts")
        print("Replayed \(restored) own stop requests including \(groups) group controls")
        try #require(verified > 0 && restored > 0)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

// Read the two production catalogs and verify published bytes without posting or saving to a workspace.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_ARTIFACTS"] == "1"))
func localArtifactCatalog() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let records = try await api.tasks(session).tasks ?? []
        var workflow = [BoardTask]()
        for project in try await api.projects(session).projects ?? [] {
            workflow += try await api.workflow(session,project:project).boardTasks
        }
        let tasks = TaskRecord.merge(records,workflow:workflow)
        var count = 0, downloaded = 0, verified = 0, nodes = 0
        for task in tasks {
            let listing = try await api.detail(ArtifactList.self,session,task:task,part:"files")
            let snapshot = try await api.detail(TaskSnapshot.self,session,task:task).task
            #expect(snapshot.matches(task))
            let files = task.outputFiles((listing.files ?? []) + (snapshot.artifacts ?? []))
            count += files.count
            for file in files {
                guard case let .artifact(owner,team,id,version) = file.source else {
                    Issue.record("Unexpected source in artifact catalog")
                    continue
                }
                #expect(team == task.teamID)
                if owner != task.taskID {
                    #expect(snapshot.nodes?.filter { $0.taskId == owner }.count == 1)
                    nodes += 1
                }
                guard let size = file.size, size <= 2_000_000, downloaded < 24 else { continue }
                let local = try await api.localFile(session,file:file)
                #expect(local.size == size)
                downloaded += 1
                if id != nil, let version, version.count == 64 {
                    let hash = SHA256.hash(data:try Data(contentsOf:local.url)).map { String(format:"%02x",$0) }.joined()
                    #expect(hash == version)
                    verified += 1
                }
            }
        }
        print("Tasks \(tasks.count), outputs \(count), node-owned \(nodes), downloaded \(downloaded), verified SHA256 \(verified)")
        try #require(downloaded > 0)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_EVENT_TASK"] != nil))
func localTaskEventHistory() async throws {
    let env = ProcessInfo.processInfo.environment
    let title = try #require(env["AT_IOS_EVENT_TASK"])
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let records = try await api.tasks(session).tasks ?? []
        let matches = TaskRecord.merge(records,workflow:[]).filter { $0.title.contains(title) }
        try #require(matches.count == 1)
        let task = try #require(matches.first)
        let snapshot = try await api.detail(TaskSnapshot.self,session,task:task).task
        let active = try #require(snapshot.nodes?.map(\.taskId))
        try #require(!active.isEmpty)
        let root = try await api.taskMetadata(session,task:task)
        let attempts = TaskAttempt.history(root:root,current:Set(active))
        if let count = env["AT_IOS_ATTEMPT_COUNT"] {
            try #require(String(attempts.count) == count)
        }
        let ids = active + attempts.map(\.id)
        #expect(Set(ids).count == ids.count)
        let start = ContinuousClock.now
        let history = await api.nodeHistory(session,task:task,ids:ids,attempts:attempts)
        print("Node histories \(history.count)/\(ids.count), elapsed \(start.duration(to:.now))")
        #expect(Set(history.keys) == Set(ids))
        let timeline = TaskEvent.timeline(root:root,nodes:history)
        var expected = TaskEvent.timeline(root:root,nodes:[:]).count
        for id in ids {
            let single = try await api.detail([String:JSONValue].self,session,task:task,part:"meta",node:id)
            #expect(history[id] == single)
            expected += TaskEvent.timeline(root:single,nodes:[:]).count
        }
        for attempt in attempts {
            #expect(history[attempt.id].map { attempt.matches($0,task:task) } == true)
            let list = try await api.detail(ArtifactList.self,session,task:task,part:"files",node:attempt.id)
            #expect((list.files ?? []).allSatisfy { ($0.taskId ?? attempt.id) == attempt.id })
            print("Prior execution events",timeline.filter { $0.nodeID == attempt.id }.count,"files",list.files?.count ?? 0)
        }
        #expect(timeline.count == expected)
        #expect(Set(timeline.map(\.id)).count == expected)
        #expect(zip(timeline,timeline.dropFirst()).allSatisfy { $0.date >= $1.date })
        print("Events \(timeline.count), verified against individual requests")
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

// Compare each group supplement with raw Matrix acknowledgements, without sending or marking read.
@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_SUPPLEMENT_HISTORY"] == "1"))
func localSupplementReceipts() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let teams = try await api.teams(session).teams ?? []
        let rooms = Set(teams.compactMap(\.teamRoomID) + teams.compactMap(\.leaderDMRoomID))
        let snapshot = try await api.sync(session,since:nil)
        var messages = 0, multiple = 0, accepted = 0, rejected = 0, unknown = 0
        for (id,joined) in snapshot.rooms?.join ?? [:] where rooms.contains(id) {
            var events = joined.timeline?.events ?? []
            var cursor = joined.timeline?.prev_batch
            for _ in 0..<6 {
                guard let from = cursor else { break }
                let page = try await api.messages(session,room:id,from:from)
                guard let chunk = page.chunk, !chunk.isEmpty else { break }
                events += chunk
                cursor = page.end == from ? nil : page.end
            }
            var room = ChatRoom(id:id)
            room.ingest(events)
            let removed = Set(events.filter { $0.type == "m.room.redaction" }.compactMap { $0.redacts ?? $0.content["redacts"]?.string })
            let replies = events.filter { $0.type == "com.agentteams.group_control_ack" &&
                $0.unsigned?.redacted_because == nil && !removed.contains($0.event_id ?? "") &&
                $0.content["version"] == .number(1) }
            for message in room.messages where message.sender == session.userID && message.id == message.latestID {
                guard let raw = room.events[message.id], raw.type == "com.agentteams.group_control",
                      raw.content["action"] == .string("steer"), case .array(let targets) = raw.content["targets"] else { continue }
                let results = room.supplementReceipts(for:message)
                try #require(results.count == targets.count)
                messages += 1
                if targets.count > 1 { multiple += 1 }
                for (target,result) in zip(targets,results) {
                    #expect(target.object?["agent_id"] == .string(result.id))
                    let run = try #require(target.object?["run_id"]?.string)
                    let matches = replies.filter { ack in
                        ack.sender == result.id && ack.content["request_event_id"]?.string == message.id &&
                            ack.content["run_id"]?.string == run
                    }
                    let statuses = Set(matches.compactMap { $0.content["status"]?.string })
                    switch result.status {
                    case .unconfirmed:
                        #expect(statuses.isDisjoint(with:["accepted","rejected"]) && result.receiptID == nil)
                        unknown += 1
                    case .accepted:
                        #expect(statuses == ["accepted"] && matches.contains { $0.event_id == result.receiptID })
                        accepted += 1
                    case .rejected(let reason):
                        #expect(statuses == ["rejected"] && matches.contains { $0.event_id == result.receiptID && $0.content["reason"]?.string == reason })
                        rejected += 1
                    }
                }
            }
        }
        print("Supplement requests \(messages), multiple \(multiple), accepted \(accepted), rejected \(rejected), unconfirmed \(unknown)")
        try #require(messages > 0 && accepted > 0)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

// Read a previously sent group supplement. Do not send a command, join a room or advance a marker.
@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_STEER_FILE"] != nil))
func localFileSupplementHistory() async throws {
    let env = ProcessInfo.processInfo.environment
    let name = try #require(env["AT_IOS_STEER_FILE"])
    let team = try #require(env["AT_IOS_TEAM"])
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    func hash(_ bytes: Data) -> String { SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined() }
    func digest(_ fields: String...) -> String { hash(Data(fields.sorted().joined(separator:"\n").utf8)) }
    do {
        let teams = try await api.teams(session).teams ?? []
        let id = try #require(teams.first { $0.name == team }?.teamRoomID)
        var matrix = MatrixState()
        matrix.apply(try await api.sync(session,since:nil))
        var room = try #require(matrix.rooms[id])
        let unread = room.unread
        var pages = 0
        room.ingest(try await api.roomState(session,room:id))
        func requests() -> [ChatMessage] {
            room.messages.filter { $0.sender == session.userID && $0.content["filename"] == .string(name) &&
                room.events[$0.id]?.type == "com.agentteams.group_control" }
        }
        while requests().isEmpty, let cursor = room.previousBatch, pages < 10 {
            let page = try await api.messages(session,room:id,from:cursor)
            room.prepend(page,from:cursor)
            pages += 1
        }
        try #require(requests().count == 1)
        let request = try #require(requests().first)
        let mxc = try #require(request.content["url"]?.string)
        let data = try await api.download(session,mxc:mxc)
        let marker = String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        try #require(!marker.isEmpty && !request.body.contains(marker))
        let answers = room.messages.filter {
            $0.replyID == request.id && $0.content["org.agentteams.run"]?.object?["supplement_event_id"] == .string(request.id)
            && $0.body.contains(marker)
        }
        try #require(answers.count == 1)
        let reply = try #require(answers.first)
        print("F50 history pages \(pages), unread \(unread), bytes \(data.count)")
        print("F50 account",digest(session.userID))
        print("F50 request",digest(id,request.id,request.body,mxc))
        print("F50 attachment",data.count,hash(data))
        print("F50 reply",digest(reply.id,reply.sender,reply.body))
        let reader = try #require(room.readers(of:request).first { $0.id == reply.sender })
        #expect(reader.read)
        let results = room.supplementReceipts(for:request)
        #expect(results.map(\.id) == [reply.sender])
        #expect(results.first?.status == .accepted)
        #expect(results.first?.receiptID == reader.receiptID)
        print("F50 accepted",digest(try #require(reader.receiptID)))
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}

// Inspect an existing team-file question whose reply contains the first 12 hex digits of the file hash.
@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_REFERENCE_FILE"] != nil))
func localTeamFileReply() async throws {
    let env = ProcessInfo.processInfo.environment
    let name = try #require(env["AT_IOS_REFERENCE_FILE"])
    let team = try #require(env["AT_IOS_TEAM"])
    let address = try ServerAddress("http://127.0.0.1:18080")
    let password = try #require(env["AT_IOS_PASSWORD"])
    let api = APIClient()
    var session = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),password:password)
    func hash(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    func digest(_ fields: String...) -> String { hash(Data(fields.sorted().joined(separator:"\n").utf8)) }
    do {
        session = try await api.connectDashboard(session,password:password)
        let teams = try await api.teams(session).teams ?? []
        let id = try #require(teams.first { $0.name == team }?.teamRoomID)
        var matrix = MatrixState()
        matrix.apply(try await api.sync(session,since:nil))
        var room = try #require(matrix.rooms[id])
        func questions() -> [ChatMessage] {
            room.messages.filter { message in
                message.sender == session.userID && message.content["url"] == nil &&
                TeamFile.references(in:message,teams:teams).contains { $0.team == team && $0.name == name }
            }
        }
        for _ in 0..<10 {
            guard questions().isEmpty, let cursor = room.previousBatch else { break }
            let page = try await api.messages(session,room:id,from:cursor)
            room.prepend(page,from:cursor)
        }
        try #require(questions().count == 1)
        let message = try #require(questions().first)
        let refs = TeamFile.references(in:message,teams:teams)
        try #require(refs.count == 1)
        let file = try #require(refs.first)
        #expect(TeamFile.payload(refs) == message.content[TeamFile.contentKey])
        let caption = TeamFile.displayBody(message.body,references:refs)
        #expect(TeamFile.body(caption,references:refs) == message.body)
        let bytes = try await api.teamData(session,file:file)
        let fingerprint = hash(bytes)
        try #require(file.size == Int64(bytes.count) && !caption.contains(fingerprint.prefix(12)))
        let targets = message.content["m.mentions"]?.object?["user_ids"]?.strings ?? []
        let replies = room.messages.filter {
            $0.replyID == message.id && targets.contains($0.sender) && $0.body.contains(fingerprint.prefix(12))
        }
        try #require(replies.count == 1)
        let answer = try #require(replies.first)
        print("F50 account",digest(session.userID))
        print("F50 request",digest(id,message.id,message.body))
        print("F50 reference",digest(file.name,file.id,file.team,"team"))
        print("F50 attachment",bytes.count,fingerprint)
        print("F50 reply",digest(answer.id,answer.sender,answer.body))
    } catch {
        await api.logoutDashboard(session)
        try? await api.logout(session)
        throw error
    }
    await api.logoutDashboard(session)
    try await api.logout(session)
}

// Read-only cross-check of the synced timeline against the homeserver's current room state.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_READ_POWER"] == "1"))
func localRoomPowerLevels() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        var matrix = MatrixState()
        matrix.apply(try await api.sync(s,since:nil))
        try #require(!matrix.rooms.isEmpty)
        var checked = 0, syncedMembers = 0, writable = 0
        for (id,var room) in matrix.rooms {
            let state = try await api.roomState(s,room:id)
            let power = state.first { $0.type == "m.room.power_levels" && $0.state_key == "" }?.content ?? [:]
            let joined = state.contains { $0.type == "m.room.member" && $0.state_key == s.userID && $0.content["membership"] == .string("join") }
            let encrypted = state.contains { $0.type == "m.room.encryption" }
            func level(_ value: JSONValue?) throws -> Int {
                guard let value else { return 0 }
                if case .number(let n) = value { return try #require(Int(exactly:n)) }
                return try #require(value.string.flatMap(Int.init))
            }
            let actor = try level(power["users"]?.object?[s.userID] ?? power["users_default"])
            let synced = room
            if synced.members[s.userID] != nil { syncedMembers += 1 }
            room.ingestRoomState(state)
            for type in ["m.room.message","com.agentteams.group_control","m.room.redaction"] {
                let required = try level(power["events"]?.object?[type] ?? power["events_default"])
                let allowed = joined && !encrypted && actor >= required
                if synced.members[s.userID] != nil {
                    #expect(synced.canSendEvent(type,user:s.userID) == allowed)
                }
                #expect(room.canSendEvent(type,user:s.userID) == allowed)
                checked += 1
            }
            if room.canPostMessage(user:s.userID) { writable += 1 }
        }
        print("Observed rooms=\(matrix.rooms.count) syncedMembers=\(syncedMembers) writable=\(writable) checks=\(checked)")
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}

// Confirm Matrix's event endpoint agrees with initial sync, without sending a reply or a read marker.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_VERIFY_DIGEST"] == "1"))
func localReminderReplyContext() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        var state = MatrixState()
        state.apply(try await api.sync(s,since:nil))
        var verified = 0, unread = 0, replies = 0
        for room in state.rooms.values where !room.encrypted {
            for event in room.events.values {
                guard let id = event.event_id, let marker = event.content["org.agentteams.assistant_reminder"]?.object,
                      marker["recipient"] == .string(s.userID), !room.wasRedacted(id) else { continue }
                let cached = try #require(event.reminderPrefix(in:room.id,recipient:s.userID))
                let fresh = await api.reminderPrefix(s,room:room.id,event:id)
                #expect(fresh == cached)
                #expect(cached.hasSuffix("\n\n") && cached.hasPrefix("> <@"))
                verified += 1
            }
            unread += room.reminders(for:s.userID).count
            replies += room.messages.filter { $0.replyID != nil && $0.content["body"]?.string?.hasPrefix("> <@") == true }.count
        }
        print("Observed reminder contexts=\(verified) unread=\(unread) quoted replies=\(replies)")
        try #require(verified > 0)
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}
