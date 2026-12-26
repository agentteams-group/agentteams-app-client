import Foundation
import Testing
@testable import ATCore

@Test func explicitTaskWorkbenches() throws {
    let data = Data(#"{"task":{"id":"main","workbenches":["development","music","ppt","video","ppt","future"]}}"#.utf8)
    let task = try JSONDecoder().decode(TaskSnapshot.self, from:data).task
    #expect(TaskWorkbench.selected(task.workbenches ?? []) == [.development,.ppt,.video,.music])
    #expect(TaskWorkbench.selected([]).isEmpty)
    let secret = try JSONDecoder().decode(Artifact.self, from:Data(#"{"name":"private.mp3","sensitive":true}"#.utf8))
    #expect(!TaskWorkbench.music.accepts(secret.file(task:"main",team:nil)))
    #expect(!TaskWorkbench.development.accepts(WorkspaceFile(name:"report.md", source:.matrix("id"))))
    for (kind, name) in [(TaskWorkbench.development,"src/app.tsx"), (.ppt,"v2.PPTX"), (.video,"a.mov"), (.music,"audio.mix.FLAC")] {
        let file = WorkspaceFile(name:name, source:.artifact(task:"main",team:nil,id:nil,version:nil))
        #expect(TaskWorkbench.allCases.filter { $0.accepts(file) } == [kind])
    }
}
