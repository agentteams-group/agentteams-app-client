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

    fileprivate struct DisclosureButton: ButtonStyle {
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
        let calls = steps.filter(\.call)
        let failures = steps.filter(\.failed).count
        let pending = steps.last(where:\.waiting)
        let current = pending ?? steps.last(where:\.running)
        let done = !calls.isEmpty && failures == 0 && calls.allSatisfy { $0.status == "已完成" }
            && (phase == .completed || phase == nil)
        let count = calls.isEmpty ? (failures > 0 ? "执行过程" : "思考摘要") : "\(calls.count) 次工具调用"
        let hasError = failures > 0 || phase == .failed
        let icon = hasError ? "exclamationmark.circle" : done ? "checkmark.circle" : pending != nil ? "clock" : "wrench"
        let state = status
        VStack(alignment:.leading,spacing:0) {
            Button { expanded.toggle() } label: {
                HStack(spacing:6) {
                    Image(systemName:icon)
                        .foregroundStyle(hasError ? Color.danger : pending != nil ? .pendingTool : .muted)
                    if done {
                        Text("已完成 " + count)
                    } else {
                        if let current,phase?.ended != true {
                            let title = current.title.count > 14 ? String(current.title.prefix(14)) + "…" : current.title
                            ViewThatFits(in:.horizontal) {
                                Text(title + " · " + count)
                                Text("\(title) · \(calls.count) 次")
                                Text(count)
                            }.lineLimit(1).help(current.title)
                        } else { Text(count).fixedSize() }
                        if failures > 0 { Text("· \(failures) 次异常").foregroundStyle(Color.danger).fixedSize() }
                        if !state.isEmpty {
                            Text("· " + state)
                                .foregroundStyle(phase == .failed ? Color.danger : pending != nil ? .pendingTool : .muted)
                                .fixedSize()
                        }
                    }
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }.font(.system(size:13)).foregroundStyle(Color.muted)
                    .padding(.horizontal,6).frame(minHeight:26).contentShape(Rectangle())
            }.buttonStyle(CompactDisclosure.DisclosureButton())
                .onKeyPress(.return) { expanded.toggle(); return .handled }
                .help(expanded ? "收起执行过程" : "展开执行过程")
                .accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(steps) { step in ToolStep(step:step) }
                }.padding(.leading,10)
                    .overlay(alignment:.leading) { Rectangle().fill(Color.secondary.opacity(0.24)).frame(width:1.5) }
                    .padding(.leading,12).frame(maxWidth:420,alignment:.leading)
            }
        }
    }
}

private struct ToolStep:View {
    let step:ToolActivity
    var body:some View {
        if step.fields.isEmpty && step.summary.isEmpty && (step.name.isEmpty || step.name == step.title) {
            HStack(spacing:7) {
                Image(systemName:step.status == "已完成" ? "checkmark" : step.symbol)
                    .font(.system(size:11)).foregroundStyle(Color.muted)
                Text(step.title)
                if let elapsed = step.elapsed { Text(elapsed).foregroundStyle(Color.muted).monospacedDigit() }
                if !step.status.isEmpty && step.status != "已完成" {
                    Text(step.status).foregroundStyle(step.failed ? Color.danger : step.waiting ? .pendingTool : .muted)
                }
            }.font(.system(size:13)).frame(minHeight:24)
        } else { details }
    }

    private var details:some View {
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
