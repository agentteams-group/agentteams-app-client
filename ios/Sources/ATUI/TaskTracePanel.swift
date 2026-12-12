import SwiftUI
import ATCore

struct TaskTraceReport {
    let complete: Bool
    let gaps: [String]
    let entries: [Entry]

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
        var detail: String? { fields["statusMessage"]?.string }
        var status: String {
            let meta = fields["metadata"]?.object
            let outcome = meta?["agentteams.outcome"]?.string ?? meta?["attributes"]?.object?["agentteams.outcome"]?.string
            if outcome == "cancelled" { return "已取消" }
            if fields["level"] == .string("ERROR") || outcome == "error" { return "失败" }
            return end == nil ? "未结束" : "已结束"
        }
        var milliseconds: Int? {
            guard let start, let end, end >= start else { return nil }
            return Int(exactly:(end.timeIntervalSince(start) * 1000).rounded())
        }
    }

    init(_ value: JSONValue, taskID: String, teamID: String?) throws {
        guard let bundle = value.object, bundle["task_id"]?.string == taskID,
              teamID == nil || bundle["team_id"]?.string == teamID,
              case let .array(rows) = bundle["traces"] else { throw APIError.invalidResponse }
        complete = bundle["retrieval_complete"] == .bool(true)
        gaps = bundle["gaps"]?.strings ?? []
        var ids = Set<String>()
        entries = try rows.map { row in
            guard let item = row.object, let raw = item["trace"], let trace = raw.object,
                  let id = trace["id"]?.string, !id.isEmpty, ids.insert(id).inserted else { throw APIError.invalidResponse }
            let metadata = trace["metadata"]?.object
            let agent = trace["userId"]?.string ?? metadata?["agentteams.worker.name"]?.string
                ?? metadata?["gen_ai.agent.id"]?.string ?? "未识别 Agent"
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
    }
}

struct TaskTracePanel: View {
    let report: TaskTraceReport

    var body: some View {
        if !report.complete { Text("Trace 查询未完成，以下记录可能不全。").foregroundStyle(Color.waiting) }
        if report.entries.isEmpty { Text("暂无 Trace").foregroundStyle(Color.muted) }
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
                                        ToolValue(text:value.display)
                                    }
                                }
                                DisclosureGroup("原始步骤") { ToolValue(text:JSONValue.object(step.fields).display) }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        } label: {
                            VStack(alignment:.leading,spacing:3) {
                                Text(step.name).lineLimit(2)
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
