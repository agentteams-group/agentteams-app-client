import SwiftUI
import ATCore

struct RunView: View {
    let store: AppStore
    let roomID: String
    let message: ChatMessage
    @Binding var draft: Draft
    let searchSummary: String?
    var actions: AnyView?
    var progressive = false
    var hiddenRecipient: String? = nil
    var assistantAnswer = false
    var historicalAnswer = false
    var body: some View {
        if let execution = message.execution {
            let reported = execution["status"]?.string ?? ""
            let status = reported == "running" && store.stopping(message,room:roomID) ? "stopping" : reported
            HStack(spacing:6) {
                if status == "running" || status == "stopping" {
                    ProgressView().controlSize(.small).tint(.running)
                    Text(runStatus[status] ?? message.body).foregroundStyle(Color.running)
                } else {
                    Label(runStatus[status] ?? message.body,systemImage:status == "completed" ? "checkmark.circle" : "info.circle")
                }
                actions
            }.font(.meta).foregroundStyle(Color.muted)
        } else {
            let requests = QuestionRequest.parse(message,roomID:roomID)
            let answerIndex = message.blocks.lastIndex { $0["type"] == .string("text") }
            ForEach(message.segments) { segment in
                let block = segment.block
                if let process = segment.process {
                    ProcessView(process:process,store:store,roomID:roomID,message:message,searchSummary:searchSummary)
                } else {
                    switch block["type"]?.string {
                    case "text":
                        AgentText(store: store, text: message.hidingAssistantAddress(in:block["text"]?.string ?? message.body,recipient:hiddenRecipient),
                                  sender: store.matrix.rooms[roomID]?.members[message.sender] ?? message.sender,
                                  streaming:message.streaming,progressive:progressive,
                                  assistantAnswer:assistantAnswer && segment.id == answerIndex,
                                  historicalAnswer:historicalAnswer && segment.id == answerIndex)
                    case "review.report":
                        if let report = ReviewReport(block["payload"]?.object ?? block) {
                            ReviewCard(store:store,roomID:roomID,message:message,report:report,draft:$draft)
                                .id(message.latestID)
                        } else {
                            MessageText(text:message.body,mine:false)
                        }
                    case "error", "end":
                        let payload = block["payload"]?.object
                        let title = (block["title"] ?? payload?["title"])?.string
                        let detail = (block["message"] ?? payload?["message"])?.string
                        if RunEnd(block) == .cancelled {
                            Text("已停止").font(.meta).foregroundStyle(Color.muted)
                        } else {
                            DisclosureGroup(title ?? detail ?? "执行异常") {
                                Text(block["payload"]?.display ?? detail ?? message.body).textSelection(.enabled)
                            }.foregroundStyle(Color.waiting).frame(minHeight: 44)
                        }
                    case "confirmation":
                        if let question = requests.first(where:{ $0.blockIndex == segment.id }) {
                            TimelineView(.explicit(decisionDates(question.responseDeadline))) { _ in
                                QuestionActions(store:store,request:question,status:store.status(question))
                                    .id(question.sourceVersion)
                            }
                        } else if let status = block["status"]?.string, ["answered","expired","cancelled"].contains(status) {
                            Text(["answered":"已答复","expired":"已过期","cancelled":"已取消"][status] ?? status)
                        } else { Text(block["question"]?.string ?? message.body) }
                    default: Text(block["text"]?.string ?? block["message"]?.string ?? message.body).font(.chatBody).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

// A subsequent prompt ends the first reading of the previous turn.
func chatHistoryBoundary(_ messages:[ChatMessage], group:Bool, peer:String?, user:String?) -> Int {
    if group { return messages.count }
    guard peer != nil, let user else { return 0 }
    return messages.lastIndex { $0.sender == user } ?? 0
}

extension ChatMessage {
    func wasReadForPreview(onEntry: Double?, through: Double?, followedByPrompt: Bool) -> Bool {
        let revision = max(timestamp,updatedAt)
        if let onEntry, revision <= onEntry { return true }
        guard followedByPrompt, let through else { return false }
        return revision <= through
    }

    func canFoldHistory(includeProgress: Bool) -> Bool {
        guard !streaming, !stopped, content["msgtype"] == .string("m.text"),
              content["org.agentteams.answer_preview"] != .bool(true) else { return false }
        // Codex also marks standalone reports and group contributions as progress_only.
        guard content["org.agentteams.progress_only"] == .bool(true) else { return true }
        guard includeProgress, execution == nil else { return false }
        let parts = blocks
        return parts.isEmpty || parts.contains { $0["type"] == .string("text") }
    }
}

struct MessageReading {
    private(set) var visible = false
    private(set) var reading = false

    func expanded(revision: Double?, now: Double) -> Bool {
        reading || revision.map { now - $0 < 60_000 } == true
    }

    mutating func update(visible: Bool, revision: Double?, now: Double) {
        reading = visible && expanded(revision: revision, now: now)
        self.visible = visible
    }
}

private struct InitiallyExpanded: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    fileprivate var initiallyExpanded: Bool {
        get { self[InitiallyExpanded.self] }
        set { self[InitiallyExpanded.self] = newValue }
    }
}

struct ReadingLatestMessage: ViewModifier {
    let revision: Double?
    @State private var state = MessageReading()
    private var now: Double { Date.now.timeIntervalSince1970 * 1000 }

    func body(content: Content) -> some View {
        content.environment(\.initiallyExpanded, state.expanded(revision: revision, now: now))
            .background {
                // Only track the latest row and an earlier reply still being read.
                if revision != nil || state.reading {
                    Color.clear.onGeometryChange(for: Bool.self) { geometry in
                        guard let bounds = geometry.bounds(of: .scrollView) else { return false }
                        let frame = geometry.frame(in: .scrollView)
                        return frame.maxY > 0 && frame.minY < bounds.height
                    } action: { visible in
                        state.update(visible: visible, revision: revision, now: now)
                    }
                }
            }
            .onChange(of: revision) { _, value in
                state.update(visible: state.visible, revision: value, now: now)
            }
            .onDisappear { state = MessageReading() }
    }
}

struct MessageText: View {
    let text: String
    let mine: Bool
    // Outside groups, preserve the existing outgoing-message preview.
    var groupHistory: Bool? = nil
    @ScaledMetric(relativeTo:.callout) private var groupLimit: CGFloat = 140
    @ScaledMetric(relativeTo:.callout) private var limit: CGFloat = 119
    @State private var height: CGFloat = 0
    @Environment(\.initiallyExpanded) private var initiallyExpanded
    @State private var manualExpansion: Bool?
    private var expanded: Bool { manualExpansion ?? initiallyExpanded }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        let previewHeight = groupHistory == nil ? limit : groupLimit
        let long = (groupHistory ?? mine) && !voiceOver && height > previewHeight + 1
        VStack(alignment:.leading,spacing:4) {
            MarkdownContent(source:text).font(.callout).lineSpacing(3)
                .fixedSize(horizontal:false,vertical:true)
                .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(maxHeight:(groupHistory ?? mine) && !voiceOver && !expanded ? previewHeight : nil,alignment:.top)
                .clipped()
                .mask {
                    if long && !expanded {
                        LinearGradient(stops:[.init(color:.black,location:0.76),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                    } else { Color.black }
                }
            if long {
                Button(expanded ? "收起" : "展开全文") {
                    withAnimation(reduced ? nil : .easeOut(duration:0.18)) { manualExpansion = !expanded }
                }.buttonStyle(.plain).font(.meta).foregroundStyle(Color.paired(0x18603E,0xAAEACA))
                    .frame(minHeight:28)
            }
        }.padding(.horizontal,12).padding(.vertical,8)
            .background(mine ? Color.paired(0xEDF8F1,0x163829) : Color.canvas,in:RoundedRectangle(cornerRadius:16))
    }
}

private let runStatus = ["completed":"执行完成", "running":"执行中", "stopping":"停止中",
                         "stopped":"已停止", "failed":"执行失败", "unavailable":"执行不可用"]

private func toolArguments(_ data: [String:JSONValue]) -> [String:JSONValue] {
    let raw = data["arguments"] ?? data["args"]
    if let value = raw?.object { return value }
    guard let text = raw?.string else { return [:] }
    return (try? JSONDecoder().decode([String:JSONValue].self,from:Data(text.utf8))) ?? ["value":.string(text)]
}

private let commandNames: Set<String> = ["execute_command","executecommand","execute_shell_command","bash","shell","exec","exec_command","terminal"]
private let subagentToolNames: Set<String> = ["spawn_agent","send_input","resume_agent","wait_agent","close_agent","subagent"]

private func normalizedToolName(_ name: String) -> String {
    name.lowercased().replacingOccurrences(of:"-",with:"_").replacingOccurrences(of:" ",with:"_")
}

private func subagentToolName(_ data: [String: JSONValue]) -> String? {
    for candidate in [data["subagent_action"]?.string, data["tool_name"]?.string] {
        if let candidate, subagentToolNames.contains(candidate) { return candidate }
    }
    return nil
}

func toolAction(_ data: [String: JSONValue]) -> (String, String) {
    let name = data["tool_name"]?.string ?? "工具调用"
    let value = subagentToolName(data) ?? normalizedToolName(name)
    if ["teamharness.artifact","mcp__teamharness__artifact"].contains(value),
       toolArguments(data)["action"] == .string("publish_file") { return ("发布产物","square.and.arrow.up") }
    if ["teamharness.message","mcp__teamharness__message"].contains(value),
       toolArguments(data)["action"] == .string("send") { return ("发送消息","paperplane") }
    if ["teamharness.task","mcp__teamharness__task"].contains(value) {
        let action = toolArguments(data)["action"]?.string ?? ""
        let title = ["get":"获取任务上下文", "create":"创建任务", "plan":"制定执行计划", "amend":"更新执行要求",
                     "begin":"开始执行任务", "submit":"提交任务结果", "accept":"验收任务结果", "reject":"退回任务结果",
                     "complete":"完结主任务", "cancel":"取消任务", "files_list":"查看产物列表", "files_read":"读取产物内容",
                     "files_get":"下载产物", "files_put":"发布任务产物"][action]
        return (title ?? "调用任务工具", "arrow.triangle.branch")
    }
    if value.contains(".") || value.hasPrefix("mcp__") || value == "mcp" {
        return (name,"network")
    }
    switch value {
    case "context_compaction": return ("优化上下文","wand.and.rays")
    case "read", "read_file", "readfile": return ("读取文件","doc")
    case "write", "write_file", "writefile": return ("写入文件","square.and.pencil")
    case "edit", "edit_file", "editfile": return ("修改文件","pencil")
    case "apply_patch", "applypatch", "patch": return ("应用补丁","pencil")
    case "list_directory", "listdirectory": return ("列出目录","folder")
    case "web_search", "websearch": return ("网页搜索","magnifyingglass")
    case "search", "search_files", "grep": return ("搜索","magnifyingglass")
    case _ where commandNames.contains(value):
        return ("运行命令","terminal")
    case "task": return ("派发任务","arrow.triangle.branch")
    case "spawn_agent": return ("创建子智能体","person.badge.plus")
    case "send_input": return ("向子智能体发送消息","paperplane")
    case "resume_agent": return ("恢复子智能体","arrow.clockwise")
    case "wait_agent": return ("等待子智能体","person.2")
    case "close_agent": return ("关闭子智能体","person.2")
    case "subagent": return ("子智能体操作","person.2")
    default: return (name,"wrench.and.screwdriver")
    }
}

func toolLabel(_ title: String) -> (operation: String, source: String?) {
    let mcp = title.hasPrefix("mcp__")
    let name = mcp ? String(title.dropFirst(5)) : title
    guard let split = name.range(of:mcp ? "__" : ".",options:.backwards),
          split.lowerBound != name.startIndex, split.upperBound != name.endIndex else { return (title,nil) }
    return (String(name[split.upperBound...]), String(name[..<split.lowerBound]))
}

extension RunProcess.Step {
    var summaryText: String? {
        thinking ? data["content"]?.string ?? data["text"]?.string : nil
    }

    private var timing: (start:Double, end:Double, estimated:Bool)? {
        if case .number(let gap) = data["step_interval_ms"], gap > 0 { return (0,gap,false) }
        guard case .number(let start) = data["started_at"], case .number(let end) = data["finished_at"],
              end > start else { return nil }
        return (start,end,data["timing_estimated"] == .bool(true))
    }

    var elapsedLabel: String? {
        guard let timing else { return nil }
        let ms = timing.end - timing.start
        let prefix = timing.estimated ? "≈" : ""
        if ms < 1 { return prefix + "<1ms" }
        if ms < 100 { return prefix + "\(Int(ms))ms" }
        return prefix + String(format:"%.1fs",locale:Locale(identifier:"en_US_POSIX"),ms / 1000)
    }

    var elapsedDetail: String? {
        guard let timing else { return nil }
        let label = timing.estimated ? "估算耗时" : "耗时"
        let ms = (timing.end - timing.start).formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
        if data["step_interval_ms"] != nil { return "距上一步结束 \(ms) ms" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let start = formatter.string(from:Date(timeIntervalSince1970:timing.start / 1000))
        let end = formatter.string(from:Date(timeIntervalSince1970:timing.end / 1000))
        return "\(label) \(ms) ms\n开始 \(start)\n结束 \(end)"
    }

    private var resultText: String? {
        guard case .array(let blocks) = data["result"]?.object?["content"] else { return nil }
        return blocks.lazy.compactMap(\.object).first { $0["type"] == .string("text") }?["text"]?.string
    }

    var toolFailure: String? {
        guard failed else { return nil }
        return failureReason ?? resultText
    }

    var isCommand: Bool {
        commandNames.contains(normalizedToolName(data["tool_name"]?.string ?? ""))
    }

    var commandLine: String? {
        guard isCommand else { return nil }
        let args = toolArguments(data)
        guard let command = (args["command"] ?? args["value"])?.string,
              let line = command.prefix(512).split(whereSeparator:\.isNewline).first else { return nil }
        return String(line)
    }

    var commandSearchHint: String? {
        guard exitLabel != nil else { return nil }
        if (data["arguments"] ?? data["args"])?.isToolPreview == true { return "参数仅提供预览" }
        return commandLine
    }

    var toolSearchHint: String? { commandSearchHint ?? targetSummary }

    private var completedObject: [String:JSONValue]? {
        guard data["status"] == .string("succeeded"), data["result"]?.object?["truncated"] != .bool(true),
              let resultText, resultText.utf8.count <= 4096 else { return nil }
        return try? JSONDecoder().decode([String:JSONValue].self,from:Data(resultText.utf8))
    }

    var targetSummary: String? {
        guard let name = data["tool_name"]?.string else { return nil }
        let args = toolArguments(data)
        if subagentToolName(data) != nil {
            return (data["subagent_target"] ?? args["target"])?.string?.prefix(512)
                .split(whereSeparator:\.isNewline).first.map(String.init)
        }
        guard !failed, !isCommand else { return nil }
        let label = toolLabel(name)
        let action = normalizedToolName(label.operation)
        let target: String?
        if let source = label.source {
            if source == "teamharness" {
                guard data["status"] == .string("succeeded"),
                      ["publish_file","files_list","files_read","files_get"].contains(args["action"]?.string ?? ""),
                      let receipt = harnessReceipt else { return nil }
                func filename(_ value: JSONValue?) -> String? {
                    guard let path = value?.string, !path.contains(where:\.isNewline),
                          let last = path.split(separator:"/").last else { return nil }
                    return String(last.prefix(512))
                }
                if action == "artifact", args["action"] == .string("publish_file"),
                   receipt["ok"] == .bool(true), let file = receipt["artifact"]?.object,
                   file["status"] == .string("published"), file["eventId"]?.string?.hasPrefix("$") == true {
                    return filename(file["filename"])
                }
                guard action == "task", let id = args["taskId"]?.string, !id.isEmpty,
                      receipt["taskId"] == .string(id) else { return nil }
                switch args["action"]?.string {
                case "files_list":
                    guard case .array(let files) = receipt["files"] else { return nil }
                    return "\(files.count) 个文件"
                case "files_get","files_read": return filename(receipt["name"])
                default: return nil
                }
            }
            guard ToolProduct.isGitHub(source) else { return nil }
            switch action {
            case "get_file_contents", "create_or_update_file": target = args["path"]?.string
            case "search_code", "search_pull_requests":
                target = args["query"]?.string
                if let query = target?.prefix(512).split(whereSeparator:\.isNewline).first,
                   let record = completedObject, record["incomplete_results"] == .bool(false),
                   case .array(let items) = record["items"], case .number(let value) = record["total_count"],
                   let count = Int(exactly:value), count >= items.count {
                    return "\(count) 条结果 · " + query
                }
            case "get_issue","get_pull_request","pull_request_read":
                return ToolProduct.githubNumber(args)
            case "issue_read":
                guard let issue = ToolProduct.githubNumber(args) else { return nil }
                guard case .number(let raw) = args["issue_number"] else { return issue }
                if args["method"] == .string("get_comments") {
                    let empty = data["status"] == .string("succeeded") && data["result"]?.object?["truncated"] != .bool(true) && resultText == "[]"
                    return issue + (empty ? " · 本页无评论" : " · 评论")
                }
                guard args["method"] == .string("get"), let record = completedObject,
                      record["number"] == .number(raw), let title = record["title"]?.string, !title.isEmpty else { return issue }
                return issue + " · " + title.prefix(512)
            default: return nil
            }
        } else {
            switch action {
            case "read", "read_file", "readfile", "write", "write_file", "writefile",
                 "edit", "edit_file", "editfile", "list_directory", "listdirectory":
                target = (args["filePath"] ?? args["path"] ?? args["file_path"] ?? args["file"])?.string
            case "web_search", "websearch", "search", "search_files": target = (args["query"] ?? args["q"])?.string
            default: return nil
            }
        }
        return target?.prefix(512).split(whereSeparator:\.isNewline).first.map(String.init)
    }

    var exitLabel: String? {
        guard isCommand, case .number(let code) = data["result"]?.object?["exit_code"],
              let value = Int(exactly:code) else { return nil }
        return "退出码 \(value)"
    }

    var detailSummary: String? {
        guard !failed else { return nil }
        if let commandLine { return commandLine }
        let args = toolArguments(data)
        if let name = data["tool_name"]?.string, toolLabel(name).source == "teamharness" {
            switch (toolLabel(name).operation,args["action"]?.string) {
            case ("artifact","publish_file"), ("task","files_list"), ("task","files_read"), ("task","files_get"):
                return targetSummary
            case ("message","send"):
                guard data["status"] == .string("succeeded"), let receipt = harnessReceipt,
                      receipt["ok"] == .bool(true), receipt["dryRun"] != .bool(true),
                      receipt["messageId"]?.string?.hasPrefix("$") == true else { return nil }
                return "已发送到会话"
            default: break
            }
        }
        if ["success","succeeded","completed"].contains(data["status"]?.string ?? ""),
           let receipt = taskReceipt {
            let task = receipt["task"]?.object
            let accepted = (receipt["review"] ?? task?["review"])?.object?["accepted"]
            switch args["action"]?.string {
            case "submit" where task?["status"] == .string("submitted"): return "已提交，待验收"
            case "submit" where task?["status"] == .string("completed") && task?["handoff"]?.object != nil: return "已提交并交接"
            case "accept" where accepted == .bool(true): return "验收通过"
            case "reject" where accepted == .bool(false):
                return receipt["mainProjection"] == .string("applied") && receipt["replacementTaskId"]?.string?.isEmpty == false ? "待返工" : "已退回提交"
            case "complete" where task?["status"] == .string("completed"): return "主任务已完结"
            case "cancel" where task?["status"] == .string("cancelled"): return "任务已取消"
            default: break
            }
        }
        let result = data["result"]
        var summary = resultText ?? result?.string ?? result?.object?["output"]?.string
        if result == .array([]) { return "0 条结果" }
        if let summary, summary.utf8.count <= 512, summary.trimmingCharacters(in:.whitespacesAndNewlines) == "[]" {
            return "0 条结果"
        }
        if result?.isToolPreview == true {
            summary = result?.toolText
            if summary?.prefix(512).first(where:{ !$0.isWhitespace }) == "{" {
                if let id = (args["taskId"] ?? args["task_id"])?.string, !id.isEmpty { return "任务 · " + id }
                summary = nil
            }
        }
        if summary?.isEmpty != false { summary = data["note"]?.string }
        if let line = summary?.prefix(512).split(whereSeparator:\.isNewline).first { return String(line) }
        let target = ["title","path","filePath","file_path","file","command","query","q","url","taskId","task_id","value"]
            .compactMap { args[$0]?.string }.first { !$0.isEmpty }
        if let line = target?.prefix(512).split(whereSeparator:\.isNewline).first { return String(line) }
        return result?.isToolPreview == true ? "仅提供结果预览" : nil
    }
}

extension JSONValue {
    var isToolPreview: Bool { object?["truncated"] == .bool(true) && object?["preview"]?.string != nil }
    var toolText: String { isToolPreview ? object?["preview"]?.string ?? display : display }
}

private extension RunProcess {
    var actionTitle: String { current["type"] == .string("thinking") ? "思考摘要" : toolAction(current).0 }
    var statusTitle: String { status.flatMap { runStatus[$0] } ?? (active ? "执行中" : "执行过程") }
}

extension ATCore.ConversationRow {
    var activityTitle: String {
        if let process { return process.statusTitle + " · " + process.actionTitle }
        return message.listSummary
    }
}

extension ChatRoom {
    func excerpt(_ event: String, teams: [Team] = []) -> String? {
        guard let id = canonicalID(event), let message = messages.first(where:{ $0.id == id }) else { return nil }
        let refs = TeamFile.references(in:message,teams:teams)
        if !refs.isEmpty {
            let text = TeamFile.displayBody(message.captionOrText,references:refs)
            return text.isEmpty ? refs.map(\.displayName).joined(separator:"、") : text
        }
        return message.excerpt
    }
}

extension ChatMessage {
    var listSummary: String {
        let source = attachment != nil && !captionOrText.isEmpty ? captionOrText : excerpt
        if source.contains("[secure_input:"), SecureInputMarker(source) != nil { return "安全输入请求" }
        let line = source.prefix(512).split(whereSeparator:\.isNewline).first.map(String.init) ?? ""
        guard !line.isEmpty else { return "查看消息" }
        guard let preview = try? AttributedString(markdown:line), !preview.characters.isEmpty else { return line }
        return String(preview.characters)
    }

    fileprivate var excerpt: String {
        if let status = execution?["status"]?.string { return runStatus[status] ?? "执行状态" }
        if let file = attachment { return file.name }
        let text = blocks.first(where: { $0["type"] == .string("text") })?["text"]?.string ?? body
        if let link = TaskLink(text) { return link.text.isEmpty ? "查看任务" : link.text }
        return text
    }
}

extension AppStore {
    func stopping(_ message: ChatMessage, room: String) -> Bool {
        active(room).contains { $0.matches(message,room:room) && stopping($0,room:room) }
    }

    func runWait(_ step: ChatMessage, room: String) -> (title:String, deadline:Double?)? {
        guard let run = step.runID, !run.isEmpty, let chat = matrix.rooms[room] else { return nil }
        if stopping(step,room:room) { return ("停止中",nil) }
        for event in chat.messages.reversed() where event.sender == step.sender && event.threadID == step.threadID {
            if event.runID == run {
                for request in QuestionRequest.parse(event,roomID:room) {
                    switch status(request) {
                    case .pending: return ("等待答复",request.responseDeadline)
                    case .submitted: return ("等待回执",request.responseDeadline)
                    default: continue
                    }
                }
            }
            guard let approval = Approval(message:event,roomID:room) else { continue }
            // Codex approval prompts reply to the initiating Matrix event without a run block.
            let expected = event.runID ?? (approval.runtime == "codex" ? event.replyID.map { "codex:message:\(room):\($0)" } : nil)
            guard expected == run else { continue }
            switch status(approval) {
            case .pending: return ("等待审批",approval.expiresAt)
            case .submitted: return ("等待回执",approval.expiresAt)
            default: continue
            }
        }
        return nil
    }
}

extension RunProcess {
    // A tool receipt can arrive before the next heartbeat. Only a turn
    // status can close an already visible process during that gap.
    var autoExpansion: Bool? {
        if continued { return false }
        if active { return true }
        return status == nil ? nil : false
    }

    var detailSteps: [Step] {
        steps.filter { $0.data["activity_only"] != .bool(true) }
    }

    var liveTitle: String {
        guard active, let last = steps.last, last.data["activity_only"] == .bool(true),
              !steps.contains(where: { !$0.thinking && $0.running }) else { return statusTitle }
        let text = last.lineTitle
        return text.hasPrefix("正在推理") ? text : "正在推理"
    }

    var compactCounts: String { counts(for:detailSteps) }

    func counts(for rows:[Step]) -> String {
        guard !rows.isEmpty else { return "" }
        return SubagentGroup.counts(SubagentGroup.rows(rows.map(\.data)),steps:rows.count,tools:calls,live:active)
    }
}

extension RunProcess.Step {
    var lineTitle: String {
        if thinking {
            let first = summaryText?.prefix(512).split(whereSeparator:\.isNewline).first
            let line = first?.trimmingCharacters(in:.whitespaces) ?? ""
            return line.isEmpty ? "思考摘要" : line
        }
        let raw = data["tool_name"]?.string?.lowercased() ?? ""
        if ToolProduct.identify(raw,subagent:subagentToolName(data) != nil) == .a2a {
            let args = toolArguments(data)
            let action = ToolProduct.a2aOperation(raw,action:args["action"]?.string)
            let target = (args["target"] ?? args["agent_name"] ?? args["agent"])?.string
            return "A2A · " + action + (target.map { " " + String($0.prefix(120)) } ?? "")
        }
        let name = toolLabel(toolAction(data).0).operation
        if subagentToolName(data) != nil, let target = targetSummary {
            return name + " · " + target
        }
        guard !failed else { return name }
        if let commandLine { return commandLine }
        guard let target = targetSummary else { return name }
        return name + " · " + target
    }
}

// A disclosure changes the row height below its header. Keep that header
// at its screen coordinate while the lazy stack replaces estimated heights.
@MainActor final class ProcessDisclosureAnchor {
    #if os(iOS)
    weak var marker: UIView?
    private var targetY: CGFloat?

    private var check: CADisplayLink?
    private var remaining = 0
    private var owner: Binding<ProcessDisclosureAnchor?>?

    // SwiftUI can report several intermediate positions in a layout pass.
    // Coalesce them and verify the committed offset on the next display frames.
    func layoutChanged(_ inspecting: Binding<ProcessDisclosureAnchor?>) {
        guard inspecting.wrappedValue === self else { return }
        remaining = 3
        guard check == nil else { return }
        owner = inspecting
        let link = CADisplayLink(target:self,selector:#selector(align))
        check = link
        link.add(to:.main,forMode:.common)
    }

    private func stop() {
        check?.invalidate()
        check = nil
        owner = nil
    }

    @objc private func align() {
        guard owner?.wrappedValue === self else { stop(); return }
        remaining -= 1
        defer { if remaining == 0 { stop() } }
        guard let targetY, let marker, let window = marker.window else { return }
        var parent = marker.superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let scroll = parent as? UIScrollView,
              !scroll.isDragging, !scroll.isDecelerating else { return }
        let delta = marker.convert(.zero,to:window).y - targetY
        let top = -scroll.adjustedContentInset.top
        let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        let y = max(top,min(bottom,scroll.contentOffset.y + delta))
        if abs(y - scroll.contentOffset.y) > 0.5 { scroll.contentOffset.y = y }
    }
    #endif

    func toggle(_ expanded: Binding<Bool>, inspecting: Binding<ProcessDisclosureAnchor?>) {
        #if os(iOS)
        targetY = marker.flatMap { view in view.window.map { view.convert(.zero,to:$0).y } }
        #endif
        var transaction = Transaction(animation:nil)
        transaction.disablesAnimations = true
        if #available(iOS 18, macOS 15, *) {
            transaction.scrollContentOffsetAdjustmentBehavior = .disabled
        }
        withTransaction(transaction) {
            inspecting.wrappedValue = self
            expanded.wrappedValue.toggle()
        }
        #if os(iOS)
        layoutChanged(inspecting)
        #endif
    }
}

#if os(iOS)
// React to actual row movement, including later measurements of nested
// tool details. Only the last tapped header owns the reading position.
private struct ProcessPosition: View {
    let anchor: ProcessDisclosureAnchor
    @Environment(\.inspectingProcess) private var inspecting

    var body: some View {
        ProcessMarker(anchor:anchor)
            .onGeometryChange(for:CGFloat.self) { proxy in
                proxy.frame(in:.global).minY
            } action: { _ in
                anchor.layoutChanged(inspecting)
            }
    }
}

private struct ProcessMarker: UIViewRepresentable {
    let anchor: ProcessDisclosureAnchor
    func makeUIView(context:Context) -> UIView { UIView() }
    func updateUIView(_ view:UIView,context:Context) { anchor.marker = view }
}
#endif

extension View {
    @ViewBuilder func processAnchor(_ anchor: ProcessDisclosureAnchor) -> some View {
        #if os(iOS)
        background {
            ProcessPosition(anchor:anchor).allowsHitTesting(false)
        }
        #else
        self
        #endif
    }
}

extension EnvironmentValues {
    @Entry var inspectingProcess: Binding<ProcessDisclosureAnchor?> = .constant(nil)
}

struct ProcessView: View {
    @ScaledMetric(relativeTo:.footnote) private var summarySize: CGFloat = 14
    @State private var disclosure = ProcessDisclosureAnchor()
    let process: RunProcess
    @State private var manuallyToggled = false
    let store: AppStore
    let roomID: String
    let message: ChatMessage
    let searchSummary: String?
    var actions: AnyView?
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.inspectingProcess) private var inspectingProcess

    var body: some View {
        let failures = process.failures
        let failureSummary = expanded && failures > 0 ? "\(failures) 次失败" : nil
        let rows = process.detailSteps
        let counts = process.counts(for:rows)
        let active = process.active
        let wait = active ? store.runWait(message,room:roomID) : nil
        let running = active && wait == nil
        #if os(iOS)
        let compactHeader = !active && !expanded && !size.isAccessibilitySize && !voiceOver
        #else
        let compactHeader = false
        #endif
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:4) {
                if running {
                    HStack(spacing:5) {
                        if !expanded || !rows.contains(where: \.running) { ProgressView().controlSize(.small).tint(.running) }
                        Text(process.liveTitle).font(.meta).monospacedDigit().foregroundStyle(Color.running)
                    }.padding(.leading,8).frame(minHeight:44).contentShape(Rectangle())
                        .onTapGesture { if !rows.isEmpty { toggle() } }.accessibilityHidden(!rows.isEmpty)
                    actions
                }
                if rows.isEmpty && !running {
                    if let wait {
                        Text(wait.title).font(.meta).foregroundStyle(Color.waiting)
                    } else if !process.continued, process.status != nil {
                        Text(process.statusTitle).font(.meta).foregroundStyle(Color.muted)
                    }
                } else if !rows.isEmpty {
                    Button(action:toggle) {
                        HStack(spacing:6) {
                            if process.status == "completed" && failures == 0 {
                                Image(systemName:"checkmark.circle").foregroundStyle(Color.rgb(0x29CA65))
                                    .frame(width:18).accessibilityHidden(true)
                                Text("已完成").fontWeight(.medium).foregroundStyle(Color.ink)
                            } else if !running {
                                Image(systemName:"list.bullet.indent").frame(width:18).accessibilityHidden(true)
                            }
                            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout(spacing:6))
                            layout {
                                if let waiting = wait {
                                    TimelineView(.explicit(decisionDates(waiting.deadline))) { _ in
                                        Text(store.runWait(message,room:roomID)?.title ?? process.statusTitle).foregroundStyle(Color.waiting)
                                    }
                                } else {
                                    Text(counts).lineLimit(size.isAccessibilitySize ? nil : 1)
                                        .monospacedDigit().foregroundStyle(active ? Color.running : Color.muted)
                                    if !active && process.status != nil && process.status != "failed" && process.status != "completed" {
                                        Text(process.statusTitle)
                                    }
                                }
                            }
                            if process.status == "failed" {
                                Text(process.statusTitle).foregroundStyle(Color.danger)
                            }
                            if let failureSummary {
                                Text(failureSummary).monospacedDigit().layoutPriority(1)
                                Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Color.danger)
                            }
                            Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption2).accessibilityHidden(true)
                            Spacer(minLength:0)
                        }.font(.system(size:summarySize)).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                            .padding(.vertical,compactHeader ? 2 : 4)
                            .frame(minHeight:size.isAccessibilitySize || voiceOver ? 44 : 32,
                                   alignment:compactHeader ? .bottom : .center).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("chat.process")
                        .accessibilityLabel(["执行过程",counts,process.actionTitle,wait?.title ?? process.liveTitle,
                                             process.status == "failed" ? process.statusTitle : nil, failureSummary].compactMap { $0 }.joined(separator:"，"))
                        .accessibilityValue(expanded ? "已展开" : "已折叠")
                }
                if !running && !process.continued { actions }
            }
            if expanded && !rows.isEmpty {
                let timed = rows.contains { $0.elapsedLabel != nil }
                ProcessViewport(initialRows:rows.count,live:active && inspectingProcess.wrappedValue == nil,unbounded:searchSummary != nil || size.isAccessibilitySize || voiceOver) {
                    ForEach(SubagentGroup.rows(rows.map { $0.data })) { group in
                        SubagentDisclosure(group:group,reveal:group.indices.contains { rows[$0].id == searchSummary },
                                           rowHeight:size.isAccessibilitySize || voiceOver || searchSummary != nil ? 44 : 27) {
                            ForEach(group.indices,id:\.self) { index in
                                let row = rows[index]
                                let match = searchSummary == row.id
                                ToolView(disclosure:disclosure,step:row,
                                         ended:!process.showsLiveSteps,
                                         nested:!group.name.isEmpty,timed:timed,largeTargets:voiceOver || searchSummary != nil,
                                         match:match,first:row.id == rows.first?.id,last:row.id == rows.last?.id).id(row.id)
                                    .overlay {
                                        if match {
                                            RoundedRectangle(cornerRadius:8).stroke(Color.running)
                                                .allowsHitTesting(false).id(SearchToolAnchor.id)
                                                .preference(key:SearchToolAnchor.self,value:true)
                                        }
                                    }
                            }
                        }
                    }
                }
            }
        }
        .processAnchor(disclosure)
        .onChange(of:process.autoExpansion,initial:true) { _, desired in
            guard !manuallyToggled else { return }
            #if os(iOS)
            if let searchSummary, process.steps.contains(where:{ $0.id == searchSummary }) { return }
            if let desired { expanded = desired }
            #else
            if desired == true { expanded = true }
            #endif
        }.onChange(of:searchSummary,initial:true) { _, id in
            if let id, process.steps.contains(where:{ $0.id == id }) { expanded = true }
        }.transaction { if reduced { $0.animation = nil; $0.disablesAnimations = true } }
    }

    private func toggle() {
        manuallyToggled = true
        disclosure.toggle($expanded,inspecting:inspectingProcess)
    }
}

private struct ProcessAnchor: ViewModifier {
    let live: Bool
    @Binding var following: Bool
    @State private var scrolling = false

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                #if os(iOS)
                .modifier(BottomEdge(jump:false,track:live && following && !scrolling))
                #else
                .defaultScrollAnchor(.bottom,for:.initialOffset)
                .defaultScrollAnchor(following ? .bottom : nil,for:.sizeChanges)
                #endif
                // Appending a step alone must not opt the reader out of following.
                .onScrollPhaseChange { _, phase, context in
                    let wasScrolling = scrolling
                    scrolling = phase == .interacting || phase == .decelerating
                    if scrolling || wasScrolling {
                        let geo = context.geometry
                        following = geo.contentSize.height - geo.visibleRect.maxY < 5
                    }
                }
                .onScrollGeometryChange(for:Bool.self) { geo in
                    geo.contentSize.height - geo.visibleRect.maxY < 5
                } action: { _, atBottom in
                    if scrolling || atBottom { following = atBottom }
                }
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

private struct ProcessViewport<Content: View>: View {
    let live: Bool
    let unbounded: Bool
    @ViewBuilder let content: Content
    @State private var height: CGFloat
    @State private var following = true

    init(initialRows: Int, live: Bool, unbounded: Bool, @ViewBuilder content: () -> Content) {
        self.live = live
        self.unbounded = unbounded
        self.content = content()
        // Reserve only the compact rows present before the first measurement.
        _height = State(initialValue:CGFloat(min(initialRows,5)) * 27)
    }

    var body: some View {
        if unbounded {
            content
        } else {
            ScrollView {
                VStack(alignment:.leading,spacing:0) { content }
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .modifier(ProcessAnchor(live:live,following:$following))
            .frame(height:min(height,135))
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.visible)
            .accessibilityIdentifier("chat.process.steps")
        }
    }
}

private struct ElapsedAnchor: PreferenceKey {
    struct Target {
        let bounds: Anchor<CGRect>
        let step: RunProcess.Step
    }
    static var defaultValue: [Target] { [] }
    static func reduce(value: inout [Target], nextValue: () -> [Target]) { value += nextValue() }
}

// Place these targets above the message's context menu so a hold never opens Copy / Reply.
struct ToolTimeTargets: ViewModifier {
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ElapsedAnchor.self) { targets in
            if !targets.isEmpty {
                GeometryReader { proxy in
                    ForEach(targets.indices,id:\.self) { index in
                        let target = targets[index]
                        let rect = proxy[target.bounds]
                        TimeTarget(step:target.step, size:rect.size)
                            .position(x:rect.midX,y:rect.midY)
                    }
                }
            }
        }
    }

    private struct TimeTarget: View {
        let step: RunProcess.Step
        let size: CGSize
        @GestureState private var pressing = false
        @State private var hovering = false

        var body: some View {
            Color.clear.frame(width:size.width,height:size.height)
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance:0).updating($pressing) { drag, inside, _ in
                    inside = CGRect(origin:.zero,size:size).contains(drag.location)
                })
                .onHover { hovering = $0 }
                .anchorPreference(key:ElapsedTip.self,value:.bounds) { bounds in
                    guard pressing || hovering, let text = step.elapsedDetail else { return nil }
                    return (bounds,text)
                }
                .accessibilityElement()
                .accessibilityLabel(step.thinking ? "步骤间隔" : "执行耗时")
                .accessibilityValue(Text(verbatim:step.elapsedDetail ?? ""))
                .accessibilityIdentifier("chat.tool.elapsed")
        }
    }
}

