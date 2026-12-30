import Foundation
import Testing
@testable import ATCore

@Test func discoverMissingWorkbenches() {
    #expect(TaskWorkbench.discover(hints:["创作 60 秒抒情慢歌风原创纯音乐"]) == [.music])
    #expect(TaskWorkbench.discover(hints:["修复登录崩溃","给短剧配乐","演示稿"]) == TaskWorkbench.allCases)
    #expect(TaskWorkbench.discover(hints:["annual report"],filenames:["demo.FLAC","diff.patch"]) == [.development,.music])
    #expect(TaskWorkbench.discover(hints:["总结本周工作"], filenames:["a.pdf","x.json"]).isEmpty)
    for file in ["x.kt","x.swift","x.vue","x.jsx","x.patch","x.sql"] {
        #expect(TaskWorkbench.discover(hints:[], filenames:[file]) == [.development])
    }
}

@Test func pauseAndResumeLimits() throws {
    let watch = try JSONDecoder().decode(TaskPersist.self,from:Data(#"{"mode":"follow_up","goal":"original","generation":"g1","state":"budget_reached","maxTokens":3000000000,"tokensUsed":3000000001}"#.utf8))
    #expect(watch.paused)
    #expect(TaskPersist.taskStatus("in_progress",watch:watch) == "paused")
    #expect(TaskPersist.taskStatus("completed",watch:watch) == "completed")
    func resume(_ value:Int64?) throws -> [String:JSONValue] {
        try TaskPersist.requestBody(mode:"follow_up",goal:"ignore",current:watch,deadline:nil,maxTokens:value)
    }
    #expect(throws:(any Error).self) { try resume(nil) }
    #expect(throws:(any Error).self) { try resume(3_000_000_001) }
    #expect(throws:(any Error).self) { try resume(Int64.max) }
    let body = try resume(3_000_000_002)
    #expect(body["generation"] == .string("g1"))
    #expect(body["goal"] == .string("original"))
    #expect(body["maxTokens"] == .number(3_000_000_002))
    let off = try TaskPersist.requestBody(mode:"off",goal:"",current:watch,deadline:Date(),maxTokens:1)
    #expect(off == ["mode":.string("off"),"goal":.string(""),"generation":.string("g1")])
}

@Test func resumeRequiresBothExpiredLimits() throws {
    let snapshot = #"{"mode":"follow_up","generation":"g","state":"expired","maxTokens":500,"tokensUsed":501}"#
    let watch = try JSONDecoder().decode(TaskPersist.self,from:Data(snapshot.utf8))
    #expect(watch.needsDeadline && watch.needsBudget)
    func resume(_ deadline:Date?, _ budget:Int64?) throws -> [String:JSONValue] {
        try TaskPersist.requestBody(mode:"follow_up",goal:"",current:watch,deadline:deadline,maxTokens:budget)
    }
    let future = Date().addingTimeInterval(3600)
    #expect(throws:(any Error).self) { try resume(future,nil) }
    #expect(throws:(any Error).self) { try resume(nil,502) }
    let body = try resume(future,502)
    #expect(body["maxTokens"] == .number(502))
}

@Test func expiredAndUnavailable() throws {
    let old = try JSONDecoder().decode(TaskPersist.self,from:Data(#"{"mode":"follow_up","generation":"g","state":"tracking","deadline":"2020-01-01T01:00:00.100Z"}"#.utf8))
    #expect(old.needsDeadline && old.paused)
    #expect(throws:(any Error).self) {
        try TaskPersist.requestBody(mode:"follow_up",goal:"",current:old,deadline:nil,maxTokens:nil)
    }
    let future = Date().addingTimeInterval(3600)
    let body = try TaskPersist.requestBody(mode:"follow_up",goal:"",current:old,deadline:future,maxTokens:nil)
    #expect(body["deadline"] == .string(future.ISO8601Format()))
    let usage = try JSONDecoder().decode(TaskPersist.self,from:Data(#"{"mode":"follow_up","generation":"g","state":"usage_unavailable"}"#.utf8))
    #expect(!usage.paused)
    #expect(usage.progress.contains("用量"))
}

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

@Test func legacySnapshotIsNeverBoundToAnExecutionRoom() throws {
    let data = Data(#"{"task_id":"legacy-a","main_task_id":"legacy-a","task_kind":"history","legacy_status":"active","status":"blocked","room_id":"!stale:s"}"#.utf8)
    let record = try JSONDecoder().decode(TaskRecord.self,from:data)
    #expect(record.legacy_status == "active")
    #expect(TaskRecord.merge([record],workflow:[]).isEmpty)
}
