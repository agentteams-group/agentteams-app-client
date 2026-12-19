import SwiftUI
import ATCore

enum ArtifactKind: String, CaseIterable {
    case image = "图片", document = "文档", data = "数据", code = "代码", other = "其他"

    init(_ name: String) {
        switch (name as NSString).pathExtension.lowercased() {
        case "png","jpg","jpeg","gif","svg","webp","bmp","heic","heif": self = .image
        case "md","markdown","txt","rst","pdf","doc","docx","html","htm","ppt","pptx": self = .document
        case "json","csv","tsv","yaml","yml","xml","sql","xls","xlsx": self = .data
        case "py","ts","tsx","js","jsx","go","rs","java","c","cpp","sh","toml","ini","swift","kt": self = .code
        default: self = .other
        }
    }
}

enum ArtifactFilter: Equatable {
    case all, category(ArtifactKind), suffix(String)
    var title: String {
        switch self {
        case .all: "全部类型"
        case let .category(kind): kind.rawValue
        case let .suffix(ext): ext.uppercased()
        }
    }

    func matches(_ name: String) -> Bool {
        switch self {
        case .all: true
        case let .category(kind): ArtifactKind(name) == kind
        case let .suffix(ext): (name as NSString).pathExtension.lowercased() == ext
        }
    }
}

struct ArtifactSelection {
    var team = "" { didSet { if team != oldValue { project = nil } } }
    var project: String? { didSet { task = nil } }
    var task: String?
    var format: ArtifactFilter = .all
    var order = TaskBoardFilter.Order.newest
}

struct ArtifactTarget {
    let boardID: String
    let nodeID: String?

    func task(in tasks: [BoardTask]) -> BoardTask? {
        tasks.first { $0.id == boardID }
    }

    func node(in nodes: [TaskNode]) -> TaskNode? {
        guard let nodeID else { return nil }
        let matches = nodes.filter { $0.taskId == nodeID }
        return matches.count == 1 ? matches.first : nil
    }
}

struct ArtifactOrigins {
    let nodes: [TaskNode]

    func target(_ file: WorkspaceFile, in task: BoardTask) -> ArtifactTarget? {
        guard case let .artifact(owner,team,_,_) = file.source, team == task.teamID, !owner.isEmpty else { return nil }
        let link = ArtifactTarget(boardID:task.id,nodeID:owner == task.taskID ? nil : owner)
        return link.nodeID == nil || link.node(in:nodes) != nil ? link : nil
    }

    func title(_ file: WorkspaceFile) -> String? {
        guard case let .artifact(owner,_,_,_) = file.source else { return nil }
        return nodes.first { $0.taskId == owner }?.title
    }
}

struct VoiceArtifactPage: View {
    let store: AppStore
    let taskChanged: (String?) -> Void
    @State private var selection: ArtifactSelection

    init(store: AppStore, taskID: String?, taskChanged: @escaping (String?) -> Void) {
        self.store = store
        self.taskChanged = taskChanged
        var selection = ArtifactSelection()
        if let task = store.tasks.first(where:{ $0.id == taskID }) {
            selection.project = "\(task.teamID ?? "")/\(task.projectID)"
            selection.task = task.id
        }
        _selection = State(initialValue:selection)
    }

    var body: some View {
        Artifacts(store:store,selection:$selection).detailBar("产物")
            .onAppear { taskChanged(selection.task) }
            .onChange(of:selection.task) { _, task in taskChanged(task) }
    }
}

struct Artifacts: View {
    let store: AppStore
    @Binding var selection: ArtifactSelection
    @Environment(\.dynamicTypeSize) private var size
    @State private var retry = 0
    @State private var loaded: [Revision]?
    @State private var entries: [String:Entry] = [:]

    private struct Entry {
        var files: [WorkspaceFile]
        var date: Date?
        var error: String?
        let origins: ArtifactOrigins
    }

    private struct Revision: Equatable {
        let id, status: String
        let declared: [WorkspaceFile]
        let retry: Int
    }