struct ElapsedTip: PreferenceKey {
    typealias Value = (bounds: Anchor<CGRect>, text: String)?
    static var defaultValue: Value { nil }
    static func reduce(value: inout Value, nextValue: () -> Value) { value = nextValue() ?? value }
}

private struct ToolView: View {
    let disclosure: ProcessDisclosureAnchor
    @Environment(\.inspectingProcess) private var inspectingProcess
    @State private var showFailure = false
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var size
    let step: RunProcess.Step
    private var data: [String: JSONValue] { step.data }
    @ScaledMetric(relativeTo:.caption) private var elapsedWidth: CGFloat = 38
    let ended, nested, timed, largeTargets, match, first, last: Bool
    private var name: String { data["tool_name"]?.string ?? "工具" }
    private var action: (String, String) { toolAction(data) }

    private var product: String? {
        ToolProduct.identify(name,subagent:subagentToolName(data) != nil)?.rawValue
    }

    private var state: (icon:String, title:String, color:Color) {
        if step.failed { return ("exclamationmark.circle.fill","失败",.danger) }
        if step.running && !ended { return ("circle.dotted","执行中",.running) }
        if step.thinking || ["success","succeeded","completed"].contains(data["status"]?.string ?? "") {
            return ("checkmark.circle","成功",.rgb(0x29CA65))
        }
        if data["status"] == .string("cancelled") { return ("minus.circle","已取消",.muted) }
        return ("questionmark.circle","结果未确认",.muted)
    }

