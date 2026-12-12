import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct TaskProgressTests {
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
