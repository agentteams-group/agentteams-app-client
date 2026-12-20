import Foundation
import ATCore

private extension JSONValue {
    var record:Object? {
        if let object { return object }
        guard let string,string.trimmingCharacters(in:.whitespacesAndNewlines).first == "{" else { return nil }
        return try? JSONDecoder().decode(Object.self,from:Data(string.utf8))
    }
}

struct ToolActivity:Identifiable {
    let id:String
    let block:Object
    let name:String
    let title:String
    let symbol:String
    let productImage:String?
    let target:String
    let summary:String
    let status:String
    var failed:Bool { status == "失败" || block.text("type") == "error" || RunEnd(block) == .failed }
    var running:Bool { status == "进行中" }
    var waiting:Bool { ["等待审批","等待确认"].contains(status) }
    var call:Bool { ["tool_call","tool_result"].contains(block.text("type")) }

    func matches(_ query:String) -> Bool {
        !query.isEmpty && ([name,title,target,summary].contains { $0.localizedCaseInsensitiveContains(query) } ||
            fields.contains { $0.value.formatted.localizedCaseInsensitiveContains(query) })
    }

    private var timing: (start:Double, end:Double, estimated:Bool)? {
        if case .number(let gap) = block["step_interval_ms"], gap > 0 { return (0,gap,false) }
        guard case .number(let start) = block["started_at"], case .number(let end) = block["finished_at"],
              end > start else { return nil }
        return (start,end,block["timing_estimated"] == .bool(true))
    }

    var elapsed: String? {
        guard let timing else { return nil }
        let ms = timing.end - timing.start
        let prefix = timing.estimated ? "≈" : ""
        if ms < 1 { return prefix + "<1ms" }
        if ms < 100 { return prefix + "\(Int(ms))ms" }
        return prefix + String(format:"%.1fs",locale:Locale(identifier:"en_US_POSIX"),ms / 1000)
    }