    var body: some View {
        let status = state
        let showingSummary = step.thinking && expanded
        let title = showingSummary ? step.summaryText ?? step.lineTitle : step.lineTitle
        let rowHeight: CGFloat = size.isAccessibilitySize || largeTargets ? 44 : 27
        let operation = step.thinking ? "思考摘要" : action.0
        let elapsed = step.elapsedLabel
        VStack(alignment:.leading,spacing:0) {
            Button {
                if size.isAccessibilitySize && step.failed && !expanded { showFailure = true }
                else {
                    disclosure.toggle($expanded,inspecting:inspectingProcess)
                }
            } label: {
                VStack(alignment:.leading,spacing:0) {
                    HStack(spacing:5) {
                        if step.running && !ended && !step.failed {
                            ProgressView().controlSize(.small).tint(.running).frame(width:18)
                        } else { marker(status.icon,color:status.color) }
                        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout(spacing:5))
                        layout {
                            rowText(thought:step.thinking,title:title,revealed:showingSummary)
                            timeColumn(step,height:rowHeight)
                        }
                        disclosureArrow
                    }.frame(minHeight:rowHeight)
                        .background { connector(start:first,end:last) }
                }.font(nested ? .caption2 : .copy).padding(.trailing,6)
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier(step.thinking ? "chat.thinking." + step.id : match ? "chat.tool.match" : "chat.tool")
                .accessibilityLabel([operation,title == operation ? nil : title,status.title,step.exitLabel,elapsed]
                    .compactMap { $0 }.joined(separator:"，"))
                .accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded && !step.thinking {
                details.padding(8).background(Color.canvas,in:RoundedRectangle(cornerRadius:8))
                    .padding(.leading,23).padding(.bottom,5)
                    .background(alignment:.leading) {
                        if !last { Color.line.frame(width:1).offset(x:8.5) }
                    }
            }
        }
        .onChange(of:match,initial:true) { _, selected in
            if selected && step.thinking { expanded = true }
        }
        .sheet(isPresented:$showFailure) {
            NavigationStack {
                ScrollView { details.padding(.horizontal,14) }
                    .font(.copy).detailBar(toolLabel(operation).operation)
                    .toolbar {
                        ToolbarItem(placement:.confirmationAction) {
                            Button("完成") { showFailure = false }.accessibilityIdentifier("tool.closeFailure")
                        }
                    }
            }
        }
    }

