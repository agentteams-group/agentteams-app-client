import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct ArtifactBrowserTests {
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
