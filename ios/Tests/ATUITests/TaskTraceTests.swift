import Foundation
import Testing
import ATCore
@testable import ATUI

struct TaskTraceTests {
    @Test func countsAggregateToolsOnceAndDistinguishesMissingTelemetry() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[
          {"trace":{"id":"a","metadata":{"agentteams.tool_calls":7}},"observations":[{"id":"call","type":"TOOL"}]},
          {"trace":{"id":"b","metadata":{"attributes":{"agentteams.tool_calls":"3"}}}},
          {"trace":{"id":"c"}}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:nil)
        #expect(report.usage.tools == 10)
        #expect(TaskTraceReport.Usage([report.entries[2]]).toolCountText == "未上报")
    }

    @Test func traceTimelineOrdersParentsFirstAndSharesOneScaleWithinARun() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[
          {"trace":{"id":"a","metadata":{"agentteams.run.id":"r"}},"observations":[
            {"id":"child","parentObservationId":"parent","startTime":"2026-12-01T00:00:00Z","endTime":"2026-12-01T00:00:02Z"},
            {"id":"parent","startTime":"2026-12-01T00:00:00Z","endTime":"2026-12-01T00:00:06Z"},
            {"id":"nested","parentObservationId":"child","startTime":"2026-12-01T00:00:01Z","endTime":"2026-12-01T00:00:02Z"}]},
          {"trace":{"id":"b","metadata":{"agentteams.run.id":"r"}},"observations":[
            {"id":"child","parentObservationId":"parent","startTime":"2026-12-01T00:00:04Z","endTime":"2026-12-01T00:00:08Z"}]}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:nil)
        let run = try #require(report.agents.first?.runs.first)
        let steps = run.entries.flatMap(\.steps)
        #expect(steps.map(\.id) == ["parent","child","nested","child"])
        #expect(steps.map(\.depth) == [0,1,2,0])
        #expect(run.interval(for:steps[2]) == 0.125...0.25)
        #expect(run.interval(for:steps[3]) == 0.5...1)
    }

    @Test func traceTimelineGuardsCyclesAndDoesNotInventDurations() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[{"trace":{"id":"a"},"observations":[
          {"id":"a","parentObservationId":"b","startTime":"2026-12-01T00:00:00Z"},
          {"id":"b","parentObservationId":"a","startTime":"2026-12-01T00:00:01Z","endTime":"2026-12-01T00:00:00Z"},
          {"id":"c","parentObservationId":"c","endTime":"2026-12-01T00:00:04Z"}]}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:nil)
        let run = try #require(report.agents.first?.runs.first)
        let steps = try #require(run.entries.first?.steps)
        #expect(steps.map(\.depth) == [1,1,0])
        #expect(steps.allSatisfy { run.interval(for:$0) == nil })
    }

    @Test func traceRefreshKeepsThePreviousReportOnlyForConnectivityErrors() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[{"trace":{"id":"previous"}}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:nil)
        var state = TaskTraceLoad()
        state.begin()
        let request = try #require(state.request)
        state.begin()
        #expect(state.request == request)
        state.finish(.success(report),for:request)
        #expect(state.request == nil && state.error == nil)
        for code in [URLError.Code.notConnectedToInternet,.networkConnectionLost,.timedOut] {
            state.begin()
            #expect(state.report?.entries.first?.id == "previous")
            state.finish(.failure(URLError(code)),for:try #require(state.request))
            #expect(state.error?.contains("上次") == true)
            #expect(state.report?.entries.first?.id == "previous")
        }
        state.begin()
        let next = try TaskTraceReport(.object(["task_id":.string("root"),"traces":.array([])]),taskID:"root",teamID:nil)
        state.finish(.success(next),for:try #require(state.request))
        #expect(state.report?.entries.isEmpty == true && state.error == nil)
    }

    @Test func closingTraceRejectsLateResponsesAndAccessErrorsClearSensitiveData() throws {
        let report = try TaskTraceReport(.object(["task_id":.string("root"),"traces":.array([])]),taskID:"root",teamID:nil)
        var state = TaskTraceLoad()
        state.begin()
        let old = try #require(state.request)
        state = TaskTraceLoad()
        state.begin()
        let current = try #require(state.request)
        state.finish(.success(report),for:old)
        #expect(state.report == nil && state.request == current)
        state.finish(.failure(URLError(.timedOut)),for:current)
        #expect(state.error?.contains("上次") == false)
        for error in [APIError.http(401,""),.http(403,""),.http(404,""),.http(503,"cannot verify trace resource scope"),.invalidResponse] {
            state.begin()
            state.finish(.success(report),for:try #require(state.request))
            state.begin()
            state.finish(.failure(error),for:try #require(state.request))
            #expect(state.report == nil && state.error != nil)
            #expect(state.error?.contains("上次") == false)
        }
    }

    @Test func groupsOnlySameAgentAndRunAndCountsEachOverlappingStepOnce() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"team_id":"dev","task_id":"root","retrieval_complete":true,
         "tasks":[{"task_id":"root"},{"task_id":"node","title":"实现"}],
         "gaps":["no_trace_for_task:other","collection_completeness_not_proven:backend_snapshot_only"],
         "traces":[
          {"task_id":"root","correlation":"task_room","trace":{"id":"one","userId":"qa","timestamp":1000,
            "metadata":{"agentteams.run.id":"r"}},"observations":[
            {"id":"t","type":"TOOL","startTime":2000,"endTime":5000,"level":"ERROR"},
            {"id":"m","type":"GENERATION","usage":{"total":0},"startTime":2000,"endTime":4500}]},
          {"task_id":"node","trace":{"id":"two","userId":"dev","timestamp":3000,"metadata":{"agentteams.run.id":"r"}},
           "observations":[{"id":"m","type":"GENERATION","usageDetails":{"input":7,"total":20},"usage":{"input":8,"output":11},
            "startTime":3000,"endTime":7000},{"id":"m","type":"GENERATION","usage":{"total":900}},
            {"id":"t","type":"SPAN","metadata":{"attributes":{"gen_ai.operation.name":"execute_tool","http.response.status_code":500}}}]},
          {"task_id":"node","trace":{"id":"three","metadata":{"attributes":{"agentteams.worker.name":"dev","agentteams.run.id":"r"}}},
           "observations":[{"id":"m","type":"GENERATION","startTime":6000,"endTime":7500,"usage":{"output":2}}]},
          {"task_id":"node","trace":{"id":"four","userId":"dev"},"observations":[
            {"id":"u","type":"GENERATION","startTime":9000}]}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:"dev")
        #expect(report.durationMS == 8000)
        #expect(report.missingTasks == 1 && report.roomMatches == 1)
        #expect(report.agents.map(\.name) == ["dev","qa"])
        #expect(report.usage.calls == 4 && report.usage.reported == 3)
        #expect(report.usage.fullyReported == 2)
        #expect(report.usage.breakdown == "完整上报 2 次 · 部分上报 1 次 · 未上报 1 次")
        #expect(report.usage.tools == 2 && report.usage.failedTools == 2)
        #expect(report.tokens == 22 && !report.usageComplete)
        let dev = try #require(report.agents.first)
        #expect(dev.runs.count == 2 && dev.usage.tokens == 22)
        #expect(dev.usage.calls == 3 && dev.usage.reported == 2)
        #expect(dev.runs.first?.entries.map(\.id) == ["two","three"])
        #expect(dev.runs.first?.durationMS == 4500)
        #expect(dev.runs.first?.entries.first?.taskTitle == "实现")
        let step = try #require(dev.runs.first?.entries.first?.steps.first)
        #expect(step.inputTokens == 7 && step.outputTokens == 11)
        #expect(report.agents.last?.usage.tokens == 0)
        #expect(report.agents.last?.usage.complete == true)
    }

    @Test func missingTimesMissingUsageAndCancelledToolsStayDistinct() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[{"trace":{"id":"a"},"observations":[
            {"id":"c","type":"TOOL","level":"ERROR","metadata":{"agentteams.outcome":"cancelled"}},
            {"id":"m","type":"GENERATION","usage":{"input":-1,"total":2.5}},
            {"id":"c2","type":"TOOL","usage":{"total":999},"output":{"preview":"head","truncated":true}}]}]}
        """#.utf8))
        let report = try TaskTraceReport(data,taskID:"root",teamID:nil)
        #expect(report.durationMS == nil && report.tokens == nil)
        #expect(report.agents.first?.runs.first?.entries.count == 1)
        #expect(report.usage.calls == 1 && report.usage.reported == 0)
        #expect(report.usage.breakdown == "未上报 1 次")
        #expect(report.usage.tools == 2 && report.usage.failedTools == 0)
        #expect(report.entries.first?.steps.last?.fields["output"]?.isToolPreview == true)
    }

    @Test func doesNotMixOutsideTaskIDsOrMalformedStepsWithAnAuthorizedBundle() throws {
        for body in [
            #"{"task_id":"root","tasks":[{"task_id":"root"}],"traces":[{"task_id":"other","trace":{"id":"x"}}]}"#,
            #"{"task_id":"root","traces":[{"trace":{"id":"x"},"observations":{"unexpected":true}}]}"#
        ] {
            let data = try JSONDecoder().decode(JSONValue.self,from:Data(body.utf8))
            #expect(throws:APIError.self) { try TaskTraceReport(data,taskID:"root",teamID:nil) }
        }
    }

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

    @Test func distinguishesDisabledUnavailableAndFailedContentFromEmptyOutput() throws {
        let data = try JSONDecoder().decode(JSONValue.self,from:Data(#"""
        {"task_id":"root","traces":[{"trace":{"id":"x"},"observations":[
          {"id":"a","metadata":{"attributes":{"agentteams.telemetry.capture_content":"false"}}},
          {"id":"b","metadata":{"agentteams.telemetry.output.capture_error":"TypeError"},"input":"ok","output":null},
          {"id":"c","output":""}]}]}
        """#.utf8))
        let steps = try #require(TaskTraceReport(data,taskID:"root",teamID:nil).entries.first?.steps)
        #expect(steps[0].missingContent("input") == "内容采集已关闭")
        #expect(steps[1].missingContent("output") == "采集失败 · TypeError")
        #expect(steps[1].missingContent("input") == nil)
        #expect(steps[2].missingContent("input") == "未采集")
        #expect(steps[2].missingContent("output") == "空文本")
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
