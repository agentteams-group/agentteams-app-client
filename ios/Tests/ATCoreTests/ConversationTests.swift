import Foundation
import Testing
@testable import ATCore

struct ConversationTests {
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
