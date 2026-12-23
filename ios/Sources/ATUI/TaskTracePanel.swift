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
        let toolCountKnown: Bool
        var toolCountText: String { toolCountKnown ? tools.formatted() + " 次" : "未上报" }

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
            // Some exporters send aggregate tool counts without individual TOOL spans.
            let counts = entries.compactMap { entry -> Int? in
                let observed = entry.steps.filter(\.isTool).count
                let metadata = entry.trace.object?["metadata"]?.object
                let raw = metadata?["agentteams.tool_calls"] ?? metadata?["attributes"]?.object?["agentteams.tool_calls"]
                let count: Int?
                if case .number(let n) = raw { count = Int(exactly:n) }
                else { count = raw?.string.flatMap(Int.init) }
                if let count, count >= 0 { return max(count,observed) }
                return observed == 0 ? nil : observed
            }
            let total = Int(exactly:counts.reduce(0.0) { $0 + Double($1) })
            tools = total ?? executions.count
            toolCountKnown = !counts.isEmpty && total != nil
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
    if ms >= 3_600_000 { return "\(ms / 3_600_000) 时 \(ms / 60_000 % 60) 分" }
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

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:14) {
                if state.report == nil {
                    Button { state.begin() } label: {
                        Label(state.error == nil ? "查看执行分析" : "重试",systemImage:"chart.bar.xaxis")
                    }.disabled(state.request != nil)
                } else {
                    Text("执行分析").font(.bar)
                    Spacer()
                    Button { state.begin() } label: {
                        Image(systemName:"arrow.clockwise").frame(width:36,height:40)
                    }.accessibilityLabel("刷新执行分析").disabled(state.request != nil)
                }
                if state.request != nil { ProgressView().controlSize(.small) }
                if state.request != nil || state.report != nil || state.error != nil {
                    Button(state.request != nil ? "取消" : "收起") { state = TaskTraceLoad() }
                }
            }.font(.copy).buttonStyle(.plain).foregroundStyle(Color.ink)
            if let error = state.error {
                Label(error,systemImage:"exclamationmark.circle")
                    .font(.copy).foregroundStyle(Color.waiting).fixedSize(horizontal:false,vertical:true)
            }
            if let report = state.report { TaskTracePanel(report:report) }
        }
    }
}

struct TaskTracePanel: View {
    let report: TaskTraceReport
    @Environment(\.dynamicTypeSize) private var size

    private var agents: [TaskTraceReport.Agent] {
        report.agents.sorted { ($0.usage.tokens ?? 0) > ($1.usage.tokens ?? 0) }
    }

    private func tint(_ agent:TaskTraceReport.Agent) -> Color {
        let index = report.agents.firstIndex { $0.id == agent.id } ?? 0
        let palette: [Color] = [.indigo,.teal,.orange,.pink,.blue,.purple]
        return index < palette.count ? palette[index] : Color(hue:(Double(index)*0.382).truncatingRemainder(dividingBy:1),saturation:0.7,brightness:0.84)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if agents.isEmpty {
                Text("暂无执行记录").foregroundStyle(Color.muted)
            } else {
                VStack(alignment:.leading,spacing:10) {
                    summary
                    ForEach(agents) { item in
                        agentRow(item)
                    }
                }.padding(6).panel()
            }
            if !report.complete || !report.gaps.isEmpty || report.roomMatches > 0 {
                VStack(alignment:.leading,spacing:4) {
                    if !report.complete { Text("查询尚未完成，记录可能不全。") }
                    if report.missingTasks > 0 { Text("\(report.missingTasks) 个任务节点缺少独立记录") }
                    if report.roomMatches > 0 { Text("\(report.roomMatches) 条记录按房间关联") }
                    if !report.gaps.isEmpty && report.missingTasks == 0 { Text("部分采集记录缺失") }
                }.font(.meta).foregroundStyle(Color.muted)
            }
        }
    }

    private var summary: some View {
        let usage = report.usage
        return VStack(alignment:.leading,spacing:9) {
            Text("追踪记录内的 Token").font(.meta).foregroundStyle(Color.muted)
            Text(report.tokens?.formatted() ?? "未上报").font(.title2.bold()).monospacedDigit()
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout(spacing:8))
            layout {
                metric("模型调用",usage.calls.formatted()+" 次")
                metric("工具调用",usage.toolCountText)
                metric("时间跨度",elapsed(report.durationMS))
            }
            if usage.calls > 0 && !report.usageComplete {
                Text(usage.breakdown).font(.meta).foregroundStyle(Color.waiting)
            }
            if let total = report.tokens, total > 0 {
                GeometryReader { proxy in
                    HStack(spacing:0) {
                        ForEach(agents) { agent in
                            tint(agent).frame(width:proxy.size.width * CGFloat(agent.usage.tokens ?? 0) / CGFloat(total))
                        }
                    }.clipShape(Capsule())
                }.frame(height:8).accessibilityHidden(true)
            }
        }
    }

    private func metric(_ label:String, _ value:String) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Text(value).font(.subheadline.weight(.medium)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func agentRow(_ agent: TaskTraceReport.Agent) -> some View {
        let usage = agent.usage
        return HStack(spacing:9) {
            Circle().fill(tint(agent)).frame(width:9,height:9)
            VStack(alignment:.leading,spacing:4) {
                Text(agent.name).font(.copy.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil : 2)
                Text((usage.tokens.map { $0.formatted() + " Token" } ?? "用量未上报") +
                     (usage.complete || usage.tokens == nil ? "" : "（部分）") + " · \(agent.runs.count) 轮")
                    .font(.meta).foregroundStyle(Color.muted)
                if usage.failedTools > 0 { Text("工具失败 \(usage.failedTools) 次").foregroundStyle(Color.danger).font(.meta) }
            }
            Spacer(minLength:0)
            if let tokens = usage.tokens, let total = report.tokens, total > 0 {
                Text((Double(tokens)/Double(total)).formatted(.percent.precision(.fractionLength(1))))
                    .font(.subheadline.bold()).monospacedDigit().fixedSize()
            }
        }.multilineTextAlignment(.leading).frame(minHeight:44)
    }
}