    var elapsedHelp: String? {
        guard let timing else { return nil }
        let label = timing.estimated ? "估算耗时" : "耗时"
        let ms = (timing.end - timing.start).formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
        if block["step_interval_ms"] != nil { return "距上一步结束 \(ms) ms" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let start = formatter.string(from:Date(timeIntervalSince1970:timing.start / 1000))
        let end = formatter.string(from:Date(timeIntervalSince1970:timing.end / 1000))
        return "\(label) \(ms) ms\n开始 \(start)\n结束 \(end)"
    }

    // A full replacement can drop timing fields. Use only the same call's
    // earlier revisions within this message. Estimated times are labelled.
    static func recoverTiming(_ tool:inout Object,run:String,original:MatrixEvent,edits:[MatrixEvent],winning:MatrixEvent) {
        guard !run.isEmpty,["succeeded","failed","success","completed","error"].contains(tool.text("status")) else { return }
        if case .number(let a) = tool["started_at"],case .number(let b) = tool["finished_at"],b > a { return }
        for event in (edits.reversed() + [original]) where event.timestamp < winning.timestamp {
            let content = event.content["m.new_content"]?.object ?? event.content
            guard let prior = content["org.agentteams.run"]?.object,prior.text("run_id") == run,
                  let step = prior.rows("blocks").last(where:{ $0.text("tool_call_id") == tool.text("tool_call_id") }) else { continue }
            if case .number(let a) = step["started_at"],case .number(let b) = step["finished_at"],b > a {
                tool["started_at"] = .number(a)
                tool["finished_at"] = .number(b)
                tool["timing_estimated"] = step["timing_estimated"]
                return
            }
            if ["running","pending","in_progress"].contains(step.text("status")),event.timestamp > 0 {
                tool["started_at"] = .number(event.timestamp)
                tool["finished_at"] = .number(winning.timestamp)
                tool["timing_estimated"] = .bool(true)
                return
            }
        }
    }

    var fields:[(key:String,title:String,value:JSONValue)] {
        let items = [("content","内容"),("message","说明"),("text","文本"),("arguments","参数"),("args","参数"),
                     ("input","输入"),("result","结果"),("output","输出"),("error","错误"),("note","备注")]
        return items.compactMap { key,title in
            guard let value = block[key],value != .null else { return nil }
            if block.text("type") == "thinking" && key != "content" { return nil }
            return (key,title,value)
        }
    }

    init(_ block:Object,index:Int) {
        self.block = block
        let type = RunEnd(block) == .failed ? "error" : block.text("type")
        let key = block.text("tool_call_id")
        id = key.isEmpty ? "\(type)-\(index)" : "call-" + key
        name = block["tool_name"]?.string ?? block.text("name")
        let args = (block["arguments"] ?? block["args"] ?? block["input"])?.record ?? [:]
        let subagent = block.text("subagent_action")
        let tool = ["spawn_agent","send_input","resume_agent","wait_agent","close_agent","subagent"].contains(subagent)
            ? subagent : name.lowercased().replacingOccurrences(of:"-",with:"_")
        let result = block["result"] ?? block["output"]
        let outer = result?.record ?? [:]
        let taskTool = ["teamharness.task","mcp__teamharness__task"].contains(tool)
        let artifactTool = ["teamharness.artifact","mcp__teamharness__artifact"].contains(tool)
        let messageTool = ["teamharness.message","mcp__teamharness__message"].contains(tool)
        let harness = taskTool || artifactTool || messageTool
        let action = args.text("action")
        let label = Self.action(tool:tool,type:type,task:taskTool,action:action)
        let product = ToolProduct.identify(name,subagent:["spawn_agent","resume_agent","send_input","wait_agent","close_agent","subagent"].contains(tool))
        let operation = name.components(separatedBy:"__").last?.components(separatedBy:".").last ?? name
        switch product {
        case .a2a: title = "A2A · " + ToolProduct.a2aOperation(name,action:action)
        case .github: title = "GitHub · " + operation
        case .mcp: title = "MCP · " + operation
        default: title = label.0.isEmpty ? (name.isEmpty ? "工具调用" : name) : label.0
        }
        symbol = label.1
        productImage = product == .harness ? "AgentTeamsBrand" : product.map { "Tool" + $0.rawValue }
        let targets = product == .a2a ? ["target","agent_name","agent"] : taskTool ? ["taskId","artifactId","title"] :
            ["path","file_path","directory","query","command","cmd","url","taskId","name","target"]
        let privatePath = artifactTool || messageTool || (taskTool && ["files_list","files_read","files_get","files_put"].contains(action))
        let number = product == .github ? ToolProduct.githubNumber(args) : nil
        target = privatePath ? "" : number ?? Self.firstLine([block.text("subagent_target")] + targets.map { args.text($0) })
        let envelope = outer["truncated"] == .bool(false) ? outer["preview"]?.record ?? outer : outer
        let receipt = envelope["structuredContent"]?.record ??
            envelope.rows("content").first { $0.text("type") == "text" }?["text"]?.record ?? envelope
        let state = block.text("status")
        let failure = outer["isError"] == .bool(true) || envelope["isError"] == .bool(true) ||
            (harness && receipt["ok"] == .bool(false)) || ["error","failed"].contains(state)
        if type == "thinking" || type == "error" { status = "" }
        else if failure { status = "失败" }
        else if ["succeeded","success","completed"].contains(state) { status = "已完成" }
        else if ["running","in_progress"].contains(state),block.text("confidence") != "low" { status = "进行中" }
        else {
            status = ["waiting_approval":"等待审批","waiting_user":"等待确认","pending":"等待中",
                      "cancelled":"已取消","stopped":"已停止"][state] ?? "结果未确认"
        }

        if type == "thinking" { summary = Self.firstLine([block.text("content")]) }
        else if type == "error" || failure {
            summary = Self.firstLine([receipt.text("message"),receipt["error"]?.object?.text("message") ?? "",
                                      receipt.text("error"),receipt.text("reason"),block.text("error"),block.text("message"),
                                      result?.string ?? "",receipt.text("output"),block.text("note"),block.text("title")])
        } else if harness && status == "已完成" {
            let task = receipt["task"]?.object
            let review = receipt["review"]?.object ?? task?["review"]?.object
            let matchesTask = taskTool && !args.text("taskId").isEmpty && args.text("taskId") == receipt.text("taskId")
            switch action {
            case "publish_file" where artifactTool && receipt["ok"] == .bool(true):
                let file = receipt["artifact"]?.object
                summary = file?.text("status") == "published" && file?.text("eventId").hasPrefix("$") == true
                    ? Self.filename(file?.text("filename") ?? "") : ""
            case "send" where messageTool && receipt["ok"] == .bool(true) && receipt["dryRun"] != .bool(true):
                summary = receipt.text("messageId").hasPrefix("$") ? "已发送到会话" : ""
            case "files_list" where matchesTask:
                if case .array(let files) = receipt["files"] { summary = "\(files.count) 个文件" }
                else { summary = "" }
            case "files_read", "files_get":
                summary = matchesTask ? Self.filename(receipt.text("name")) : ""
            case "submit" where task?.text("status") == "submitted": summary = "已提交，待验收"
            case "accept" where review?["accepted"] == .bool(true): summary = "验收通过"
            case "reject" where review?["accepted"] == .bool(false):
                summary = receipt.text("mainProjection") == "applied" && !receipt.text("replacementTaskId").isEmpty ? "待返工" : "已退回提交"
            case "complete" where task?.text("status") == "completed": summary = "主任务已完结"
            case "cancel" where task?.text("status") == "cancelled": summary = "任务已取消"
            default: summary = ""
            }
        } else if case .number(let code) = outer["exit_code"],let exit = Int(exactly:code) { summary = "退出码 \(exit)" }
        else { summary = Self.firstLine([receipt.text("summary"),receipt.text("message"),result?.string ?? "",block.text("note")]) }
    }

    private static func filename(_ path:String) -> String {
        guard !path.contains(where:\.isNewline) else { return "" }
        return String(path.split(whereSeparator:{ $0 == "/" || $0 == "\\" }).last?.prefix(512) ?? "")
    }

    private static func firstLine(_ values:[String]) -> String {
        for value in values {
            let line = value.prefix(240).split(whereSeparator:\.isNewline).first?.trimmingCharacters(in:.whitespaces) ?? ""
            if !line.isEmpty { return String(line.prefix(100)) }
        }
        return ""
    }

    private static func action(tool:String,type:String,task:Bool,action:String) -> (String,String) {
        if type == "thinking" { return ("思考摘要","text.alignleft") }
        if type == "error" { return ("执行异常","exclamationmark.triangle") }
        if ["teamharness.artifact","mcp__teamharness__artifact"].contains(tool),action == "publish_file" {
            return ("发布产物","square.and.arrow.up")
        }
        if task {
            let actions = ["get":"获取任务上下文","create":"创建任务","plan":"制定执行计划","amend":"更新执行要求",
                           "begin":"开始执行任务","submit":"提交任务结果","accept":"验收任务结果","reject":"退回任务结果",
                           "complete":"完结主任务","cancel":"取消任务","files_list":"查看产物列表","files_read":"读取产物内容",
                           "files_get":"下载产物到工作区","files_put":"发布任务产物"]
            return (actions[action] ?? "调用任务工具","briefcase")
        }
        switch tool {
        case "context_compaction": return ("优化上下文","wand.and.rays")
        case "read","read_file": return ("读取文件","doc")
        case "write","write_file": return ("写入文件","pencil")
        case "edit","edit_file","apply_patch","applypatch": return ("编辑文件","pencil")
        case "list_directory","listdirectory","ls": return ("查看目录","folder")
        case "search","web_search","websearch","grep","file_search": return ("搜索","magnifyingglass")
        case "exec","exec_command","terminal","execute_command","executecommand","execute_shell_command","shell","bash": return ("执行命令","terminal")
        case "spawn","sessions_spawn","delegate_task": return ("分派任务","person.2")
        case "spawn_agent": return ("创建子智能体","person.badge.plus")
        case "send_input": return ("向子智能体发送消息","paperplane")
        case "resume_agent": return ("恢复子智能体","arrow.clockwise")
        case "wait_agent": return ("等待子智能体","person.2")
        case "close_agent": return ("关闭子智能体","person.2")
        case "subagent": return ("子智能体操作","person.2")
        case "teamharness.message","mcp__teamharness__message": return ("发送消息","bubble.left")
        default: return tool.contains(".") || tool.hasPrefix("mcp") ? ("外部工具","puzzlepiece") : ("","wrench")
        }
    }
}
