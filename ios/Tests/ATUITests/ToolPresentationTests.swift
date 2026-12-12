import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct ToolPresentationTests {
    @Test func toolKindUsesOperationNotSubstring() {
        let expected = ["list-directory":"列出目录","read_file":"读取文件","Write":"写入文件",
                        "apply_patch":"应用补丁","WebSearch":"网页搜索","execute_command":"运行命令",
                        "teamharness.task":"调用任务工具","thread_pool":"thread_pool","task":"派发任务"]
        for (name,label) in expected { #expect(toolAction(["tool_name":.string(name)]).0 == label) }
        #expect(toolAction(["tool_name":.string("github-agentteams-team.issue_read")]).1 == "network")
        #expect(toolAction(["tool_name":.string("mcp__files__write_file")]).1 == "network")
    }

    @Test func alternateArgumentsAndTaskReceiptPreserveBusinessState() {
        let args = JSONValue.string(#"{"action":"submit","task_id":"child"}"#)
        var step = RunProcess.Step(id:"t",data:["tool_name":.string("teamharness.task"),"args":args,
            "status":.string("succeeded"),"result":.object(["structuredContent":.object(["task":.object(["status":.string("submitted")])])])])
        #expect(toolAction(step.data).0 == "提交任务结果")
        #expect(step.detailSummary == "已提交，待验收")
        step.data["result"] = .object(["ok":.bool(false),"message":.string("缺少输入")])
        #expect(step.detailSummary == "缺少输入")
        step.data["args"] = .object(["action":.string("reject")])
        step.data["result"] = .object(["review":.object(["accepted":.bool(false)]),"mainProjection":.string("applied"),
                                      "replacementTaskId":.string("new")])
        #expect(step.detailSummary == "待返工")
        step.data["status"] = .string("running")
        #expect(step.detailSummary != "待返工")
    }

    @Test func summaryKeepsTargetsAndTruncatedOutputIsNotOfferedAsFullText() {
        var step = RunProcess.Step(id:"file",data:["tool_name":.string("read_file"),
            "args":.string(#"{"filePath":"项目/说明.md"}"#)])
        #expect(step.detailSummary == "项目/说明.md")
        step.data["result"] = .object(["content":.array([.object(["type":.string("text"),"text":.string("首行\n详情")])])])
        #expect(step.detailSummary == "首行")
        let long = String(repeating:"结果",count:700)
        let value = JSONValue.object(["preview":.string(long),"truncated":.bool(true)])
        #expect(value.toolText == long && value.isToolPreview)
        #expect(!JSONValue.string(long).isToolPreview)
        #expect(JSONValue.string(long).toolText == long)
        #expect(!JSONValue.object(["truncated":.bool(true)]).isToolPreview)
    }
}
