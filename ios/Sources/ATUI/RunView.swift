import SwiftUI
import ATCore

struct RunView: View {
    let store: AppStore
    let roomID: String
    let message: ChatMessage
    var body: some View {
        let steps = message.blocks
        if let execution = message.execution {
            let status = execution["status"]?.string ?? ""
            let label = ["completed":"执行完成", "running":"执行中", "stopping":"停止中", "stopped":"已停止",
                         "failed":"执行失败", "unavailable":"执行不可用"][status] ?? message.body
            Label(label, systemImage: status == "completed" ? "checkmark.circle" : "circle.dotted")
                .font(.meta).foregroundStyle(status == "running" ? Color.running : Color.muted)
        } else {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, block in
                let type = block["type"]?.string ?? ""
                switch type {
                case "text": MessageText(text: block["text"]?.string ?? message.body, mine: false)
                case "thinking":
                    DisclosureGroup("思考摘要") { Text(block["content"]?.string ?? "").textSelection(.enabled) }
                        .font(.meta).foregroundStyle(Color.muted).frame(minHeight: 44)
                case "tool_call": ToolView(data: block["payload"]?.object ?? block)
                case "review.report":
                    ReviewCard(store: store, roomID: roomID, message: message, report: block["payload"]?.object ?? block)
                case "error":
                    DisclosureGroup(block["message"]?.string ?? "执行异常") {
                        Text(block["payload"]?.display ?? message.body).textSelection(.enabled)
                    }.foregroundStyle(Color.waiting).frame(minHeight: 44)
                case "confirmation":
                    if let status = block["status"]?.string, ["answered","expired","cancelled"].contains(status) {
                        Text(["answered":"已答复","expired":"已过期","cancelled":"已取消"][status] ?? status)
                    } else if block["question"] == nil && block["questions"] == nil { Text(message.body) }
                default: Text(block["text"]?.string ?? block["message"]?.string ?? message.body).textSelection(.enabled)
                }
            }
        }
    }
}

struct MessageText: View {
    let text: String
    let mine: Bool
    var body: some View {
        let markdown = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        Text(markdown ?? AttributedString(text)).lineSpacing(2)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(mine ? Color.selected : Color.canvas, in: UnevenRoundedRectangle(
                topLeadingRadius: mine ? 11 : 0, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: mine ? 0 : 11))
    }
}

private struct ToolView: View {
    let data: [String: JSONValue]
    private var name: String { data["tool_name"]?.string ?? "工具" }
    private var action: (String, String) {
        let value = name.lowercased()
        for (key,title,icon) in [("read","读取文件","doc"), ("write","写入文件","square.and.pencil"),
                                 ("edit","修改文件","pencil"), ("search","搜索","magnifyingglass"),
                                 ("bash","运行命令","terminal"), ("shell","运行命令","terminal"),
                                 ("exec","运行命令","terminal"), ("task","派发任务","arrow.triangle.branch"),
                                 ("mcp","外部工具","network")] where value.contains(key) {
            return (title,icon)
        }
        return (name,"wrench.and.screwdriver")
    }
    var body: some View {
        let status = data["status"]?.string ?? ""
        let args = data["arguments"]?.object
        let target = ["path","file_path","command","query","q","url"].compactMap { args?[$0]?.string }.first
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.meta.monospaced())
                ForEach(["arguments","result","error"], id: \.self) { key in
                    if let value = data[key], value != .null {
                        Text(["arguments":"参数","result":"结果","error":"失败原因"][key] ?? key).fontWeight(.medium)
                        Text(value.display).font(.meta.monospaced()).textSelection(.enabled)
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
                        Text("\((end-start)/1000, specifier: "%.1f") s")
                    }
                }
                if let detail = data["result"]?.string ?? target {
                    Text(detail).lineLimit(1).font(.meta).foregroundStyle(Color.muted)
                }
            }.frame(minHeight: 44)
        }.padding(.horizontal, 9).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct TaskCard: View {
    let store: AppStore
    let task: BoardTask
    let sender: String
    var body: some View {
        let nodes = store.taskIndex.filter { $0.main_task_id == task.taskID && $0.task_kind == "execution" }
        let completed = nodes.filter { $0.status == "completed" }.count
        VStack(alignment: .leading, spacing: 6) {
            Text(task.title).font(.bar)
            Text("\(sender) 派发 · \(task.assignee)").font(.meta).foregroundStyle(Color.muted)
            if !nodes.isEmpty {
                ProgressView(value: Double(completed), total: Double(nodes.count))
                Text("\(completed) / \(nodes.count) · \(nodes.first { $0.status == "in_progress" }?.title ?? task.stage.rawValue)")
            }
            HStack {
                Text(task.status == "revision" ? "需修订" : task.stage.rawValue)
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
    let report: [String: JSONValue]
    @State private var picked = Set<String>()
    var body: some View {
        if case .array(let values) = report["issues"], !values.isEmpty,
           case .number(let round) = report["round"], let verdict = report["verdict"]?.string {
            VStack(alignment: .leading, spacing: 5) {
                Text("第 \(Int(round)) 轮 · " + (["pass":"通过","revision_needed":"需修订","blocked":"阻塞"][verdict] ?? verdict)).font(.bar)
                if let summary = report["summary"]?.string { Text(summary) }
                ForEach(Array(values.enumerated()), id: \.offset) { _, issue in
                    if let data = issue.object, let id = data["id"]?.string {
                        Toggle(isOn: Binding(get: { picked.contains(id) }, set: {
                            if $0 { picked.insert(id) } else { picked.remove(id) }
                        })) {
                            Text([data["severity"] == .string("blocker") ? "阻断" : "建议", data["anchor"]?.string,
                                  data["repro"]?.string ?? id].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                }
                Button("加入修复草稿") {
                    let details = values.filter { picked.contains($0.object?["id"]?.string ?? "") }.map(\.display).joined(separator: "\n")
                    var draft = store.drafts[roomID + "|"] ?? Draft()
                    draft.text += "【修复派单 · 第 \(Int(round)) 轮】\n请处理以下审查问题（原报告事件 \(message.id)）\n" + details
                    draft.transaction = UUID().uuidString
                    store.drafts[roomID + "|"] = draft
                }.buttonStyle(ActionStyle()).disabled(picked.isEmpty || store.matrix.rooms[roomID]?.encrypted != false)
            }.padding(9).background(Color.canvas, in: RoundedRectangle(cornerRadius: 9))
        } else { Text(message.body) }
    }
}
