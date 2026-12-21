import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct TaskProgressTests {
    @Test func stepNumbersFollowDependenciesAcrossStatusChanges() throws {
        func order(_ text: String) throws -> TaskStepOrder {
            let nodes = try JSONDecoder().decode([TaskNode].self,from:Data(text.utf8))
            return TaskStepOrder(layers:TaskNode.layers(nodes))
        }
        let shuffled = #"""
        [
          {"id":"deliver","taskId":"d","dependsOn":["a","b"],"status":"pending"},
          {"id":"scene","taskId":"a","dependsOn":["start"],"status":"running"},
          {"id":"audio","taskId":"b","dependsOn":["start"],"status":"blocked"},
          {"id":"plan","taskId":"start","status":"completed"}
        ]
        """#
        let steps = try order(shuffled)
        #expect(steps.hasParallel)
        #expect(steps.rows.map(\.id) == ["plan","scene","audio","deliver"])
        #expect(steps.rows.map(\.number) == [1,2,2,3])
        let changed = try order(shuffled.replacingOccurrences(of:"blocked",with:"completed"))
        #expect(changed.rows.map(\.id) == steps.rows.map(\.id))
        #expect(changed.rows.map(\.number) == steps.rows.map(\.number))
        let missing = try order(shuffled.replacingOccurrences(of:#"["a","b"]"#,with:#"["a","missing"]"#))
        #expect(!missing.hasParallel && missing.rows.count == 4)
        let cycle = try order(#"[{"id":"x","taskId":"x"},{"id":"a","taskId":"a","dependsOn":["b"]},{"id":"b","taskId":"b","dependsOn":["a"]}]"#)
        #expect(!cycle.hasParallel && cycle.rows.map(\.number) == [1,2,3])
        let plain = try order(#"[{"id":"b","taskId":"b"},{"id":"a","taskId":"a"}]"#)
        #expect(!plain.hasParallel && plain.rows.map(\.id) == ["b","a"])
    }

    @Test func creationRequiresANewRootInTheOpenSourceConversation() throws {
        var shelf = ConversationTasks()
        var activity = TaskActivity(enteredAt:Date(timeIntervalSince1970:100))
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
        [
          {"task_id":"old","main_task_id":"old","source_room_id":"!chat:s","created_at":99000},
          {"task_id":"a","title":"制作演示文稿","main_task_id":"a","source_room_id":"room:!chat:s","room_id":"!work:s","created_at":101000},
          {"task_id":"x","task_kind":"execution","main_task_id":"a","source_room_id":"!chat:s","created_at":102000},
          {"task_id":"b","main_task_id":"b","source_room_id":"!other:s","created_at":103000},
          {"task_id":"c","main_task_id":"c","source_room_id":"!chat:s","created_at":104000}
        ]
        """#.utf8))
        func refresh(_ rows:[TaskRecord], complete:Bool = true) -> [String] {
            shelf.update(tasks:TaskRecord.merge(rows,workflow:[]),records:rows,workflows:[],archived:[],complete:complete)
            return activity.receive(shelf.creations["!chat:s"] ?? []).map(\.title)
        }
        #expect(refresh([records[0]]).isEmpty)
        #expect(refresh(records,complete:false).isEmpty)
        #expect(refresh(Array(records.dropLast())) == ["制作演示文稿"])
        #expect(shelf.creations["!work:s"] == nil)
        #expect(refresh(records) == ["c"])
        #expect(refresh([]).isEmpty)
        #expect(refresh(records.reversed()).isEmpty)
    }

    @Test func onlySourceConversationGetsNewTaskAndNodeUpdates() throws {
        func records(_ status: String) throws -> [TaskRecord] {
            try JSONDecoder().decode([TaskRecord].self,from:Data("""
            [
              {"task_id":"a","team_id":"dev","main_task_id":"a","source_room_id":"room:!chat:s","room_id":"!work:s","status":"running"},
              {"task_id":"x","team_id":"dev","task_kind":"execution","main_task_id":"a","status":"\(status)"},
              {"task_id":"a","team_id":"other","main_task_id":"a","source_room_id":"!other:s","status":"completed"},
              {"task_id":"b","team_id":"dev","main_task_id":"b","room_id":"!chat:s"}
            ]
            """.utf8))
        }
        let first = try records("assigned")
        let tasks = TaskRecord.merge(first,workflow:[])
        var shelf = ConversationTasks()
        func update(_ rows: [TaskRecord], archived: Set<String> = []) {
            shelf.update(tasks:TaskRecord.merge(rows,workflow:[]),records:rows,workflows:[],archived:archived,complete:true)
        }
        update(first)
        #expect(shelf.list("!chat:s",in:tasks).map(\.id) == ["dev//a"])
        #expect(shelf.list("!other:s",in:tasks).map(\.id) == ["other//a"])
        #expect(shelf.list("!work:s",in:tasks).isEmpty)
        update(first.reversed())
        #expect(shelf.unread.isEmpty)
        shelf.update(tasks:[],records:[],workflows:[],archived:[],complete:false)
        update(first)
        #expect(shelf.unread.isEmpty)
        update(try records("completed"))
        #expect(shelf.unread == ["!chat:s"])
        shelf.read("!chat:s")
        update(try records("completed"))
        #expect(shelf.unread.isEmpty)
        update(first,archived:["!work:s"])
        #expect(shelf.list("!chat:s",in:tasks).isEmpty)
        #expect(shelf.unread.isEmpty)
        var fresh = ConversationTasks()
        fresh.update(tasks:[],records:[],workflows:[],archived:[],complete:true)
        fresh.update(tasks:tasks,records:first,workflows:[],archived:[],complete:true)
        fresh.read("!other:s")
        #expect(fresh.unread == ["!chat:s"])
    }

    @Test func workflowSourcesIncludeOnlyMatrixRoutesAndMatchingDetails() throws {
        let workflow = try JSONDecoder().decode(Workflow.self,from:Data(#"""
        {"project_id":"p","title":"P","status":"active","source_room_id":"!origin:s",
         "reply_route":{"channel":"matrix","target_session":"room:!route:s"},
         "nodes":[{"id":"a","name":"A","status":"completed"},{"id":"b","name":"B","status":"active"}],
         "tasks_detail":[{"task_id":"a","source_room_id":"!a:s"},{"task_id":"b","project_id":"other","source_room_id":"!a:s"}]}
        """#.utf8))
        var shelf = ConversationTasks()
        let tasks = workflow.boardTasks
        shelf.update(tasks:tasks,records:[],workflows:[workflow],archived:[],complete:true)
        #expect(shelf.list("!origin:s",in:tasks).map(\.taskID) == ["b","a"])
        #expect(shelf.list("!route:s",in:tasks).count == 2)
        #expect(shelf.list("!a:s",in:tasks).map(\.taskID) == ["a"])
        // A reused workflow cannot revive an old source supplied only by the index.
        let index = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
        [{"task_id":"a","main_task_id":"a","project_id":"p","source_room_id":"!index:s"}]
        """#.utf8))
        shelf.update(tasks:tasks,records:index,workflows:[workflow],archived:[],complete:true)
        #expect(shelf.list("!index:s",in:tasks).count == 1)
        #expect(shelf.unread == ["!index:s"])
        shelf.update(tasks:tasks,records:[],workflows:[],archived:[],complete:false,cachedWorkflowIDs:["/p/a"])
        #expect(shelf.list("!index:s",in:tasks).isEmpty)
        #expect(shelf.unread.isEmpty)
        #expect(shelf.list("!origin:s",in:tasks).map(\.taskID) == ["a"])
        shelf.update(tasks:tasks,records:[],workflows:[],archived:[],complete:false)
        #expect(shelf.list("!origin:s",in:tasks).isEmpty)
    }

    @Test func unrelatedRemainingTaskDoesNotKeepAnArchivedTasksBadge() throws {
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
        [{"task_id":"a","main_task_id":"a","source_room_id":"!chat:s","room_id":"!a:s"},
         {"task_id":"b","main_task_id":"b","source_room_id":"!chat:s","room_id":"!b:s"}]
        """#.utf8))
        var shelf = ConversationTasks()
        let tasks = TaskRecord.merge(records,workflow:[])
        shelf.update(tasks:[tasks[0]],records:[records[0]],workflows:[],archived:[],complete:true)
        shelf.update(tasks:tasks,records:records,workflows:[],archived:[],complete:true)
        #expect(shelf.unread == ["!chat:s"])
        shelf.update(tasks:tasks,records:records,workflows:[],archived:["!b:s"],complete:true)
        #expect(shelf.unread.isEmpty)
        #expect(shelf.list("!chat:s",in:tasks).map(\.taskID) == ["a"])
    }

    @Test func countsOnlyTheSameTeamProjectAndExecutionParent() throws {
        let data = Data(#"""
        [
          {"task_id":"root","team_id":"dev","task_kind":"main","main_task_id":"root","status":"in_progress"},
          {"task_id":"b","team_id":"dev","task_kind":"execution","main_task_id":"root","status":"blocked","title":"核对输入"},
          {"task_id":"c","team_id":"dev","task_kind":"execution","main_task_id":"root","status":"completed"},
          {"task_id":"b","team_id":"else","task_kind":"execution","main_task_id":"root","status":"completed"},
          {"task_id":"b","team_id":"dev","project_id":"other","task_kind":"execution","main_task_id":"root","status":"completed"},
          {"task_id":"d","team_id":"dev","task_kind":"execution","main_task_id":"another","status":"completed"}
        ]
        """#.utf8)
        let tasks = try JSONDecoder().decode([TaskRecord].self,from:data)
        let task = try #require(TaskRecord.merge(tasks,workflow:[]).first)
        let progress = try #require(TaskProgress.index(tasks,complete:true)[task.id])
        #expect(progress.total == 2 && progress.completed == 1)
        #expect(progress.step(parent:task.status) == "阻塞 · 核对输入")
        #expect(progress.step(parent:"cancelled") == nil)
        #expect(TaskProgress.index(tasks,complete:false).isEmpty)
    }

    @Test(arguments:["revision","submitted","failed","in_progress","assigned"])
    func keepsCurrentNodeStatusDistinct(_ status: String) throws {
        let data = Data("""
        [{"id":"a","taskId":"a","status":"completed"},{"id":"b","taskId":"b","status":"\(status)","title":"检查"}]
        """.utf8)
        let nodes = try JSONDecoder().decode([TaskNode].self,from:data)
        let progress = TaskProgress(nodes:nodes)
        #expect(progress.completed == 1 && progress.total == 2)
        #expect(progress.currentNodeID == "b")
        #expect(progress.step(parent:"in_progress") == TaskStage.label(status) + " · 检查")
        #expect(progress.step(parent:"completed") == nil)
    }

    @Test func noInventedCompletionOrDenominator() throws {
        let nodes = try JSONDecoder().decode([TaskNode].self,from:Data(#"[{"id":"a","taskId":"a","status":"done"}]"#.utf8))
        #expect(TaskProgress(nodes:nodes).step(parent:"in_progress") == "等待负责人验收")
        #expect(TaskProgress(nodes:[]).step(parent:"in_progress") == nil)
    }
}

// Compare the board index with independent Controller detail responses. No task writes.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_TASK_PROGRESS"] == "1"))
func localTaskProgress() async throws {
    let env = ProcessInfo.processInfo.environment
    let server = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:server,controller:server,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let index = try await api.tasks(session)
        try #require(index.complete == true)
        let records = try #require(index.tasks)
        let summaries = TaskProgress.index(records,complete:true)
        let projects = try await api.projects(session).projects ?? []
        let rows = TaskRecord.merge(records,workflow:[])
        var filter = TaskBoardFilter()
        filter.byProject = true
        let board = TaskBoardListing(filter:filter,tasks:rows,records:records,projects:projects,rooms:[:],archived:[])
        #expect(board.groups.flatMap(\.rows).count == rows.count)
        for group in board.groups {
            #expect(group.rows.allSatisfy { ($0.teamID ?? "") + "/" + $0.projectID == group.id })
        }
        print("Controller projects: \(projects.count), board groups including standalone tasks: \(board.groups.count)")
        var checked = 0
        for task in rows {
            guard let parent = records.first(where: {
                $0.task_id == task.taskID && $0.team_id == task.teamID && ($0.project_id ?? "") == task.projectID
            }), parent.task_kind == "main" else { continue }
            let detail = try await api.detail(TaskSnapshot.self,session,task:task).task
            #expect(detail.id == task.taskID)
            let nodes = detail.nodes ?? []
            if nodes.isEmpty {
                #expect(summaries[task.id] == nil)
            } else {
                let summary = try #require(summaries[task.id])
                #expect(summary.total == nodes.count)
                #expect(summary.completed == nodes.filter { $0.status == "completed" }.count)
                checked += 1
            }
        }
        print("Compared board and detail node counts for \(checked) main tasks")
        try #require(checked > 0)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}
