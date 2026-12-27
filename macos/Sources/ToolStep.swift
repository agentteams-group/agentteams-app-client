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
    var search = ""
    var live:Execution?
    var stop:(() -> Void)?
    var streaming = false
    var continued = false
    @State private var dismissedSearch = ""
    @State private var liveExpansion: Bool?
    private var running: Bool {
        if continued { return false }
        if let phase { return phase == .running || phase == .stopping }
        return live != nil || streaming || steps.contains(where:\.running)
    }
    private var showing:Bool {
        (running ? liveExpansion ?? true : expanded) ||
            (!search.isEmpty && dismissedSearch != search && steps.contains { $0.matches(search) })
    }
    private func toggle() {
        let wasOpen = showing
        dismissedSearch = wasOpen ? search : ""
        if running { liveExpansion = !wasOpen }
        expanded = !wasOpen
    }

    private var status:String {
        if let phase {
            switch phase {
            case .stopping: return "停止中"
            case .stopped: return "已停止"
            case .completed: return ""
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
        let groups = SubagentGroup.rows(steps.map(\.block))
        let counts = SubagentGroup.counts(groups,steps:steps.count,tools:calls.count,live:running)
        let failures = steps.filter(\.failed).count
        let pending = steps.last(where:\.waiting)
        let state = status
        VStack(alignment:.leading,spacing:3) {
            if (live != nil && phase?.ended != true) || phase == .stopping || phase == .running && steps.contains(where:\.running) {
                HStack(spacing:6) {
                    Button(action:toggle) {
                        HStack(spacing:5) {
                            ProgressView().controlSize(.mini)
                            Text(phase == .stopping ? "停止中" : "执行中").foregroundStyle(Color.running)
                        }.frame(height:26).contentShape(Rectangle())
                    }.disabled(steps.isEmpty)
                    if let stop,phase != .stopping {
                        Button(action:stop) {
                            Label("停止",systemImage:"stop.fill").foregroundStyle(Color.danger)
                                .frame(height:26).contentShape(Rectangle())
                        }.help("停止本轮执行")
                    }
                    if !steps.isEmpty {
                        Button(action:toggle) {
                            HStack(spacing:4) {
                                Text(counts).font(.system(size:14)).lineLimit(1)
                                Image(systemName:"chevron.right").rotationEffect(.degrees(showing ? 90 : 0))
                            }.foregroundStyle(Color.muted).frame(height:26).contentShape(Rectangle())
                        }
                    }
                }.font(.system(size:12)).buttonStyle(.plain).padding(.horizontal,6)
                    .background(Color.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:7))
            } else {
                Button { toggle() } label: {
                    HStack(spacing:4) {
                        if phase == .completed && failures == 0 {
                            Image(systemName:"checkmark.circle").foregroundStyle(Color.running).accessibilityLabel("已完成")
                        } else {
                            Image(systemName:"list.bullet.indent").font(.system(size:11))
                        }
                        Text(counts).monospacedDigit().accessibilityLabel("执行过程，" + counts)
                        if showing && failures > 0 {
                            Text("\(failures) 次失败")
                            Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Color.danger)
                                .accessibilityHidden(true)
                        }
                        if !state.isEmpty {
                            Text("· " + state)
                                .foregroundStyle(phase == .failed ? Color.danger : pending != nil ? .pendingTool : .muted)
                                .fixedSize()
                        }
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                            .rotationEffect(.degrees(showing ? 90 : 0))
                    }.font(.system(size:14)).lineLimit(1).foregroundStyle(Color.muted)
                        .padding(.horizontal,5).frame(minHeight:26)
                        .background(Color.secondary.opacity(0.065),in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                }.buttonStyle(CompactDisclosure.DisclosureButton())
                    .onKeyPress(.return) { toggle(); return .handled }
                    .help(showing ? "收起执行过程" : "展开执行过程")
                    .accessibilityValue(showing ? "已展开" : "已收起")
            }
            if showing && !steps.isEmpty {
                ToolProcessSteps(steps:steps,groups:groups,search:search,followingLive:running)
            }
        }.onChange(of:running) { _,_ in liveExpansion = nil }
    }
}

