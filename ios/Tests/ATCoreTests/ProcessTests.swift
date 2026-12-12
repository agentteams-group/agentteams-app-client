import Foundation
import Testing
@testable import ATCore

struct ProcessTests {
    let agent = "@agent:s"
    let run = "codex:message:!room:s:$origin"
    func event(_ index: Int, _ blocks: [[String: JSONValue]], sender: String? = nil,
               extra: [String: JSONValue] = [:]) -> MatrixEvent {
        var content = extra
        if !blocks.isEmpty {
            content["org.agentteams.progress_only"] = .bool(true)
            content["org.agentteams.run"] = .object(["version":.string("1"),"run_id":.string(run),
                                                      "blocks":.array(blocks.map(JSONValue.object))])
        }
        return MatrixEvent(event_id:"$\(index)", sender:sender ?? agent, type:"m.room.message",
                           origin_server_ts:Double(index), state_key:nil, redacts:nil, content:content)
    }
    let thinking: [String: JSONValue] = ["type":.string("thinking"), "content":.string("正在检查")]
    let start: [String: JSONValue] = ["type":.string("tool_call"), "tool_name":.string("execute_command"),
        "tool_call_id":.string("a"), "arguments":.object(["command":.string("pwd")]), "status":.string("running")]

    @Test func progressKeepsIdentityAndMergesReceiptsWithoutHidingFinal() throws {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[thinking]),event(2,[start])])
        let live = try #require(room.conversation(agents:[agent]).first)
        #expect(live.process?.calls == 1)
        #expect(live.process?.current["tool_name"]?.string == "execute_command")
        let failure: [String: JSONValue] = ["type":.string("tool_call"),"tool_call_id":.string("a"),
            "status":.string("failed"),"result":.object(["exit_code":.number(1)])]
        room.ingest([event(3,[failure]),event(4,[],extra:["body":.string("完成"), "org.agentteams.run_id":.string(run)]),
                     event(5,[],extra:["com.agentteams.execution":.object(["status":.string("completed"),"run_id":.string("$origin")])])])
        let rows = room.conversation(agents:[agent])
        #expect(rows.map(\.id) == [live.id,"$4"])
        #expect(rows.first?.eventIDs.isSuperset(of:["$1","$2","$3","$5"]) == true)
        let process = try #require(rows.first?.process)
        #expect(process.status == "completed")
        #expect(process.calls == 1 && process.failures == 1)
        #expect(process.steps.last?.data["arguments"] == start["arguments"])
    }

    @Test func interleavedAgentsAndInteractiveBlocksStaySeparate() {
        var room = ChatRoom(id:"!room:s")
        let text: [String: JSONValue] = ["type":.string("text"),"text":.string("正文")]
        let ask: [String: JSONValue] = ["type":.string("confirmation"),"question":.string("继续？")]
        room.ingest([event(1,[thinking]),event(2,[start], sender:"@other:s"),event(3,[start]),
                     event(4,[text,thinking,start,ask]),event(5,[thinking],extra:["org.agentteams.approval":.object([:])])])
        let rows = room.conversation(agents:[agent,"@other:s"])
        #expect(rows.count == 5)
        #expect(rows.compactMap(\.process).map(\.calls) == [0,1,1])
        #expect(room.conversation(agents:[]).allSatisfy { $0.process == nil })
        #expect(rows[3].message.segments.map { $0.process?.calls } == [nil,1,nil])
    }

    @Test func persistedTeamReplyEndsPreviewAndQuietMarkerInEitherOrder() {
        let preview = event(1,[["type":.string("text"),"text":.string("预览")]],extra:[
            "org.agentteams.answer_preview":.bool(true), "org.agentteams.streaming":.bool(true)])
        let quiet = event(3,[["type":.string("error"),"payload":.object(["kind":.string("quiet")])]])
        let final = event(2,[["type":.string("text"),"text":.string("结果")]],
                          extra:["body":.string("结果"),"msgtype":.string("m.text")])
        var room = ChatRoom(id:"!room:s")
        room.ingest([preview,quiet,final])
        #expect(room.timeline.map(\.id) == ["$2"])
        let quoted = event(4,[],extra:["org.agentteams.run_id":.string(run),"msgtype":.string("m.text"),
            "org.agentteams.reply_txn":.string("matrix-reply:answer"),"body":.string("回复"),
            "org.agentteams.progress_only":.bool(true),
            "m.relates_to":.object(["m.in_reply_to":.object(["event_id":.string("$origin")])])])
        room.events.removeValue(forKey:"$2")
        room.ingest([quoted])
        #expect(room.timeline.map(\.body) == ["回复"])
    }

    @Test func taskFailureCanBeInsideSuccessfulMCPResponse() throws {
        let result = JSONValue.object(["content":.array([.object(["type":.string("text"),
            "text":.string(#"{"ok":false,"error":{"message":"缺少团队"}}"#)])])])
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[["type":.string("tool_call"),"tool_name":.string("teamharness.task"),
                               "status":.string("succeeded"),"result":result]])])
        let process = try #require(room.conversation(agents:[agent]).first?.process)
        #expect(process.failures == 1)
        #expect(process.steps.first?.failureReason == "缺少团队")
    }

    @Test func roomSummarySkipsInternalThinkingAndShowsLatestVisibleText() {
        var room = ChatRoom(id:"!room:s")
        room.ingest([event(1,[],extra:["body":.string("提问")]),
                     event(2,[thinking],extra:["body":.string("摘要"),"org.agentteams.streaming":.bool(true)])])
        #expect(room.lastDisplayMessage?.id == "$1")
        room.ingest([event(3,[],extra:["msgtype":.string("m.text"), "body":.string("任务已完成"),
                                       "org.agentteams.progress_only":.bool(true)])])
        #expect(room.lastDisplayMessage?.body == "任务已完成")
    }
}
