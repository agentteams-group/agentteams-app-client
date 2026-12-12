import SwiftUI
import ATCore

extension Color {
    static let pendingTool = Color(nsColor:NSColor(name:nil) { mode in
        NSColor(Color(rgb:mode.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? 0xffc775 : 0x92530b))
    })
}

struct ToolProcess:View {
    let steps:[ToolActivity]
    let phase:RunPhase?
    @State var expanded = false

    private var status:String {
        if let phase {
            switch phase {
            case .stopping: return "停止中"
            case .stopped: return "已停止"
            case .completed: return "已结束"
            case .failed: return "执行失败"
            case .unavailable: return "运行不可用"
            case .running: break
            }
        }
        if let pending = steps.last(where:\.waiting) { return pending.status }
        if steps.contains(where:\.running) || phase == .running { return "进行中" }
        if steps.contains(where:{ $0.status == "结果未确认" }) { return "结果未确认" }
        return ""
    }

    var body:some View {
        let calls = steps.filter(\.call).count
        let failures = steps.filter(\.failed).count
        let current = steps.last(where:\.waiting) ?? steps.last(where:\.running)
        DisclosureGroup(isExpanded:$expanded) {
            ForEach(steps) { step in
                Divider()
                ToolStep(step:step)
            }
        } label: {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:9) {
                    Label("执行过程",systemImage:"wrench.and.screwdriver").fixedSize()
                    if let current { Text(current.title).foregroundStyle(.secondary).fixedSize() }
                    Spacer(minLength:6)
                    counts(calls,failures).fixedSize()
                    phaseText.fixedSize()
                }
                HStack(spacing:6) {
                    Text(current?.title ?? "执行过程").lineLimit(1)
                    Spacer(minLength:0)
                    counts(calls,failures).fixedSize()
                    phaseText.fixedSize()
                }
            }.font(.system(size:13)).padding(.vertical,1)
        }.padding(.horizontal,10).padding(.vertical,7)
            .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.secondary.opacity(0.22)))
    }

    @ViewBuilder private func counts(_ calls:Int,_ failures:Int) -> some View {
        if calls > 0 { Text("\(calls) 次调用").foregroundStyle(.secondary) }
        else if steps.contains(where:{ $0.block.text("type") == "thinking" }) { Text("思考摘要").foregroundStyle(.secondary) }
        if failures > 0 { Text("\(failures) 异常").foregroundStyle(Color.pendingTool) }
    }
    @ViewBuilder private var phaseText:some View {
        if !status.isEmpty {
            Text(status).foregroundStyle(phase == .failed ? Color.red : steps.contains(where:\.waiting) ? .pendingTool : .secondary)
        }
    }
}

private struct ToolStep:View {
    let step:ToolActivity
    var body:some View {
        DisclosureGroup {
            if !step.name.isEmpty && step.title != step.name {
                Text(step.name).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }
            ForEach(step.fields,id:\.key) { field in
                HStack {
                    Text(field.title).foregroundStyle(.secondary)
                    Spacer()
                    Button("复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(field.value.formatted,forType:.string)
                    }.accessibilityLabel("复制" + field.title)
                }.font(.caption)
                ScrollView {
                    Text(verbatim:field.value.formatted).font(.system(size:12,design:.monospaced))
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:190)
            }
        } label: {
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:7) {
                    Label(step.title,systemImage:step.symbol).lineLimit(1)
                        .layoutPriority(1)
                        .foregroundStyle(step.running ? Color.green : .primary)
                    if !step.target.isEmpty { Text(step.target).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                    Spacer(minLength:0)
                    if let time = step.elapsed { Text(time).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
                    if !step.status.isEmpty {
                        Text(step.status).foregroundStyle(step.failed ? Color.red : step.waiting ? .pendingTool : .secondary).fixedSize()
                    }
                }
                if !step.summary.isEmpty {
                    Text(step.summary).font(.caption).lineLimit(2)
                        .foregroundStyle(step.failed ? Color.red : .secondary)
                }
            }
        }.font(.system(size:13)).padding(.vertical,3)
    }
}
