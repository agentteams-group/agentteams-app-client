import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct ArtifactBrowserTests {
    @Test func allNodeOutputsKeepPlanOrderAndRetryOnlyUnavailableSources() throws {
        let task = BoardTask(id:"dev//main",taskID:"main",projectID:"",teamID:"dev",title:"Task",
                             projectTitle:"",status:"running",assignee:"",roomID:nil,summary:nil)
        let nodes = try JSONDecoder().decode([TaskNode].self,from:Data(#"""
        [{"id":"a","taskId":"exec-z","title":"相同标题","status":"completed"},
         {"id":"b","taskId":"exec-a","title":"相同标题","status":"pending"}]
        """#.utf8))
        let sources = NodeOutputSource.plan(task:task,nodes:nodes)
        #expect(sources.map(\.id) == ["main","exec-z","exec-a"])
        var catalog = NodeOutputCatalog()
        #expect(catalog.pending(sources,scope:"exec-a").map(\.id) == ["exec-a"])
        #expect(catalog.pending(sources,scope:"retired").isEmpty)
        catalog.results[sources[2]] = .success([])
        catalog.results[sources[1]] = .failure(APIError.http(403,""))
        #expect(catalog.pending(sources,scope:nil).map(\.id) == ["main","exec-z"])
        catalog.results[sources[0]] = .success([])
        #expect(catalog.pending(sources,scope:nil) == [sources[1]])
        let revised = try JSONDecoder().decode([TaskNode].self,from:Data(#"""
        [{"id":"b","taskId":"exec-a","status":"running"}]
        """#.utf8))
        #expect(catalog.pending(NodeOutputSource.plan(task:task,nodes:revised),scope:nil).map(\.id) == ["exec-a"])
        let root = try JSONDecoder().decode(TaskNode.self,from:Data(#"{"id":"root","taskId":"main"}"#.utf8))
        #expect(NodeOutputSource.plan(task:task,nodes:[root]+nodes).map(\.id) == ["main","exec-z","exec-a"])
    }

    @Test func dashboardKindsAndSpecificFormatsKeepDistinctFiles() {
        let samples: [(String,ArtifactKind)] = [
            ("photo.HEIC",.image),("chart.svg",.image),("report.pptx",.document),("index.HTML",.document),
            ("data.yml",.data),("results.SQL",.data),("main.swift",.code),("main.tsx",.code),("LICENSE",.other)]
        for (file,kind) in samples { #expect(ArtifactKind(file) == kind) }
        let html = ArtifactFilter.suffix("html")
        #expect(html.matches("index.HTML") && !html.matches("readme.md"))
        #expect(ArtifactFilter.category(.document).matches("readme.md"))
    }

    @Test func matchingFilenamesUseExactExecutionTitlesAndPreserveOwners() throws {
        let nodes = try JSONDecoder().decode([TaskNode].self,from:Data(#"""
        [{"id":"plan","taskId":"exec-1","title":"方案"},{"id":"exec-1","taskId":"exec-2","title":"复核"}]
        """#.utf8))
        let titles = ArtifactOrigins(nodes:nodes)
        func file(_ task: String) -> WorkspaceFile {
            WorkspaceFile(name:"notes.md",source:.artifact(task:task,team:"dev",id:"notes",version:"1"))
        }
        #expect(titles.title(file("exec-1")) == "方案")
        #expect(titles.title(file("exec-2")) == "复核")
        #expect(titles.title(file("plan")) == nil)
    }

    @Test func artifactLinksResolveOnlyTheCurrentScopedTaskAndExecution() throws {
        let nodes = try JSONDecoder().decode([TaskNode].self,from:Data(#"""
        [{"id":"step","taskId":"exec-A","title":"开发"},{"id":"exec-A","taskId":"exec-B","title":"开发"}]
        """#.utf8))
        func task(_ team: String, _ project: String) -> BoardTask {
            BoardTask(id:"\(team)/\(project)/root",taskID:"root",projectID:project,teamID:team,title:"相同任务",
                      projectTitle:"",status:"completed",assignee:"",roomID:nil,summary:nil)
        }
        let root = task("dev","p")
        let origins = ArtifactOrigins(nodes:nodes)
        func link(_ id: String, team: String = "dev") -> ArtifactTarget? {
            let file = WorkspaceFile(name:"result.md",source:.artifact(task:id,team:team,id:"report",version:"1"))
            return origins.target(file,in:root)
        }
        let parent = try #require(link("root"))
        #expect(parent.nodeID == nil)
        #expect(parent.boardID == root.id)
        let child = try #require(link("exec-A"))
        #expect(child.nodeID == "exec-A")
        #expect(child.node(in:nodes)?.id == "step")
        #expect(child.node(in:[nodes[1]]) == nil)
        #expect(child.node(in:[nodes[0],nodes[0]]) == nil)
        #expect(child.task(in:[task("other","p"),task("dev","q")]) == nil)
        #expect(child.task(in:[task("other","p"),root])?.id == root.id)
        #expect(link("exec-B")?.nodeID == "exec-B")
        #expect(link("step") == nil)
        #expect(link("exec-A",team:"other") == nil)
        #expect(link("missing") == nil)
        #expect(origins.target(WorkspaceFile(name:"result.md",source:.matrix("mxc://m/file")),in:root) == nil)
    }

    @Test func breadcrumbsAndTeamChangesKeepTypeAndOrder() {
        var selection = ArtifactSelection()
        selection.order = .name
        selection.format = .category(.data)
        selection.team = "dev"
        selection.project = "dev/p"
        selection.task = "dev/p/run"
        selection.task = nil
        #expect(selection.project == "dev/p")
        selection.task = "dev/p/run"
        selection.project = nil
        #expect(selection.task == nil)
        selection.project = "dev/p"
        selection.task = "dev/p/run"
        selection.team = "other"
        #expect(selection.project == nil && selection.task == nil)
        #expect(selection.order == .name && selection.format == .category(.data))
    }

    @Test func timeSortKeepsMissingDatesLastAndNameSortIsNatural() {
        let rows = [("page10.md",Date(timeIntervalSince1970:20)),("page2.md",Date(timeIntervalSince1970:10)),("page1.md",nil)]
        for (order,names) in [(TaskBoardFilter.Order.newest,["page10.md","page2.md","page1.md"]),
                              (.oldest,["page2.md","page10.md","page1.md"]),(.name,["page1.md","page2.md","page10.md"])] {
            let sorted = rows.sorted { order.before(($0.0,$0.1,$0.0),($1.0,$1.1,$1.0)) }
            #expect(sorted.map { $0.0 } == names)
        }
    }
}

@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_NODE_OUTPUTS"] == "1"))
func localNodeOutputScopes() async throws {
    let env = ProcessInfo.processInfo.environment
    let server = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:server,controller:server,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let records = try await api.tasks(s).tasks ?? []
        var directories = 0, count = 0, inputs = 0, multiple = 0
        for task in TaskRecord.merge(records,workflow:[]) {
            let snapshot = try await api.detail(TaskSnapshot.self,s,task:task).task
            try #require(snapshot.matches(task))
            guard let nodes = snapshot.nodes, !nodes.isEmpty else { continue }
            let sources = NodeOutputSource.plan(task:task,nodes:nodes)
            let results = await NodeOutputCatalog.load(sources,api:api,session:s,task:task)
            #expect(Set(sources.map(\.id)) == Set(nodes.map(\.taskId)).union([task.taskID]))
            var counts = [Int]()
            for source in sources {
                let files = try #require(results[source]).get()
                directories += 1
                let response: [String:JSONValue]
                do { response = try await api.detail([String:JSONValue].self,s,task:task,part:"files",node:source.id) }
                catch APIError.http(404,_) where source.status == "pending" {
                    #expect(files.isEmpty)
                    continue
                }
                #expect(response["taskId"]?.string == source.id)
                var expected = [WorkspaceFile]()
                if case .array(let items) = response["files"] {
                    for item in items {
                        let fields = try #require(item.object)
                        if fields["kind"]?.string == "input" { inputs += 1; continue }
                        let name = try #require(fields["name"]?.string)
                        let identity = WorkspaceFile.Source.artifact(task:source.id,team:task.teamID,
                                                                    id:fields["artifactId"]?.string,version:fields["version"]?.string)
                        expected.append(WorkspaceFile(name:name,source:identity))
                    }
                }
                #expect(files.map(\.source) == expected.map(\.source))
                #expect(files.map(\.name) == expected.map(\.name))
                if files.count > 1 { multiple += 1 }
                count += files.count
                counts.append(files.count)
            }
            if task.title.contains("#1854") { print("Observed #1854 counts=\(counts)") }
        }
        print("Observed directories=\(directories) outputs=\(count) inputs=\(inputs) multiple=\(multiple)")
        try #require(multiple > 0)
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}
