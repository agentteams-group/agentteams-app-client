import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct RoomContextTests {
    @Test func oneLinePreviewRetainsLabelsAndShowsAttachments() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$a","sender":"@a:s","origin_server_ts":1,
           "content":{"body":"## 任务验收\n\n**通过**","msgtype":"m.text"}},
          {"type":"m.room.message","event_id":"$b","sender":"@a:s","origin_server_ts":2,
           "content":{"body":"新进展 [Draft PR #1855](https://example.org/pr/1855)","msgtype":"m.text"}},
          {"type":"m.room.message","event_id":"$c","sender":"@a:s","origin_server_ts":3,
           "content":{"body":"图片说明","msgtype":"m.image","filename":"photo.png","url":"mxc://s/photo"}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!room:s")
        room.ingest(events)
        #expect(room.conversation(agents:["@a:s"]).first?.activityTitle == "任务验收")
        #expect(room.messages.map(\.listSummary) == ["任务验收","新进展 Draft PR #1855","图片说明"])
    }

    @Test func replyToEditShowsCurrentExcerptWithoutTaskURL() throws {
        var room = ChatRoom(id:"!room:s")
        let edit = ChatMessage.editContent(event:"$1",text:"已受理 [查看任务](#workbench/tasks/t/collaboration?room=!t:s)")
        func event(_ id: String, _ time: Double, _ content: [String:JSONValue]) -> MatrixEvent {
            MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:time,state_key:nil,redacts:nil,content:content)
        }
        room.ingest([event("$1",1,["body":.string("原文"),"msgtype":.string("m.text")]),event("$2",2,edit)])
        #expect(room.excerpt("$2") == "已受理")
        #expect(room.excerpt("$1") == "已受理")
        #expect(room.excerpt("$missing") == nil)
        room.ingest([MatrixEvent(event_id:"$3",sender:"@a:s",type:"m.room.redaction",origin_server_ts:3,
                                 state_key:nil,redacts:"$1",content:[:])])
        #expect(room.excerpt("$2") == nil)
    }

    @Test func activitiesReferToVisibleRowsOnly() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$a","sender":"@a:s","origin_server_ts":1,
           "content":{"body":"Codex mcpToolCall","org.agentteams.run":{"version":"1","run_id":"r","blocks":[
             {"type":"tool_call","tool_name":"teamharness.task","arguments":{"action":"create"}}]}}},
          {"type":"m.room.message","event_id":"$b","sender":"@a:s","origin_server_ts":2,
           "content":{"body":"completed","com.agentteams.execution":{"run_id":"r","status":"completed"}}},
          {"type":"m.room.message","event_id":"$c","sender":"@a:s","origin_server_ts":3,
           "content":{"body":"结果","msgtype":"m.text"}},
          {"type":"m.room.message","event_id":"$d","sender":"@u:s","origin_server_ts":4,
           "content":{"body":"回复","msgtype":"m.text","m.relates_to":{"rel_type":"m.thread","event_id":"$c"}}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!room:s")
        room.ingest(events)
        let rows = room.conversation(agents:["@a:s"])
        #expect(rows.map(\.id) == ["$a","$c","$d"])
        #expect(rows.map(\.activityTitle) == ["执行完成 · 创建任务","结果","回复"])
        #expect(room.conversation(agents:["@a:s"],thread:"$c").map(\.id) == ["$c","$d"])
    }
}
