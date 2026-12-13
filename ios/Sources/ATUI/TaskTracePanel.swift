import SwiftUI
import ATCore

struct TaskTraceReport {
    let complete: Bool
    let gaps: [String]
    let entries: [Entry]
    let agents: [Agent]
    let usage: Usage
    let durationMS: Int?
    var tokens: Int? { usage.tokens }
    var usageComplete: Bool { usage.complete }
    var missingTasks: Int { gaps.filter { $0.hasPrefix("no_trace_for_task:") }.count }
    var roomMatches: Int { entries.filter(\.byRoom).count }

    struct Usage {
        let calls, reported, fullyReported, tools, failedTools: Int
        let tokens: Int?
        let complete: Bool

        var breakdown: String {
            var parts = [String]()
            if fullyReported > 0 { parts.append("完整上报 \(fullyReported) 次") }
            if reported > fullyReported { parts.append("部分上报 \(reported - fullyReported) 次") }
            if calls > reported { parts.append("未上报 \(calls - reported) 次") }
            return parts.joined(separator:" · ")
        }

        init(_ entries: [Entry]) {
            let steps = entries.flatMap(\.steps)
            let models = steps.filter { $0.fields["type"] == .string("GENERATION") }
            let measured = models.compactMap(\.tokens)
            calls = models.count
            reported = measured.count
            tokens = measured.isEmpty ? nil : Int(exactly:measured.reduce(0.0) { $0 + Double($1) })
            fullyReported = models.filter(\.usageComplete).count
            complete = tokens != nil && fullyReported == calls
            let executions = steps.filter(\.isTool)
            tools = executions.count
            failedTools = executions.filter { $0.status == "失败" }.count
        }
    }

    struct Agent: Identifiable {
        let name: String
        let usage: Usage
        let runs: [Run]
        var id: String { name }
    }

    struct Run: Identifiable {
        let id: String
        let entries: [Entry]
        let durationMS: Int?
        var start: Date? { entries.first?.start }

        func interval(for step: Step) -> ClosedRange<Double>? {
            guard let start, let durationMS, durationMS > 0,
                  let time = step.start, let length = step.milliseconds else { return nil }
            let offset = (time.timeIntervalSince(start) * 1000).rounded()
            let scale = Double(durationMS)
            guard offset >= 0, offset <= scale else { return nil }
            return (offset / scale)...min(1,(offset + Double(length)) / scale)
        }
    }

    private static func span(_ entries: [Entry]) -> Int? {
        guard let first = entries.compactMap(\.start).min(), let last = entries.compactMap(\.end).max() else { return nil }
        return Int(exactly:(last.timeIntervalSince(first) * 1000).rounded())
    }

    struct Entry: Identifiable {
        let id, name, agent: String
        let task, taskTitle: String?
        let runID: String
        let start, end: Date?
        let byRoom: Bool
        let steps: [Step]
        let trace: JSONValue
    }

