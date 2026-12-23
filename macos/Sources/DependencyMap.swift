import AppKit
import SwiftUI
import ATCore

private struct MapLayout {
    static let cardWidth:CGFloat = 206
    static let gap:CGFloat = 42
    let size: CGSize
    let card: CGSize
    var centers: [String:CGPoint] = [:]

    init(_ graph: TaskGraph,scale:Double = 1) {
        card = CGSize(width:Self.cardWidth * scale,height:68)
        let stride = card.width + Self.gap
        let width = CGFloat(max(1,graph.columns.count)) * stride - Self.gap
        let height = CGFloat(graph.columns.map(\.count).max() ?? 1) * 96 + 8
        size = CGSize(width:width,height:height)
        for (column,nodes) in graph.columns.enumerated() {
            for (row,node) in nodes.enumerated() {
                let y = height/2 + (CGFloat(row) - CGFloat(nodes.count - 1)/2) * 96
                centers[node.key] = CGPoint(x:card.width/2 + CGFloat(column) * stride,y:y)
            }
        }
    }
}

func stageColor(_ stage: String) -> Color {
    switch stage {
    case "已完成": return .adaptive(0x006d2c,0x6cdc90)
    case "进行中": return .running
    case "待验收","需修订": return .pendingTool
    case "受阻","失败": return .danger
    default: return .secondary
    }
}

// Only the backdrop receives these mouse events. Buttons and trackpad scrolling stay native.
private struct MapPanSurface: NSViewRepresentable {
    final class Backdrop: NSView {
        private var start: (point: CGPoint, origin: CGPoint)?

        override func resetCursorRects() {
            addCursorRect(visibleRect, cursor:.openHand)
        }

        override func mouseDown(with event:NSEvent) {
            guard let scroll = enclosingScrollView else { return }
            start = (event.locationInWindow, scroll.contentView.bounds.origin)
            NSCursor.closedHand.set()
        }

        override func mouseDragged(with event:NSEvent) {
            guard let start, let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            let delta = CGSize(width:event.locationInWindow.x - start.point.x,
                               height:event.locationInWindow.y - start.point.y)
            var next = clip.bounds
            next.origin = mapDragOrigin(start.origin, delta:delta, flipped:clip.isFlipped)
            clip.scroll(to:clip.constrainBoundsRect(next).origin)
            scroll.reflectScrolledClipView(clip)
        }

        override func mouseUp(with event:NSEvent) {
            start = nil
            window?.invalidateCursorRects(for:self)
        }
    }

    func makeNSView(context:Context) -> Backdrop { Backdrop() }
    func updateNSView(_ view:Backdrop,context:Context) {}
}

func mapDragOrigin(_ start:CGPoint, delta:CGSize, flipped:Bool) -> CGPoint {
    CGPoint(x:start.x - delta.width, y:start.y + (flipped ? delta.height : -delta.height))
}

struct DependencyMap: View {
    @Bindable var store: Workspace
    let graph: TaskGraph
    let item: WorkItemRecord
    @State private var listOpen = false
    @State private var panReset = 0
    @GestureState private var magnification = 1.0

    var selected: WorkItemRecord {
        graph.nodes.first { $0.id == store.work.graphNode }
            ?? graph.nodes.first { $0.id == item.id }
            ?? graph.nodes.first { !$0.finished }
            ?? graph.nodes.first ?? item
    }

