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
}