    struct Step: Identifiable {
        let id, traceID: String
        let fields: [String:JSONValue]
        let start, end: Date?
        var depth = 0
        var name: String { fields["name"]?.string ?? fields["model"]?.string ?? fields["type"]?.string ?? "执行步骤" }
        private func attribute(_ key: String) -> JSONValue? {
            let meta = fields["metadata"]?.object
            return meta?[key] ?? meta?["attributes"]?.object?[key]
        }
        func missingContent(_ key: String) -> String? {
            if let value = fields[key], value != .null { return value == .string("") ? "空文本" : nil }
            if let error = attribute("agentteams.telemetry.\(key).capture_error")?.string, !error.isEmpty {
                return "采集失败 · " + error
            }
            let capture = attribute("agentteams.telemetry.capture_content")
            return capture == .string("false") || capture == .bool(false) ? "内容采集已关闭" : "未采集"
        }
        var isTool: Bool {
            fields["type"] == .string("TOOL") || attribute("gen_ai.operation.name") == .string("execute_tool")
        }
        private var httpFailure: Int? {
            let code = attribute("http.response.status_code")
            let value: Int?
            if case .number(let number) = code { value = Int(exactly:number) }
            else { value = code?.string.flatMap(Int.init) }
            return value.flatMap { $0 >= 400 ? $0 : nil }
        }
        var detail: String? {
            if let message = fields["statusMessage"]?.string, !message.isEmpty { return message }
            return httpFailure.map { "HTTP \($0)" }
        }
        private func usage(_ key: String) -> Double? {
            for source in ["usageDetails","usage"] {
                if case .number(let value) = fields[source]?.object?[key], value >= 0, Int(exactly:value) != nil { return value }
            }
            return nil
        }
        var inputTokens: Int? { usage("input").flatMap(Int.init(exactly:)) }
        var outputTokens: Int? { usage("output").flatMap(Int.init(exactly:)) }
        var tokens: Int? {
            guard fields["type"] == .string("GENERATION") else { return nil }
            if let total = usage("total") { return Int(exactly:total) }
            let input = usage("input"), output = usage("output")
            guard input != nil || output != nil else { return nil }
            return Int(exactly:(input ?? 0) + (output ?? 0))
        }
        var usageComplete: Bool { usage("total") != nil || (usage("input") != nil && usage("output") != nil) }
        var status: String {
            let outcome = attribute("agentteams.outcome")?.string
            if outcome == "cancelled" { return "已取消" }
            if fields["level"] == .string("ERROR") || outcome == "error" || httpFailure != nil { return "失败" }
            return end == nil ? "未结束" : "已结束"
        }
        var milliseconds: Int? {
            guard let start, let end, end >= start else { return nil }
            return Int(exactly:(end.timeIntervalSince(start) * 1000).rounded())
        }
    }

    init(_ value: JSONValue, taskID: String, teamID: String?, projectID: String? = nil) throws {
        guard let bundle = value.object, bundle["task_id"]?.string == taskID,
              teamID == nil || bundle["team_id"]?.string == teamID,
              projectID == nil || (bundle["project_id"]?.string ?? "") == projectID,
              case let .array(rows) = bundle["traces"] else { throw APIError.invalidResponse }
        complete = bundle["retrieval_complete"] == .bool(true)
        gaps = bundle["gaps"]?.strings ?? []
        var titles: [String:String] = [:]
        if case let .array(tasks) = bundle["tasks"] {
            for task in tasks.compactMap(\.object) {
                if let id = task["task_id"]?.string { titles[id] = task["title"]?.string ?? id }
            }
        }
        var ids = Set<String>()
        entries = try rows.map { row in
            guard let item = row.object, let raw = item["trace"], let trace = raw.object,
                  let id = trace["id"]?.string, !id.isEmpty, ids.insert(id).inserted else { throw APIError.invalidResponse }
            let metadata = trace["metadata"]?.object
            let nested = metadata?["attributes"]?.object
            let agent = [trace["userId"],metadata?["agentteams.worker.name"],nested?["agentteams.worker.name"],
                         metadata?["gen_ai.agent.id"],nested?["gen_ai.agent.id"]]
                .compactMap { $0?.string }.first { !$0.isEmpty } ?? "未识别 Agent"
            let owner = item["task_id"]?.string
            if let owner, !titles.isEmpty, titles[owner] == nil { throw APIError.invalidResponse }
            let run = metadata?["agentteams.run.id"]?.string ?? nested?["agentteams.run.id"]?.string ?? ""
            var steps = [Step]()
            var seen = Set<String>()
            if case let .array(observations) = item["observations"] {
                for observation in observations {
                    guard let fields = observation.object, let key = fields["id"]?.string, !key.isEmpty,
                          fields["traceId"] == nil || fields["traceId"] == .string(id) else { throw APIError.invalidResponse }
                    guard seen.insert(key).inserted else { continue }
                    steps.append(Step(id:key,traceID:id,fields:fields, start:TaskEvent.date(fields["startTime"]), end:TaskEvent.date(fields["endTime"])))
                }
            } else if let observations = item["observations"], observations != .null { throw APIError.invalidResponse }
            let observations = Dictionary(uniqueKeysWithValues:steps.map { ($0.id,$0) })
            for index in steps.indices {
                var path: Set = [steps[index].id]
                var current = steps[index]
                while let id = current.fields["parentObservationId"]?.string,
                      let parent = observations[id], path.insert(id).inserted {
                    steps[index].depth += 1
                    current = parent
                }
            }
            steps.sort { ($0.start ?? .distantFuture,$0.depth) < ($1.start ?? .distantFuture,$1.depth) }
            let start = [TaskEvent.date(trace["timestamp"]),steps.first?.start].compactMap { $0 }.min()
            let last = steps.compactMap { $0.end ?? $0.start }.max()
            return Entry(id:id,name:trace["name"]?.string ?? "Trace",agent:agent,task:owner,
                         taskTitle:owner.flatMap { titles[$0] },runID:run.isEmpty ? id : run,
                         start:start,end:[start,last].compactMap { $0 }.max(),
                         byRoom:item["correlation"] == .string("task_room"),steps:steps,trace:raw)
        }
        durationMS = Self.span(entries)
        usage = Usage(entries)
        agents = Dictionary(grouping:entries,by:\.agent).map { agent, items in
            let runs = Dictionary(grouping:items,by:\.runID).map { key, rows in
                Run(id:key,entries:rows.sorted { ($0.start ?? .distantFuture, $0.id) < ($1.start ?? .distantFuture, $1.id) },
                    durationMS:Self.span(rows))
            }.sorted { ($0.start ?? .distantFuture, $0.id) < ($1.start ?? .distantFuture, $1.id) }
            return Agent(name:agent,usage:Usage(items),runs:runs)
        }.sorted { ($0.usage.tokens ?? -1) == ($1.usage.tokens ?? -1)
            ? $0.name < $1.name : ($0.usage.tokens ?? -1) > ($1.usage.tokens ?? -1) }
    }
}

