import Testing
import Foundation
@testable import ATCore

struct WorkspaceTests {
    @Test func unsentPreviewsIsolateNamesAndRemoveOnlyTheirOwnBytes() throws {
        for name in ["","..","a/b.pdf","..\\file","a\0b"] {
            #expect(throws: APIError.self) { try FileDownload(previewing:Data(),name:name) }
        }
        let first = try FileDownload(previewing:Data([1,2]),name:"报告 1.pdf")
        var other: FileDownload? = try FileDownload(previewing:Data([3]),name:"报告 1.pdf")
        let url = try #require(other?.url)
        #expect(first.url != url && url.lastPathComponent == "报告 1.pdf")
        #expect(first.size == 2 && other?.size == 1)
        #expect(try Data(contentsOf:url) == Data([3]))
        other = nil
        #expect(!FileManager.default.fileExists(atPath:url.deletingLastPathComponent().path))
        #expect(try Data(contentsOf:first.url) == Data([1,2]))
    }

    @Test func taskSnapshotRejectsExplicitScopeDriftAndAcceptsLegacyResponses() throws {
        let task = BoardTask(id:"dev/p/main",taskID:"main",projectID:"p",teamID:"dev",title:"Test",
                             projectTitle:"",status:"completed",assignee:"",roomID:nil,summary:nil)
        func matches(_ body: String) throws -> Bool {
            try JSONDecoder().decode(TaskSnapshot.Detail.self,from:Data(body.utf8)).matches(task)
        }
        #expect(try matches(#"{"id":"main","team":"dev","projectId":"p"}"#))
        #expect(try matches(#"{"id":"main"}"#))
        #expect(try !matches(#"{"id":"main","team":"qa","projectId":"p"}"#))
        #expect(try !matches(#"{"id":"main","team":"dev","projectId":"other"}"#))
        #expect(try !matches(#"{"id":"other","team":"dev","projectId":"p"}"#))
    }

    @Test func nestedArtifactUsesSafeLeafLocallyAndRetainsRemoteIdentity() {
        let path = "evidence/baseline/go-overlay.json"
        let legacy = WorkspaceFile(name:path,source:.artifact(task:"task",team:"test",id:nil,version:nil))
        #expect(legacy.localName == "go-overlay.json")
        #expect(legacy.query["name"] == path)
        let versioned = WorkspaceFile(name:path,source:.artifact(task:"exec",team:"test",id:"artifact",version:"v"))
        #expect(versioned.localName == "go-overlay.json")
        #expect(versioned.query == ["team":"test","artifactId":"artifact","version":"v"])
        for bad in ["../x","./x","x//y","/x","x/","x/../y","x\\y","x/\0"] {
            #expect(WorkspaceFile(name:bad,source:legacy.source).localName == nil)
        }
        #expect(WorkspaceFile(name:path,source:.matrix("mxc://s/id")).localName == nil)
        #expect(WorkspaceFile(name:path,source:.personal(owner:"self",folder:[])).localName == nil)
    }

