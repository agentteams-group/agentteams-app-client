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
            case .completed: break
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
        let state = status
        let hasError = failures > 0 || phase == .failed
        VStack(alignment:.leading,spacing:3) {
            Button { expanded.toggle() } label: {
                HStack(spacing:4) {
                    Image(systemName:"list.bullet.indent").font(.system(size:11))
                    Text(calls.isEmpty && failures == 0 ? "思考摘要" : "执行过程")
                        .fontWeight(.medium).foregroundStyle(Color.primary).fixedSize()
                    if !calls.isEmpty {
                        ViewThatFits(in:.horizontal) {
                            Text("\(steps.count)步 · \(calls.count)次工具调用")
                            Text("\(steps.count)步 · \(calls.count)次")
                            Text("\(calls.count) 次")
                        }
                    }
                    if failures > 0 { Text("· \(failures) 次异常").foregroundStyle(Color.danger).fixedSize() }
                    if !state.isEmpty {
                        Text("· " + state)
                            .foregroundStyle(hasError && pending == nil ? Color.danger : pending != nil ? .pendingTool : .muted)
                            .fixedSize()
                    }
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }.font(.system(size:12)).lineLimit(1).foregroundStyle(Color.muted)
                    .padding(.horizontal,5).frame(minHeight:26)
                    .background(Color.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
            }.buttonStyle(CompactDisclosure.DisclosureButton())
                .onKeyPress(.return) { expanded.toggle(); return .handled }
                .help(expanded ? "收起执行过程" : "展开执行过程")
                .accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(steps) { step in
                        ToolStep(step:step,first:step.id == steps.first?.id,last:step.id == steps.last?.id)
                    }
                }.frame(maxWidth:420,alignment:.leading)
            }
        }
    }
}

private struct ToolStep:View {
    let step:ToolActivity
    let first:Bool
    let last:Bool
    @State private var expanded = false

    private var hasDetails:Bool {
        !step.fields.isEmpty || !step.summary.isEmpty || (!step.name.isEmpty && step.name != step.title)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if hasDetails {
                Button { expanded.toggle() } label: { row }
                    .buttonStyle(CompactDisclosure.DisclosureButton())
                    .onKeyPress(.return) { expanded.toggle(); return .handled }
                    .accessibilityValue(expanded ? "已展开" : "已收起")
                if expanded { details }
            } else { row }
        }.font(.system(size:13))
            .background(alignment:.leading) {
                if !last { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width:1).padding(.leading,12).padding(.top,22) }
                if !first { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width:1,height:6).padding(.leading,12).frame(maxHeight:.infinity,alignment:.top) }
            }
    }

    private var row:some View {
        let thinking = step.block.text("type") == "thinking"
        let complete = step.status == "已完成" || thinking
        let icon = step.failed ? "exclamationmark.circle" : complete ? "checkmark.circle" : step.running ? "circle.dotted" : "clock"
        let color:Color = step.failed ? .danger : step.waiting ? .pendingTool : step.running ? .running : .primary
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:5) {
                Image(systemName:icon).font(.system(size:14)).foregroundStyle(color).frame(width:25)
                    .accessibilityLabel(step.status)
                HStack(spacing:3) {
                    if let time = step.elapsed {
                        Image(systemName:"clock").font(.system(size:10))
                        Text(time).monospacedDigit()
                    }
                }.font(.system(size:11)).foregroundStyle(Color.muted).frame(minWidth:61,alignment:.leading).fixedSize()
                if thinking {
                    Text(step.summary.isEmpty ? step.title : step.summary).foregroundStyle(Color.muted)
                } else {
                    Image(systemName:step.symbol).foregroundStyle(color).accessibilityLabel(step.title)
                    if step.symbol == "terminal" && !step.target.isEmpty {
                        Text(verbatim:step.target).help(step.target)
                    } else {
                        Text(step.title).layoutPriority(1)
                        if !step.target.isEmpty {
                            Text(verbatim:step.target).truncationMode(.middle).foregroundStyle(Color.muted).help(step.target)
                        }
                    }
                }
                Spacer(minLength:0)
                if !complete && !step.status.isEmpty { Text(step.status).font(.system(size:12)).foregroundStyle(color).fixedSize() }
                if hasDetails {
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                        .foregroundStyle(Color.muted).rotationEffect(.degrees(expanded ? 90 : 0))
                }
            }.lineLimit(1).frame(height:28).padding(.trailing,6)
            if step.failed && !step.summary.isEmpty {
                Text(step.summary).font(.system(size:12)).lineLimit(2)
                    .foregroundStyle(Color.danger).padding(.leading,96).padding(.bottom,4)
            }
        }.contentShape(Rectangle())
    }

    private var details:some View {
        VStack(alignment:.leading,spacing:5) {
            if step.call && !step.failed && !step.summary.isEmpty &&
                !step.fields.contains(where:{ $0.value.string == step.summary }) {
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
                let value = Text(verbatim:field.value.formatted).font(.system(size:12,design:.monospaced))
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                value.fixedSize(horizontal:false,vertical:true).hidden()
                    .frame(maxHeight:190).overlay { ScrollView { value } }
            }
        }.fixedSize(horizontal:false,vertical:true).padding(.leading,30).padding(.bottom,7)
    }
}
