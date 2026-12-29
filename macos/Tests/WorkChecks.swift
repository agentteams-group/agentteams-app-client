import ATCore
import Foundation

func checkProjects() throws {
    for level in 1...3 {
        let profile = try JSONDecoder().decode(Profile.self,from:Data("{\"name\":\"sample\",\"permissionLevel\":\(level)}".utf8))
        precondition(profile.isControllerAdmin == (level == 1))
    }
    var updates = RoomTaskUpdates()
    let progressRoot:Object = ["team_id":.string("support"),"task_id":.string("A"),"source_room_id":.string("room:!source:s"),
                       "reply_route":.object(["channel":.string("matrix"),"target_session":.string("!other:s")])]
    var child:Object = ["team_id":.string("support"),"task_id":.string("B"),"parent_task_id":.string("A"),"status":.string("running")]
    updates.refresh([progressRoot,child].map(WorkItemRecord.init))
    precondition(updates.pending.isEmpty)
    child["status"] = .string("completed")
    updates.refresh([progressRoot,child].map(WorkItemRecord.init))
    updates.pending["!source:s"] = nil
    precondition(Set(updates.pending.keys) == ["!other:s"])
    updates.refresh([])
    precondition(updates.pending.isEmpty)
    print("PASS · per-room progress baseline, scoped acknowledgement and access removal")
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
    let start = CGPoint(x:120,y:90)
    let drag = CGSize(width:35,height:-20)
    precondition(mapDragOrigin(start,delta:drag,flipped:true) == CGPoint(x:85,y:70))
    precondition(mapDragOrigin(start,delta:drag,flipped:false) == CGPoint(x:85,y:110))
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
    precondition(Set(selection.boardItems(nodes).map(\.id)) == [root.id,nodes.last!.id])
    selection.query = "missing"
    precondition(selection.boardItems(nodes).isEmpty)
    selection.query = "b"
    precondition(selection.boardItems(nodes).map(\.id) == [root.id])
    selection.query = ""
    selection.filterProject("other/")
    precondition(selection.boardItems(nodes).map(\.id) == [nodes.last!.id] && selection.boardTop == nil)
    selection.filterProject("support/")
    precondition(selection.boardItems(nodes).map(\.id) == [root.id])
    var assigned = nodes[2].raw
    assigned["status"] = .string("assigned")
    precondition(BoardStage(WorkItemRecord(assigned)) == .assigned && BoardStage(nodes[3]) == .review)
    selection.archive = true
    precondition(selection.boardItems(nodes).count == nodes.count - 1)
    precondition(WorkItemRecord.duration(start:"2026-12-12T08:30:00Z",end:"2026-12-12T09:32:13.456Z") == "1 小时 2 分 13 秒")
    precondition(WorkItemRecord.duration(start:"invalid",end:"invalid") == nil)
    print("PASS · dependency ranks and edges, cyclic and missing inputs, project selection and duration")
}

