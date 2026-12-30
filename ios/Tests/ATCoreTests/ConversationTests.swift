import Foundation
import Testing
@testable import ATCore

struct ConversationTests {
    @Test(arguments:["@manager:s","@teami:s"])
    func managerDisplayPreservesMemberIDs(_ id: String) {
        var room = ChatRoom(id:"!r:s")
        room.members = [id:"Manager","@manager:other":"Another member"]
        #expect(room.displayingTeami(id).members == [id:"Teami","@manager:other":"Another member"])
        #expect(room.displayingTeami("@missing:s").members == room.members)
        #expect(room.members[id] == "Manager")
    }

    @Test func workerWakeRequiresAnUnambiguousDirectRoom() {
        var room = ChatRoom(id:"!dm:s")
        room.members = ["@me:s":"Me","@w:s":"Worker"]
        let entry = ("!dm:s","@w:s")
        #expect(room.workerRecipient(user:"@me:s",directory:[entry]) == "@w:s")
        #expect(room.workerRecipient(user:"@me:s",directory:[entry,entry]) == nil)
        #expect(room.workerRecipient(user:"@me:s",directory:[("!other:s","@w:s")]) == nil)
        #expect(room.workerRecipient(user:"@me:s",directory:[("!dm:s","@gone:s")]) == nil)
        room.members["@other:s"] = "Other"
        #expect(room.workerRecipient(user:"@me:s",directory:[entry]) == nil)
    }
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
        #expect(room.receiptThrough("$reply") == "$edit")
        #expect(room.receiptThrough("$other") == "$other")
        #expect(room.firstUnreadRow(agents:[]) == "$reply")
        room.fullyRead = "$missing"
        #expect(room.firstUnreadRow(agents:[]) == nil)
        room.fullyRead = "$root"
        #expect(room.firstUnreadRow(agents:[]) == "$other")
    }

    @Test func mergedHistoryKeepsTheSameEditsRedactionsAndMembershipAsSeparatePages() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$edit","sender":"@a:s","origin_server_ts":4,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"final"}}},
          {"type":"m.room.redaction","event_id":"$rm","redacts":"$old","content":{}},
          {"type":"m.room.member","state_key":"@a:s","content":{"membership":"leave"}},
          {"type":"m.room.message","event_id":"$root","sender":"@a:s","origin_server_ts":1,"content":{"body":"draft"}},
          {"type":"m.room.message","event_id":"$old","sender":"@a:s","origin_server_ts":2,"content":{"body":"removed"}}
        ]
        """#.utf8))
        var batch = ChatRoom(id:"!r:s")
        batch.members["@a:s"] = "Agent"
        batch.previousBatch = "a"
        var paged = batch
        paged.prepend(MessagePage(chunk:Array(events.prefix(2)),end:"b",state:nil),from:"a")
        paged.prepend(MessagePage(chunk:Array(events.dropFirst(2)),end:"c",state:nil),from:"b")
        batch.prepend(events,end:"c",from:"a")
        #expect(batch.timeline.map(\.body) == ["final"])
        #expect(batch.timeline.map(\.latestID) == paged.timeline.map(\.latestID))
        #expect(batch.members["@a:s"] == "Agent" && batch.members == paged.members)
        #expect(batch.previousBatch == "c" && batch.canonicalID("$edit") == "$root")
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

    @Test func reminderContextTruncatesInUTF16AndNeverIncludesOtherRecipients() throws {
        func event(_ text: String, sender: String = "@leader:s") -> MatrixEvent {
            MatrixEvent(event_id:"$d",sender:sender,type:"m.room.message",origin_server_ts:1,
                        state_key:nil,redacts:nil,content:["msgtype":.string("m.text"),"body":.string(text),
                            "org.agentteams.assistant_reminder":.object(["recipient":.string("@u:s"),"requestId":.string("1")])],
                        room_id:"!r:s")
        }
        let long = String(repeating:"x",count:11999)
        #expect(event(long + "😀end").reminderPrefix(in:"!r:s",recipient:"@u:s") == "> <@leader:s> " + long + "\n\n")
        #expect(event("first\rsecond\r\nthird").reminderPrefix(in:"!r:s",recipient:"@u:s") ==
                "> <@leader:s> first\n> second\n> third\n\n")
        #expect(event("one").reminderPrefix(in:"!r:other",recipient:"@u:s") == nil)
        #expect(event("one").reminderPrefix(in:"!r:s",recipient:"@u:other") == nil)
        #expect(event("one",sender:"@u:s").reminderPrefix(in:"!r:s",recipient:"@u:s") == nil)
        #expect(event("one",sender:"@a:s>\n> x").reminderPrefix(in:"!r:s",recipient:"@u:s") == nil)
    }

    @Test func matrixReplyDisplaysOnlyTheNewTextButKeepsTheRelationAndRawBody() throws {
        let quoted = "> <@a:s> Title\r\n> another line\r\n\r\nMy answer\n> manual"
        let reply: JSONValue = .object(["event_id":.string("$parent")])
        var room = ChatRoom(id:"!r:s")
        func message(_ body: String, _ relation: [String:JSONValue]) -> MatrixEvent {
            MatrixEvent(event_id:"$reply",sender:"@u:s",type:"m.room.message",origin_server_ts:1,
                        state_key:nil,redacts:nil,content:["body":.string(body),"m.relates_to":.object(relation)])
        }
        room.ingest([message(quoted,["m.in_reply_to":reply])])
        #expect(room.messages.first?.body == "My answer\n> manual")
        #expect(room.messages.first?.replyID == "$parent")
        #expect(room.events["$reply"]?.content["body"] == .string(quoted))
        room.ingest([message(quoted,[:])])
        #expect(room.messages.first?.body == quoted)
        room.ingest([message(quoted,["m.in_reply_to":reply,"rel_type":.string("m.thread"),"is_falling_back":.bool(true)])])
        #expect(room.messages.first?.body == quoted)
        for literal in ["> <@a:s> manual\nno blank","> Manual block\n\nbody","> <@a:s> quote\nnot a quote\n\nbody"] {
            room.ingest([message(literal,["m.in_reply_to":reply])])
            #expect(room.messages.first?.body == literal)
        }
    }

    @Test func ownAvatarChangesOnMemberStateAndTimelineOnlyForExactAccount() throws {
        for section in ["state", "timeline"] {
            let data = Data(#"{"next_batch":"b","rooms":{"join":{"!r:s":{"\#(section)":{"events":[{"type":"m.room.member","state_key":"@me:s","content":{"membership":"join","avatar_url":"mxc://s/new"}}]}}}}}"#.utf8)
            let response = try JSONDecoder().decode(SyncResponse.self, from:data)
            #expect(response.avatarChanged(for:"@me:s", current:"mxc://s/old"))
            #expect(!response.avatarChanged(for:"@me:s", current:"mxc://s/new"))
            #expect(!response.avatarChanged(for:"@me:server", current:nil))
            var state = MatrixState()
            state.apply(response)
            #expect(state.rooms["!r:s"]?.memberAvatars["@me:s"] == "mxc://s/new")
        }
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

    @Test func taskSourceDoesNotBecomeCollaborationRoom() throws {
        let data = Data(#"""
        {"tasks":[
          {"task_id":"a","source_room_id":"!source:s","status":"planned"},
          {"task_id":"b","room_id":"room:!source:s","source_room_id":"!source:s"},
          {"task_id":"c","room_id":"room:!work:s","source_room_id":"!source:s","status":"planned"}
        ]}
        """#.utf8)
        let records = try JSONDecoder().decode(TaskIndex.self, from:data).tasks ?? []
        let tasks = TaskRecord.merge(records, workflow:[])
        #expect(tasks.map(\.roomID) == [nil, nil, "!work:s"])
        #expect(records.first?.source_room_id == "!source:s")
        let failed = Data(#"{"task":{"id":"a","notifications":{"handoff":{"status":"failed"}}}}"#.utf8)
        #expect(try JSONDecoder().decode(TaskSnapshot.self, from:failed).task.handoffFailed)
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
