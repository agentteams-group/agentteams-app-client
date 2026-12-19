import Foundation
import Testing
@testable import ATCore

struct ContractTests {

    @Test func teamProfileUsesConfiguredRolesAndOnlyThisTeam() throws {
        let team = try JSONDecoder().decode(Team.self, from: Data(#"{"name":"cup","teamName":"辩论队","description":" 辩论赛 ","admin":{"name":"alice","matrixUserId":"@a:s"},"humanMembers":[{"name":"alice"},{"name":"bob"}],"leaderName":"host","leaderResponsibilities":"组织比赛","workerMembers":[{"name":"con","role":"worker"},{"name":"host","role":"team_leader"}],"workerNames":["con"],"members":[{"name":"con","role":"worker","runtime":"codex","skills":["debate-squad-con"]}]}"#.utf8))
        let workers = try JSONDecoder().decode([Assistant].self, from: Data(#"[{"name":"host","runtime":"hermes"},{"name":"x","team":"other","matrixUserID":"@x:s"}]"#.utf8))
        let profile = team.directory(room: ["@a:s":"小王", "@x:s":"X"], workers: workers)
        #expect(profile.summary == "辩论赛")
        #expect(profile.people.map { $0.name } == ["小王", "bob"])
        #expect(profile.people.first?.role == "团队管理员")
        #expect(profile.agents.map { $0.name } == ["host", "con"])
        #expect(profile.agents.map { $0.runtime } == ["Hermes", "Codex"])
        #expect(profile.agents.first?.intro == "组织比赛")
        #expect(profile.agents.last?.intro.contains("反方") == true)
    }

    @Test func teamDirectoryDoesNotInferRolesFromNamesOrOtherTeams() throws {
        let team = try JSONDecoder().decode(Team.self, from: Data(#"{"name":"debate-cup","leaderName":"lead","workerNames":["pro"]}"#.utf8))
        let workers = try JSONDecoder().decode([Assistant].self, from: Data(#"[{"name":"lead","runtime":"custom","skills":["translation"]},{"name":"pro","team":"other","runtime":"codex","skills":["debate-squad-pro"]}]"#.utf8))
        let profile = team.directory(room: [:], workers: workers)
        #expect(profile.summary == "暂无团队描述")
        #expect(profile.agents.first?.intro == "技能 · translation")
        #expect(profile.agents.map { $0.runtime } == ["custom", "运行时未知"])
        #expect(profile.agents.last?.intro.contains("正方") == false)
    }

    @Test func scanOnlyFillsAnIPEntry() {
        for address in ["https://192.168.1.20", "https://10.0.0.8:8443", "https://[fd00::10]:9443"] {
            #expect(ServerAddress.scannedEntry(address)?.address == address)
            #expect(ServerAddress.scannedEntry(address)?.fingerprint == nil)
        }
        for invalid in [
            "https://user:pass@192.168.1.1",
            "https://192.168.1.1?token=a",
            "https://192.168.1.1/#secret",
            "https://192.168.1.1/dashboard/",
            "https://192.168.1.1:0",
            "https://192.168.1.1:65536",
            "https://999.1.1.1",
            "https://example.org",
            "http://192.168.1.1",
            "file:///tmp",
            "javascript:alert(1)"
        ] {
            #expect(ServerAddress.scannedEntry(invalid) == nil)
        }
    }

    @Test func scanSeparatesTheRootFingerprintFromTheLoginURL() throws {
        let fingerprint = String(repeating: "A0", count: 32)
        for address in ["https://192.168.1.2:19443", "https://[fd00::10]"] {
            let entry = try #require(ServerAddress.scannedEntry(address + "#at-ca-sha256=" + fingerprint))
            #expect(entry.address == address)
            #expect(entry.fingerprint == fingerprint)
        }
        for fragment in ["", "other=" + fingerprint, "at-ca-sha256=", "at-ca-sha256=AB",
                         "at-ca-sha256=" + String(repeating:"G",count:64),
                         "at-ca-sha256=" + fingerprint + "#extra", "at-ca-sha256=" + fingerprint + "&x=1"] {
            #expect(ServerAddress.scannedEntry("https://192.168.1.2#" + fragment) == nil)
        }
        #expect(ServerAddress.scannedEntry("http://192.168.1.2#at-ca-sha256=" + fingerprint) == nil)
        #expect(ServerAddress.scannedEntry("https://user@192.168.1.2#at-ca-sha256=" + fingerprint) == nil)
    }

    @Test func endpointValidationAndEncodedRoomPath() throws {
        #expect(throws: APIError.self) { try ServerAddress("https://user:password@example.com") }
        #expect(throws: APIError.self) { try ServerAddress("https://example.com?token=secret") }
        #expect(throws: APIError.self) { try ServerAddress("file:///tmp/server") }
        for input in ["http://localhost:0", "http://localhost:65536/at", "https://example.com:"] {
            #expect(throws: APIError.self) { try ServerAddress(input) }
        }
        let address = try ServerAddress(" https://example.com/at/ ")
        let url = address.url(["rooms", "!room/a:#?:server", "messages"], query: ["from": "a+b&c"])
        #expect(url.pathComponents.last == "messages")
        #expect(url.query == "from=a%2Bb%26c")
        #expect(url.absoluteString.contains("%2Fa%3A%23%3F%3Aserver"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "a+b&c")
    }

    @Test func taskUsesRawSubmissionStatusAndTeamScopedIdentity() throws {
        let json = #"{"project_id":"p","title":"项目","status":"active","team_id":"blue","nodes":[{"id":"t","name":"写报告","status":"completed"}],"tasks_detail":[{"task_id":"t","status":"submitted","room_id":"!task:server","summary":"请验收"}],"source_room_id":"!project:server"}"#
        let workflow = try JSONDecoder().decode(Workflow.self, from: Data(json.utf8))
        let task = try #require(workflow.boardTasks.first)
        #expect(task.stage == .review)
        #expect(task.roomID == "!task:server")
        #expect(task.id == "blue/p/t")
        #expect(task.summary == "请验收")
    }

    @Test func syncPreservesRoomsAndAppliesEditsRedactionsAndLeave() throws {
        var state = MatrixState()
        try apply(#"{"next_batch":"1","rooms":{"join":{"!r:s":{"state":{"events":[{"type":"m.room.name","content":{"name":"协作"}}]},"timeline":{"events":[{"event_id":"$one","sender":"@bot:s","type":"m.room.message","origin_server_ts":1,"content":{"body":"初稿","msgtype":"m.text"}}],"prev_batch":"old"}}}}}"#, to: &state)
        try apply(#"{"next_batch":"2","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"$edit","sender":"@bot:s","type":"m.room.message","origin_server_ts":2,"content":{"body":"* 新稿","m.relates_to":{"rel_type":"m.replace","event_id":"$one"},"m.new_content":{"body":"新稿","msgtype":"m.text"}}}]}}}}}"#, to: &state)
        #expect(state.rooms["!r:s"]?.name == "协作")
        #expect(state.rooms["!r:s"]?.messages.map(\.body) == ["新稿"])
        #expect(state.rooms["!r:s"]?.previousBatch == "old")
        #expect(state.rooms["!r:s"]?.historyCursors == ["$one":"old"])
        try apply(#"{"next_batch":"3","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"$redact","type":"m.room.redaction","redacts":"$one","content":{}}]}}}}}"#, to: &state)
        #expect(state.rooms["!r:s"]?.messages.isEmpty == true)
        try apply(#"{"next_batch":"4","rooms":{"leave":{"!r:s":{}}}}"#, to: &state)
        #expect(state.rooms["!r:s"] == nil)
    }

    @Test func limitedTimelineDoesNotSilentlyBridgeGapAndEncryptionBlocksComposer() throws {
        var state = MatrixState()
        try apply(#"{"next_batch":"1","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"$old","type":"m.room.message","content":{"body":"old"}}],"prev_batch":"before"}}}}}"#, to: &state)
        try apply(#"{"next_batch":"2","rooms":{"join":{"!r:s":{"state":{"events":[{"type":"m.room.encryption","content":{"algorithm":"m.megolm.v1.aes-sha2"}}]},"timeline":{"limited":true,"prev_batch":"gap","events":[{"event_id":"$new","type":"m.room.message","content":{"body":"new"}}]}}}}}"#, to: &state)
        #expect(state.rooms["!r:s"]?.messages.map(\.body) == ["new"])
        #expect(state.rooms["!r:s"]?.previousBatch == "gap")
        #expect(state.rooms["!r:s"]?.historyCursors == ["$new":"gap"])
        #expect(state.rooms["!r:s"]?.encrypted == true)
    }

    @Test func invitesDirectChatsAndUnreadCounts() throws {
        var state = MatrixState()
        try apply(#"{"next_batch":"1","account_data":{"events":[{"type":"m.direct","content":{"@manager:s":["!dm:s"]}}]},"rooms":{"invite":{"!invite:s":{"invite_state":{"events":[{"type":"m.room.name","content":{"name":"邀请你协作"}}]}}},"join":{"!dm:s":{"unread_notifications":{"notification_count":3,"highlight_count":1},"timeline":{"events":[]}}}}}"#, to: &state)
        #expect(state.directRooms["@manager:s"] == ["!dm:s"])
        #expect(state.invites["!invite:s"] == "邀请你协作")
        #expect(state.rooms["!dm:s"]?.highlights == 1)
    }

    @Test func invitationSenderMatchesFullInviteeAndDisappearsAfterJoinOrLeave() throws {
        let invite = try JSONDecoder().decode(SyncResponse.self,from:Data(#"""
        {"next_batch":"i","rooms":{"invite":{"!team:s":{"invite_state":{"events":[
          {"type":"m.room.name","sender":"@creator:s","content":{"name":" Team "}},
          {"type":"m.room.member","state_key":"@alice:other","sender":"@wrong:s","content":{"membership":"invite"}},
          {"type":"m.room.member","state_key":"@alice:s","sender":"@leader:s","content":{"membership":"invite"}}
        ]}}}}}
        """#.utf8))
        for change in ["join","leave"] {
            var state = MatrixState()
            state.apply(invite,userID:"@alice:s")
            #expect(state.invites["!team:s"] == "Team")
            #expect(state.inviters["!team:s"] == "@leader:s")
            try apply(#"{"next_batch":"x","rooms":{"\#(change)":{"!team:s":{}}}}"#,to:&state)
            #expect(state.invites.isEmpty && state.inviters.isEmpty)
        }
        var other = MatrixState()
        other.apply(invite,userID:"@charlie:s")
        #expect(other.invites.isEmpty)
    }

    @Test func foreignEditCannotReplaceAnotherSendersMessage() throws {
        var state = MatrixState()
        try apply(#"{"next_batch":"1","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"$one","sender":"@human:s","type":"m.room.message","content":{"body":"original"}},{"event_id":"$fake","sender":"@bot:s","type":"m.room.message","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$one"},"m.new_content":{"body":"forged"}}}]}}}}}"#, to: &state)
        #expect(state.rooms["!r:s"]?.messages.first?.body == "original")
    }

    private func apply(_ json: String, to state: inout MatrixState) throws {
        state.apply(try JSONDecoder().decode(SyncResponse.self, from: Data(json.utf8)))
    }
}
