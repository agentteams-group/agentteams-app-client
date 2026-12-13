import SwiftUI
import ATCore

struct CompactDisclosure: DisclosureGroupStyle {
    func makeBody(configuration:Configuration) -> some View {
        VStack(alignment:.leading,spacing:0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing:6) {
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                        .foregroundStyle(Color.muted).rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width:12)
                    configuration.label.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(minHeight:30).contentShape(Rectangle())
            }.buttonStyle(DisclosureButton())
                .onKeyPress(.return) { configuration.isExpanded.toggle(); return .handled }
                .accessibilityValue(configuration.isExpanded ? "已展开" : "已收起")
            if configuration.isExpanded { configuration.content }
        }
    }

    private struct DisclosureButton: ButtonStyle {
        @State private var hover = false
        func makeBody(configuration:Configuration) -> some View {
            configuration.label
                .background(Color.primary.opacity(configuration.isPressed ? 0.09 : hover ? 0.045 : 0),in:RoundedRectangle(cornerRadius:5))
                .onHover { hover = $0 }
        }
    }
}

struct ToolProcess:View {
    let steps:[ToolActivity]
    let phase:RunPhase?
    @Binding var expanded:Bool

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
            Divider()
            ForEach(steps) { step in ToolStep(step:step) }
        } label: {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:9) {
                    Label("执行过程",systemImage:"wrench.and.screwdriver").fixedSize()
                    if let current { Text(current.title).foregroundStyle(Color.muted).fixedSize() }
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
            }.font(.system(size:13))
        }.disclosureGroupStyle(CompactDisclosure()).padding(.horizontal,7)
            .background(Color.canvas.opacity(0.45),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.secondary.opacity(0.22)))
    }

    @ViewBuilder private func counts(_ calls:Int,_ failures:Int) -> some View {
        if calls > 0 { Text("\(calls) 次调用").foregroundStyle(Color.muted) }
        else if steps.contains(where:{ $0.block.text("type") == "thinking" }) { Text("思考摘要").foregroundStyle(Color.muted) }
        if failures > 0 { Text("\(failures) 异常").foregroundStyle(Color.danger) }
    }
    @ViewBuilder private var phaseText:some View {
        if !status.isEmpty {
            Text(status).foregroundStyle(phase == .failed ? Color.danger : steps.contains(where:\.waiting) ? .pendingTool : .muted)
        }
    }
}

private struct ToolStep:View {
    let step:ToolActivity
    var body:some View {
        DisclosureGroup {
            VStack(alignment:.leading,spacing:5) {
                if !step.failed && !step.summary.isEmpty {
                    Text(step.summary).textSelection(.enabled)
                }
                if !step.name.isEmpty && step.title != step.name {
                    Text(step.name).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
                ForEach(step.fields,id:\.key) { field in
                    HStack {
                        Text(field.title).foregroundStyle(Color.muted)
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
            }.padding(.leading,18).padding(.bottom,7)
        } label: {
            VStack(alignment:.leading,spacing:1) {
                HStack(spacing:7) {
                    Label(step.title,systemImage:step.symbol).lineLimit(1)
                        .layoutPriority(1)
                        .foregroundStyle(step.running ? Color.running : .primary)
                    let detail = step.target.isEmpty && !step.failed ? step.summary : step.target
                    if !detail.isEmpty {
                        Text(detail).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.muted).help(detail)
                    }
                    Spacer(minLength:0)
                    if let time = step.elapsed { Text(time).monospacedDigit().foregroundStyle(Color.muted).fixedSize() }
                    if !step.status.isEmpty {
                        Text(step.status).foregroundStyle(step.failed ? Color.danger : step.waiting ? .pendingTool : .muted).fixedSize()
                    }
                }
                if step.failed && !step.summary.isEmpty {
                    Text(step.summary).font(.system(size:12)).lineLimit(2)
                        .foregroundStyle(Color.danger).padding(.leading,22)
                }
            }
        }.disclosureGroupStyle(CompactDisclosure()).font(.system(size:13))
    }
}
