import SwiftUI
import ATCore

struct TaskTraceReport {
    let complete: Bool
    let gaps: [String]
    let entries: [Entry]
    let tokens: Int?
    let usageComplete: Bool

    struct Entry: Identifiable {
        let id, name, agent: String
        let task: String?
        let byRoom: Bool
        let steps: [Step]
        let trace: JSONValue
    }

    struct Step: Identifiable {
        let id: String
        let fields: [String:JSONValue]
        let start, end: Date?
        var name: String { fields["name"]?.string ?? fields["model"]?.string ?? fields["type"]?.string ?? "执行步骤" }
        private var httpFailure: Int? {
            let meta = fields["metadata"]?.object
            let code = meta?["http.response.status_code"] ?? meta?["attributes"]?.object?["http.response.status_code"]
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
        var tokens: Int? {
            guard fields["type"] == .string("GENERATION") else { return nil }
            if let total = usage("total") { return Int(exactly:total) }
            let input = usage("input"), output = usage("output")
            guard input != nil || output != nil else { return nil }
            return Int(exactly:(input ?? 0) + (output ?? 0))
        }
        var usageComplete: Bool { usage("total") != nil || (usage("input") != nil && usage("output") != nil) }
        var status: String {
            let meta = fields["metadata"]?.object
            let outcome = meta?["agentteams.outcome"]?.string ?? meta?["attributes"]?.object?["agentteams.outcome"]?.string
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
        var ids = Set<String>()
        entries = try rows.map { row in
            guard let item = row.object, let raw = item["trace"], let trace = raw.object,
                  let id = trace["id"]?.string, !id.isEmpty, ids.insert(id).inserted else { throw APIError.invalidResponse }
            let metadata = trace["metadata"]?.object
            let nested = metadata?["attributes"]?.object
            let agent = [trace["userId"],metadata?["agentteams.worker.name"],nested?["agentteams.worker.name"],
                         metadata?["gen_ai.agent.id"],nested?["gen_ai.agent.id"]]
                .compactMap { $0?.string }.first { !$0.isEmpty } ?? "未识别 Agent"
            var steps = [Step]()
            var seen = Set<String>()
            if case let .array(observations) = item["observations"] {
                for observation in observations {
                    guard let fields = observation.object, let key = fields["id"]?.string, !key.isEmpty,
                          fields["traceId"] == nil || fields["traceId"] == .string(id) else { throw APIError.invalidResponse }
                    guard seen.insert(key).inserted else { continue }
                    steps.append(Step(id:key, fields:fields, start:TaskEvent.date(fields["startTime"]), end:TaskEvent.date(fields["endTime"])))
                }
            }
            steps.sort { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            return Entry(id:id, name:trace["name"]?.string ?? "Trace", agent:agent, task:item["task_id"]?.string,
                         byRoom:item["correlation"] == .string("task_room"), steps:steps, trace:raw)
        }
        let calls = entries.flatMap(\.steps).filter { $0.fields["type"] == .string("GENERATION") }
        let reported = calls.compactMap(\.tokens)
        tokens = reported.isEmpty ? nil : Int(exactly:reported.reduce(0.0) { $0 + Double($1) })
        usageComplete = !calls.isEmpty && calls.allSatisfy(\.usageComplete)
    }
}

struct TaskTracePanel: View {
    let report: TaskTraceReport

    var body: some View {
        if !report.complete { Text("Trace 查询未完成，以下记录可能不全。").foregroundStyle(Color.waiting) }
        if report.entries.isEmpty { Text("暂无 Trace").foregroundStyle(Color.muted) }
        if let tokens = report.tokens {
            Text("模型用量 · \(tokens) Token" + (report.usageComplete ? "" : "（部分上报）"))
                .font(.meta).foregroundStyle(Color.muted)
        }
        ForEach(report.entries) { entry in
            DisclosureGroup {
                VStack(alignment:.leading, spacing:6) {
                    Text(entry.id).font(.meta.monospaced()).textSelection(.enabled)
                    if let task = entry.task { Text("所属任务 · " + task).font(.meta) }
                    if entry.byRoom { Text("通过任务房间关联").foregroundStyle(Color.muted) }
                    if entry.steps.isEmpty { Text("未采集到步骤").foregroundStyle(Color.muted) }
                    ForEach(entry.steps) { step in
                        DisclosureGroup {
                            VStack(alignment:.leading,spacing:6) {
                                if let detail = step.detail { Text(detail).textSelection(.enabled) }
                                ForEach(["input","output"], id:\.self) { key in
                                    if let value = step.fields[key], value != .null {
                                        Text(key == "input" ? "输入" : "输出").font(.bar)
                                        if value.isToolPreview { Text("服务端仅提供预览").font(.meta).foregroundStyle(Color.waiting) }
                                        ToolValue(text:value.toolText,preview:value.isToolPreview)
                                    }
                                }
                                DisclosureGroup("原始步骤") { ToolValue(text:JSONValue.object(step.fields).display) }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        } label: {
                            VStack(alignment:.leading,spacing:3) {
                                Text(step.name).lineLimit(2)
                                if let tokens = step.tokens {
                                    Text("\(tokens) Token" + (step.usageComplete ? "" : "（部分上报）")).font(.meta)
                                }
                                HStack {
                                    if let start = step.start { Text(start,format:.dateTime.hour().minute().second()) }
                                    if let ms = step.milliseconds { Text("\(ms) ms") }
                                    Text(step.status).foregroundStyle(step.status == "失败" ? Color.red : Color.muted)
                                }.font(.meta)
                            }.frame(minHeight:44)
                        }
                    }
                    DisclosureGroup("原始 Trace") { ToolValue(text:entry.trace.display) }
                }
            } label: {
                VStack(alignment:.leading,spacing:3) {
                    Text(entry.name).lineLimit(2)
                    Text("\(entry.agent) · \(entry.steps.count) 步").font(.meta).foregroundStyle(Color.muted)
                }.frame(minHeight:44)
            }
        }
        if !report.gaps.isEmpty {
            DisclosureGroup("采集说明 · \(report.gaps.count)") {
                ToolValue(text:report.gaps.joined(separator:"\n"))
            }
        }
    }
}
