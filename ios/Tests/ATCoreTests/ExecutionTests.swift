import Foundation
import Testing
@testable import ATCore

struct ExecutionTests {
    func event(_ id: String, _ status: String, _ run: String, _ time: Int, group: Bool = false) throws -> MatrixEvent {
        let caps = group ? #""group_stop","group_steer""# : #""stop","steer""#
        return try JSONDecoder().decode(MatrixEvent.self, from: Data("""
        {"event_id":"\(id)","sender":"@a:s","origin_server_ts":\(time),"type":"m.room.message","content":{"com.agentteams.execution":{"run_id":"\(run)","message_run_id":"m","controllers":["@u:s"],"status":"\(status)","capabilities":[\(caps)]}}}
        """.utf8))
    }

    private func stopEvent(_ run: Execution, id: String = "$request", user: String = "@u:s") -> MatrixEvent {
        MatrixEvent(event_id:id,sender:user,type:run.group ? "com.agentteams.group_control" : "m.room.message",
                    origin_server_ts:12,state_key:nil,redacts:nil,content:run.control(stop:true,transaction:"tx"))
    }

    @Test(arguments:[true,false])
    func pendingStopIsScopedToTheOriginalSenderRoomAndRun(_ group: Bool) throws {
        var room = ChatRoom(id:"!r:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        room.ingest([try event("$start","running","one",10,group:group)])
        func current() throws -> Execution {
            try #require(room.executions(user:"@u:s",agents:["@a:s"]).first)
        }
        let run = try current()
        var wrongRoom = stopEvent(run,id:"$wrong")
        wrongRoom.room_id = "!other:s"
        var removed = stopEvent(run,id:"$removed")
        removed.unsigned = .init(transaction_id:nil,redacted_because:.object([:]))
        let edited = MatrixEvent(event_id:"$edit",sender:"@u:s",type:"m.room.message",origin_server_ts:14,state_key:nil,
            redacts:nil,content:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$original")]),
                                 "m.new_content":.object(stopEvent(run).content)])
        room.ingest([wrongRoom,removed,edited,stopEvent(run,id:"$other",user:"@other:s")])
        #expect(room.stopRequest(run,user:"@u:s") == .none)
        #expect(room.stopRequest(run,user:"@u:s",pendingID:"$removed") == .none)
        room.ingest([stopEvent(run)])
        #expect(room.stopRequest(run,user:"@u:s") == .waiting)
        #expect(try current().status == "running")
        room.ingest([MatrixEvent(event_id:"$redact",sender:"@u:s",type:"m.room.redaction",origin_server_ts:15,
                                  state_key:nil,redacts:"$request",content:[:])])
        #expect(room.stopRequest(run,user:"@u:s") == .none)
        room.ingest([stopEvent(run,id:"$again"),try event("$next","running","two",16,group:group)])
        let next = try current()
        #expect(room.stopRequest(next,user:"@u:s") == .none)
    }

