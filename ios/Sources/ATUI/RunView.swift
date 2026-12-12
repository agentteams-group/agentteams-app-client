import SwiftUI
import ATCore

struct RunView: View {
    let store: AppStore
    let roomID: String
    let message: ChatMessage
    @Binding var draft: Draft
    var body: some View {
        if let execution = message.execution {
            let status = execution["status"]?.string ?? ""
            Label(runStatus[status] ?? message.body, systemImage: status == "completed" ? "checkmark.circle" : "circle.dotted")
                .font(.meta).foregroundStyle(status == "running" ? Color.running : Color.muted)
        } else {
            let requests = QuestionRequest.parse(message,roomID:roomID)
            ForEach(message.segments) { segment in
                let block = segment.block
                if let process = segment.process {
                    ProcessView(process: process)
                } else {
                    switch block["type"]?.string {
                    case "text":
                        AgentText(store: store, text: block["text"]?.string ?? message.body,
                                  sender: store.matrix.rooms[roomID]?.members[message.sender] ?? message.sender)
                    case "review.report":
                        if let report = ReviewReport(block["payload"]?.object ?? block) {
                            ReviewCard(store:store,roomID:roomID,message:message,report:report,draft:$draft)
                                .id(message.latestID)
                        } else {
                            MessageText(text:message.body,mine:false)
                        }
                    case "error":
                        DisclosureGroup(block["message"]?.string ?? "执行异常") {
                            Text(block["payload"]?.display ?? message.body).textSelection(.enabled)
                        }.foregroundStyle(Color.waiting).frame(minHeight: 44)
                    case "confirmation":
                        if let question = requests.first(where:{ $0.blockIndex == segment.id }) {
                            TimelineView(.explicit(decisionDates(question.responseDeadline))) { _ in
                                QuestionActions(store:store,request:question,status:store.status(question))
                                    .id(question.sourceVersion)
                            }
                        } else if let status = block["status"]?.string, ["answered","expired","cancelled"].contains(status) {
                            Text(["answered":"已答复","expired":"已过期","cancelled":"已取消"][status] ?? status)
                        } else { Text(block["question"]?.string ?? message.body) }
                    default: Text(block["text"]?.string ?? block["message"]?.string ?? message.body).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

struct MessageText: View {
    let text: String
    let mine: Bool
    var body: some View {
        MarkdownContent(source:text).lineSpacing(2)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(mine ? Color.selected : Color.canvas, in: UnevenRoundedRectangle(
                topLeadingRadius: mine ? 11 : 0, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: mine ? 0 : 11))
    }
}

private let runStatus = ["completed":"执行完成", "running":"执行中", "stopping":"停止中",
                         "stopped":"已停止", "failed":"执行失败", "unavailable":"执行不可用"]

private func toolAction(_ data: [String: JSONValue]) -> (String, String) {
    let name = data["tool_name"]?.string ?? "工具调用"
    if ["teamharness.task", "mcp__teamharness__task"].contains(name.lowercased()),
       let action = data["arguments"]?.object?["action"]?.string {
        let title = ["get":"获取任务上下文", "create":"创建任务", "plan":"制定执行计划", "amend":"更新执行要求",
                     "begin":"开始执行任务", "submit":"提交任务结果", "accept":"验收任务结果", "reject":"退回任务结果",
                     "complete":"完结主任务", "cancel":"取消任务", "files_list":"查看产物列表", "files_read":"读取产物内容",
                     "files_get":"下载产物", "files_put":"发布任务产物"][action]
        return (title ?? "调用任务工具", "arrow.triangle.branch")
    }
    let value = name.lowercased()
    for (key,title,icon) in [("read","读取文件","doc"), ("write","写入文件","square.and.pencil"),
                             ("edit","修改文件","pencil"), ("patch","修改文件","pencil"),
                             ("search","搜索","magnifyingglass"), ("bash","运行命令","terminal"),
                             ("shell","运行命令","terminal"), ("exec","运行命令","terminal"),
                             ("task","派发任务","arrow.triangle.branch"), ("mcp","外部工具","network")] where value.contains(key) {
        return (title,icon)
    }
    return (name,"wrench.and.screwdriver")
}

private extension RunProcess {
    var actionTitle: String { current["type"] == .string("thinking") ? "思考摘要" : toolAction(current).0 }
    var active: Bool { status == "running" || (status == nil && steps.contains(where: \.running)) }
    var statusTitle: String { status.flatMap { runStatus[$0] } ?? (active ? "执行中" : "执行过程") }
}

extension ATCore.ConversationRow {
    var activityTitle: String {
        if let process { return process.statusTitle + " · " + process.actionTitle }
        return message.listSummary
    }
}

extension ChatRoom {
    func excerpt(_ event: String) -> String? {
        guard let id = canonicalID(event) else { return nil }
        return messages.first { $0.id == id }?.excerpt
    }
}

extension ChatMessage {
    var listSummary: String {
        let source = attachment != nil && !captionOrText.isEmpty ? captionOrText : excerpt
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

struct ProcessView: View {
    let process: RunProcess
    @State private var expanded = false

    var body: some View {
        let title = process.actionTitle
        let active = process.active
        let status = process.statusTitle
        VStack(alignment: .leading, spacing: 3) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    Text(status).foregroundStyle(active ? Color.running : Color.ink)
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                    if process.calls > 0 { Text("\(process.calls) 次调用") }
                    if process.failures > 0 { Text("\(process.failures) 失败").foregroundStyle(Color.waiting) }
                }.font(.meta).foregroundStyle(Color.muted)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已折叠")
            if expanded {
                ForEach(process.steps) { step in
                    if step.thinking {
                        ToolValue(text: step.data["content"]?.string ?? step.data["text"]?.string ?? "", code: false)
                            .font(.meta).foregroundStyle(Color.muted).textSelection(.enabled)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                    } else {
                        ToolView(step: step, ended: process.status.map { $0 != "running" && $0 != "stopping" } ?? false)
                    }
                }
            }
        }
    }
}

private struct ToolView: View {
    let step: RunProcess.Step
    private var data: [String: JSONValue] { step.data }
    let ended: Bool
    private var name: String { data["tool_name"]?.string ?? "工具" }
    private var action: (String, String) { toolAction(data) }
    var body: some View {
        let raw = data["status"]?.string ?? ""
        let canonical = ["in_progress":"running","success":"succeeded","completed":"succeeded","error":"failed"][raw] ?? raw
        let status = step.failed ? "failed" : ended && canonical == "running" ? "" : canonical
        let args = data["arguments"]?.object
        let target = ["title","path","file_path","command","query","q","url"].compactMap { args?[$0]?.string }.first
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.meta.monospaced())
                if let reason = step.failureReason {
                    Text("失败原因 · " + reason).foregroundStyle(Color.waiting).textSelection(.enabled)
                }
                ForEach(["arguments","result","error"], id: \.self) { key in
                    if let value = data[key] ?? (key == "error" ? data["result"]?.object?["error"] : nil), value != .null {
                        Text(["arguments":"参数","result":"结果","error":"失败原因"][key] ?? key).fontWeight(.medium)
                        ToolValue(text: value.display)
                        #if os(iOS)
                        Button("复制") { UIPasteboard.general.string = value.display }.buttonStyle(ActionStyle(primary: false))
                        #endif
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Label(action.0, systemImage: action.1)
                    Spacer()
                    Text(["running":"执行中","succeeded":"成功","failed":"失败","cancelled":"已取消"][status] ?? "结果未确认")
                        .foregroundStyle(status == "running" ? Color.running : status == "failed" ? Color.red : Color.muted)
                    if case .number(let start) = data["started_at"], case .number(let end) = data["finished_at"], end >= start {
                        if end - start < 100 { Text("\(end-start, specifier: "%.0f") ms") }
                        else { Text("\((end-start)/1000, specifier: "%.1f") s") }
                    }
                }
                if let detail = step.failureReason ?? data["result"]?.string ?? data["result"]?.object?["output"]?.string ?? target {
                    Text(detail).lineLimit(1).font(.meta).foregroundStyle(Color.muted)
                }
            }.frame(minHeight: 44)
        }.padding(.horizontal, 9).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct ToolValue: View {
    let text: String
    var code = true
    @State private var all = false
    var body: some View {
        let long = text.utf8.count > 600 || text.prefix(600).filter { $0.isNewline }.count > 8
        Text(long && !all ? String(text.prefix(600)) : text)
            .lineLimit(long && !all ? 8 : nil).font(code ? .meta.monospaced() : .meta).textSelection(.enabled)
        if long {
            Button(all ? "收起" : "展开全文") { all.toggle() }.frame(minHeight: 44)
        }
    }
}

struct AgentText: View {
    let store: AppStore
    let text: String
    let sender: String

    var body: some View {
        if let link = TaskLink(text) {
            if !link.text.isEmpty { MessageText(text: link.text, mine: false) }
            if let task = link.resolve(in: store.tasks) {
                TaskCard(store: store, task: task, sender: sender)
            } else {
                Label("当前任务列表中未找到此任务", systemImage: "doc.text.magnifyingglass")
                    .font(.meta).foregroundStyle(Color.muted)
            }
        } else { MessageText(text: text, mine: false) }
    }
}

struct TaskCard: View {
    let store: AppStore
    let task: BoardTask
    let sender: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let assignee = store.allAssistants.first { $0.matrixUserID == task.assignee }?.name ?? task.assignee
            Text(task.title).font(.bar).fixedSize(horizontal: false, vertical: true)
            Text("\(sender) 派发 · 负责人 \(assignee)").font(.meta).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = store.taskProgress[task.id] {
                ProgressView(value:Double(progress.completed), total:Double(progress.total)).tint(Color.running)
                Text("\(progress.completed) / \(progress.total) 个节点完成").font(.meta).foregroundStyle(Color.muted)
                if let step = progress.step(parent:task.status) { Text(step).lineLimit(2) }
            }
            HStack {
                Status(value:task.status)
                Spacer()
                Button("查看任务") { store.path.append(.task(task.id)) }.buttonStyle(ActionStyle(primary: false))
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
        guard let user = store.session?.userID, !store.readOnly.contains(roomID),
              let room = store.matrix.rooms[roomID], room.members[message.sender] != nil else { return false }
        return room.canPostMessage(user:user)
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
                    Text(report.title).font(.bar)
                    Text(report.roundLabel + " · " + report.verdict)
                    Text("\(report.blockers) 阻断 · \(report.issues.count - report.blockers) 建议")
                        .font(.meta).foregroundStyle(Color.muted)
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
