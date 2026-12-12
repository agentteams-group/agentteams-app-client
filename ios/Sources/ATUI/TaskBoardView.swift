import SwiftUI
import ATCore

struct TaskBoardView: View {
    var store: AppStore
    @State private var search = ""
    @State private var archives = false
    @State private var byProject = false
    @State private var reversed = false
    @State private var project = ""
    private func scope(_ task: BoardTask) -> String { (task.teamID ?? "") + "/" + task.projectID }
    private var filtered: [BoardTask] {
        store.tasks.filter { task in
            !store.readOnly.contains(task.roomID ?? "") && (!byProject || project.isEmpty || scope(task) == project) &&
            (search.isEmpty || [task.title,task.taskID,task.projectID,task.projectTitle,task.assignee,task.teamID ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                TextField("搜索任务、Run ID、项目、负责人", text: $search).textFieldStyle(.plain)
                Menu {
                    Button("按状态") { byProject = false }
                    Button("全部项目") { byProject = true; project = "" }
                    ForEach(Set(store.tasks.map(scope)).sorted(), id: \.self) { key in
                        Button(key) { byProject = true; project = key }
                    }
                    Button("反转顺序") { reversed.toggle() }
                } label: { Label(byProject ? "项目" : "状态", systemImage: "line.3.horizontal.decrease").frame(minHeight: 44) }
                Button { archives = true } label: {
                    Image(systemName: "archivebox").frame(width: 44,height: 44)
                }.accessibilityLabel("已归档任务房间")
                Button { Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.accessibilityLabel("刷新任务").disabled(store.loading)
            }.padding(.leading, 14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    let rows = filtered
                    let groups = byProject ? Set(rows.map(scope)).sorted() : TaskStage.allCases.map(\.rawValue)
                    if rows.isEmpty { Text(store.loading ? "加载中…" : "暂无匹配任务").foregroundStyle(Color.muted).padding() }
                    ForEach(groups, id: \.self) { key in
                        let items = rows.filter { (byProject ? scope($0) : $0.stage.rawValue) == key }
                        if !items.isEmpty {
                            Text("\(key)   \(items.count)").font(.bar).padding(.top, 5)
                            ForEach(reversed ? Array(items.reversed()) : items) { task in
                                Button { store.path.append(.task(task.id)) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(alignment: .top) {
                                            Text(task.title).font(.copy.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                                            Spacer()
                                            Status(value: task.status)
                                        }
                                        HStack {
                                            if !task.projectTitle.isEmpty { Text(task.projectTitle) }
                                            Spacer()
                                            Text(task.assignee.components(separatedBy: ":").first ?? task.assignee)
                                        }.font(.meta).foregroundStyle(Color.muted).lineLimit(1)
                                    }.panel()
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(.horizontal, 14).padding(.bottom, 16)
            }.refreshable { await store.refresh() }.background(Color.canvas)
        }.sheet(isPresented: $archives) { ArchiveList(store: store) }
    }
}

struct Status: View {
    let value: String
    var body: some View {
        let stage = TaskStage(status: value)
        let label = ["revision":"需修订","failed":"失败","assigned":"已派发","submitted":"待验收"][value] ?? stage.rawValue
        HStack(spacing: 4) {
            Circle().fill(stage.color).frame(width: 6, height: 6)
            Text(label).font(.meta)
        }.fixedSize()
    }
}

struct TaskDetailView: View {
    var store: AppStore
    let task: BoardTask
    @State private var tab = 0
    @State private var snapshot: TaskSnapshot.Detail?
    @State private var meta: [String: JSONValue] = [:]
    @State private var files: [WorkspaceFile] = []
    @State private var failures: [String] = []
    @State private var selected: TaskNode?
    @State private var scale: CGFloat = 1
    @State private var refresh = 0
    @State private var trace: JSONValue?
    @State private var traceError: String?
    @State private var tracing = false
    @State private var loading = true
    private var nodes: [TaskNode] { snapshot?.nodes ?? [] }
    private var record: TaskRecord? { store.taskIndex.first { $0.team_id == task.teamID && $0.task_id == task.taskID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(snapshot?.title ?? task.title).font(.bar).lineLimit(2)
                Spacer()
                Status(value: snapshot?.status ?? task.status)
            }.padding(.horizontal, 14).padding(.top, 6)
            Tabs(labels: ["概要","拓扑","事件","产物"], selected: $tab).padding(.horizontal, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if loading { ProgressView() }
                    if !failures.isEmpty {
                        ForEach(failures, id: \.self) { ErrorBanner(text: $0) }
                        Button("重新加载") { refresh += 1 }.buttonStyle(ActionStyle(primary: false))
                    }
                    switch tab {
                    case 1: graph
                    case 2: events
                    case 3: fileRows(files)
                    default: overview
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }.id(tab)
        }.background(Color.surface).detailBar("任务详情")
        .task(id: refresh) { await load() }
        .sheet(item: $selected) { node in
            NodePage(store: store, task: task, node: node, nodes: nodes)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(task.taskID).font(.meta.monospaced()).textSelection(.enabled)
            LabeledContent("负责人", value: snapshot?.assignedTo ?? task.assignee)
            if !task.projectTitle.isEmpty { LabeledContent("所属项目", value: task.projectTitle) }
            if let result = snapshot?.resultStatus { LabeledContent("执行结果", value: result) }
            if let start = meta["created_at"]?.string, let end = meta["completed_at"]?.string,
               let a = ISO8601DateFormatter().date(from: start), let b = ISO8601DateFormatter().date(from: end) {
                LabeledContent("耗时", value: Duration.seconds(b.timeIntervalSince(a)).formatted(.time(pattern: .hourMinuteSecond)))
            }
            if let spec = snapshot?.spec ?? meta["spec"]?.string, !spec.isEmpty {
                DisclosureGroup("任务说明") { Text(spec).textSelection(.enabled) }
            }
            if let summary = snapshot?.summary ?? meta["summary"]?.string ?? task.summary, !summary.isEmpty {
                Text("任务结果").font(.bar)
                Text(.init(summary)).textSelection(.enabled)
            }
            if let active = nodes.first(where: { ["in_progress","assigned","blocked","revision","submitted"].contains($0.status ?? "") }) {
                Text("当前步骤 · " + (active.title ?? active.id))
            }
            if !nodes.isEmpty {
                Text("子任务 · \(nodes.filter { $0.status == "completed" }.count) / \(nodes.count)").font(.bar)
                nodeList
            }
            if !files.isEmpty { Text("交付文件").font(.bar); fileRows(files) }
            TaskActions(store: store, task: task, main: record?.task_kind == "main")
            if let id = task.roomID, !store.readOnly.contains(id) { Button("进入协作房间") { store.openRoom(id, name: task.title) }.buttonStyle(ActionStyle()) }
            if let id = record?.source_room_id, !id.isEmpty {
                Button("定位来源消息") { store.openRoom(id, event: snapshot?.originEventId) }.buttonStyle(ActionStyle(primary: false))
            }
        }
    }

    @ViewBuilder private func fileRows(_ rows: [WorkspaceFile]) -> some View {
        if rows.isEmpty && !loading { Text("暂无产物").foregroundStyle(Color.muted) }
        ForEach(rows) { file in FileRow(store: store, file: file) }
    }

    private var nodeList: some View {
        ForEach(nodes) { node in
            Button { selected = node } label: {
                HStack {
                    Text(node.title ?? node.id).multilineTextAlignment(.leading)
                    Spacer()
                    Status(value: node.status ?? "")
                    Image(systemName: "chevron.right")
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var graph: some View {
        if nodes.isEmpty { Text("暂无依赖信息") }
        else {
            HStack {
                Button("适配") { scale = 1 }.buttonStyle(ActionStyle(primary: false))
                Slider(value: $scale, in: 0.6...2).accessibilityLabel("拓扑缩放")
                Text(scale, format: .percent.precision(.fractionLength(0)))
            }
            let layers = TaskNode.layers(nodes)
            ScrollView(.horizontal) {
                VStack(spacing: 18) {
                    ForEach(layers.indices, id: \.self) { i in
                        HStack(alignment: .center, spacing: 8) {
                            ForEach(layers[i]) { node in
                                Button { selected = node } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(node.title ?? node.id).lineLimit(2)
                                        Status(value: node.status ?? "")
                                    }.frame(width: 122 * scale, alignment: .leading).panel()
                                }.buttonStyle(.plain).anchorPreference(key: NodeAnchors.self, value: .bounds) { [node.taskId:$0] }
                            }
                        }
                    }
                }.padding(8).backgroundPreferenceValue(NodeAnchors.self) { anchors in
                    GeometryReader { proxy in
                        Path { path in
                            for node in nodes {
                                guard let anchor = anchors[node.taskId] else { continue }
                                let end = proxy[anchor]
                                for parent in node.dependsOn ?? [] {
                                    guard let source = anchors[parent] else { continue }
                                    let start = proxy[source]
                                    path.move(to: CGPoint(x: start.midX,y: start.maxY))
                                    path.addLine(to: CGPoint(x: end.midX,y: end.minY))
                                }
                            }
                        }.stroke(Color.muted, lineWidth: 1)
                    }
                }
            }
            Text("节点列表").font(.bar)
            nodeList
        }
    }

    @ViewBuilder private var events: some View {
        if case .array(let events) = meta["history"], !events.isEmpty {
            ForEach(Array(events.enumerated()), id: \.offset) { _, value in
                let item = value.object ?? [:]
                VStack(alignment: .leading, spacing: 4) {
                    Label(item["action"]?.string ?? "任务更新", systemImage: "circle.fill").font(.bar)
                    Text([item["ts"]?.string,item["actor"]?.string,item["to"]?.string].compactMap { $0 }.joined(separator: " · "))
                        .font(.meta).foregroundStyle(Color.muted)
                    if let note = item["note"]?.string { Text(note).textSelection(.enabled) }
                }
            }
        } else { Text("暂无事件") }
        Divider()
        Button(tracing ? "正在读取…" : traceError == nil ? "查看 Trace" : "重试 Trace") {
            Task { await loadTrace() }
        }.buttonStyle(ActionStyle(primary: false)).disabled(tracing)
        if let traceError { ErrorBanner(text: traceError) }
        if let trace {
            if case .array(let entries) = trace.object?["traces"], !entries.isEmpty {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    DisclosureGroup(entry.object?["trace"]?.object?["name"]?.string ?? "Trace") {
                        Text(entry.display).font(.meta.monospaced()).textSelection(.enabled)
                    }
                }
            } else { Text("暂无 Trace") }
            ForEach(trace.object?["gaps"]?.strings ?? [], id: \.self) { Text($0) }
        }
    }

    private func loadTrace() async {
        guard let s = store.session else { return }
        tracing = true; traceError = nil
        defer { tracing = false }
        do { trace = try await store.api.detail(JSONValue.self, s, task: task, part: "traces") }
        catch { traceError = error.localizedDescription }
    }

    private func load() async {
        guard let s = store.session else { return }
        loading = true; failures = []
        defer { loading = false }
        do { snapshot = try await store.api.detail(TaskSnapshot.self, s, task: task).task }
        catch { failures.append("概要 · " + error.localizedDescription) }
        do { meta = try await store.api.detail([String: JSONValue].self, s, task: task, part: "meta") }
        catch { failures.append("事件 · " + error.localizedDescription) }
        var artifacts = snapshot?.artifacts ?? []
        do { artifacts += try await store.api.detail(ArtifactList.self, s, task: task, part: "files").files ?? [] }
        catch { failures.append("产物 · " + error.localizedDescription) }
        var seen = Set<WorkspaceFile>()
        files = artifacts.map { $0.file(task: task.taskID, team: task.teamID) }.filter { seen.insert($0).inserted }
    }
}

private struct NodeAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct NodePage: View {
    let store: AppStore
    let task: BoardTask
    let node: TaskNode
    let nodes: [TaskNode]
    @State private var files: [WorkspaceFile] = []
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(node.title ?? node.id).font(.bar)
                    Status(value: node.status ?? "")
                    Text(node.assignedTo ?? "未分配")
                    Text(node.spec ?? "").textSelection(.enabled)
                    Text("上游 · " + nodes.filter { node.dependsOn?.contains($0.taskId) == true }.map(\.id).joined(separator: "、"))
                    Text("下游 · " + nodes.filter { $0.dependsOn?.contains(node.taskId) == true }.map(\.id).joined(separator: "、"))
                    Text("节点产物").font(.bar)
                    if let failure { ErrorBanner(text: failure) }
                    ForEach(files) { file in FileRow(store: store, file: file) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }.detailBar("节点详情").toolbar { Button("完成") { dismiss() } }
        }.task {
            guard let s = store.session else { return }
            do {
                let list = try await store.api.detail(ArtifactList.self, s, task: task, part: "files", node: node.taskId)
                files = (list.files ?? []).map { $0.file(task: node.taskId, team: task.teamID) }
            } catch { failure = error.localizedDescription }
        }
    }
}

extension TaskStage {
    var color: Color {
        switch self {
        case .pending: return .gray
        case .active: return .blue
        case .review: return .orange
        case .completed: return .green
        case .blocked: return .red
        case .cancelled, .unknown: return .secondary
        }
    }
}