private struct ToolProcessSteps: View {
    let steps: [ToolActivity]
    let groups: [SubagentGroup]
    let search: String
    let followingLive: Bool
    private struct Layout: Equatable {
        var height: CGFloat = 0
        var distanceToBottom: CGFloat = 0
    }
    @State private var layout = Layout()

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(groups) { group in
                        SubagentDisclosure(group:group,reveal:group.indices.contains { steps[$0].matches(search) }) {
                            ForEach(group.indices,id:\.self) { index in
                                let step = steps[index]
                                ToolStep(step:step,nested:!group.name.isEmpty,first:step.id == steps.first?.id,last:step.id == steps.last?.id)
                                    .background(step.matches(search) ? Color.actionPrimary.opacity(0.22) : .clear,in:RoundedRectangle(cornerRadius:5))
                                    .id(step.id)
                            }
                        }
                    }
                }.onGeometryChange(for:Layout.self) { content in
                    Layout(height:content.size.height,
                           distanceToBottom:content.size.height - (content.bounds(of:.scrollView)?.maxY ?? 0))
                } action: { next in
                    let shouldFollow = followingLive && layout.distanceToBottom <= 2 && next.height != layout.height
                    layout = next
                    if shouldFollow,next.distanceToBottom > 2,let last = steps.last { scroll.scrollTo(last.id,anchor:.bottom) }
                }
            }.frame(height:min(4 * ToolStep.rowHeight,max(layout.height,CGFloat(steps.count) * ToolStep.rowHeight)))
                .onAppear {
                    if followingLive,let last = steps.last { scroll.scrollTo(last.id,anchor:.bottom) }
                }
        }.frame(maxWidth:420,alignment:.leading)
    }
}

private struct ToolStep:View {
    static let rowHeight: CGFloat = 26
    private static let elapsedWidth: CGFloat = 32
    let step:ToolActivity
    let nested:Bool
    let first:Bool
    let last:Bool
    @State private var expanded = false

    private var hasDetails:Bool {
        step.block["activity_only"] != .bool(true) &&
            (!step.fields.isEmpty || !step.summary.isEmpty || (!step.name.isEmpty && step.name != step.title))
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
        }.font(nested ? .caption2 : .system(size:13))
            .background(alignment:.leading) {
                if !last { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width:1).padding(.leading,12).padding(.top,21) }
                if !first { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width:1,height:5).padding(.leading,12).frame(maxHeight:.infinity,alignment:.top) }
            }
    }

    private var row:some View {
        let thinking = step.block.text("type") == "thinking"
        let complete = step.status == "已完成" || thinking
        let icon = step.failed ? "exclamationmark.circle" : complete ? "checkmark.circle" : step.running ? "circle.dotted" : "clock"
        let color:Color = step.failed ? .danger : step.waiting ? .pendingTool : step.running ? .running : .primary
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:5) {
                Image(systemName:icon).font(.system(size:nested ? 11 : 14)).foregroundStyle(complete && !step.failed ? Color.running : color).frame(width:25)
                    .accessibilityLabel(step.status)
                if thinking {
                    Image(systemName:"lightbulb").foregroundStyle(Color.muted)
                    Text("思考").fixedSize()
                    Text(step.summary.isEmpty ? step.title : step.summary).foregroundStyle(Color.muted)
                } else {
                    if step.name == "context_compaction" {
                        ContextWand().foregroundStyle(color).accessibilityHidden(true)
                    } else if let name = step.productImage, let image = Bundle.main.image(forResource:name) {
                        Image(nsImage:image).resizable().scaledToFit().frame(width:15,height:15).accessibilityLabel(step.title)
                    } else { Image(systemName:step.symbol).foregroundStyle(color).accessibilityLabel(step.title) }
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
                if let time = step.elapsed,let detail = step.elapsedHelp {
                    Text(time).font(.system(size:11)).monospacedDigit().foregroundStyle(Color.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width:Self.elapsedWidth,height:Self.rowHeight,alignment:.trailing)
                        .contentShape(Rectangle()).help(detail).accessibilityLabel(detail)
                }
                if hasDetails {
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.medium))
                        .foregroundStyle(Color.muted).rotationEffect(.degrees(expanded ? 90 : 0))
                }
            }.lineLimit(1).frame(height:Self.rowHeight).padding(.trailing,6)
            if expanded && step.failed && !step.summary.isEmpty {
                Text(step.summary).font(.system(size:12)).textSelection(.enabled)
                    .foregroundStyle(Color.danger).padding(.leading,30).padding(.bottom,4)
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
