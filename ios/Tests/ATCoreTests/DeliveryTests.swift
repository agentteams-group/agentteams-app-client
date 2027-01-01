import Foundation
import Testing
@testable import ATCore

struct DeliveryTests {
    @Test func largeReferencePinsTheAuthorizedTaskDownload() throws {
        let id = String(repeating:"a",count:64), version = String(repeating:"b",count:64)
        let raw = #"{"type":"m.room.message","sender":"@agent:s","event_id":"$big","content":{"msgtype":"m.notice","body":"下载","url":"mxc://s/ignored","org.agentteams.task_artifact":{"referenceOnly":true,"team":"blue","taskId":"exec","kind":"output","name":"out/large.bin","size":1073741824,"artifactId":"\#(id)","sha256":"\#(version)","version":"\#(version)"}}}"#
        var room = ChatRoom(id:"!blue:s")
        room.ingest([try JSONDecoder().decode(MatrixEvent.self,from:Data(raw.utf8))])
        let file = try #require(room.messages.first?.attachment)
        #expect(file.localName == "large.bin")
        #expect(file.path == ["tasks","exec","files"])
        #expect(file.query == ["team":"blue","artifactId":id,"version":version])
    }

    @Test func reviewMatchesDashboardFieldsAndFormatsOnlySelectedIssues() throws {
        let input = try JSONDecoder().decode([String:JSONValue].self,from:Data(#"""
        {"round":2,"title":"网页审查","summary":"需修改","project_id":"p","verdict":"revision_needed","issues":[
         {"id":"i1","severity":"blocker","anchor":"index.html:12","repro":"白屏","owner_node":"t3"},
         {"id":"skip"},{"id":"i2","severity":"suggestion"},{"id":"bad","severity":"unknown"}]}
        """#.utf8))
        let report = try #require(ReviewReport(input))
        #expect(report.issues.map(\.id) == ["i1","i2"])
        #expect(report.blockers == 1)
        #expect(report.title == "网页审查")
        #expect(report.projectID == "p")
        #expect(report.repairText(selected:["missing"],event:"$r") == nil)
        #expect(report.repairText(selected:["i1"],event:"$r") ==
            "【修复派单 · 第 2 轮】\n请处理以下 1 个审查问题（原报告事件 $r）：\n\n1. [阻断] index.html:12\n   复现：白屏\n   责任节点：t3")
        #expect(report.repairText(selected:["i2"],event:"$r")?.hasSuffix("1. [建议] i2") == true)
        for patch: [String:JSONValue] in [["round":.number(0)], ["round":.string("1")], ["round":.number(.infinity)],
                                          ["verdict":.string("maybe")], ["issues":.array([])]] {
            #expect(ReviewReport(input.merging(patch) { _,b in b }) == nil)
        }
    }

    @Test func reviewRespectsRoomMembershipAndMessagePowerLevels() throws {
        var room = ChatRoom(id:"!r:s")
        let actor = "@alice:s"
        #expect(!room.canPostMessage(user:actor))
        room.members[actor] = "Alice"
        #expect(room.canPostMessage(user:actor))
        func levels(_ content: String) throws -> MatrixEvent {
            try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"type":"m.room.power_levels","state_key":"","content":\(content)}
            """.utf8))
        }
        room.ingest([try levels(#"{"events_default":10}"#)])
        #expect(!room.canPostMessage(user:actor))
        room.ingest([try levels(#"{"events":{"m.room.message":5},"users_default":5,"events_default":10}"#)])
        #expect(room.canPostMessage(user:actor))
        room.ingest([try levels(#"{"events":{"m.room.message":10},"users_default":20,"users":{"@alice:s":2}}"#)])
        #expect(!room.canPostMessage(user:actor))
        room.ingest([try levels(#"{"events_default":"30","events":{"m.room.redaction":0,"com.agentteams.group_control":"5"},"users":{"@alice:s":"5"}}"#)])
        #expect(room.canSendEvent("com.agentteams.group_control",user:actor))
        #expect(room.canSendEvent("m.room.redaction",user:actor))
        #expect(!room.canPostMessage(user:actor))
        #expect(!room.canSendEvent("m.room.redaction",user:"@alice:other"))
        room.encrypted = true
        #expect(!room.canSendEvent("com.agentteams.group_control",user:actor))
        #expect(!room.canPostMessage(user:actor))
    }

    @Test func identifiesNativeAndHistoricalVideoAttachments() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","sender":"@agent:s","event_id":"$old","content":{"msgtype":"m.file","body":"clip.mp4","url":"mxc://s/old","info":{"mimetype":"video/mp4","size":7307961}}},
          {"type":"m.room.message","sender":"@agent:s","event_id":"$new","content":{"msgtype":"m.video","body":"窗上的雨滴滑过暖光。","filename":"clip.mov","url":"mxc://s/new","org.agentteams.task_artifact":{"taskId":"exec","kind":"output","name":"clip.mov"}}},
          {"type":"m.room.message","sender":"@agent:s","event_id":"$doc","content":{"msgtype":"m.file","body":"report.pdf","url":"mxc://s/doc","info":{"mimetype":"application/pdf"}}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest(events)
        let legacy = try #require(room.messages.first { $0.id == "$old" })
        let native = try #require(room.messages.first { $0.id == "$new" })
        let document = try #require(room.messages.first { $0.id == "$doc" })
        #expect(legacy.attachment?.isVideo == true)
        #expect(legacy.attachment?.size == 7307961)
        #expect(native.attachment?.isVideo == true)
        #expect(native.attachment?.name == "clip.mov")
        #expect(native.captionOrText == "窗上的雨滴滑过暖光。")
        #expect(native.delivery?.taskID == "exec")
        #expect(document.attachment?.isVideo == false)
    }

    @Test func projectionResolvesExecutionInExactRoomAndTeamOnly() throws {
        let raw = #"{"type":"m.room.message","sender":"@agent:s","event_id":"$file","content":{"msgtype":"m.file","url":"mxc://s/blob","filename":"report.md","body":"out/report.md","org.agentteams.task_artifact":{"taskId":"exec","kind":"output","name":"out/report.md"},"m.relates_to":{"rel_type":"com.agentteams.attachment","event_id":"$parent"}}}"#
        var room = ChatRoom(id:"!blue:s")
        room.ingest([try JSONDecoder().decode(MatrixEvent.self,from:Data(raw.utf8))])
        let message = try #require(room.messages.first)
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
        [
         {"task_id":"main","main_task_id":"main","team_id":"blue","room_id":"!blue:s","title":"Blue"},
         {"task_id":"exec","main_task_id":"main","task_kind":"execution","team_id":"blue","room_id":"room:!blue:s","title":"Review"},
         {"task_id":"main","main_task_id":"main","team_id":"green","room_id":"!green:s","title":"Green"},
         {"task_id":"exec","main_task_id":"main","task_kind":"execution","team_id":"green","room_id":"!green:s"}
        ]
        """#.utf8))
        let tasks = TaskRecord.merge(records,workflow:[])
        let delivery = try #require(message.delivery)
        let resolved = try #require(delivery.resolve(room:room.id,index:records,tasks:tasks))
        #expect(resolved.task.title == "Blue")
        #expect(resolved.node == "Review")
        #expect(delivery.resolve(room:"!other:s",index:records,tasks:tasks) == nil)
        #expect(delivery.resolve(room:room.id,index:records,tasks:tasks+tasks) == nil)
        #expect(message.attachment?.name == "report.md")
        #expect(message.captionOrText.isEmpty)
    }
}

extension DeliveryTests {
    @Test func generatedTaskRoomUsesMatchingBoardTitle() {
        let task = BoardTask(id:"x",taskID:"task-123",projectID:"p",teamID:"t",title:"架构分析",
                             projectTitle:"项目",status:"running",assignee:"a",roomID:"!room:s",summary:nil)
        #expect([task].chatTitle(room:"!room:s",fallback:"TASK: task-123") == "架构分析")
        #expect([task].chatTitle(room:"!other:s",fallback:"TASK：task-123") == "任务会话")
        #expect([task].chatTitle(room:"!room:s",fallback:"协作讨论") == "协作讨论")
    }

    @Test func singleReviewNoteRemainsReadableAndActionable() throws {
        let input = try JSONDecoder().decode([String:JSONValue].self,from:Data(#"""
        {"round":2,"verdict":"blocked","issues":[{"id":"i1","severity":"blocker","anchor":"先核对已有产物","owner_node":"exec-2"}]}
        """#.utf8))
        let report = try #require(ReviewReport(input))
        #expect(report.conversationNote(body:"先核对已有产物") == "先核对已有产物")
        #expect(report.conversationNote(body:"其他报告") == nil)
        #expect(report.repairText(selected:["i1"],event:"$event")?.contains("先核对已有产物") == true)
    }
}