func checkFiles() async throws {
    let personal = WorkFile.Source.personal("me")
    let docs = [
        WorkFile(source:personal,path:"目录/设计/示例.json",size:50,date:"2026-11-21T13:13:00Z"),
        WorkFile(source:personal,path:"目录/说明.md",size:100,date:"2026-11-21T13:11:00Z"),
        WorkFile(source:personal,path:"目录2/图片.png",size:30),
        WorkFile(source:personal,path:"入口.swift",size:20),
        WorkFile(source:personal,path:"目录/设计/示例.json",size:50)
    ]
    var location = FileLocation()
    precondition(location.rows(docs).filter(\.file.directory).count == 2)
    location.layout = "树形"
    location.toggle("目录/")
    let opened = location.rows(docs)
    precondition(opened.count == 5 && opened.filter { $0.depth == 1 }.count == 2)
    location.toggle("目录/设计/")
    precondition(location.rows(docs).filter { $0.depth == 2 }.count == 1)
    location.toggle("目录/")
    precondition(location.rows(docs).allSatisfy { $0.depth == 0 })
    location.search = "设计/示例"
    precondition(location.rows(docs).map(\.file.name) == ["示例.json"])
    location.enter("目录/")
    location.category = "文档"
    precondition(location.rows(docs).map(\.file.name) == ["说明.md"])
    location.switchTeam("blue")
    precondition(location.prefix.isEmpty && location.category.isEmpty && location.search.isEmpty)
    location.enter("shared/")
    location.switchTeam("")
    precondition(location.prefix == "目录/")
    location.switchTeam("blue")
    precondition(location.prefix == "shared/")
    let team = WorkFile.Source.team("blue")
    let items = [WorkFile(source:team,path:"shared/a/",size:0,directory:true),WorkFile(source:team,path:"shared/b.md",size:1)]
    precondition(location.rows(items).count == 2)
    precondition(location.rows(items + docs).count == 2)
    let alpha = WorkItemRecord(["task_id":.string("task"),"team_id":.string("alpha"),"project_id":.string("p")])
    let beta = WorkItemRecord(["task_id":.string("task"),"team_id":.string("beta"),"project_id":.string("p")])
    let outputs = [alpha,beta].map { WorkFile(source:.task($0,[:]),path:"results/r.md",size:13) }
    var library = FileLocation()
    precondition(library.buckets(outputs).count == 2)
    library.project = alpha.group
    precondition(library.buckets(outputs).map(\.id) == [alpha.id])
    library.task = alpha.id
    precondition(library.results(outputs).map(\.id) == [outputs.first!.id])
    library.category = "代码"
    precondition(library.results(outputs).isEmpty)
    library.switchTeam("beta")
    precondition(library.project.isEmpty && library.task.isEmpty && library.results(outputs).count == 1)
    print("PASS · nested and collapsed directories, scoped search, file categories, project and team isolation")
    let server = try ServerAddress("https://example.invalid/at")
    let account = AccountSession(matrix:server,controller:server,accessToken:"token",userID:"@me:s")
    let login = LoginSession(account:account)
    let teamRequest = try items[1].request(login)
    precondition(teamRequest.url?.path.hasSuffix("/api/v1/collaboration-files") == true)
    let query = URLComponents(url:teamRequest.url!,resolvingAgainstBaseURL:false)!.queryItems!
    precondition(query.contains(URLQueryItem(name:"team",value:"blue")) && query.contains(URLQueryItem(name:"key",value:"shared/b.md")))
    precondition(teamRequest.value(forHTTPHeaderField:"Cookie") == nil && teamRequest.value(forHTTPHeaderField:"Authorization") == "Bearer token")
    let rootCopy = try docs[0].copyTarget(owner:"me",team:"blue",prefix:"unique")
    let create = try rootCopy.rootCopyRequest(login)
    precondition(create.httpMethod == "PUT" && create.url?.path == "/at/api/v1/teams/blue/shared-files/unique-示例.json")
    precondition(create.value(forHTTPHeaderField:"If-None-Match") == "*" && create.value(forHTTPHeaderField:"Authorization") == "Bearer token")
    precondition((try? items[1].rootCopyRequest(login)) == nil)
    let directRequest = try docs[0].request(login)
    precondition(directRequest.value(forHTTPHeaderField:"Authorization") == "Bearer token" && directRequest.value(forHTTPHeaderField:"Cookie") == nil)
    precondition((try? WorkFile(source:team,path:"../other",size:10).request(login)) == nil)
    precondition((try? WorkFile(source:.personal("other"),path:"../other",size:10).request(login)) == nil)
    let copy = try docs[0].copyTarget(owner:"me",team:"",prefix:"abc123")
    precondition(copy.name == "abc123-示例.json" && copy.id == "personal/me/abc123-示例.json")
    let photo = WorkFile(source:.media("mxc://s/r"),path:"截图.png",size:12)
    let ticket = UUID().uuidString
    let clip = WorkFile(source:.media("mxc://s/clip"),path:"窗光.mp4",size:4,videoMessage:true)
    let cached = FileManager.default.temporaryDirectory.appendingPathComponent(ticket + ".mp4")
    let bytes = Data([0,1,2,3])
    try bytes.write(to:cached)
    defer { try? FileManager.default.removeItem(at:cached) }
    let shared = try await SharedVideo(file:clip,login:login,source:cached).original()
    let privateClip = try clip.copyTarget(owner:"me",team:"",prefix:ticket)
    let teamClip = try clip.copyTarget(owner:"me",team:"blue",prefix:ticket)
    precondition(shared == bytes && privateClip.displayName == clip.name && teamClip.path == "聊天附件/窗光.mp4")
    print("PASS · chat video sharing uses original bytes and preserves filenames in personal and team files")
    let personalCopy = try photo.copyTarget(owner:"me",team:"",prefix:ticket)
    precondition(personalCopy.path == "聊天附件/\(ticket)-截图.png" && personalCopy.displayName == "截图.png")
    let taskCopy = try outputs[0].copyTarget(owner:"me",team:"blue",prefix:ticket)
    precondition(taskCopy.path == "任务文件/r.md")
    let key = "任务文件/\(ticket)-r.md"
    let saved = try taskCopy.confirmCopy(["key":.string(key)],count:13)
    precondition(saved.path == key && saved.displayName == "r.md")
    for wrong in ["任务文件/../r.md","聊天附件/\(ticket)-r.md","任务文件/","任务文件/x-r.md","任务文件/\(ticket)-other.md"] {
        precondition((try? taskCopy.confirmCopy(["key":.string(wrong)],count:13)) == nil)
    }
    for invalid:Object in [[:],["path":.string("files/other"),"size":.number(12)],
        ["path":.string("files/" + personalCopy.path),"size":.number(7)]] {
        precondition((try? personalCopy.confirmCopy(invalid,count:12)) == nil)
    }
    print("PASS · shared workspace access, saved file directories, generated keys and receipt validation")
    precondition(WorkFile(source:personal,path:"a/b.pdf",size:10).origin.contains("a/b.pdf"))
    precondition(WorkFile(source:personal,path:"big",size:40_000_000).tooLargeToPreview)
    print("PASS · scoped file requests, session separation, copy names and preview limits")
}