    var body: some View {
        let current = selected
        VStack(alignment:.leading,spacing:10) {
            GeometryReader { frame in
                let columns = max(1,graph.columns.count)
                let fit = min(1,max(0.6,(frame.size.width - 24 - CGFloat(columns - 1) * MapLayout.gap)/(CGFloat(columns) * MapLayout.cardWidth)))
                let scale = min(2,max(0.6,(store.work.graphZoom ?? fit) * magnification))
                let layout = MapLayout(graph,scale:scale)
                VStack(spacing:0) {
                    HStack(spacing:8) {
                        Text("依赖关系 · \(graph.nodes.count) 个节点").font(.callout)
                        Spacer()
                        Button("适配") { store.work.graphZoom = nil; panReset += 1 }
                        Button("缩小",systemImage:"minus") { store.work.graphZoom = max(0.6,scale - 0.15) }
                            .labelStyle(.iconOnly).disabled(scale <= 0.6)
                        Text(scale.formatted(.percent.precision(.fractionLength(0)))).font(.caption).monospacedDigit()
                        Button("放大",systemImage:"plus") { store.work.graphZoom = min(2,scale + 0.15) }
                            .labelStyle(.iconOnly).disabled(scale >= 2)
                    }.controlSize(.small).padding(.horizontal,9).frame(height:34)
                    ScrollViewReader { proxy in
                        ScrollView([.horizontal,.vertical]) {
                            diagram(layout,current:current)
                                .padding(11)
                                .frame(minWidth:frame.size.width,minHeight:frame.size.height - 34)
                                .padding(36)
                                .background(MapPanSurface())
                                .simultaneousGesture(MagnifyGesture()
                                    .updating($magnification) { gesture,value,_ in value = gesture.magnification }
                                    .onEnded { gesture in
                                        store.work.graphZoom = min(2,max(0.6,(store.work.graphZoom ?? fit) * gesture.magnification))
                                    })
                        }
                        .defaultScrollAnchor(layout.size.width + 22 > frame.size.width ? .leading : .center)
                        .id(panReset)
                        .onChange(of:current.id) { _,id in
                            if scale > fit { proxy.scrollTo(id,anchor:.center) }
                        }
                    }
                }
            }.frame(height:245).background(Color.canvas,in:RoundedRectangle(cornerRadius:10))
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:12) {
                    ForEach(Set(graph.nodes.map(\.stage)).sorted(),id:\.self) { stage in
                        HStack(spacing:4) { Circle().fill(stageColor(stage)).frame(width:7,height:7); Text(stage) }
                    }
                    Text("箭头指向后续节点").foregroundStyle(.secondary)
                }.font(.caption)
            }
            if !graph.cyclic.isEmpty { Text("部分节点受循环依赖影响，仍可从列表查看。").font(.caption).foregroundStyle(Color.pendingTool) }
            if !graph.unresolved.isEmpty {
                Text("未加载的依赖 · " + graph.unresolved.sorted().joined(separator:"、")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text(current.title).fontWeight(.medium).lineLimit(2)
                Spacer()
                if current.id != item.id { Button("打开详情") { store.openTask(current) }.controlSize(.small) }
            }
            Picker("节点信息",selection:$store.work.graphTab) {
                ForEach(["节点概要","节点产物","全部节点产物"],id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            switch store.work.graphTab {
            case "节点产物": NodeFiles(store:store,tasks:[current]).id(current.id)
            case "全部节点产物": NodeFiles(store:store,tasks:graph.nodes).id("all")
            default:
                Text([current.owner.isEmpty ? "未分配" : current.owner,current.stage].joined(separator:" · ")).font(.callout)
                NodeRequirement(store:store,item:current).id(current.id)
                relationship("上游",nodes:graph.upstream(of:current))
                relationship("下游",nodes:graph.downstream(of:current))
            }
            Divider()
            DisclosureGroup("节点列表 · \(graph.nodes.count)",isExpanded:$listOpen) {
                ForEach(graph.nodes) { task in
                    Button { store.work.graphNode = task.id } label: {
                        HStack {
                            Image(systemName:task.id == current.id ? "checkmark.circle.fill" : "circle")
                            Text(task.title).fixedSize(horizontal:false,vertical:true)
                            Spacer()
                            Text(task.stage).foregroundStyle(.secondary)
                        }.padding(.vertical,5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    func relationship(_ title: String,nodes: [WorkItemRecord]) -> some View {
        HStack(alignment:.top) {
            Text(title).foregroundStyle(.secondary)
            if nodes.isEmpty { Text("无") }
            else {
                VStack(alignment:.leading,spacing:5) {
                    ForEach(nodes) { task in
                        Button(task.title) { store.work.graphNode = task.id }.buttonStyle(.link)
                    }
                }
            }
        }.font(.callout)
    }

    private func diagram(_ layout: MapLayout,current: WorkItemRecord) -> some View {
        ZStack(alignment:.topLeading) {
            Canvas { context,_ in
                for edge in graph.edges {
                    guard var a = layout.centers[edge.source],var b = layout.centers[edge.target],a.x < b.x else { continue }
                    a.x += layout.card.width/2
                    b.x -= layout.card.width/2
                    let emphasis = edge.source == current.key || edge.target == current.key
                    let ink = emphasis ? Color.primary.opacity(0.72) : Color.secondary.opacity(0.55)
                    let mid = (a.x + b.x)/2
                    var path = Path()
                    path.move(to:a)
                    if b.x - a.x > MapLayout.gap + 1 {
                        let y: CGFloat = b.y >= a.y ? layout.size.height - 7 : 7
                        path.addLine(to:CGPoint(x:a.x+14,y:a.y))
                        path.addLine(to:CGPoint(x:a.x+14,y:y))
                        path.addLine(to:CGPoint(x:b.x-14,y:y))
                        path.addLine(to:CGPoint(x:b.x-14,y:b.y))
                        path.addLine(to:b)
                    } else {
                        path.addCurve(to:b,control1:CGPoint(x:mid,y:a.y),control2:CGPoint(x:mid,y:b.y))
                    }
                    path.move(to:CGPoint(x:b.x-6,y:b.y-4))
                    path.addLine(to:b)
                    path.addLine(to:CGPoint(x:b.x-6,y:b.y+4))
                    context.stroke(path,with:.color(ink),lineWidth:emphasis ? 2 : 1.2)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            ForEach(graph.nodes) { node in
                if let center = layout.centers[node.key] {
                    let active = node.id == current.id
                    Button { store.work.graphNode = node.id } label: {
                        nodeCard(node,size:layout.card,selected:active)
                    }.buttonStyle(.plain).help(node.title).accessibilityAddTraits(active ? .isSelected : [])
                        .position(center).id(node.id)
                }
            }
        }.frame(width:layout.size.width,height:layout.size.height)
    }

    private func nodeCard(_ node:WorkItemRecord,size:CGSize,selected:Bool) -> some View {
        let directory = store.workers + store.managers
        let agent = directory.first { !node.owner.isEmpty && ($0.text("name") == node.owner || $0.text("matrixUserID") == node.owner) }
        let name = agent?["name"]?.string ?? String(node.owner.split(separator:":",maxSplits:1).first ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"@"))
        let userID = agent?["matrixUserID"]?.string ?? node.owner
        let mxc = store.matrix.rooms[node.room].flatMap { store.portrait(userID,in:$0).mxc }
        let stage = BoardStage(node)
        let style: (Color,String) = switch stage {
        case .completed: (Color(rgb:0x07c160),"checkmark.circle")
        case .active: (Color(rgb:0xf4bd2b),"arrow.clockwise")
        case .revision: (Color(rgb:0xee7d89),"arrow.counterclockwise")
        case .failed,.blocked: (Color(rgb:0xee7d89),"exclamationmark.circle")
        default: (Color(rgb:0x94a3b8),"clock")
        }
        return VStack(alignment:.leading,spacing:4) {
            HStack(spacing:5) {
                Image(systemName:style.1).foregroundStyle(stageColor(node.stage)).accessibilityHidden(true)
                Text(node.title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength:0)
            }.font(.system(size:13)).padding(.trailing,selected ? 7 : 0)
            HStack(spacing:5) {
                if name.isEmpty {
                    Image(systemName:"person.crop.circle").accessibilityHidden(true)
                } else {
                    Avatar(store:store,name:name,pictures:[Portrait(kind:"agent",name:name,mxc:mxc)],size:16)
                }
                Text(name.isEmpty ? "待分配" : name).lineLimit(1)
                Spacer(minLength:0)
                if stage != .completed {
                    Text(stage.rawValue).lineLimit(1).padding(.horizontal,4)
                        .background(style.0.opacity(0.13),in:Capsule())
                }
            }.font(.caption).foregroundStyle(Color.muted)
        }.padding(.horizontal,10)
            .frame(width:size.width,height:size.height,alignment:.leading)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
            .overlay(alignment:.leading) { style.0.frame(width:3) }
            .overlay(alignment:.topTrailing) {
                if selected { Circle().fill(Color.primary).frame(width:6,height:6).padding(7) }
            }
            .clipShape(RoundedRectangle(cornerRadius:10))
            .shadow(color:.black.opacity(0.08),radius:2,y:1)
            .contentShape(Rectangle())
            .accessibilityLabel([node.title,stage.rawValue,name].filter { !$0.isEmpty }.joined(separator:"，"))
    }
}

private struct NodeFiles: View {
    let store: Workspace
    let tasks: [WorkItemRecord]
    @State private var loading = true
    @State private var files: [String:[WorkFile]] = [:]
    @State private var failed: Set<String> = []

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if loading { ProgressView().controlSize(.small) }
            if !loading && failed.isEmpty && files.values.allSatisfy(\.isEmpty) {
                Text("暂无节点产物").foregroundStyle(.secondary)
            }
            ForEach(tasks) { task in
                if failed.contains(task.id) {
                    Button("重新加载 · " + task.title) { Task { await load(task) } }
                }
                if let group = files[task.id],!group.isEmpty {
                    if tasks.count > 1 { Text(task.title).font(.callout).foregroundStyle(.secondary) }
                    ForEach(group) { file in FileRow(file:file,chatStore:store) { store.preview = file } }
                }
            }
        }.task(id:tasks.map(\.id)) {
            files = [:]; failed = []; loading = true
            for task in tasks {
                if Task.isCancelled { return }
                await load(task)
            }
            loading = false
        }
    }

    func load(_ task: WorkItemRecord) async {
        guard let s = store.session else { return }
        do {
            let result = try await store.api.outputs(s,task:task)
            guard !Task.isCancelled,store.session?.id == s.id else { return }
            files[task.id] = result
            failed.remove(task.id)
        } catch { if !Task.isCancelled { failed.insert(task.id) } }
    }
}

private struct NodeRequirement: View {
    let store: Workspace
    let item: WorkItemRecord
    @State private var spec: String?
    @State private var failed = false
    @State private var retry = 0
    @State private var loading = true
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text("任务要求").font(.headline)
            if let text = spec ?? item.raw["spec"]?.string, !text.isEmpty {
                MarkdownDocument(text:text).textSelection(.enabled)
            } else if loading { ProgressView().controlSize(.small) }
            else if !failed { Text("暂未填写节点说明").foregroundStyle(.secondary) }
            if failed { Button("未能获取最新要求，重试") { retry += 1 }.buttonStyle(.link) }
        }.task(id:retry) {
            loading = true
            failed = false
            defer { loading = false }
            guard let s = store.session, !item.projectSummary else { return }
            do {
                let meta = try await store.api.controllerJSON(s,item.path + (item.workflowNode ? [] : ["meta"]),query:item.query)
                guard !Task.isCancelled, store.session?.id == s.id else { return }
                if let id = meta["task_id"]?.string, id != item.key { throw APIError.invalidResponse }
                spec = meta["spec"]?.string ?? meta["spec"]?.object?["note"]?.string
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
