import Testing
import Foundation
@testable import ATCore

struct WorkspaceTests {
    @Test func nestedPathsAreRelativeToPersonalRoot() throws {
        let page = try JSONDecoder().decode(FilePage.self, from: Data(#"{"entries":[{"path":"files/目录/报告.md","size":2},{"path":"files/../x","size":1},{"path":"other/path","size":3}],"nextKey":"more"}"#.utf8))
        let files = page.entries.compactMap { $0.file(owner: "alice") }
        #expect(files.map(\.path) == [["humans","alice","files","目录","报告.md"]])
        #expect(page.nextKey == "more")
    }

    @Test func graphUsesExecutionIDAndHandlesUnavailableDependency() throws {
        let nodes = try JSONDecoder().decode([TaskNode].self, from: Data(#"[{"id":"dev","taskId":"e2","dependsOn":["e1"]},{"id":"plan","taskId":"e1"},{"id":"test","taskId":"e3","dependsOn":["e2","outside"]}]"#.utf8))
        #expect(TaskNode.layers(nodes).map { $0.map(\.taskId) } == [["e1"],["e2"],["e3"]])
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
