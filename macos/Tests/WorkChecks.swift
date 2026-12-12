import ATCore
import Foundation

func checkProjects() throws {
    for level in 1...3 {
        let profile = try JSONDecoder().decode(Profile.self,from:Data("{\"name\":\"sample\",\"permissionLevel\":\(level)}".utf8))
        precondition(profile.isControllerAdmin == (level == 1))
    }
    let project: Object = ["team_id":.string("support"),"project_id":.string("p"),"title":.string("项目"),"status":.string("active")]
    let response = #"""
    {"team_id":"support","project_id":"p","source_room_id":"room:!source:s",
     "nodes":[{"id":"a","name":"起草","status":"completed"},{"id":"b","name":"核对","status":"in-progress"}],
     "edges":[{"source":"a","target":"b"}],
     "tasks_detail":[{"task_id":"a","status":"submitted","room_id":"room:!execute:s"},
                     {"task_id":"b","status":"submitted","result_path":"reports/result.md",
                      "deliverables":["reports/result.md","reports/summary.json"]}]}
    """#
    let workflow = try JSONDecoder().decode(Object.self,from:Data(response.utf8))
    let tasks = try ProjectTasks.parse(project,workflow:workflow)
    let items = tasks.map(WorkItemRecord.init)
    let a = items.first { $0.key == "a" }!, b = items.first { $0.key == "b" }!
    precondition(a.stage == "已完成" && a.room == "!execute:s" && a.sourceRoom == "!source:s")
    precondition(b.stage == "待验收" && b.dependencies == ["a"] && b.parent == "p")
    precondition(items.count == 3 && items.contains(where:\.projectSummary))
    precondition(b.projectFiles.map(\.name) == ["result.md","summary.json"])
    precondition(b.path == ["projects","p","tasks","b"] && b.query["team"] == "support")
    let foreign = project.merging(["team_id":JSONValue.string("other")]) { _,new in new }
    precondition((try? ProjectTasks.parse(foreign,workflow:workflow)) == nil)
    let extra = try ProjectTasks.parse(foreign,workflow:workflow.merging(["team_id":.string("other")]) { _,new in new })
    let index = [a.raw.merging(["title":.string("索引标题"),"task_kind":.string("main")]) { _,new in new }]
    let all = ProjectTasks.merge(index:index,workflows:tasks + extra).map(WorkItemRecord.init)
    precondition(all.filter { $0.key == "a" }.count == 2 && all.first(where:{ $0.id == a.id })?.title == "索引标题")
    precondition(all.filter(\.projectSummary).count == 1 && all.filter(\.projectSummary).first?.team == "other")
    print("PASS · Controller permission scale, project scope, task index precedence, workflow edges and result files")
    func task(_ key:String,_ deps:[String] = [],team:String = "support",status:String = "pending") -> WorkItemRecord {
        WorkItemRecord(["task_id":.string(key),"parent_task_id":.string("root"),"team_id":.string(team),
            "status":.string(status),"depends_on":.array(deps.map(JSONValue.string))])
    }
    let root = WorkItemRecord(["task_id":.string("root"),"team_id":.string("support"),"task_kind":.string("main")])
    let nodes = [root,task("a",status:"completed"),task("b",["a","a"]),task("c",["a"],status:"submitted"),
                 task("d",["b","c"]),task("e",["missing"]),task("a",team:"other")]
    let graph = TaskGraph(root,records:nodes)
    precondition(graph.nodes.count == 5 && graph.edges.count == 4)
    precondition(graph.columns.map { $0.map(\.key) } == [["a","e"],["b","c"],["d"]])
    precondition(graph.upstream(of:nodes[4]).map(\.key) == ["b","c"])
    precondition(graph.downstream(of:nodes[1]).map(\.key) == ["b","c"])
    precondition(graph.unresolved == ["missing"] && graph.cyclic.isEmpty)
    let loop = TaskGraph(root,records:[root,task("y",["z"]),task("z",["y"]),task("x")])
    precondition(loop.cyclic == ["y","z"] && loop.columns.flatMap { $0 }.count == 3)
    let single = TaskGraph(root,records:[root])
    precondition(single.nodes.map(\.id) == [root.id] && single.edges.isEmpty)
    let scoped = TaskGraph(b,records:all)
    precondition(scoped.nodes.allSatisfy { $0.team == "support" })
    var selection = WorkSelection()
    selection.select(nodes[1])
    selection.graphNode = nodes[2].id
    selection.select(nodes[2])
    precondition(selection.graphNode == nil && selection.tab == "概要")
    selection.switchProject("other/",records:nodes)
    selection.select(nodes.last!)
    selection.switchProject("support/",records:nodes)
    precondition(selection.task == nodes[2].id)
    precondition(WorkItemRecord.duration(start:"2026-12-12T08:30:00Z",end:"2026-12-12T09:32:13.456Z") == "1 小时 2 分 13 秒")
    precondition(WorkItemRecord.duration(start:"invalid",end:"invalid") == nil)
    print("PASS · dependency ranks and edges, cyclic and missing inputs, project selection and duration")
}