    @Test func eventsIncludeNodeHistoryWithStableOrderAndMissingBoundaryTimes() throws {
        let root = try JSONDecoder().decode([String:JSONValue].self, from: Data(#"{"created_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T00:01:00Z","history":[{"action":"execution_in_progress","to":"in_progress","ts":"2026-01-01T00:00:03Z"},{"action":"review_task","to":"completed","ts":"2026-01-01T00:01:00.123Z"}]}"#.utf8))
        let node = try JSONDecoder().decode([String:JSONValue].self, from: Data(#"{"history":[{"ts":1767225603000,"action":"assign_task","seq":1,"to":"assigned","actor":"leader"},{"ts":"2026-01-01T00:00:03Z","seq":2,"action":"amend: 说明","to":"assigned","from":"assigned"},{"ts":"missing","action":"review_task"},{"ts":0,"action":"create_task"}]}"#.utf8))
        let events = TaskEvent.timeline(root:root, nodes:["exec-1":node])
        #expect(events.map(\.label) == ["验收通过","开始执行","补充任务","已派发","任务创建"])
        #expect(events[2].note == "说明")
        #expect(events[3].actor == "leader")
        #expect(events.map(\.nodeID) == [nil,nil,"exec-1","exec-1",nil])
        #expect(Set(events.map(\.id)).count == events.count)
        #expect(TaskEvent.timeline(root:["history":.array([])],nodes:[:]).isEmpty)
        #expect(TaskEvent.timeline(root:["completed_at":.string("2026-01-01T00:01:00Z")],nodes:[:]).first?.label == "已完成")
    }

    @Test func cancellationReasonBelongsOnlyToCancelledEventAndPreservesEventNote() throws {
        let root = try JSONDecoder().decode([String:JSONValue].self, from: Data(#"{"cancel_reason":"验收结束","history":[{"ts":1000,"to":"in_progress"},{"ts":2000,"action":"cancel_task","to":"cancelled"}]}"#.utf8))
        let node = try JSONDecoder().decode([String:JSONValue].self, from: Data(#"{"cancel_reason":"节点原因","history":[{"ts":2000,"to":"cancelled","note":"节点事件说明"}]}"#.utf8))
        let events = TaskEvent.timeline(root:root,nodes:["exec":node])
        #expect(events.map(\.note) == ["验收结束","节点事件说明",nil])
    }

    @Test func dashboardAliasesKeepFailureAndRevisionDistinct() {
        #expect(TaskStage(status:"running") == .active)
        #expect(TaskStage(status:"waiting") == .pending)
        #expect(TaskStage(status:"success") == .completed)
        #expect(TaskStage(status:"error") == .blocked)
        #expect(TaskStage.label("failed") == "失败")
        #expect(TaskStage.label("submitted") == "待验收")
        #expect(TaskStage.label("revision") == "需修订")
        #expect(TaskStage.label("blocked") == "阻塞")
        #expect(TaskStage.label("unrecognized") == "未知状态")
    }

    @Test func nestedPathsAreRelativeToPersonalRoot() throws {
        let page = try JSONDecoder().decode(FilePage.self, from: Data(#"{"entries":[{"path":"files/目录/报告.md","size":2},{"path":"files/../x","size":1},{"path":"other/path","size":3}],"nextKey":"more"}"#.utf8))
        let files = page.entries.compactMap { $0.file(owner: "alice") }
        #expect(files.map(\.path) == [["humans","alice","files","目录","报告.md"]])
        #expect(page.nextKey == "more")
    }

    @Test func wideGraphKeepsParallelNodesInOrderAndJoinsAllBranches() {
        func node(_ id: String, _ parents: [String]) -> TaskNode {
            TaskNode(id:id,taskId:"exec-" + id,title:nil,assignedTo:nil,status:nil,spec:nil,dependsOn:parents)
        }
        let parallel = (0..<16).map { node("worker-\($0)",["exec-start"]) }
        let nodes = [node("finish",parallel.map(\.taskId))] + parallel + [node("start",[])]
        let layers = TaskNode.layers(nodes).map { $0.map(\.id) }
        #expect(layers == [["start"],parallel.map(\.id),["finish"]])
    }

    @Test func graphUsesExecutionIDAndHandlesUnavailableDependency() throws {
        let nodes = try JSONDecoder().decode([TaskNode].self, from: Data(#"[{"id":"dev","taskId":"e2","dependsOn":["e1"]},{"id":"plan","taskId":"e1"},{"id":"test","taskId":"e3","dependsOn":["e2","outside"]}]"#.utf8))
        #expect(TaskNode.layers(nodes).map { $0.map(\.taskId) } == [["e1"],["e2"],["e3"]])
    }

    @Test func projectOutputsPreferVersionedFileAndKeepSameNameFromAnotherNode() throws {
        let digest = String(repeating:"a",count:64)
        let json = """
        {"project_id":"p","team_id":"blue","status":"active","title":"测试",
         "nodes":[{"id":"t","name":"封装","status":"completed"}],
         "tasks_detail":[{"task_id":"t","result_path":"shared/tasks/t/artifacts/\(digest)",
           "deliverables":["shared/tasks/t/artifacts/\(digest)","shared/tasks/t/workspace/out.txt"]}]}
        """
        let task = try #require(JSONDecoder().decode(Workflow.self,from:Data(json.utf8)).boardTasks.first)
        #expect(task.projectFiles.map(\.name) == ["result.md","out.txt"])
        let raw = #"""
        [{"name":"result.md","artifactId":"result","version":"v","size":21},
         {"name":"request.txt","version":"input-v","kind":"input","size":24},
         {"name":"out.txt","version":"v","size":24},
         {"name":"out.txt","version":"w","size":42,"taskId":"exec"}]
        """#
        let outputs = try JSONDecoder().decode([Artifact].self,from:Data(raw.utf8))
        let all = task.outputFiles(outputs + outputs)
        #expect(all.count == 3)
        #expect(all.first?.query == ["team":"blue","artifactId":"result","version":"v"])
        #expect(all.last?.path == ["tasks","exec","files"])
        #expect(!all.contains { $0.name == "request.txt" })
        let child = try #require(outputs.first { $0.taskId == "exec" })
        #expect(task.outputFiles([child]).count == 3)
        let versioned = try JSONDecoder().decode([Artifact].self,from:Data("""
        [{"name":"result.md","version":"\(digest)"},{"name":"result.md","taskId":"other","version":"\(digest)"}]
        """.utf8))
        let marked = task.outputFiles(versioned,resultPath:"shared/tasks/t/artifacts/" + digest)
        #expect(marked.map(\.isResult) == [true,false,false])
    }

    @Test func artifactKeepsTeamAndVersionAndDoesNotTreatNameAsPath() {
        let file = WorkspaceFile(name: "结果.txt", source: .artifact(task: "e", team: "blue", id: "a", version: "f"))
        #expect(file.path == ["tasks","e","files"])
        #expect(file.query == ["team":"blue","artifactId":"a","version":"f"])
        #expect(WorkspaceFile.safeName("../secret") == false)
        #expect(WorkspaceFile.safeName("..") == false)
        #expect(WorkspaceFile.safeName("报告 1.pdf"))
    }

    @Test func nativeTaskLinkRequiresExactRoomAndUnambiguousActiveIndex() throws {
        let reply = "已受理「需求」，接下来在任务房间规划和执行。[查看任务](#workbench/tasks/t%231/collaboration?room=%21room%3Amatrix%3A18080)"
        let link = try #require(TaskLink(reply))
        let index = try JSONDecoder().decode(TaskIndex.self, from: Data(#"{"tasks":[{"task_id":"t#1","team_id":"blue","room_id":"room:!room:matrix:18080"},{"task_id":"t#1","team_id":"red","room_id":"!room:other"}]}"#.utf8))
        let tasks = TaskRecord.merge(index.tasks ?? [], workflow: [])
        #expect(link.resolve(in: tasks)?.teamID == "blue")
        #expect(link.resolve(in: Array(tasks.suffix(1))) == nil)
        #expect(link.resolve(in: tasks + tasks) == nil)
        #expect(TaskLink(reply.replacingOccurrences(of:"#workbench",with:"https://example.com/#workbench")) == nil)
        #expect(TaskLink(reply.replacingOccurrences(of:"%21room",with:"%2521room")) == nil)
    }
}
