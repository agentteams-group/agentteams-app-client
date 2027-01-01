import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct ToolPresentationTests {
    @Test func explicitImageAlbumPreservesOrderAndRejectsExternalURLs() {
        func message(_ second:String) -> ChatMessage {
            ChatMessage(id:"$p",sender:"@a:s",timestamp:1,body:"Set",content:[
                "msgtype":.string("m.image"),"url":.string("mxc://s/first"),"filename":.string("1.png"),
                "com.agentteams.image_album":.object(["version":.number(1),"images":.array([
                    .object(["url":.string("mxc://s/first"),"filename":.string("1.png")]),
                    .object(["url":.string(second),"filename":.string("2.png"),"caption":.string("Detail")])
                ])])])
        }
        let album = message("mxc://s/second").imageAlbum
        #expect(album.map(\.file.name) == ["1.png","2.png"])
        #expect(album.last?.caption == "Detail")
        #expect(message("https://example.org/img").imageAlbum.isEmpty)
    }

    @Test func coordinationAndAssistantReportsCanFoldProseButNotLivePreviewsOrToolSteps() {
        func message(_ extra: [String:JSONValue]) -> ChatMessage {
            let base: [String:JSONValue] = ["msgtype":.string("m.text"), "org.agentteams.progress_only":.bool(true)]
            return ChatMessage(id:"reply",sender:"@leader:s",timestamp:1,body:"reply",
                               content:base.merging(extra) { _, value in value })
        }
        #expect(message([:]).canFoldHistory(includeProgress:true))
        #expect(!message([:]).canFoldHistory(includeProgress:false))
        #expect(!message(["org.agentteams.streaming":.bool(true)]).canFoldHistory(includeProgress:true))
        #expect(!message(["org.agentteams.answer_preview":.bool(true)]).canFoldHistory(includeProgress:true))
        #expect(!message(["org.agentteams.run":.object(["version":.string("1"),
            "blocks":.array([.object(["type":.string("tool_call")])])])]).canFoldHistory(includeProgress:true))
    }

    @Test func latestMessageStaysOpenWhileReadingEvenWhenAnotherArrives() {
        var state = MessageReading()
        #expect(!state.expanded(revision:nil, now:1_000))
        #expect(state.expanded(revision:1_000, now:60_999))
        #expect(!state.expanded(revision:1_000, now:61_000))
        state.update(visible:true, revision:1_000, now:60_999)
        #expect(state.expanded(revision:1_000, now:120_000))
        state.update(visible:true, revision:nil, now:121_000)
        #expect(state.expanded(revision:nil, now:122_000))
        state.update(visible:false, revision:nil, now:123_000)
        #expect(!state.expanded(revision:nil, now:124_000))
    }

    @Test func latestMessageUsesFinalEditAndRechecksAgeOnReturn() {
        var state = MessageReading()
        state.update(visible:true, revision:1_000, now:90_000)
        #expect(!state.reading)
        state.update(visible:true, revision:90_000, now:90_001)
        #expect(state.reading)
        state.update(visible:false, revision:90_000, now:91_000)
        #expect(state.expanded(revision:90_000, now:92_000))
        state.update(visible:true, revision:90_000, now:151_000)
        #expect(!state.expanded(revision:90_000, now:151_000))
    }

    @Test func assistantReadReceiptDoesNotInterruptFirstViewing() {
        var reply = ChatMessage(id:"a",sender:"@agent:s",timestamp:12,body:"report",content:[:])
        #expect(!reply.wasReadForPreview(onEntry:nil,through:12,followedByPrompt:false))
        #expect(!reply.wasReadForPreview(onEntry:10,through:11,followedByPrompt:true))
        #expect(reply.wasReadForPreview(onEntry:10,through:12,followedByPrompt:true))
        #expect(reply.wasReadForPreview(onEntry:12,through:12,followedByPrompt:false))
        reply.updatedAt = 13
        #expect(!reply.wasReadForPreview(onEntry:12,through:13,followedByPrompt:false))
    }

    @Test func groupHistoryAdvancesWithoutAnOutgoingMessage() {
        let rows = ["@a:s","@me:s","@a:s","@b:s"].enumerated().map { index, sender in
            ChatMessage(id:String(index),sender:sender,timestamp:Double(index),body:"reply",content:[:])
        }
        #expect(chatHistoryBoundary(rows,group:true,peer:nil,user:"@me:s") == 4)
        #expect(chatHistoryBoundary(rows,group:false,peer:"@a:s",user:"@me:s") == 1)
        #expect(chatHistoryBoundary([],group:true,peer:nil,user:nil) == 0)
    }

    @Test @MainActor func heartbeatOwnsStatusWithoutCountingAsWork() throws {
        let events = try JSONDecoder().decode([MatrixEvent].self, from: Data(#"""
        [
          {"type":"m.room.message","event_id":"$start","sender":"@a:s","origin_server_ts":1,"content":{
            "body":"running","msgtype":"m.notice","org.agentteams.progress_only":true,
            "com.agentteams.execution":{"status":"running","run_id":"control","message_run_id":"r"}}},
          {"type":"m.room.message","event_id":"$ack","sender":"@a:s","origin_server_ts":2,"content":{
            "body":"核对视频","msgtype":"m.notice","org.agentteams.progress_only":true,
            "org.agentteams.streaming":true,"org.agentteams.answer_preview":true,
            "org.agentteams.run":{"version":"1","run_id":"r","blocks":[{"type":"text","text":"核对视频"}]}}},
          {"type":"m.room.message","event_id":"$timer","sender":"@a:s","origin_server_ts":3,"content":{
            "body":"正在推理 · 12 秒","msgtype":"m.notice","org.agentteams.progress_only":true,
            "org.agentteams.streaming":true,"org.agentteams.run":{"version":"1","run_id":"r","blocks":[
            {"type":"thinking","content":"正在推理 · 12 秒","activity_only":true}]}}},
          {"type":"m.room.message","event_id":"$tool","sender":"@a:s","origin_server_ts":4,"content":{
            "body":"tool","org.agentteams.progress_only":true,"org.agentteams.run":{"version":"1","run_id":"r","blocks":[
            {"type":"tool_call","tool_call_id":"x","tool_name":"read","status":"running"}]}}}
        ]
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest(Array(events.prefix(3)))
        let rows = room.conversation(agents:["@a:s"],combineSupplements:true)
        let ack = try #require(rows.first { $0.message.id == "$ack" }?.message)
        #expect(ack.streaming && ack.body == "核对视频")
        #expect(MessageHeader(message:ack,name:"助手",process:false,receipt:nil).status == nil)
        let process = try #require(rows.last?.process)
        #expect(process.liveTitle == "正在推理 · 12 秒")
        #expect(process.detailSteps.isEmpty && process.compactCounts.isEmpty)
        room.ingest([events[3]])
        let tool = try #require(room.conversation(agents:["@a:s"],combineSupplements:true).last?.process)
        #expect(tool.liveTitle == "执行中")
        #expect(tool.detailSteps.count == 1 && tool.compactCounts == "1 步 · 1 次工具")
    }

    @Test func qualifiedToolProducts() {
        for name in ["github-dev-team.issue_read","mcp__github_agentteams_team__search_code",
                     "release-github.find_case_pr","mcp__github-mcp-server__get_issue"] {
            #expect(ToolProduct.identify(name,subagent:false) == .github)
        }
        #expect(ToolProduct.identify("mcp__docs__search",subagent:false) == .mcp)
        #expect(ToolProduct.identify("mcp__notgithub__get",subagent:false) == .mcp)
        #expect(ToolProduct.identify("spawn_agent",subagent:true) == .bot)
        #expect(ToolProduct.identify("execute_command",subagent:false) == nil)
        #expect(toolAction(["tool_name":.string("execute_command")]).1 == "terminal")
        for name in ["mcp__teamharness__a2a","a2a.invoke","a2a_invoke"] {
            let step = RunProcess.Step(id:"test",data:["tool_name":.string(name),
                "arguments":.object(["action":.string("invoke"),"target":.string("reviewer")])])
            #expect(ToolProduct.identify(name,subagent:false) == .a2a)
            #expect(step.lineTitle == "A2A · 调用智能体 reviewer")
        }
    }

    @Test func childStepsAreGroupedByIdentityAcrossParallelCalls() {
        let a: [String:JSONValue] = ["id":.string("1"),"name":.string("Hubble"),"status":.string("running")]
        let b: [String:JSONValue] = ["id":.string("2"),"name":.string("Bacon"),"status":.string("running")]
        var done = a
        done["status"] = .string("completed")
        let groups = SubagentGroup.rows([["subagents":.array([.object(a)])],[:],["subagents":.array([.object(b)])],
                                         ["subagents":.array([.object(done),.object(b)])]])
        #expect(groups.map(\.indices) == [[0,3],[1],[2,3]])
        #expect(groups[0].status == "已完成")
        #expect(groups[2].status == "工作中")
        #expect(groups[0].avatar != groups[2].avatar)
        #expect(SubagentGroup.counts(groups, steps:4, tools:3, live:true) == "4 步 · 3 次工具 · 1 个子智能体工作中")
        #expect(SubagentGroup.counts(groups, steps:4, tools:3, live:false) == "4 步 · 3 次工具 · 2 个子智能体")
    }
    @Test func contextCompactionAppearsInTheCurrentProcess() {
        let step = RunProcess.Step(id:"compact",data:["tool_name":.string("context_compaction"), "status":.string("running")])
        #expect(step.running && step.lineTitle == "优化上下文")
    }

    @Test func subagentOperationsHaveDistinctExecutionLabels() {
        let calls = [("spawn_agent","创建子智能体"),("wait_agent","等待子智能体"),("close_agent","关闭子智能体")]
        for (tool,title) in calls {
            let step = RunProcess.Step(id:tool,data:["tool_name":.string(tool), "status":.string("succeeded")])
            #expect(step.lineTitle == title)
        }
        var step = RunProcess.Step(id:"spawn",data:["tool_name":.string("spawn_agent"),
            "status":.string("running"),"arguments":.object(["target":.string("Laplace · 扫描目录")])])
        #expect(step.lineTitle == "创建子智能体 · Laplace · 扫描目录")
        step.data["status"] = .string("failed")
        #expect(step.lineTitle == "创建子智能体 · Laplace · 扫描目录")
        step.data["tool_name"] = .string("delegate_task")
        step.data["subagent_action"] = .string("spawn_agent")
        step.data["subagent_target"] = .string("检查测试")
        #expect(step.lineTitle == "创建子智能体 · 检查测试")
    }

    @Test func receiptSummariesKeepFileNamesButHidePathsAndMessageContents() {
        var step = RunProcess.Step(id:"file",data:["tool_name":.string("teamharness.artifact"),
            "arguments":.object(["action":.string("publish_file"),"path":.string("/private/draft")]),
            "status":.string("succeeded"),"result":.object(["content":.array([.object(["type":.string("text"),
                "text":.string(#"{"ok":true,"artifact":{"filename":"报告.pptx","status":"published","eventId":"$sent"}}"#)])])])])
        #expect(step.lineTitle == "发布产物 · 报告.pptx")
        #expect(step.toolSearchHint == "报告.pptx")
        #expect(step.detailSummary == "报告.pptx")
        step.data["result"] = .object(["ok":.bool(true),"artifact":.object([
            "status":.string("published"),"filename":.string("missing-event.txt")])])
        #expect(step.lineTitle == "发布产物")
        #expect(step.detailSummary == nil)
        step.data["result"] = .object(["ok":.bool(false),"error":.string("无权限")])
        #expect(step.lineTitle == "发布产物")
        #expect(step.toolFailure == "无权限")
        step.data["tool_name"] = .string("mcp__teamharness__message")
        step.data["arguments"] = .string(#"{"action":"send","message":"正文"}"#)
        step.data["result"] = .object(["ok":.bool(true),"dryRun":.bool(true)])
        #expect(step.lineTitle == "发送消息")
        #expect(step.detailSummary == nil)
        step.data["result"] = .object(["ok":.bool(true),"messageId":.string("$sent")])
        #expect(step.detailSummary == "已发送到会话")
    }

    @Test func fileActionsShowOnlyMatchingTaskResults() {
        var step = RunProcess.Step(id:"list",data:["tool_name":.string("teamharness.task"),
            "arguments":.object(["action":.string("files_list"),"taskId":.string("t")]),
            "status":.string("succeeded"),"result":.object(["taskId":.string("t"),"files":.array([])])])
        #expect(step.lineTitle == "查看产物列表 · 0 个文件")
        step.data["arguments"] = .object(["action":.string("files_read"),"taskId":.string("t")])
        step.data["result"] = .object(["taskId":.string("t"),"name":.string("folder/result.md"),"text":.string("content")])
        #expect(step.lineTitle == "读取产物内容 · result.md")
        step.data["arguments"] = .object(["action":.string("files_get"),"taskId":.string("different")])
        #expect(step.lineTitle == "下载产物")
        #expect(step.detailSummary == nil)
        step.data["arguments"] = .object(["action":.string("files_get"),"taskId":.string("t")])
        #expect(step.lineTitle == "下载产物 · result.md")
        step.data["status"] = .string("running")
        #expect(step.lineTitle == "下载产物")
    }

    @Test func thinkingAndToolsKeepIndependentRowIdentities() throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$p","sender":"@a:s","content":{
          "body":"progress","org.agentteams.run":{"version":"1","run_id":"r","blocks":[
            {"type":"thinking","content":"查一下团队"},
            {"type":"tool_call","tool_call_id":"a","tool_name":"bash","status":"succeeded"},
            {"type":"tool_call","tool_call_id":"b","tool_name":"read","status":"failed"},
            {"type":"thinking","content":"正在整理"}
          ]}}}
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest([event])
        let process = try #require(room.messages.first?.segments.first?.process)
        let rows = process.steps
        #expect(rows.map(\.id) == ["event:$p:0","call:a","call:b","event:$p:3"])
        #expect(rows[0].summaryText == "查一下团队")
        #expect(rows[2].failed && rows[3].thinking)
        #expect(process.compactCounts == "4 步 · 2 次工具")
    }

    @Test func compactProcessCountsVisibleStepsAndDeduplicatesToolReceipts() throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$process","sender":"@a:s","content":{
          "body":"progress","org.agentteams.run":{"version":"1","run_id":"r","blocks":[
            {"type":"thinking","content":"查询团队\n与成员"},
            {"type":"tool_call","tool_call_id":"c","tool_name":"bash","arguments":{"command":"pwd"},"status":"running"},
            {"type":"tool_call","tool_call_id":"c","status":"failed","error":"sensitive error"}
          ]}}}
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest([event])
        let process = try #require(room.messages.first?.segments.first?.process)
        #expect(process.compactCounts == "2 步 · 1 次工具")
        #expect(process.failures == 1)
        #expect(process.steps.first?.lineTitle == "查询团队")
        #expect(process.steps.last?.lineTitle == "运行命令")
        #expect(process.steps.last?.toolFailure == "sensitive error")
    }

    @Test func compactStepShowsTheActionWithoutLeakingFailedOutput() {
        var step = RunProcess.Step(id:"a",data:["tool_name":.string("execute_command"),
            "status":.string("failed"),"result":.string("sensitive error")])
        #expect(step.lineTitle == "运行命令")
        step.data["arguments"] = .object(["command":.string("ls -la\npwd")])
        #expect(step.lineTitle == "运行命令")
        step.data["status"] = .string("succeeded")
        #expect(step.lineTitle == "ls -la")
        step.data = ["type":.string("thinking"),"content":.string(" \n ")]
        #expect(step.lineTitle == "思考摘要")
    }

    @Test func searchRevealsOnlyTheMatchingVisibleSummary() throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$hit","sender":"@a:s","content":{
          "body":"Issue 1853","org.agentteams.run":{"version":"1","run_id":"test","blocks":[
            {"type":"thinking","content":"Issue 1852"},
            {"type":"tool_call","tool_call_id":"command","arguments":{"value":"1853"}},
            {"type":"thinking","text":"Issue 1853"}
          ]}}}
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest([event])
        let message = try #require(room.messages.first)
        #expect(message.matchingStep("issue 1853")?.id == "event:$hit:2")
        #expect(message.matchingStep("1852")?.id == "event:$hit:0")
        #expect(message.matchingStep("command")?.id == nil)
        #expect(message.matchingStep("")?.id == nil)
    }

    @Test func searchMatchesToolNamesButNotArgumentsOrCallIDs() throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$cmd","sender":"@a:s","content":{
          "body":"Codex commandExecution: execute_command · failed","org.agentteams.run":{"version":"1","run_id":"r","blocks":[
            {"type":"thinking","content":"读取文件"},
            {"type":"tool_call","tool_name":"execute_command","tool_call_id":"c1","arguments":{"command":"pwd"}}
          ]}}}
        """#.utf8))
        var room = ChatRoom(id:"!r:s")
        room.ingest([event])
        let message = try #require(room.messages.first)
        #expect(message.matchingStep("EXECUTE_command")?.id == "call:c1")
        #expect(message.matchingStep("EXECUTE_command")?.commandLine == "pwd")
        #expect(message.matchingStep("pwd")?.id == nil)
        #expect(message.matchingStep("c1")?.id == nil)
        #expect(message.matchingStep("读取文件")?.id == "event:$cmd:0")
    }

    @Test func commandsKeepTargetAndExitStatusSeparateFromRawOutput() {
        let output = JSONValue.object(["exit_code":.number(0),"output":.string("src\nREADME.md")])
        var step = RunProcess.Step(id:"cmd",data:["tool_name":.string("execute_command"),"status":.string("succeeded"),
            "arguments":.object(["command":.string("ls -a\npwd")]),"result":output])
        #expect(step.detailSummary == "ls -a")
        #expect(step.exitLabel == "退出码 0")
        #expect(step.commandLine == "ls -a")
        #expect(step.data["result"] == output)
        step.data["status"] = .string("failed")
        step.data["result"] = .object(["exit_code":.number(2),"output":.string("找不到文件\n请检查路径")])
        #expect(step.exitLabel == "退出码 2")
        #expect(step.commandSearchHint == "ls -a")
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == nil)
        step.data["result"] = .object(["exit_code":.number(2),"output":.string(".\n..\nfile")])
        #expect(step.detailSummary == nil)
        step.data["result"] = .object(["exit_code":.number(2),"output":.string("")])
        #expect(step.detailSummary == nil)
        step.data["error"] = .string("无权访问")
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == "无权访问")
        step.data["arguments"] = .object(["truncated":.bool(true),"preview":.string(#"{"command":"pwd"#)])
        #expect(step.commandLine == nil)
        #expect(step.commandSearchHint == "参数仅提供预览")
        step.data["tool_name"] = .string("external.execute_command")
        #expect(step.commandSearchHint == nil)
        #expect(step.exitLabel == nil)
        step.data["tool_name"] = .string("bash")
        step.data["result"] = .object(["exit_code":.number(1.2)])
        #expect(step.exitLabel == nil)
        step.data["result"] = .object(["truncated":.bool(true),"preview":.string(#"{"exit_code":0"#)])
        #expect(step.exitLabel == nil)
    }

    @Test func toolSummarySeparatesTheSourceFromTheOperation() {
        let github = toolLabel("github-agentteams-team.add_issue_comment")
        #expect(github.operation == "add_issue_comment")
        #expect(github.source == "github-agentteams-team")
        let mcp = toolLabel("mcp__files__write_file")
        #expect(mcp.operation == "write_file" && mcp.source == "files")
        for title in ["读取文件","foo.","mcp__files","工具调用"] {
            #expect(toolLabel(title).operation == title && toolLabel(title).source == nil)
        }
    }

    @Test func thoughtIntervalIsCompactAndIdentifiedInDetails() {
        let step = RunProcess.Step(id:"note",data:["type":.string("thinking"),"step_interval_ms":.number(1692)])
        #expect(step.elapsedLabel == "1.7s")
        #expect(step.elapsedDetail == "距上一步结束 1692 ms")
    }

    @Test func elapsedTimeDistinguishesEstimatesAndRejectsInvalidIntervals() {
        var step = RunProcess.Step(id:"a",data:["started_at":.number(100),"finished_at":.number(1800)])
        #expect(step.elapsedLabel == "1.7s")
        #expect(step.elapsedDetail?.hasPrefix("耗时 1700 ms\n开始 ") == true)
        #expect(step.elapsedDetail?.contains("\n结束 ") == true)
        for (end,label) in [(100.5,"<1ms"), (104,"4ms"), (199.9,"99ms"), (200,"0.1s"), (318,"0.2s")] {
            step.data["finished_at"] = .number(end)
            #expect(step.elapsedLabel == label)
        }
        step.data["timing_estimated"] = .bool(true)
        #expect(step.elapsedLabel == "≈0.2s")
        #expect(step.elapsedDetail?.hasPrefix("估算耗时 218 ms") == true)
        step.data["finished_at"] = .number(126)
        #expect(step.elapsedLabel == "≈26ms")
        step.data["finished_at"] = .number(90)
        #expect(step.elapsedLabel == nil && step.elapsedDetail == nil)
        step.data["finished_at"] = nil
        #expect(step.elapsedLabel == nil)
    }

    @Test func collapsedFailuresHideNotesArgumentsAndResultPreviews() {
        var step = RunProcess.Step(id:"a",data:["tool_name":.string("execute_command"),"status":.string("failed"),
            "note":.string("缺少运行环境\n请检查设置"),"arguments":.object(["command":.string("pwd")])])
        #expect(step.detailSummary == nil)
        step.data["result"] = .object(["preview":.string("部分输出\n第二行"),"truncated":.bool(true)])
        #expect(step.detailSummary == nil)
    }

    @Test func taskPreviewShowsTheTargetWithoutInferringAnOutcome() {
        let raw = #"{"_meta":{"agentteams.task":{"effect":"committed"},"ok":true"#
        var step = RunProcess.Step(id:"get",data:["tool_name":.string("teamharness.task"),"status":.string("succeeded"),
            "arguments":.object(["action":.string("get"),"taskId":.string("task-42")]),
            "result":.object(["preview":.string(raw),"truncated":.bool(true)])])
        #expect(step.detailSummary == "任务 · task-42")
        #expect(step.data["result"]?.toolText == raw)
        step.data["arguments"] = .object(["action":.string("amend"),"task_id":.string("t")])
        #expect(step.detailSummary == "任务 · t")
        step.data["arguments"] = nil
        #expect(step.detailSummary == "仅提供结果预览")
        step.data["result"] = .object(["preview":.string("[INFO] 开始执行"),"truncated":.bool(true)])
        #expect(step.detailSummary == "[INFO] 开始执行")
        step.data["result"] = .string("[]"+String(repeating:" ",count:520)+"尾段")
        #expect(step.detailSummary != "0 条结果")
    }

    @Test func emptyListAndFailedTextBlockAreReadableWithoutLosingThePayload() {
        func result(_ text: String) -> JSONValue {
            .object(["content":.array([.object(["type":.string("text"),"text":.string(text)])])])
        }
        var step = RunProcess.Step(id:"external",data:["status":.string("succeeded"),"result":result(" []\n")])
        #expect(step.detailSummary == "0 条结果")
        #expect(step.data["result"] == result(" []\n"))
        step.data["result"] = .array([])
        #expect(step.detailSummary == "0 条结果")
        let cause = "获取提交失败\n" + String(repeating:"详情",count:500)
        step.data["result"] = result(cause)
        #expect(step.toolFailure == nil)
        step.data["status"] = .string("failed")
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == cause)
        step.data["error"] = .string("权限不足\n请检查权限")
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == "权限不足\n请检查权限")
    }

    @Test func toolErrorInSuccessfulEnvelopeStaysOutOfCollapsedRow() {
        let reason = String(repeating:"没有权限",count:300)
        let result: JSONValue = .object(["isError":.bool(true),"error":.string(reason),"output":.string(reason)])
        let step = RunProcess.Step(id:"mcp",data:["tool_name":.string("read_file"),"status":.string("succeeded"),
            "arguments":.object(["path":.string("a.txt")]),"result":result])
        #expect(step.failed)
        #expect(step.targetSummary == nil)
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == reason)
    }

    @Test func fileAndSearchStepsKeepTheTargetSeparateFromTheResult() {
        for name in ["read_file","write","edit_file","list-directory","github-team.get_file_contents"] {
            var step = RunProcess.Step(id:"file",data:["tool_name":.string(name),"args":.string(#"{"path":"src/入口.swift"}"#),
                "status":.string("succeeded"),"result":.string("文件第一行\n第二行")])
            #expect(step.targetSummary == "src/入口.swift")
            #expect(step.toolSearchHint == "src/入口.swift")
            step.data["status"] = .string("failed")
            step.data["error"] = .string("文件不存在")
            #expect(step.targetSummary == nil)
            #expect(step.detailSummary == nil)
            #expect(step.toolFailure == "文件不存在")
        }
        var step = RunProcess.Step(id:"lookup",data:["tool_name":.string("web_search"),
            "arguments":.object(["query":.string("会话同步")]),"result":.string("网页标题")])
        #expect(step.targetSummary == "会话同步")
        step.data["tool_name"] = .string("vendor.unrelated")
        #expect(step.toolSearchHint == nil)
        #expect(step.detailSummary == "网页标题")
    }

    @Test func externalSearchRequiresAnExplicitCompleteCount() {
        func result(_ text:String) -> JSONValue {
            .object(["content":.array([.object(["type":.string("text"),"text":.string(text)])])])
        }
        let full = result(#"{"total_count":12,"incomplete_results":false,"items":[{}]}"#)
        var step = RunProcess.Step(id:"pr",data:["tool_name":.string("github-team.search_pull_requests"),
            "arguments":.object(["query":.string("repo:a/b is:open")]),"result":full,"status":.string("succeeded")])
        #expect(step.targetSummary == "12 条结果 · repo:a/b is:open")
        #expect(step.toolSearchHint == step.targetSummary)
        #expect(step.data["result"] == full)
        step.data["result"] = result(#"{"total_count":0,"incomplete_results":false,"items":[]}"#)
        #expect(step.targetSummary == "0 条结果 · repo:a/b is:open")
        for raw in [#"{"total_count":3,"incomplete_results":true,"items":[]}"#,
                    #"{"total_count":-1,"incomplete_results":false,"items":[]}"#,
                    #"{"total_count":1.5,"incomplete_results":false,"items":[]}"#,"{"] {
            step.data["result"] = result(raw)
            #expect(step.targetSummary == "repo:a/b is:open")
        }
        step.data["result"] = .object(["truncated":.bool(true),"preview":.string(#"{"total_count":4"#)])
        #expect(step.targetSummary == "repo:a/b is:open")
        step.data["arguments"] = .object(["truncated":.bool(true),"preview":.string("raw")])
        #expect(step.toolSearchHint == nil)
    }

    @Test func issueSummaryMatchesTheRequestedNumberAndKeepsCommentResultsDistinct() {
        var step = RunProcess.Step(id:"issue",data:["tool_name":.string("github-dev-team.issue_read"),
            "status":.string("succeeded"),"arguments":.object(["issue_number":.number(12),"method":.string("get")])])
        func result(_ text:String) -> JSONValue {
            .object(["content":.array([.object(["type":.string("text"),"text":.string(text)])])])
        }
        step.data["result"] = result(#"{"number":12,"title":"修复文件预览","body":"大段描述"}"#)
        #expect(step.targetSummary == "#12 · 修复文件预览")
        step.data["result"] = result(#"{"number":13,"title":"其他记录"}"#)
        #expect(step.targetSummary == "#12")
        step.data["arguments"] = .object(["issue_number":.number(12),"method":.string("get_comments")])
        step.data["result"] = result("[]")
        #expect(step.targetSummary == "#12 · 本页无评论")
        step.data["result"] = .object(["truncated":.bool(true),"preview":.string("[]")])
        #expect(step.targetSummary == "#12 · 评论")
    }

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
        #expect(step.detailSummary == nil)
        #expect(step.toolFailure == "缺少输入")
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
