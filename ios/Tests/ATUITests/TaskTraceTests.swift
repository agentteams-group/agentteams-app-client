import Foundation
import Testing
import ATCore
@testable import ATUI

struct TaskTraceTests {
    @Test func bindsResponseToTaskAndTeamAndPreservesGaps() throws {
        let data: JSONValue = .object(["team_id":.string("dev"),"task_id":.string("root"),
            "retrieval_complete":.bool(false),"traces":.array([]),"gaps":.array([.string("no_trace_for_task:node")])])
        let report = try TaskTraceReport(data,taskID:"root",teamID:"dev")
        #expect(report.entries.isEmpty && !report.complete)
        #expect(report.gaps == ["no_trace_for_task:node"])
        #expect(throws:APIError.self) { try TaskTraceReport(data,taskID:"other",teamID:"dev") }
        #expect(throws:APIError.self) { try TaskTraceReport(data,taskID:"root",teamID:"other") }
        #expect(throws:APIError.self) { try TaskTraceReport(.object([:]),taskID:"root",teamID:nil) }
    }

    @Test func projectScopeAndTraceDetailsKeepPartialUsageAndFailureEvidence() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"team_id":"dev","project_id":"p","task_id":"root","retrieval_complete":true,
         "traces":[{"trace":{"id":"t","userId":"","metadata":{"attributes":{"agentteams.worker.name":"developer"}}},
          "observations":[
           {"id":"a","type":"GENERATION","usageDetails":{"input":5},"usage":{"output":3}},
           {"id":"a","type":"GENERATION","usageDetails":{"total":300}},
           {"id":"b","type":"TOOL","usageDetails":{"total":999},"endTime":2000,
            "metadata":{"attributes":{"http.response.status_code":"503"}}},
           {"id":"c","type":"GENERATION","usage":{"output":4}},
           {"id":"d","type":"GENERATION","usageDetails":{"total":0}}]}]}
        """#.utf8))
        #expect(throws:APIError.self) { try TaskTraceReport(data,taskID:"root",teamID:"dev",projectID:"q") }
        let report = try TaskTraceReport(data,taskID:"root",teamID:"dev",projectID:"p")
        let entry = try #require(report.entries.first)
        #expect(entry.agent == "developer")
        #expect(entry.steps.map(\.tokens) == [8,nil,4,0])
        #expect(entry.steps[1].status == "失败")
        #expect(entry.steps[1].detail == "HTTP 503")
        #expect(report.tokens == 12)
        #expect(!report.usageComplete)
    }

    @Test func rejectsObservationFromAnotherTrace() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[{"trace":{"id":"a"},"observations":[{"id":"1","traceId":"b"}]}]}
        """#.utf8))
        #expect(throws:APIError.self) { try TaskTraceReport(data,taskID:"root",teamID:nil) }
    }

    @Test func ordersStepsDeduplicatesWithinTraceAndPreservesStructuredIO() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"team_id":"dev","task_id":"root","retrieval_complete":true,"gaps":[],"traces":[
          {"task_id":"node","correlation":"task_room","trace":{"id":"a","name":"run","metadata":{"agentteams.worker.name":"worker"}},
           "observations":[
            {"id":"2","traceId":"a","type":"TOOL","startTime":"2026-12-01T00:00:02Z","endTime":null},
            {"id":"1","traceId":"a","type":"GENERATION","model":"model","startTime":"2026-12-01T00:00:01.600Z",
             "endTime":"2026-12-01T00:00:02Z","level":"ERROR","statusMessage":"failed","input":{"q":42},"output":["long"]},
            {"id":"1","traceId":"a","type":"GENERATION"}]},
          {"trace":{"id":"b","userId":"other"},"observations":[{"id":"1","type":"TOOL","metadata":{"attributes":{"agentteams.outcome":"cancelled"}}}]}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:"dev")
        let entry = try #require(report.entries.first)
        #expect(entry.agent == "worker" && entry.task == "node" && entry.byRoom)
        #expect(entry.steps.map(\.id) == ["1","2"])
        #expect(entry.steps[0].milliseconds == 400)
        #expect(entry.steps[0].status == "失败" && entry.steps[0].detail == "failed")
        #expect(entry.steps[0].fields["input"] == .object(["q":.number(42)]))
        #expect(entry.steps[0].fields["output"] == .array([.string("long")]))
        #expect(entry.steps[1].milliseconds == nil && entry.steps[1].status == "未结束")
        #expect(report.entries.last?.steps.first?.status == "已取消")
    }
}