    private var disclosureArrow: some View {
        Image(systemName:expanded ? "chevron.down" : "chevron.right")
            .font(.caption2).frame(width:12).foregroundStyle(Color.muted)
    }

    private func rowText(thought: Bool, title: String, revealed: Bool) -> some View {
        let parts = title.components(separatedBy:" · ")
        let command = !thought && step.isCommand
        let brand = product == "gh" ? "GitHub" : product == "mcp" ? "MCP" : nil
        let botAction = product == "Bot" && parts[0].hasSuffix("子智能体")
        let label = thought ? "思考" : command ? "终端" : botAction ? "子智能体" : brand ?? parts[0]
        let detail = ([botAction ? String(parts[0].dropLast(4)) : ""] + parts.dropFirst())
            .filter { !$0.isEmpty }.joined(separator:" · ")
        let taskTitle = product == "AT" && !step.failed ? toolArguments(data)["title"]?.string : nil
        let summary = thought || command || brand != nil ? title : detail.isEmpty ? taskTitle ?? "" : detail
        return HStack(spacing:5) {
            Group {
                if thought { Image(systemName:"lightbulb") }
                else if name == "context_compaction" { ContextWand() }
                else if product == "AT" { Image(systemName:action.1).foregroundStyle(Color.muted) }
                else if let product {
                    Portrait.portrait("Tool" + product)
                        .renderingMode(product == "a2a" ? .original : .template)
                        .resizable().scaledToFit()
                } else { Image(systemName:action.1) }
            }.font(.meta).frame(width:16,height:16).accessibilityHidden(true)
            Text(verbatim:label).fontWeight(.medium)
                .lineLimit(size.isAccessibilitySize ? nil : 1)
                .frame(width:size.isAccessibilitySize || summary.isEmpty ? nil : 62,alignment:.leading)
            if !summary.isEmpty {
                Text(verbatim:summary).foregroundStyle(Color.muted)
                    .lineLimit(revealed || size.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal:false,vertical:revealed)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private func timeColumn(_ item: RunProcess.Step, height: CGFloat) -> some View {
        if let label = item.elapsedLabel {
            Text(verbatim:label).font(.meta).monospacedDigit().foregroundStyle(Color.muted)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(width:size.isAccessibilitySize ? nil : elapsedWidth,alignment:.trailing)
                .frame(minHeight:height,alignment:.leading)
                .anchorPreference(key:ElapsedAnchor.self,value:.bounds) { [.init(bounds:$0,step:item)] }
        } else if timed && !size.isAccessibilitySize {
            Color.clear.frame(width:elapsedWidth,height:1)
        }
    }

    private func marker(_ icon: String, color: Color) -> some View {
        Image(systemName:icon).foregroundStyle(color)
            .font(.footnote).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width:18).background(Color.surface,in:Circle())
    }

    @ViewBuilder private func connector(start: Bool, end: Bool) -> some View {
        if !start || !end {
            GeometryReader { bounds in
                let half = bounds.size.height / 2
                Color.paired(0xB6E9CC,0x295842).frame(width:1,height:start || end ? half : bounds.size.height)
                    .offset(x:8.5,y:start ? half : 0)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            if step.failed {
                Text(step.exitLabel.map { "失败 · " + $0 } ?? "失败").font(.meta).foregroundStyle(Color.danger)
            } else if let exit = step.exitLabel {
                Text(exit).font(.meta).foregroundStyle(Color.muted)
            }
            if let summary = step.detailSummary, summary != step.commandLine, summary != step.targetSummary {
                Text(verbatim:summary).font(.meta).lineLimit(2).foregroundStyle(Color.muted)
            }
            if toolLabel(action.0).operation != name { Text(name).font(.meta.monospaced()).textSelection(.enabled) }
            if let note = data["note"]?.string, !note.isEmpty {
                ToolValue(text:note,code:false)
            }
            let error = data["error"] ?? data["result"]?.object?["error"]
            let reason = step.toolFailure.map(JSONValue.string)
            ForEach(["reason","arguments","result","error"], id: \.self) { key in
                let value = switch key {
                case "reason": reason
                case "arguments": data[key] ?? data["args"]
                case "error": error == reason ? nil : error
                default: data[key]
                }
                if let value, value != .null {
                    let title = ["arguments":"参数","result":"结果","reason":"失败原因","error":"错误详情"][key] ?? key
                    let text = value.toolText
                    let header = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout())
                    header {
                        Text(title).fontWeight(.medium).foregroundStyle(key == "reason" ? Color.danger : Color.ink)
                        if value.isToolPreview { Text("服务端仅提供预览").font(.meta).foregroundStyle(Color.waiting) }
                        if !size.isAccessibilitySize { Spacer() }
                        #if os(iOS)
                        ToolCopyButton(title:value.isToolPreview ? "复制预览" : "复制" + title,text:text)
                        #endif
                    }
                    ToolValue(text:text,code:key != "reason",preview:value.isToolPreview)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(iOS)
struct ToolCopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
        } label: {
            Text(copied ? "已复制" : title)
        }.buttonStyle(ActionStyle(primary:false))
            .accessibilityLabel(title).accessibilityValue(copied ? "已复制" : "")
            .onChange(of:text) { copied = false }
            .task(id:copied) {
                guard copied else { return }
                do { try await Task.sleep(for:.seconds(1.5)) } catch { return }
                copied = false
            }
    }
}
#endif

struct ToolValue: View {
    let text: String
    var code = true
    var preview = false
    @State private var all = false
    var body: some View {
        let long = text.prefix(601).count > 600 || text.prefix(600).filter { $0.isNewline }.count >= 8
        Text(long && !all ? String(text.prefix(600)) : text)
            .lineLimit(long && !all ? 8 : nil).font(code ? .meta.monospaced() : .meta).textSelection(.enabled)
        if long {
            Button { all.toggle() } label: {
                Text(all ? "收起" : preview ? "展开预览" : "展开全文")
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
        }
    }
}

struct AgentText: View {
    let store: AppStore
    let text: String
    let sender: String
    var streaming = false
    var progressive = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var assistantAnswer = false
    var historicalAnswer = false
    @ScaledMetric(relativeTo:.callout) private var historyLimit: CGFloat = 140
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.initiallyExpanded) private var initiallyExpanded
    @State private var manualExpansion: Bool?
    private var expanded: Bool { manualExpansion ?? initiallyExpanded }
    @State private var height: CGFloat = 0
    @State private var shown: String?

    var body: some View {
        if let link = TaskLink(text) {
            if !link.text.isEmpty { answer(link.text) }
            if let task = link.resolve(in: store.tasks) {
                TaskCard(store: store, task: task, sender: sender)
            } else {
                Label("当前任务列表中未找到此任务", systemImage: "doc.text.magnifyingglass")
                    .font(.meta).foregroundStyle(Color.muted)
            }
        } else if !reduced && (streaming || progressive) {
            let chunk = max(1,(text.count + 39) / 40)
            let initial = streaming ? text : String(text.prefix(chunk))
            let visible = shown.flatMap { text.hasPrefix($0) ? $0 : nil } ?? (shown == nil ? initial : text)
            answer(visible).task(id:text) {
                shown = visible
                var rest = text.dropFirst(visible.count)
                while !rest.isEmpty {
                    do { try await Task.sleep(for:.milliseconds(24)) } catch { return }
                    shown?.append(contentsOf:rest.prefix(chunk))
                    rest = rest.dropFirst(chunk)
                }
            }
        } else { answer(text) }
    }

    private func answer(_ text: String) -> some View {
        let content = MarkdownContent(source:text,blockSpacing:9,separateParagraphs:true).font(.callout).lineSpacing(4)
            .fixedSize(horizontal:false,vertical:true)
        return Group {
            if historicalAnswer && !streaming && !voiceOver && (!progressive || reduced || shown == self.text) {
                let long = height > historyLimit + 1
                VStack(alignment:.leading,spacing:4) {
                    content
                        .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height = $0 }
                        .frame(maxHeight:!expanded ? historyLimit : nil,alignment:.top)
                        .clipped()
                        .mask {
                            if long && !expanded {
                                LinearGradient(stops:[.init(color:.black,location:0.85),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                            } else { Color.black }
                        }
                    if long {
                        Button(expanded ? "收起" : "展开全文") { manualExpansion = !expanded }
                            .buttonStyle(.plain).font(.meta).foregroundStyle(Color.paired(0x18603E,0xAAEACA))
                            .frame(minHeight:28)
                    }
                }
            } else { content }
        }
        .padding(.horizontal,assistantAnswer ? 12 : 0)
        .padding(.vertical,assistantAnswer ? 9 : 0)
        .background(assistantAnswer ? Color.paired(0xF6F7F8,0x242628) : Color.clear,
                    in:RoundedRectangle(cornerRadius:15))
    }
}

struct TaskCard: View {
    let store: AppStore
    let task: BoardTask
    var sender: String?
    var open: (() -> Void)?
    var body: some View {
        if let open {
            Button(action:open) { card.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            let assignee = store.allAssistants.first { $0.matrixUserID == task.assignee }?.name ?? task.assignee
            Text(task.title).font(.bar).fixedSize(horizontal: false, vertical: true)
            Text((sender.map { $0 + " 派发 · " } ?? "") + "负责人 " + assignee).font(.meta).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = store.taskProgress[task.id] {
                ProgressView(value:Double(progress.completed), total:Double(progress.total)).tint(Color.running)
                Text("\(progress.completed) / \(progress.total) 个节点完成").font(.meta).foregroundStyle(Color.muted)
                if open == nil, let step = progress.step(parent:task.status) { Text(step).lineLimit(2) }
            }
            HStack {
                let stage = open == nil ? task.stage : store.conversationStage(task)
                if open != nil && stage == .completed {
                    Image(systemName:"checkmark.circle").foregroundStyle(Color.rgb(0x29CA65))
                }
                if open != nil && stage == .active { ProgressView().controlSize(.small) }
                Status(value:stage == .review ? "submitted" : task.status)
                if open != nil, let progress = store.taskProgress[task.id],
                   stage != .review || progress.completed < progress.total,
                   let step = progress.step(parent:task.status) {
                    let prefix = TaskStage.label(task.status) + " · "
                    Text(step.hasPrefix(prefix) ? String(step.dropFirst(prefix.count)) : step)
                        .font(.meta).foregroundStyle(Color.muted).lineLimit(2)
                }
                Spacer()
                if open != nil {
                    Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                } else {
                    Button("查看任务") { store.path.append(.task(task.id)) }.buttonStyle(ActionStyle(primary: false))
                }
            }
        }.padding(9).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct ReviewCard: View {
    let store: AppStore
    let roomID: String
    let message: ChatMessage
    let report: ReviewReport
    @Binding var draft: Draft
    @State private var picked = Set<String>()
    @State private var expanded = false

    private var writable: Bool {
        store.canPost(roomID) && store.matrix.rooms[roomID]?.members[message.sender] != nil
    }

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            DisclosureGroup(isExpanded:$expanded) {
                ForEach(report.issues) { issue in
                    let selected = picked.contains(issue.id)
                    Button {
                        if selected { picked.remove(issue.id) } else { picked.insert(issue.id) }
                    } label: {
                        HStack(alignment:.top,spacing:6) {
                            if writable { Image(systemName:selected ? "checkmark.square.fill" : "square") }
                            VStack(alignment:.leading,spacing:3) {
                                Text(issue.severity + " · " + issue.anchor)
                                if let repro = issue.repro { Text("复现  " + repro).font(.meta) }
                                if let owner = issue.owner { Text("责任节点  " + owner).font(.meta).foregroundStyle(Color.muted) }
                            }
                            Spacer()
                        }.multilineTextAlignment(.leading).frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!writable)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
                if writable {
                    Button("加入修复草稿（\(picked.count)）") {
                        guard writable, let text = report.repairText(selected:picked,event:message.id) else { return }
                        var updated = draft
                        if !updated.text.contains(text) {
                            updated.text += (updated.text.isEmpty ? "" : "\n\n") + text
                        }
                        updated.mention = message.sender
                        updated.reply = message.id
                        draft = updated
                        picked.removeAll()
                    }.buttonStyle(ActionStyle()).disabled(picked.isEmpty || draft.edit != nil || store.sending ||
                        (draft.reply != nil && draft.reply != message.id) || (draft.mention != nil && draft.mention != message.sender))
                }
            } label: {
                VStack(alignment:.leading,spacing:3) {
                    if let note = report.conversationNote(body:message.body) {
                        Text(note).font(.chatBody).foregroundStyle(Color.ink)
                        Text(report.roundLabel + " · " + report.verdict + " · 查看详情")
                            .font(.meta).foregroundStyle(Color.muted)
                    } else {
                        Text(report.title).font(.bar)
                        Text(report.roundLabel + " · " + report.verdict)
                        Text("\(report.blockers) 阻断 · \(report.issues.count - report.blockers) 建议")
                            .font(.meta).foregroundStyle(Color.muted)
                    }
                }.frame(minHeight:44)
            }
            if let summary = report.summary { Text(summary) }
            if let project = report.projectID {
                let tasks = store.tasks.filter { $0.roomID == roomID && $0.projectID == project }
                if tasks.count == 1, let task = tasks.first {
                    Button { store.path.append(.task(task.id)) } label: {
                        Label(task.title,systemImage:"checklist").lineLimit(2).frame(minHeight:44)
                    }.buttonStyle(.plain)
                }
            }
        }.padding(9).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
    }
}
