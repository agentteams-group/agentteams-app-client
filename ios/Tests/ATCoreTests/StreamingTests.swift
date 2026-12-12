import Testing
import Foundation
@testable import ATCore

struct StreamingTests {
    private func revision(_ number: Int, _ text: String, live: Bool = true) -> MatrixEvent {
        var body: [String: JSONValue] = ["body":.string(text), "org.agentteams.run_id":.string("run")]
        if live { body["org.agentteams.streaming"] = .bool(true) }
        if number > 0 {
            body = ["body":.string("* fallback"), "m.new_content":.object(body),
                    "m.relates_to":.object(["rel_type":.string("m.replace"), "event_id":.string("$0")])]
        }
        return MatrixEvent(event_id: "$\(number)", sender: "@a:s", type:"m.room.message", origin_server_ts: Double(number),
                           state_key:nil, redacts:nil, content: body)
    }

    @Test func continuousReplacementsAndRedactionReplay() throws {
        var room = ChatRoom(id:"!r:s")
        let pieces = ["收到","收到补充","收到补充。正在核对","已完成核对"]
        for (n,text) in pieces.enumerated() {
            room.ingest([revision(n,text,live:n < 3)])
            #expect(room.timeline.map(\.body) == [text])
            #expect(room.timeline.first?.id == "$0")
            #expect(room.latestEventID == "$\(n)")
            #expect(room.timeline.first?.streaming == (n < 3))
        }
        room.ingest([revision(1,pieces[1])])
        #expect(room.timeline.first?.body == pieces.last)
        for target in ["$3","$0"] {
            let redact = MatrixEvent(event_id:"redact"+target,sender:"@a:s",type:"m.room.redaction",origin_server_ts:5,
                                     state_key:nil,redacts:target,content:[:])
            room.ingest([redact,revision(1,pieces[1])])
            #expect(room.timeline.map(\.body) == (target == "$3" ? [pieces[2]] : []))
        }
    }

    @Test func stopKeepsLastVisibleTextAndHidesLateFragments() {
        var room = ChatRoom(id:"!r:s")
        room.ingest([revision(0,""),revision(1,"可见")])
        let stop = MatrixEvent(event_id:"stop",sender:"@a:s",type:"m.room.message",origin_server_ts:2,
            state_key:nil,redacts:nil,content:["com.agentteams.execution":.object(["run_id":.string("run"),"status":.string("stopped")])])
        room.ingest([stop,revision(3,"迟到")])
        #expect(room.timeline.first?.body == "可见")
        #expect(room.timeline.first?.streaming == false)
    }

    @Test func assistantWakeRequiresBothMatchingIDs() {
        var room = ChatRoom(id:"!r:s")
        for id in ["@a:s", "@a:x"] {
            let meta: [String: JSONValue] = ["sender_id":.string(id), "agent_matrix_user_id":.string("@a:s"),
                "teamharness_coordination":.object(["kind":.string("assistant_digest")])]
            room.ingest([MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:2,
                state_key:nil,redacts:nil,content:["body":.string("wake"),"msgtype":.string("m.notice"),
                    "org.agentteams.coordination":.object(["channel_meta":.object(meta)])])])
        }
        #expect(room.timeline.map(\.id) == ["@a:x"])
    }

    @Test func emptyAndBatchedStream() {
        var room = ChatRoom(id:"!r:s")
        room.ingest([revision(0,"")])
        #expect(room.timeline.isEmpty)
        room.ingest((1...1000).reversed().map { revision($0, String($0), live: $0 != 1000) })
        #expect(room.timeline.map(\.body) == ["1000"])
        #expect(room.timeline.first?.streaming == false)
    }
}
