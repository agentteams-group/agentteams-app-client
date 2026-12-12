import Foundation
import Testing
@testable import ATCore

struct ConversationTests {
    @Test func recoverMissingOriginalOnlyWhileAuthenticEditIsPresent() throws {
        var room = ChatRoom(id:"!r:s")
        let events = try JSONDecoder().decode([MatrixEvent].self, from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$one","sender":"@w:s","origin_server_ts":2,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"partial"}}},
          {"type":"m.room.message","event_id":"$two","sender":"@w:s","origin_server_ts":3,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"final"}}},
          {"type":"m.room.message","event_id":"$root","sender":"@w:other","origin_server_ts":1,"content":{"body":"other"}},
          {"type":"m.room.message","event_id":"$root","sender":"@w:s","origin_server_ts":1,"content":{"body":"draft"}},
          {"type":"m.room.redaction","event_id":"$rm","redacts":"$root","content":{}}
        ]
        """#.utf8))
        room.ingest(Array(events.prefix(2)))
        #expect(room.missingEditRoots == ["$root"])
        room.restoreOriginals([events[2]])
        #expect(room.timeline.isEmpty)
        var removed = room
        removed.ingest([events[4]])
        removed.restoreOriginals([events[3]])
        #expect(removed.missingEditRoots.isEmpty && removed.events["$root"] == nil)
        room.restoreOriginals([events[3]])
        #expect(room.missingEditRoots.isEmpty)
        #expect(room.timeline.map(\.body) == ["final"])
        #expect(room.canonicalID("$one") == "$root")
        room.ingest([events[3]])
        #expect(room.timeline.map(\.id) == ["$root"])
        #expect(room.latestEventID == "$two")
        room.ingest([events[4]])
        #expect(room.canonicalID("$one") == nil)
    }

    @Test func editsAndThreadRepliesKeepDistinctReadPositions() throws {
        var room = ChatRoom(id:"!r:s")
        let events = try JSONDecoder().decode([MatrixEvent].self, from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$root","sender":"@a:s","origin_server_ts":1,"content":{"body":"draft"}},
          {"type":"m.room.message","event_id":"$other","sender":"@b:s","origin_server_ts":2,"content":{"body":"second"}},
          {"type":"m.room.message","event_id":"$edit","sender":"@a:s","origin_server_ts":3,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"final"}}},
          {"type":"m.room.message","event_id":"$reply","sender":"@b:s","origin_server_ts":4,"content":{"body":"reply","m.relates_to":{"rel_type":"m.thread","event_id":"$root"}}}
        ]
        """#.utf8))
        room.ingest(Array(events.prefix(3)))
        room.fullyRead = "$edit"
        #expect(room.firstUnreadRow(agents:[]) == nil)
        room.ingest([events[3]])
        #expect(room.latestEventID == "$reply")
        #expect(room.receiptEventID == "$edit")
        #expect(room.firstUnreadRow(agents:[]) == "$reply")
        room.fullyRead = "$missing"
        #expect(room.firstUnreadRow(agents:[]) == nil)
        room.fullyRead = "$root"
        #expect(room.firstUnreadRow(agents:[]) == "$other")
    }

    @Test func exhaustedHistoryOnlyReopensForASyncGap() throws {
        var state = MatrixState()
        var room = ChatRoom(id:"r")
        room.previousBatch = "older"
        room.prepend(MessagePage(chunk:[],end:nil,state:nil),from:"older")
        state.rooms["r"] = room
        func update(limited:Bool) throws -> SyncResponse {
            try JSONDecoder().decode(SyncResponse.self,from:Data("""
            {"next_batch":"cursor","rooms":{"join":{"r":{"timeline":{"limited":\(limited),"prev_batch":"recent","events":[]}}}}}
            """.utf8))
        }
        state.apply(try update(limited:false))
        #expect(state.rooms["r"]?.previousBatch == nil)
        state.apply(try update(limited:true))
        #expect(state.rooms["r"]?.previousBatch == "recent")
        state.rooms["r"]?.prepend(MessagePage(chunk:[],end:nil,state:nil),from:"older")
        #expect(state.rooms["r"]?.previousBatch == "recent")
    }

    @Test func unreadNotificationsRespectRecipientAndReadBoundary() throws {
        var room = ChatRoom(id:"!r:s")
        let events = try JSONDecoder().decode([MatrixEvent].self, from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$old","sender":"@bot:s","origin_server_ts":1,"content":{"body":"old","org.agentteams.assistant_reminder":{"title":"old","recipient":"@me:s"},"m.mentions":{"user_ids":["@me:s"]}}},
          {"type":"m.room.message","event_id":"$mention","sender":"@peer:s","origin_server_ts":2,"content":{"body":"hello","m.mentions":{"user_ids":["@me:s"]}}},
          {"type":"m.room.message","event_id":"$digest","sender":"@bot:s","origin_server_ts":3,"content":{"body":"digest","org.agentteams.assistant_reminder":{"title":"daily","recipient":"@me:s"}}},
          {"type":"m.room.message","event_id":"$other","sender":"@bot:s","origin_server_ts":4,"content":{"body":"other","org.agentteams.assistant_reminder":{"title":"hidden","recipient":"@me:x"},"m.mentions":{"user_ids":["@me:x"]}}},
          {"type":"m.room.message","event_id":"$self","sender":"@me:s","origin_server_ts":5,"content":{"body":"self","org.agentteams.assistant_reminder":{"title":"ignored","recipient":"@me:s"},"m.mentions":{"user_ids":["@me:s"]}}}
        ]
        """#.utf8))
        room.ingest(events)
        room.unread = 4
        room.highlights = 1
        room.fullyRead = "$old"
        #expect(room.reminders(for:"@me:s").map(\.id) == ["$digest"])
        #expect(room.latestMention(for:"@me:s") == "$mention")
        room.fullyRead = "$digest"
        #expect(room.reminders(for:"@me:s").isEmpty)
        #expect(room.latestMention(for:"@me:s") == nil)
    }

    @Test func memberAvatarIsScopedToFullIDAndClearsOnLeave() throws {
        let batch = try JSONDecoder().decode(EventBatch.self, from: Data(#"{"events":[{"type":"m.room.member","state_key":"@a:s","content":{"membership":"join","avatar_url":"mxc://s/image"}},{"type":"m.room.member","state_key":"@a:s","content":{"membership":"leave"}}]}"#.utf8))
        var room = ChatRoom(id: "r")
        let events = try #require(batch.events)
        room.ingest([events[0]])
        #expect(room.memberAvatars["@a:s"] == "mxc://s/image")
        #expect(room.memberAvatars["@a:other"] == nil)
        room.ingest([events[1]])
        #expect(room.memberAvatars.isEmpty)
    }

    @Test func taskRoomsComeFromMainTasks() throws {
        let data = Data(#"{"tasks":[{"task_id":"a","title":"主任务","team_id":"t","room_id":"room:!r:s","task_kind":"main","status":"completed"},{"task_id":"b","main_task_id":"a","task_kind":"execution","depends_on":null}]}"#.utf8)
        let tasks = try JSONDecoder().decode(TaskIndex.self, from: data)
        let main = TaskRecord.merge(tasks.tasks ?? [], workflow: [])
        #expect(main.map(\.taskID) == ["a"])
        #expect(main.first?.roomID == "!r:s")
        #expect(TaskRecord.merge(tasks.tasks ?? [], workflow: main).count == 1)
    }

    @Test func adminUsesFullIdentityAndMembership() throws {
        let team = try JSONDecoder().decode(Team.self, from: Data(#"{"name":"blue","admin":{"name":"alice","matrixUserId":"@alice:a"},"leaderDMRoomID":"!dm:a"}"#.utf8))
        #expect(!team.isAdmin(name: "alice", userID: "@alice:b"))
        #expect(team.isAdmin(name: "alice", userID: "@alice:a"))
        #expect(team.leaderRoom(name: "alice", userID: "@alice:a", joined: []) == nil)
        #expect(team.leaderRoom(name: "alice", userID: "@alice:a", joined: ["!dm:a"]) == "!dm:a")
    }

    @Test func editsKeepReplyAndAdvanceReadMarker() throws {
        let data = Data(#"""
        [
          {"type":"m.room.message","event_id":"$e","sender":"@alice:a","origin_server_ts":5,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$r"},"m.new_content":{"body":"final"}}},
          {"type":"m.room.message","event_id":"$r","sender":"@alice:a","origin_server_ts":1,"content":{"body":"old","m.relates_to":{"m.in_reply_to":{"event_id":"$p"}}}},
          {"type":"m.room.message","event_id":"$f","sender":"@alice:b","origin_server_ts":8,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$r"},"m.new_content":{"body":"forged"}}}
        ]
        """#.utf8)
        let events = try JSONDecoder().decode([MatrixEvent].self, from: data)
        var room = ChatRoom(id: "!r:a")
        room.ingest(events)
        room.ingest(events)
        #expect(room.messages.map(\.body) == ["final"])
        #expect(room.messages.first?.replyID == "$p")
        #expect(room.latestEventID == "$e")
    }
}