    private var tasks: [BoardTask] {
        store.tasks.filter { selection.team.isEmpty || $0.teamID == selection.team }
    }
    private var revision: [Revision] {
        tasks.map { Revision(id:$0.id,status:$0.status,declared:$0.projectFiles,retry:retry) }
    }

    private func files(_ task: BoardTask) -> [WorkspaceFile] {
        let rows = (entries[task.id]?.files ?? task.projectFiles).filter { selection.format.matches($0.name) }
        return selection.order == .name ? rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : rows
    }

    private var groups: [TaskBoardListing.Group] {
        var filter = TaskBoardFilter()
        filter.byProject = true
        filter.order = selection.order
        let groups = TaskBoardListing(filter:filter,tasks:tasks,records:store.taskIndex,projects:store.projects,
                                      rooms:store.matrix.rooms,archived:[]).groups
        return groups.compactMap { group in
            var visible = group
            visible.rows = group.rows.filter { entries[$0.id] == nil || entries[$0.id]?.error != nil || !files($0).isEmpty }
            return visible.rows.isEmpty && group.id != selection.project ? nil : visible
        }
    }

    var body: some View {
        let projects = groups
        let group = projects.first { $0.id == selection.project }
        VStack(alignment:.leading,spacing:0) {
            filters
            Divider()
            if selection.project != nil { breadcrumbs(group) }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    if selection.project == nil {
                        if projects.isEmpty { empty }
                        ForEach(projects) { project in
                            Button { selection.project = project.id } label: {
                                row(project.title,icon:"folder",subtitle:"\(project.rows.count) 个任务")
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    } else if let group, !group.rows.isEmpty {
                        if let selected = selection.task {
                            if let task = group.rows.first(where:{ $0.id == selected }) { outputs(task) }
                            else { empty }
                        } else {
                            ForEach(sorted(group.rows)) { task in
                                Button { selection.task = task.id } label: {
                                    row(task.title,icon:"doc.text",subtitle:detail(task))
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    } else { empty }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.id(selection.task ?? selection.project ?? "all")
        }.padding(.horizontal,14)
        .task(id:revision) { await load() }
    }

    private var filters: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout(spacing:10))
        return layout {
            HStack(spacing:10) {
                Menu {
                    Button("全部团队") { selection.team = "" }
                    ForEach(store.teams) { team in Button(team.title) { selection.team = team.id } }
                } label: {
                    Text(store.teams.first { $0.id == selection.team }?.title ?? (selection.team.isEmpty ? "全部团队" : selection.team))
                        .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("artifacts.team")
                Menu {
                    Button("全部类型") { selection.format = .all }
                    ForEach(ArtifactKind.allCases,id:\.self) { kind in
                        Button(kind.rawValue) { selection.format = .category(kind) }
                    }
                    let extensions = Set(tasks.flatMap { (entries[$0.id]?.files ?? []).map { ($0.name as NSString).pathExtension.lowercased() } })
                    if !extensions.isEmpty {
                        Menu("按扩展名") {
                            ForEach(extensions.sorted(),id:\.self) { ext in
                                if !ext.isEmpty { Button(ext.uppercased()) { selection.format = .suffix(ext) } }
                            }
                        }
                    }
                } label: {
                    Text(selection.format.title).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("artifacts.type")
            }
            if !size.isAccessibilitySize { Spacer(minLength:0) }
            HStack(spacing:10) {
                Menu {
                    ForEach(TaskBoardFilter.Order.allCases,id:\.self) { order in
                        Button(order.rawValue) { selection.order = order }
                    }
                } label: {
                    Text(selection.order.rawValue).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("artifacts.sort")
                if size.isAccessibilitySize { Spacer() }
                Button { retry += 1 } label: {
                    Image(systemName:"arrow.clockwise").dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:44,height:44)
                }.accessibilityLabel("刷新产物")
            }
        }.lineLimit(size.isAccessibilitySize ? 2 : 1).frame(minHeight:44)
    }

    private func breadcrumbs(_ group: TaskBoardListing.Group?) -> some View {
        let path = HStack(spacing:7) {
            Button { selection.project = nil } label: {
                Text("全部产物").fixedSize().frame(minHeight:44).contentShape(Rectangle())
            }
            Image(systemName:"chevron.right").font(.meta).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Button { selection.task = nil } label: {
                Text(group?.title ?? "所属项目").lineLimit(1).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.disabled(selection.task == nil)
            if selection.task != nil {
                Image(systemName:"chevron.right").font(.meta).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Text("任务文件").foregroundStyle(Color.muted).fixedSize()
            }
        }.frame(minHeight:44)
        return ViewThatFits(in:.horizontal) {
            path.fixedSize()
            ScrollView(.horizontal) { path }
        }
    }

    private var empty: some View {
        Text(store.boardError ?? (store.loading && tasks.isEmpty ? "正在加载…" :
            selection.format == .all ? "暂无产物" : "暂无匹配的产物")).foregroundStyle(Color.muted).padding(.vertical,16)
    }

    private func sorted(_ rows: [BoardTask]) -> [BoardTask] {
        rows.sorted { a,b in
            selection.order.before((a.title,entries[a.id]?.date,a.id),(b.title,entries[b.id]?.date,b.id))
        }
    }

    private func detail(_ task: BoardTask) -> String {
        guard let entry = entries[task.id] else { return "加载中…" }
        if entry.error != nil { return "部分产物加载失败" }
        let count = "\(files(task).count) 个文件"
        return entry.date.map { count + " · " + $0.formatted(date:.numeric,time:.omitted) } ?? count
    }

    private func row(_ title: String, icon: String, subtitle: String) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width:28,height:28).background(Color.canvas,in:RoundedRectangle(cornerRadius:6))
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.copy.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                Text(subtitle).font(.meta).foregroundStyle(Color.muted)
            }
            Spacer()
            Image(systemName:"chevron.right").font(.meta).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }.frame(minHeight:54).contentShape(Rectangle())
    }

    @ViewBuilder private func outputs(_ task: BoardTask) -> some View {
        Button { store.path.append(.task(task.id)) } label: {
            row(task.title,icon:"list.bullet.rectangle",subtitle:"查看任务详情")
        }.buttonStyle(.plain)
        if let error = entries[task.id]?.error {
            ErrorBanner(text:error)
            Button("重试") { retry += 1 }.frame(minHeight:44)
        } else if entries[task.id] == nil { ProgressView() }
        ForEach(files(task)) { file in
            let origins = entries[task.id]?.origins
            FileRow(store:store,file:file,origin:origins?.title(file),target:origins?.target(file,in:task))
                .padding(.vertical,3)
        }
    }

    private func load() async {
        let key = revision
        guard let session = store.session, loaded != key else { return }
        loaded = nil
        entries = [:]
        for task in tasks {
            guard !Task.isCancelled else { return }
            var artifacts: [Artifact] = []
            var errors: [String] = []
            do { artifacts = try await store.api.detail(ArtifactList.self,session,task:task,part:"files").files ?? [] }
            catch { errors.append("文件目录 · " + connectionMessage(error)) }
            guard !Task.isCancelled else { return }
            var nodes: [TaskNode] = []
            do {
                let snapshot = try await store.api.detail(TaskSnapshot.self,session,task:task).task
                guard snapshot.matches(task) else { throw APIError.invalidResponse }
                artifacts += snapshot.artifacts ?? []
                nodes = snapshot.nodes ?? []
            } catch { errors.append("交付清单 · " + connectionMessage(error)) }
            guard !Task.isCancelled else { return }
            let meta = try? await store.api.detail([String:JSONValue].self,session,task:task,part:"meta")
            guard !Task.isCancelled, store.session?.id == session.id else { return }
            let date = TaskEvent.date(meta?["completed_at"]) ?? TaskEvent.date(meta?["created_at"])
            entries[task.id] = Entry(files:task.outputFiles(artifacts,resultPath:meta?["result_path"]?.string),
                                     date:date,error:errors.isEmpty ? nil : errors.joined(separator:"\n"),
                                     origins:ArtifactOrigins(nodes:nodes))
        }
        if !Task.isCancelled { loaded = key }
    }
}