private func elapsed(_ ms: Int?) -> String {
    guard let ms else { return "未上报" }
    if ms < 1000 { return "\(ms) ms" }
    if ms < 60_000 { return String(format:"%.1f 秒",Double(ms)/1000) }
    return "\(ms / 60_000) 分 \(ms / 1000 % 60) 秒"
}

struct TaskTraceLoad {
    private(set) var request: UUID?
    private(set) var report: TaskTraceReport?
    private(set) var error: String?

    mutating func begin() {
        guard request == nil else { return }
        request = UUID()
        error = nil
    }

    mutating func finish(_ result: Result<TaskTraceReport,Error>, for id: UUID) {
        guard request == id else { return }
        request = nil
        switch result {
        case .success(let value):
            report = value
        case .failure(let failure):
            if report != nil, let network = failure as? URLError,
               [.notConnectedToInternet,.networkConnectionLost,.timedOut,.cannotFindHost,.cannotConnectToHost,.dnsLookupFailed].contains(network.code) {
                error = connectionMessage(network) + "下方为上次读取的 Trace。"
                return
            }
            // A changed access scope or an invalid bundle cannot justify showing prior content.
            report = nil
            switch failure {
            case APIError.http(403, _): error = "当前账号无权查看此任务的 Trace。"
            case APIError.http(404, _): error = "未找到此任务的 Trace 或当前账号不可见。"
            case APIError.http(503, "configure observability using the Controller API"):
                error = "Trace 暂不可用（503），请管理员在 Controller 配置可观测性。"
            case APIError.http(503, "cannot verify trace resource scope"):
                error = "暂时无法核实 Trace 的访问范围（503），请稍后重试。"
            case APIError.http(503, let detail): error = "Trace 暂不可用（503）· " + detail
            default: error = connectionMessage(failure)
            }
        }
    }
}

struct TaskTraceSection: View {
    @Binding var state: TaskTraceLoad
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout(spacing:8))
            layout {
                Button(actionTitle) { state.begin() }.disabled(state.request != nil)
                if state.request != nil || state.report != nil || state.error != nil {
                    Button("收起 Trace") { state = TaskTraceLoad() }
                }
            }.buttonStyle(ActionStyle(primary:false))
            if let error = state.error {
                Label(error,systemImage:"exclamationmark.circle")
                    .font(.copy).foregroundStyle(Color.waiting).fixedSize(horizontal:false,vertical:true)
            }
            if let report = state.report { TaskTracePanel(report:report) }
        }
    }

    private var actionTitle: String {
        if state.request != nil { return state.report == nil ? "正在读取…" : "正在刷新…" }
        if state.error != nil { return "重试 Trace" }
        return state.report == nil ? "查看 Trace" : "刷新 Trace"
    }
}

