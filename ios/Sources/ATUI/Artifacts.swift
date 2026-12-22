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
    var tab = 0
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
            visible.rows = group.rows.filter { selection.format == .all || selection.task == $0.id || entries[$0.id] == nil || entries[$0.id]?.error != nil || !files($0).isEmpty }
            return visible.rows.isEmpty && group.id != selection.project ? nil : visible
        }
    }

    var body: some View {
        let projects = groups
        let group = projects.first { $0.id == selection.project }
        VStack(alignment:.leading,spacing:0) {
            typeTabs
            if selection.tab == 0 && (selection.task == nil || group?.rows.contains(where:{ $0.id == selection.task }) != true || store.profile == nil) {
                controls(group,nil)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    if selection.tab == 1 {
                        organizer(nil,nil)
                    } else if selection.project == nil {
                        if projects.isEmpty { empty }
                        ForEach(projects) { project in
                            Button { selection.project = project.id } label: {
                                row(project.title,icon:"folder",subtitle:"\(project.rows.count) 个任务")
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    } else if let group, !group.rows.isEmpty {
                        if let selected = selection.task {
                            if let task = group.rows.first(where:{ $0.id == selected }) { outputs(task,group) }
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
        .onChange(of:selection.project) { _, project in
            if project != nil { selection.tab = 0 }
        }
    }

    private var typeTabs: some View {
        let kinds = ArtifactKind.allCases
        let labels = ["全部"] + kinds.map(\.rawValue)
        let active = Binding<Int>(get:{
            switch selection.format {
            case .all: return 0
            case .category(let kind): return (kinds.firstIndex(of:kind) ?? 0) + 1
            case .suffix: return -1
            }
        },set:{ index in selection.format = index == 0 ? .all : .category(kinds[index - 1]) })
        return ScrollView(.horizontal,showsIndicators:false) {
            Tabs(labels:labels,selected:active).fixedSize(horizontal:true,vertical:false)
        }.background(alignment:.bottom) { Color.line.frame(height:0.5) }
    }

    private func controls(_ group: TaskBoardListing.Group?, _ task: BoardTask?) -> some View {
        let personal = selection.tab == 1
        let team = store.teams.first { $0.id == selection.team }?.title ?? selection.team
        let title = task.map { [$0.projectTitle,$0.title].filter { !$0.isEmpty }.joined(separator:" / ") }
            ?? (personal ? "我的产物" : group?.title ?? (team.isEmpty ? "全部产物" : team))
        return HStack(spacing:0) {
            Menu {
                Button("全部产物") { selection.tab = 0; selection.project = nil }
                if let group { Button(group.title) { selection.task = nil } }
                if let task { Button("查看任务 · " + task.title) { store.path.append(.task(task.id)) } }
                Button("我的产物") { selection.project = nil; selection.tab = 1; selection.format = .all }
            } label: {
                HStack(spacing:4) {
                    Text(title).lineLimit(1).truncationMode(.middle).font(.copy.weight(.medium))
                    Image(systemName:"chevron.down").font(.meta)
                }.foregroundStyle(Color.ink).frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("artifacts.location")
            Spacer(minLength:0)
            if case .suffix = selection.format {
                Button(selection.format.title) { selection.format = .all }.font(.meta).lineLimit(1)
            }
            Menu {
                Picker("排序",selection:$selection.order) {
                    ForEach(TaskBoardFilter.Order.allCases,id:\.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                if !personal {
                    Menu("团队 · " + (team.isEmpty ? "全部团队" : team)) {
                        Button("全部团队") { selection.team = "" }
                        ForEach(store.teams) { team in Button(team.title) { selection.team = team.id } }
                    }
                    let extensions = Set(tasks.flatMap { (entries[$0.id]?.files ?? []).map { ($0.name as NSString).pathExtension.lowercased() } }).filter { !$0.isEmpty }
                    if !extensions.isEmpty {
                        Menu("按扩展名") {
                            ForEach(extensions.sorted(),id:\.self) { ext in
                                Button(ext.uppercased()) { selection.format = .suffix(ext) }
                            }
                        }
                    }
                }
                Button("刷新产物",systemImage:"arrow.clockwise") { retry += 1 }
            } label: {
                Image(systemName:"slider.horizontal.3").frame(width:44,height:44)
            }.accessibilityLabel("筛选与排序").accessibilityIdentifier("artifacts.options")
                .accessibilityValue([team,selection.order.rawValue].joined(separator:" "))
        }.foregroundStyle(Color.ink)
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

    @ViewBuilder private func outputs(_ task: BoardTask, _ group: TaskBoardListing.Group) -> some View {
        if let error = entries[task.id]?.error {
            ErrorBanner(text:error)
            Button("重试") { retry += 1 }.frame(minHeight:44)
        } else if entries[task.id] == nil { ProgressView() }
        organizer(task,group)
    }

    @ViewBuilder private func organizer(_ task: BoardTask?, _ group: TaskBoardListing.Group?) -> some View {
        if let session = store.session, let owner = store.profile?.name {
            let scope = task.map { ArtifactLibrary.digest([$0.teamID ?? "",$0.projectID,$0.taskID]) } ?? "personal"
            ArtifactOrganizer(store:store,session:session,owner:owner,scope:scope,task:task,
                origins:task.flatMap { entries[$0.id]?.origins },files:task.map { entries[$0.id]?.files ?? $0.projectFiles } ?? [],
                filter:selection.format, refresh:retry, byName:selection.order == .name,
                onUpload:{ selection.format = .all }, navigation:{ controls(group,task) })
                .id(session.id.uuidString + scope)
        } else if let task {
            ForEach(files(task)) { file in FileRow(store:store,file:file) }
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
