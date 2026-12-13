import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct RoomContextTests {
    @Test func supplementStatusDoesNotClaimEveryTargetAccepted() {
        let yes = SupplementReceipt(id:"@a:x",status:.accepted,receiptID:"$ok")
        let no = SupplementReceipt(id:"@b:x",status:.rejected("run_ended"),receiptID:"$no")
        let unknown = SupplementReceipt(id:"@c:x",status:.unconfirmed,receiptID:nil)
        #expect([SupplementReceipt]().supplementSummary == nil)
        #expect([yes].supplementSummary == "已补充到当前轮")
        #expect([no].supplementSummary == "补充被拒绝")
        #expect([unknown].supplementSummary == "补充待确认")
        #expect([yes,unknown].supplementSummary == "已接受 1/2")
        #expect([yes,no,unknown].supplementSummary == "已接受 1/3 · 已拒绝 1")
        #expect(no.detail == "补充被拒绝 · 本轮已结束")
        #expect(unknown.detail == "暂无补充回执")
        #expect(SupplementReceipt(id:no.id,status:.rejected("run_ending"),receiptID:no.receiptID).detail == "补充被拒绝 · 本轮正在结束")
        #expect(SupplementReceipt(id:no.id,status:.rejected("native_control_rejected"),receiptID:no.receiptID).detail == "运行时拒绝了补充")
        #expect(SupplementReceipt(id:no.id,status:.rejected("unknown"),receiptID:no.receiptID).detail == "补充被拒绝")
    }

    @Test func receiptCounts() {
        let read = MessageReader(id:"@a:x",name:"甲",read:true,receiptID:nil)
        let unread = MessageReader(id:"@b:x",name:"乙",read:false,receiptID:nil)
        #expect([MessageReader]().summary == "已发送")
        #expect([read].summary == "已读")
        #expect([unread].summary == "未读")
        var accepted = read
        accepted.acceptedSupplement = true
        #expect([accepted].summary == "已补充到当前轮")
        #expect([accepted,unread].summary == "已读 1 · 未读 1")
        #expect([read,unread].summary == "已读 1 · 未读 1")
        #expect([unread,read].groupSummary == "已读 1")
        #expect([unread].groupSummary == "已读 0")
    }

    @Test @MainActor func messageHeadingReadsSenderDateAndReceiptBeforeBody() {
        let event = ChatMessage(id:"$m",sender:"@user:s",timestamp:1_734_692_400_000,body:"正文",content:[:])
        let date = Date(timeIntervalSince1970:event.timestamp / 1000).formatted()
        let sent = MessageHeader(message:event,name:"你",process:false,receipt:"已发送")
        #expect(sent.spoken == "你、" + date + "、已发送")
        let read = MessageHeader(message:event,name:"你",process:false,receipt:"已读")
        #expect(read.spoken == "你、" + date + "、已读")
        let incoming = MessageHeader(message:event,name:"同事",process:false,receipt:nil)
        #expect(incoming.spoken == "同事、" + date)
    }

    @Test @MainActor func messageHeadingDistinguishesStreamStopAndToolSummary() {
        var event = ChatMessage(id:"$s",sender:"@agent:s",timestamp:1,body:"片段",
                                content:["msgtype":.string("m.text"),"org.agentteams.streaming":.bool(true)])
        let live = MessageHeader(message:event,name:"助手",process:false,receipt:nil)
        #expect(live.spoken.hasSuffix("、正在输出…"))
        event.stopped = true
        let stopped = MessageHeader(message:event,name:"助手",process:false,receipt:nil)
        #expect(stopped.spoken.hasSuffix("、已停止"))
        let tool = MessageHeader(message:event,name:"助手",process:true,receipt:nil)
        #expect(tool.status == nil)
        #expect(!tool.spoken.contains("已停止"))
    }

    @Test func codexApprovalKeepsTheEntireActionAndOnlyRemovesKnownInstructions() throws {
        let data = #"{"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"a","context_id":"ctx:1","status":"pending","tool_name":"mcp"}}"#
        let request = ChatMessage(id:"$a",sender:"@agent:s",timestamp:1,body:"",
            content:try JSONDecoder().decode([String:JSONValue].self,from:Data(data.utf8)))
        let card = try #require(Approval(message:request,roomID:"!room:s"))
        let summary = "提交意见？\n作用于当前任务"
        let raw = "Codex needs human input (a): \(summary)\nUse /approve a, /reject a, or /answer a text."
        #expect(card.codexPrompt(raw) == summary)
        #expect(card.codexPrompt(raw + "\n需要复核") == nil)
        #expect(card.codexPrompt(raw.replacingOccurrences(of:"/reject a",with:"/reject b")) == nil)
        #expect(card.codexPrompt(summary) == nil)
    }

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