struct TaskTracePanel: View {
    let report: TaskTraceReport
    @State private var agentName: String?
    @State private var selected: TaskTraceReport.Step?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if !report.complete { Text("Trace 查询未完成，以下记录可能不全。").foregroundStyle(Color.waiting) }
            if report.missingTasks > 0 { Text("\(report.missingTasks) 个任务节点缺少 Trace").foregroundStyle(Color.waiting) }
            if report.roomMatches > 0 { Text("\(report.roomMatches) 条记录按房间关联，缺少任务标识。").foregroundStyle(Color.muted) }
            if let agent = report.agents.first(where:{ $0.name == agentName }) ?? report.agents.first {
                summary
                ForEach(report.agents) { item in
                    agentRow(item,active:item.id == agent.id)
                }
                Divider()
                ForEach(agent.runs) { run in
                    DisclosureGroup {
                        ForEach(run.entries) { entry in
                            trace(entry,run:run)
                        }
                    } label: {
                        VStack(alignment:.leading,spacing:3) {
                            Text(run.entries.first?.taskTitle ?? run.entries.first?.name ?? "执行记录")
                                .font(.bar).lineLimit(size.isAccessibilitySize ? nil : 2)
                            if let start = run.start {
                                Text(start,format:.dateTime.month().day().hour().minute().second())
                                    .font(.meta).foregroundStyle(Color.muted)
                            }
                            Text("\(run.entries.count) 条 Trace · \(elapsed(run.durationMS))")
                                .font(.meta).foregroundStyle(Color.muted)
                        }.frame(minHeight:44)
                    }
                }.id(agent.id)
            } else { Text("暂无 Trace").foregroundStyle(Color.muted) }
            if !report.gaps.isEmpty {
                DisclosureGroup {
                    ToolValue(text:report.gaps.joined(separator:"\n"))
                } label: { Text("采集说明 · \(report.gaps.count)").frame(minHeight:44) }
            }
        }.sheet(item:$selected) { step in TraceStepDetails(step:step) }
    }

    private var summary: some View {
        let usage = report.usage
        return VStack(alignment:.leading,spacing:4) {
            let value = report.tokens.map { "\($0) Token" } ?? "未上报"
            Text("模型用量 · " + value + (report.usageComplete || report.tokens == nil ? "" : "（部分上报）")).font(.bar)
            Text("模型调用 \(usage.calls) 次 · 工具执行 \(usage.tools) 次 · 时间跨度 \(elapsed(report.durationMS))")
            if usage.calls > 0 && !report.usageComplete {
                Text(usage.breakdown).foregroundStyle(Color.waiting)
            }
        }.font(.meta).panel()
    }

    private func agentRow(_ agent: TaskTraceReport.Agent, active: Bool) -> some View {
        let usage = agent.usage
        return Button { agentName = agent.name } label: {
            HStack {
                Image(systemName:active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? Color.running : Color.muted)
                VStack(alignment:.leading,spacing:3) {
                    Text(agent.name).font(.bar)
                    let amount = usage.tokens.map { "\($0) Token" + (usage.complete ? "" : "（部分）") } ?? "用量未上报"
                    Text("\(amount) · 模型 \(usage.calls) 次 · 工具 \(usage.tools) 次" +
                         (usage.failedTools == 0 ? "" : " · 工具失败 \(usage.failedTools) 次"))
                        .font(.meta).foregroundStyle(Color.muted)
                }
                Spacer()
            }.multilineTextAlignment(.leading).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func trace(_ entry: TaskTraceReport.Entry, run: TaskTraceReport.Run) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text("\(entry.name) · \(entry.steps.count) 步").font(.bar)
            Text(entry.id).font(.meta.monospaced()).textSelection(.enabled)
            if let task = entry.task { Text("所属任务 · " + task).font(.meta) }
            if entry.byRoom { Text("通过任务房间关联").foregroundStyle(Color.muted) }
            if entry.steps.isEmpty { Text("未采集到步骤").foregroundStyle(Color.muted) }
            ForEach(entry.steps) { step in
                Button { selected = step } label: {
                    HStack(spacing:6) {
                        let failed = step.status == "失败"
                        let icon = step.isTool ? "wrench" : step.fields["type"] == .string("GENERATION") ? "sparkles" : "waveform.path.ecg"
                        Image(systemName:failed ? "exclamationmark.circle.fill" : icon)
                            .font(.meta).foregroundStyle(failed ? Color.danger : Color.muted)
                            .accessibilityLabel(failed ? "失败" : step.isTool ? "工具" : "步骤")
                        VStack(alignment:.leading,spacing:3) {
                            Text(step.name).lineLimit(size.isAccessibilitySize ? nil : 2)
                            let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:2)) : AnyLayout(HStackLayout())
                            line {
                                if let start = step.start { Text(start,format:.dateTime.hour().minute().second()) }
                                if let ms = step.milliseconds { Text(elapsed(ms)) }
                                if !failed { Text(step.status).foregroundStyle(Color.muted) }
                            }.font(.meta)
                            if let tokens = step.tokens {
                                Text("\(tokens) Token" + (step.usageComplete ? "" : "（部分上报）")).font(.meta)
                            }
                        }
                        Spacer(minLength:0)
                        if !size.isAccessibilitySize, let interval = run.interval(for:step) {
                            GeometryReader { proxy in
                                let width = proxy.size.width
                                let bar = max(3,width * (interval.upperBound - interval.lowerBound))
                                Capsule().fill(failed ? Color.danger : step.isTool ? Color.success : Color.muted)
                                    .frame(width:bar).offset(x:min(width - bar,width * interval.lowerBound))
                            }.frame(width:82,height:5).background(Color.line,in:Capsule())
                                .accessibilityHidden(true)
                        }
                        Image(systemName:"chevron.right").font(.meta)
                    }.padding(.leading,size.isAccessibilitySize ? 0 : CGFloat(min(3,step.depth)) * 10)
                        .multilineTextAlignment(.leading).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            DisclosureGroup {
                ToolValue(text:entry.trace.display)
            } label: { Text("原始 Trace").frame(minHeight:44) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct TraceStepDetails: View {
    let step: TaskTraceReport.Step
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    Text(step.name).font(.bar)
                    Text([step.isTool ? "工具执行" : step.fields["model"]?.string ?? step.fields["type"]?.string,step.status,
                          step.milliseconds.map { elapsed($0) }].compactMap { $0 }.joined(separator:" · ")).foregroundStyle(Color.muted)
                    if let detail = step.detail { Text(detail).foregroundStyle(Color.waiting).textSelection(.enabled) }
                    if let tokens = step.tokens {
                        Text("模型用量 · \(tokens) Token" + (step.usageComplete ? "" : "（部分上报）"))
                        let input = step.inputTokens.map(String.init) ?? "未上报"
                        let output = step.outputTokens.map(String.init) ?? "未上报"
                        Text("输入 \(input) · 输出 \(output)").font(.meta)
                    }
                    Text("Trace ID · " + step.traceID).font(.meta.monospaced()).textSelection(.enabled)
                    #if os(iOS)
                    ToolCopyButton(title:"复制 Trace ID",text:step.traceID)
                    #endif
                    ForEach(["input","output"],id:\.self) { key in
                        Divider()
                        Text(key == "input" ? "输入" : "输出").font(.bar)
                        if let message = step.missingContent(key) {
                            Text(message).font(.meta).foregroundStyle(Color.muted)
                        } else if let value = step.fields[key] {
                            if value.isToolPreview { Text("服务端仅提供预览").font(.meta).foregroundStyle(Color.waiting) }
                            ToolValue(text:value.toolText,preview:value.isToolPreview)
                        }
                    }
                    DisclosureGroup {
                        ToolValue(text:JSONValue.object(step.fields).display)
                    } label: { Text("原始步骤").frame(minHeight:44) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
            }.background(Color.surface).detailBar("步骤详情")
            .toolbar { Button("完成") { dismiss() } }
        }.font(.copy).foregroundStyle(Color.ink).tint(.ink)
    }
}
