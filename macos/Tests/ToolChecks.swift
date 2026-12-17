import ATCore
import Foundation

func checkTools() throws {
    func step(_ name:String,_ args:JSONValue,_ status:String,_ result:JSONValue = .null) -> ToolActivity {
        ToolActivity(["type":.string("tool_call"),"tool_name":.string(name),"args":args,
                      "status":.string(status),"result":result],index:0)
    }
    let file = step("read_file",.string(#"{"path":"资料/验收说明.md"}"#),"in_progress")
    precondition(file.title == "读取文件" && file.target == "资料/验收说明.md" && file.running)
    let child = ToolActivity(["type":.string("tool_call"),"tool_name":.string("Agent"),
                              "subagent_action":.string("spawn_agent"),"subagent_target":.string("Reviewer · 扫描目录"),
                              "status":.string("running")],index:0)
    precondition(child.title == "创建子智能体" && child.target == "Reviewer · 扫描目录" && child.running)
    let task = step("teamharness.task",.object(["action":.string("submit"),"taskId":.string("T1")]),"succeeded",
                    .object(["structuredContent":.string(#"{"ok":true,"task":{"status":"submitted"}}"#)]))
    precondition(task.title == "提交任务结果" && task.target == "T1" && task.summary == "已提交，待验收")
    let refusal:JSONValue = .object(["truncated":.bool(false),"preview":.string(#"{"content":[{"type":"text","text":"{\"ok\":false,\"message\":\"需要补充材料\"}"}]}"#)])
    let failed = step("mcp__teamharness__task",.object(["action":.string("accept")]),"succeeded",refusal)
    precondition(failed.failed && failed.summary == "需要补充材料" && !failed.running)
    let send:JSONValue = .object(["action":.string("send")])
    precondition(step("teamharness.message",send,"succeeded",.object(["ok":.bool(false),"message":.string("投递失败")])).failed)
    precondition(step("teamharness.message",send,"succeeded",.object(["ok":.bool(true),"dryRun":.bool(true),"messageId":.string("$preview")])).summary.isEmpty)
    precondition(step("teamharness.message",send,"succeeded",.object(["ok":.bool(true),"messageId":.string("$sent")])).summary == "已发送到会话")
    let uploaded = step("mcp__teamharness__artifact",.object(["action":.string("publish_file"),"path":.string("/workspace/private/deck.pptx")]),
                        "succeeded",.object(["ok":.bool(true),"artifact":.object([
                            "status":.string("published"),"eventId":.string("$upload"),"filename":.string("/workspace/private/deck.pptx")])]))
    precondition(uploaded.target.isEmpty && uploaded.summary == "deck.pptx")
    let command = step("execute_command",.object(["command":.string("make test")]),"success",.object(["exit_code":.number(0),"output":.string("完毕")]))
    precondition(command.title == "执行命令" && command.target == "make test" && command.summary == "退出码 0")
    let plain = step("custom",.null,"",.string("已返回内容\n第二行"))
    precondition(plain.status == "结果未确认" && plain.summary == "已返回内容")
    let pending = step("web_search",.object(["query":.string("服务配置")]),"waiting_approval")
    precondition(pending.waiting && pending.title == "搜索" && pending.target == "服务配置")
    let thinking = ToolActivity(["type":.string("thinking"),"content":.string("已整理目录"),"arguments":.string("ignored")],index:1)
    precondition(thinking.summary == "已整理目录" && thinking.fields.map(\.key) == ["content"])
    print("PASS · action titles, file/search targets, task receipts, command result and visible summaries")

    var room = ChatRoom(id:"!room:s")
    func data(_ blocks:[Object],run:String = "turn") -> Object {
        ["org.agentteams.progress_only":.bool(true),"org.agentteams.run":.object([
            "run_id":.string(run),"blocks":.array(blocks.map(JSONValue.object))])]
    }
    let call:Object = ["type":.string("tool_call"),"tool_call_id":.string("step"),"tool_name":.string("read_file"),
                       "arguments":.object(["path":.string("file.md")]),"status":.string("running")]
    let done:Object = ["type":.string("tool_call"),"tool_call_id":.string("step"),"tool_name":.string("read_file"),
                       "status":.string("succeeded"),"result":.string("ok")]
    let origin = try sampleEvent("$a",1000,data([call]))
    let edit = try sampleEvent("$e",3300,["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$a")]),
                                        "m.new_content":.object(data([done]))])
    room.ingest([edit,origin])
    let projected = RoomFeed(room,agents:["@agent:s"]).process["$a"]!.first!
    let timed = ToolActivity(projected,index:4)
    precondition(timed.elapsed == "≈2.3s")
    precondition(timed.elapsedHelp?.hasPrefix("估算耗时 2300 ms\n开始 ") == true)
    for (milliseconds, label) in [(0.5,"<1ms"),(2.0,"2ms"),(4.0,"4ms"),(99.0,"99ms"),(99.9,"99ms"),(100.0,"0.1s"),
                                  (207.0,"0.2s"),(800.0,"0.8s"),(1000.0,"1.0s"),(1300.0,"1.3s")] {
        let sample = ToolActivity(["started_at":.number(1000),"finished_at":.number(1000 + milliseconds)],index:0)
        precondition(sample.elapsed == label, "Unexpected duration: \(sample.elapsed ?? "nil")")
    }
    let precise = ToolActivity(["started_at":.number(1000),"finished_at":.number(2325)],index:0)
    precondition(precise.elapsed == "1.3s" && precise.elapsedHelp?.hasPrefix("耗时 1325 ms\n开始 ") == true)
    precondition(precise.elapsedHelp?.contains(":01.000\n结束 ") == true && precise.elapsedHelp?.hasSuffix(":02.325") == true)
    precondition(timed.id == ToolActivity(call,index:0).id)
    let different = try sampleEvent("$e",3300,["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$a")]),
                                              "m.new_content":.object(data([done],run:"other"))])
    room.ingest([different])
    let isolated = RoomFeed(room,agents:["@agent:s"]).process["$a"]!.first!
    let unmeasured = ToolActivity(isolated,index:4)
    precondition(unmeasured.elapsed == nil && unmeasured.elapsedHelp == nil)
    print("PASS · call identity survives position changes, estimated duration stays within the same run")
    var active = ChatRoom(id:"!s:s")
    func phase(_ id:String,_ ts:Int,_ status:String) throws -> MatrixEvent {
        try sampleEvent(id,ts,["com.agentteams.execution":.object([
            "run_id":.string("r"),"message_run_id":.string("turn"),"status":.string(status)])])
    }
    func feed() -> RoomFeed { RoomFeed(active,agents:["@agent:s"]) }
    active.ingest([origin,try phase("$start",900,"running")])
    precondition(feed().phases["$a"] == .running)
    active.ingest([try phase("$stopping",1100,"stopping")])
    precondition(feed().phases["$a"] == .stopping)
    active.ingest([try phase("$completed",1200,"completed"),try phase("$older",1300,"running")])
    let final = feed()
    precondition(final.phases["$a"] == .completed)
    precondition(ToolActivity(final.process["$a"]!.first!,index:0).status == "结果未确认")
    print("PASS · execution phase follows its own run, delayed updates cannot reopen an ended turn")
    active = ChatRoom(id:"!s:s")
    let partial = try sampleEvent("$preview",1050,["body":.string("已核对一项"),"org.agentteams.streaming":.bool(true),
        "org.agentteams.run":.object(["run_id":.string("turn")])])
    active.ingest([origin,partial,try phase("$start",900,"running")])
    precondition(feed().bubbles.last?.streaming == true)
    active.ingest([try phase("$lost",1100,"unavailable"),try phase("$late",1200,"running")])
    let lost = feed()
    precondition(lost.phases["$a"]?.rawValue == "unavailable" && lost.stopped.isEmpty)
    precondition(lost.bubbles.last?.streaming == false && lost.bubbles.last?.text == "已核对一项")
    precondition(ToolActivity(lost.process["$a"]!.first!,index:0).status == "结果未确认")
    print("PASS · unavailable run keeps partial text and unconfirmed tools without implying stop or success")
}
