import SwiftUI
import ATCore

private struct MapLayout {
    let size: CGSize
    let card: CGSize
    var centers: [String:CGPoint] = [:]

    init(_ graph: TaskGraph,scale:Double = 1) {
        card = CGSize(width:158 * scale,height:76)
        let stride = card.width + 42
        let width = CGFloat(max(1,graph.columns.count)) * stride - 42
        let height = CGFloat(graph.columns.map(\.count).max() ?? 1) * 96 - 20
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

struct DependencyMap: View {
    @Bindable var store: Workspace
    let graph: TaskGraph
    let item: WorkItemRecord
    @State private var listOpen = false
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
                let fit = min(1,max(0.6,(frame.size.width - 24 - Double(columns - 1) * 42)/(Double(columns) * 158)))
                let scale = min(2,max(0.6,(store.work.graphZoom ?? fit) * magnification))
                let layout = MapLayout(graph,scale:scale)
                VStack(spacing:0) {
                    HStack(spacing:8) {
                        Text("依赖关系 · \(graph.nodes.count) 个节点").font(.callout)
                        Spacer()
                        Button("适配") { store.work.graphZoom = nil }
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
                                .simultaneousGesture(MagnifyGesture()
                                    .updating($magnification) { gesture,value,_ in value = gesture.magnification }
                                    .onEnded { gesture in
                                        store.work.graphZoom = min(2,max(0.6,(store.work.graphZoom ?? fit) * gesture.magnification))
                                    })
                        }.onChange(of:current.id) { _,id in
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
                    path.addCurve(to:b,control1:CGPoint(x:mid,y:a.y),control2:CGPoint(x:mid,y:b.y))
                    path.move(to:CGPoint(x:b.x-6,y:b.y-4))
                    path.addLine(to:b)
                    path.addLine(to:CGPoint(x:b.x-6,y:b.y+4))
                    context.stroke(path,with:.color(ink),lineWidth:emphasis ? 2 : 1.2)
                }
            }.accessibilityHidden(true)
            ForEach(graph.nodes) { node in
                if let center = layout.centers[node.key] {
                    let active = node.id == current.id
                    Button { store.work.graphNode = node.id } label: {
                        VStack(alignment:.leading,spacing:5) {
                            Text(node.title).font(.system(size:13,weight:.medium)).lineLimit(2)
                            HStack(spacing:5) {
                                Circle().fill(stageColor(node.stage)).frame(width:7,height:7)
                                Text(node.stage)
                                Text(node.owner).foregroundStyle(.secondary).lineLimit(1)
                            }.font(.caption)
                        }.padding(.horizontal,10)
                            .frame(width:layout.card.width,height:layout.card.height,alignment:.leading)
                            .background(active ? Color.brandGreen.opacity(0.25) : Color.surface,in:RoundedRectangle(cornerRadius:9))
                            .overlay(RoundedRectangle(cornerRadius:9).stroke(active ? Color(rgb:0x90a930) : Color.secondary.opacity(0.24),lineWidth:active ? 2 : 1))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(node.title).accessibilityAddTraits(active ? .isSelected : [])
                        .position(center).id(node.id)
                }
            }
        }.frame(width:layout.size.width,height:layout.size.height)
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
                    ForEach(group) { file in FileRow(file:file) { store.preview = file } }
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
