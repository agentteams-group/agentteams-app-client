import Foundation
import ATCore

@main struct Checks {
    static func main() async throws {
        let events = #"""
        [
          {"event_id":"$a","type":"m.room.message","sender":"@bot:s","origin_server_ts":1,"content":{"body":"首段","org.agentteams.streaming":true}},
          {"event_id":"$b","type":"m.room.message","sender":"@bot:s","origin_server_ts":2,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":{"body":"终稿"}}},
          {"event_id":"$c","type":"m.room.message","sender":"@other:s","origin_server_ts":3,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$a"},"m.new_content":{"body":"伪造"}}},
          {"event_id":"$d","type":"m.room.message","sender":"@bot:s","origin_server_ts":4,"content":{"com.agentteams.execution":{"run_id":"run","status":"running","capabilities":["stop","steer"]}}}
        ]
        """#
        let decoded = try JSONDecoder().decode([MatrixEvent].self, from: Data(events.utf8))
        var room = ChatRoom(id: "!r:s")
        room.ingest([decoded[0]])
        precondition(room.messages.first?.streaming == true)
        room.ingest(decoded.reversed())
        let messages = room.messages
        precondition(messages.first?.body == "终稿" && messages.first?.streaming == false)
        precondition(room.receipt(for: messages[0]) == "$b")
        room.members = ["@me:s":"我", "@bot:s":"助手"]
        let runs = Execution.active(room, user: "@me:s", agents: ["@bot:s"])
        precondition(runs.count == 1 && runs.first?.id == "run")
        precondition(Execution.active(room, user: "@me:s", agents: []).isEmpty)
        room.members["@other:s"] = "他人"
        precondition(Execution.active(room, user: "@me:s", agents: ["@bot:s"]).isEmpty)
        let data: Object = ["m.relates_to":.object(["rel_type":.string("m.thread"),"event_id":.string("$root")])]
        precondition(data.thread == "$root")
        let route = try ServerAddress("https://example.com/at")
        precondition(route.url(["rooms","!r:s"]).absoluteString.hasSuffix("/at/rooms/%21r%3As"))
        precondition(Portrait(kind:"agent",name:"default").preset == "agentteams")
        precondition(Portrait(kind:"human",name:"alice").preset == "open-peeps-6")
        precondition(Portrait.media("mxc://matrix.local:8448/abc") == ["matrix.local:8448","abc"])
        precondition(Portrait.media("https://example.com/image") == nil)
        precondition(Portrait.media("mxc://matrix.local/..") == nil)
        precondition(Portrait.media("mxc://matrix.local/abc/xyz") == nil)
        let agent: Object = ["name":.string("default"),"matrixUserID":.string("@bot:s")]
        precondition(Portrait.member("@bot:s",in:room,agents:[agent],user:"@me:s",account:"me").name == "default")
        precondition(Portrait.member("@bot:elsewhere",in:room,agents:[agent],user:"@me:s",account:"me").kind == nil)
        print("PASS · streaming edits, sender validation, receipts, controls, thread and prefix")
        let env = ProcessInfo.processInfo.environment
        guard let base = env["AT_TEST_LOCAL"], let name = env["AT_TEST_USER"], let password = env["AT_TEST_PASSWORD"] else { return }
        let api = APIClient()
        let server = try ServerAddress(base)
        precondition(server.base.host == "127.0.0.1")
        let s = try await api.macLogin(matrix: server, controller: server, user: name, password: password)
        do {
            if env["AT_TEST_AVATARS"] == "1" {
                let signed = try await Dashboard.login(server,user:name,password:password)
                do {
                    let me = try await api.me(signed.account)
                    precondition(signed.cookie != nil)
                    precondition(signed.account.userID == s.userID)
                    let workers = try await api.list(signed.account,"workers")
                    let portraits = [Portrait(kind:"human",name:me.name),Portrait(kind:"agent",name:"default")]
                        + workers.map { Portrait(kind:"agent",name:$0.text("name")) }
                    for portrait in portraits {
                        let bytes = try await Dashboard.avatar(portrait,session:signed.account,cookie:signed.cookie)
                        guard Portrait.thumbnail(bytes) != nil else { throw APIError.invalidResponse }
                    }
                    print("PASS · \(portraits.count) authenticated Dashboard avatars decoded")
                } catch {
                    await Dashboard.logout(signed)
                    throw error
                }
                await Dashboard.logout(signed)
            }
            var state = MatrixState()
            state.apply(try await api.sync(s, since: nil))
            let teams = try await api.list(s, "teams")
            let tasks = try await api.list(s, "tasks")
            let assistants = try await api.list(s, "managers")
            print("PASS · local sign-in and sync: \(state.rooms.count) rooms, \(teams.count) teams, \(tasks.count) tasks, \(assistants.count) managers")
            precondition(state.nextBatch != nil)
            if env["AT_TEST_SELF_ROOM"] == "1" {
                try await checkSelfRoom(api, s)
            }
        } catch {
            try? await api.logout(s)
            throw error
        }
        try await api.logout(s)
    }

    static func checkSelfRoom(_ api: APIClient, _ s: AccountSession) async throws {
        let room = try await api.matrixJSON(s,["createRoom"],method:"POST",body:[
            "preset":.string("private_chat"),"visibility":.string("private"),"name":.string("Mac 客户端自测")
        ])
        guard let id = room["room_id"]?.string else { throw APIError.invalidResponse }
        let path = ["rooms",id]
        do {
            let members = try await api.matrixJSON(s,path + ["joined_members"])
            guard let joined = members["joined"]?.object, joined.count == 1, joined[s.userID] != nil else { throw APIError.invalidResponse }
            let first = try await api.send(s,room:id,body:"初稿",transactionID:UUID().uuidString)
            var state = MatrixState()
            state.apply(try await api.sync(s,since:nil))
            for body in ["补充中","最终回复"] {
                let edit = try await api.send(s,room:id,body:"* "+body,transactionID:UUID().uuidString,extra:[
                    "m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string(first)]),
                    "m.new_content":.object(["msgtype":.string("m.text"),"body":.string(body)])
                ])
                for _ in 0..<4 {
                    state.apply(try await api.sync(s,since:state.nextBatch))
                    if state.rooms[id]?.events[edit] != nil { break }
                }
                guard let current = state.rooms[id], current.messages.count == 1,
                      let row = current.messages.first, row.id == first, row.body == body,
                      current.receipt(for:row) == edit else { throw APIError.invalidResponse }
                try await api.markRead(s,room:id,event:edit)
            }
        } catch {
            try? await api.rejectInvite(s,room:id)
            _ = try? await api.matrixJSON(s,path+["forget"],method:"POST",body:[:])
            throw error
        }
        try await api.rejectInvite(s,room:id)
        _ = try await api.matrixJSON(s,path+["forget"],method:"POST",body:[:])
        print("PASS · isolated Matrix send, two replacements, read receipts, leave and forget")
    }
}
