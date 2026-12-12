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
        let released = release.consume(latest, for:"@a:s")
        #expect(!released)
        #expect(room.executions(user:"@u:s", agents:["@a:s"]).isEmpty)
    }
}