    @Test func onlyMatchingGroupRejectionsReleaseTheStopButton() throws {
        var room = ChatRoom(id:"!r:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        room.ingest([try event("$start","running","one",10,group:true)])
        let run = try #require(room.executions(user:"@u:s",agents:["@a:s"]).first)
        func reject(_ id: String, sender: String = "@a:s", run: String = "one", target: String = "$request") -> MatrixEvent {
            MatrixEvent(event_id:id,sender:sender,type:"com.agentteams.group_control_ack",origin_server_ts:13,
                        state_key:nil,redacts:nil,content:["version":.number(1),"request_event_id":.string(target),
                            "run_id":.string(run),"status":.string("rejected")])
        }
        room.ingest([reject("$bad",sender:"@other:s"),reject("$late",run:"zero"),reject("$wrong",target:"$different"),
                     stopEvent(run)])
        #expect(room.stopRequest(run,user:"@u:s") == .waiting)
        room.ingest([reject("$ack")])
        #expect(room.stopRequest(run,user:"@u:s") == .rejected)
        #expect(room.stopRequest(run,user:"@u:s",pendingID:"$retry") == .waiting)
        room.ingest([reject("$second",target:"$retry"),stopEvent(run,id:"$retry")])
        #expect(room.stopRequest(run,user:"@u:s") == .rejected)
        room.ingest([MatrixEvent(event_id:"$redact",sender:"@a:s",type:"m.room.redaction",origin_server_ts:17,
                                  state_key:nil,redacts:"$second",content:[:])])
        #expect(room.stopRequest(run,user:"@u:s") == .waiting)
    }

    @Test func controlsRequireVerifiedMembershipAndCurrentRun() throws {
        var room = ChatRoom(id: "!r:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        room.ingest(try [event("1","running","old",1),event("2","running","new",2),event("3","completed","old",3)])
        #expect(room.executions(user: "@u:s", agents: []).isEmpty)
        let run = try #require(room.executions(user: "@u:s", agents: ["@a:s"]).first)
        #expect(run.run == "new")
        #expect(run.control(stop: false, transaction: "t")["com.agentteams.control"]?.object?["action"] == .string("steer"))
        room.members["@b:s"] = "B"
        #expect(room.executions(user: "@u:s", agents: ["@a:s"]).isEmpty)
        room.ingest([try event("4","running","g",4,group:true)])
        #expect(room.executions(user: "@b:s", agents: ["@a:s"]).isEmpty)
        let group = try #require(room.executions(user: "@u:s", agents: ["@a:s"]).first)
        #expect(group.control(stop: true, transaction: "AA-BB")["transaction_id"] == .string("aabb"))
        room.ingest([try event("5","stopped","g",5,group:true)])
        #expect(room.executions(user: "@u:s", agents: ["@a:s"]).isEmpty)
    }

    @Test func leaderDMUsesGroupControlAndKeepsQueueLocalToTwoMembers() throws {
        var room = ChatRoom(id:"!dm:s")
        room.members = ["@u:s":"U","@a:s":"Leader"]
        room.ingest([try event("1","running","g",10,group:true)])
        func latest() throws -> Execution {
            try #require(room.latestExecutions(user:"@u:s",agents:["@a:s"]).first)
        }
        let run = try latest()
        #expect(run.group)
        #expect(run.control(stop:false,transaction:"t")["targets"] == .array([.object(["run_id":.string("g"),"agent_id":.string("@a:s")])]))
        #expect(room.controlTarget([run],mention:nil,reply:nil,single:false) == run)
        #expect(room.canQueue(run,user:"@u:s",assistant:"@a:s"))
        #expect(!room.canQueue(run,user:"@u:s",assistant:nil))
        #expect(!room.canQueue(run,user:"@u:s",assistant:"@a:other"))
        room.ingest([try event("2","completed","g",11,group:true)])
        let done = try latest()
        var queue = QueueRelease()
        #expect(queue.consume(done,for:run.agent) == false)
        #expect(queue.consume(done,waitingFor:run,room:room,user:"@u:s",assistant:run.agent) == true)
        #expect(queue.consume(done,waitingFor:run,room:room,user:"@u:s",assistant:run.agent) == false)
        room.members["@third:s"] = "Member"
        #expect(!room.canQueue(run,user:"@u:s",assistant:run.agent))
        var changed = QueueRelease()
        #expect(changed.consume(done,waitingFor:run,room:room,user:"@u:s",assistant:run.agent) == false)
    }

    @Test func groupReplyOnlyTargetsTheCurrentMessageRun() throws {
        var room = ChatRoom(id:"!g:s")
        room.members = ["@u:s":"U","@a:s":"Agent","@b:s":"B"]
        func answer(_ id: String, _ sender: String, _ run: String) -> MatrixEvent {
            MatrixEvent(event_id:id,sender:sender,type:"m.room.message",origin_server_ts:2,state_key:nil,redacts:nil,
                        content:["body":.string("answer"),"org.agentteams.run_id":.string(run)])
        }
        room.ingest([try event("start","running","g",1,group:true),answer("now","@a:s","m"),
                     answer("old","@a:s","older"),answer("other","@b:s","m")])
        let active = room.executions(user:"@u:s",agents:["@a:s"])
        #expect(room.controlTarget(active,mention:nil,reply:"now",single:false)?.run == "g")
        #expect(room.controlTarget(active,mention:nil,reply:"old",single:true) == nil)
        #expect(room.controlTarget(active,mention:nil,reply:"other",single:true) == nil)
        #expect(room.controlTarget(active,mention:nil,reply:nil,single:false) == nil)
        #expect(room.controlTarget(active,mention:"@a:s",reply:"old",single:false)?.run == "g")
        #expect(room.controlTarget(active,mention:"@a:other",reply:nil,single:true) == nil)
    }

    @Test func oldCompletionAfterGapCannotReleaseNewerQueue() throws {
        var room = ChatRoom(id:"!dm:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        func latest() throws -> Execution {
            try #require(room.latestExecutions(user:"@u:s",agents:["@a:s"]).first)
        }
        room.ingest([try event("new","running","new",10)])
        let waiting = try latest()
        room.events = [:]
        room.ingest([try event("stale","completed","old",20)])
        var queue = QueueRelease()
        let stale = try latest()
        #expect(queue.consume(stale,waitingFor:waiting,room:room,user:"@u:s",assistant:nil) == false)
        room.ingest([try event("start","running","next",21),try event("done","completed","next",22)])
        let done = try latest()
        #expect(queue.consume(done,waitingFor:waiting,room:room,user:"@u:s",assistant:nil) == true)
    }

    @Test func previewIsImmediateAndSupersededByFinalFromSameSender() {
        var room = ChatRoom(id: "r")
        let p: [String: JSONValue] = ["org.agentteams.answer_preview":.bool(true),"org.agentteams.streaming":.bool(true),
                                      "org.agentteams.run":.object(["run_id":.string("r")])]
        room.ingest([MatrixEvent(event_id:"a",sender:"@a:s",type:"m.room.message",origin_server_ts:1,state_key:nil,redacts:nil,content:p)])
        #expect(room.timeline.first?.streaming == true)
        room.ingest([MatrixEvent(event_id:"b",sender:"@a:s",type:"m.room.message",origin_server_ts:2,state_key:nil,redacts:nil,
                                 content:["org.agentteams.run_id":.string("r"),"body":.string("完成")])])
        #expect(room.timeline.map(\.body) == ["完成"])
        #expect(room.timeline.first?.streaming == false)
    }

    @Test func oneVerifiedDirectCompletionReleasesOneInput() throws {
        var room = ChatRoom(id:"!r:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        var release = QueueRelease()
        func current() -> Execution? {
            room.latestExecutions(user: "@u:s", agents: ["@a:s"]).first
        }
        func consume(_ agent: String) -> Bool { release.consume(current(), for: agent) }
        room.ingest([try event("1","running","first",1)])
        #expect(!consume("@a:s"))
        room.ingest([try event("2","completed","first",2)])
        #expect(!consume("@other:s"))
        #expect(consume("@a:s"))
        #expect(!consume("@a:s"))
        room.ingest([try event("3","running","next",3),try event("4","completed","first",4)])
        #expect(!consume("@a:s"))
        room.ingest([try event("5","completed","next",5)])
        #expect(consume("@a:s"))
        room.members["@b:s"] = "B"
        #expect(current() == nil)
    }

    @Test(arguments: ["stopping", "stopped", "failed", "unavailable"])
    func inactiveRunDoesNotDrainOrRestart(_ status: String) throws {
        var room = ChatRoom(id:"!r:s")
        room.members = ["@u:s":"U","@a:s":"A"]
        var release = QueueRelease()
        room.ingest(try [event("1","running","one",1),event("2",status,"one",2),event("3","running","one",3)])
        let latest = room.latestExecutions(user:"@u:s", agents:["@a:s"]).first
        #expect(latest?.status == status)
        #expect(room.timeline.compactMap { $0.execution?["status"]?.string } == [status])
        #expect(room.conversation(agents:["@a:s"]).first?.message.execution?["status"] == .string(status))
        let released = release.consume(latest, for:"@a:s")
        #expect(!released)
        #expect(room.executions(user:"@u:s", agents:["@a:s"]).isEmpty)
    }
}
