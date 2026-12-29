import SwiftUI
import ATCore

struct TaskBoardView: View {
    @Bindable var store: AppStore
    @Environment(\.dynamicTypeSize) private var size
    @State private var collapsed = Set<String>()
    @State private var selection: String?
    private var emptyMessage: String {
        if let error = store.boardError { return error }
        if store.loading && store.tasks.isEmpty { return "加载中…" }
        if !store.board.search.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "暂无匹配任务" }
        if store.board.byProject && store.board.selected != nil { return "该项目暂无任务" }
        return "暂无任务"
    }

    var body: some View {
        let listing = TaskBoardListing(filter:store.board,tasks:store.tasks,records:store.taskIndex,
                                       projects:store.projects,rooms:store.matrix.rooms,archived:store.readOnly)
        VStack(spacing: 0) {
            let toolbar = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) : AnyLayout(HStackLayout())
            if let constraint = store.board.constraint {
                HStack {
                    Text(constraint.title)
                    if !store.taskIndexComplete { Text("仅显示已加载任务").font(.meta) }
                    Spacer()
                    Button("清除筛选") { store.board.constraint = nil }
                }.padding(.horizontal, 14).frame(minHeight:44)
            }
            if store.board.byProject {
                toolbar {
                    Menu {
                        Button("全部项目") { store.board.selected = nil }
                        ForEach(listing.projects) { project in
                            Button(project.title) { store.board.selected = project.id }
                        }
                    } label: {
                        let selection = listing.projects.first { $0.id == store.board.selected }
                        Label(selection?.title ?? (store.board.selected == nil ? "全部项目" : "项目已不可用"),
                              systemImage:"folder").lineLimit(size.isAccessibilitySize ? 2 : 1).frame(minHeight:44)
                    }.accessibilityIdentifier("board.project")
                    if !size.isAccessibilitySize { Spacer() }
                    Menu {
                        ForEach(TaskBoardFilter.Order.allCases,id:\.self) { order in
                            Button(order.rawValue) { store.board.order = order }
                        }
                    } label: {
                        Label(store.board.order.rawValue,systemImage:"arrow.up.arrow.down").frame(minHeight:44)
                    }.accessibilityIdentifier("board.order")
                }.padding(.horizontal,14)
            }
            Divider()
            if !store.board.byProject {
                TaskStatusBoard(selection:$selection,store:store,listing:listing,emptyMessage:emptyMessage)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if listing.groups.isEmpty { Text(emptyMessage).foregroundStyle(Color.muted).padding() }
                        ForEach(listing.groups) { group in
                            let key = group.id
                            let items = group.rows
                            let singleProject = store.board.selected != nil
                            let hidden = !singleProject && collapsed.contains(key)
                            if !singleProject {
                                Button {
                                    if hidden { collapsed.remove(key) } else { collapsed.insert(key) }
                                } label: {
                                    HStack {
                                        Image(systemName:hidden ? "chevron.right" : "chevron.down").font(.meta)
                                        Text("\(group.title)   \(items.count)").font(.bar)
                                        Spacer()
                                    }.frame(minHeight:44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityValue(hidden ? "已折叠" : "已展开")
                            }
                            ForEach(hidden ? [] : store.reversed ? Array(items.reversed()) : items) { task in
                                Group {
                                    VStack(alignment: .leading, spacing: 6) {
                                        let fields = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout(alignment:.top))
                                        fields {
                                            Text(task.title).font(.copy.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                                            if !size.isAccessibilitySize { Spacer() }
                                            Status(value: task.status)
                                        }
                                        if let progress = store.taskProgress[task.id] {
                                            fields {
                                                Text("\(progress.completed) / \(progress.total) 个节点完成")
                                                if let step = progress.step(parent:task.status) { Text(step).lineLimit(size.isAccessibilitySize ? nil : 1) }
                                            }.font(.meta).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                                        }
                                        fields {
                                            if !task.projectTitle.isEmpty { Text(task.projectTitle) }
                                            if !size.isAccessibilitySize { Spacer() }
                                            Text(task.assignee.components(separatedBy: ":").first ?? task.assignee)
                                        }.font(.meta).foregroundStyle(Color.muted).lineLimit(size.isAccessibilitySize ? nil : 1).multilineTextAlignment(.leading)
                                    }.panel()
                                }.modifier(BoardPress(store:store,task:task,selection:$selection))
                            }
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 16)
                }.refreshable { await store.refresh() }.background(Color.canvas)
            }
        }.modifier(BoardMenu(store:store,selection:$selection))
        .onChange(of:store.board.constraint) { _, _ in collapsed.removeAll() }
        .onChange(of:store.board.search) { _, _ in collapsed.removeAll() }
        .onChange(of:store.board.byProject) { _, _ in collapsed.removeAll() }
        .onChange(of:store.board.selected) { _, _ in collapsed.removeAll() }
    }
}

struct Status: View {
    let value: String
    var body: some View {
        let stage = TaskStage(status: value)
        let label = TaskStage.label(value)
        HStack(spacing: 4) {
            Circle().fill(stage.color).frame(width: 6, height: 6)
            Text(label).font(.meta)
        }.fixedSize()
    }
}

private struct GraphToolbar: View {
    let zoom, minimum: CGFloat
    let fit: () -> Void
    let adjust: (CGFloat) -> Void

    private var percentage: String { "\(Int((zoom * 100).rounded()))%" }

    var body: some View {
        HStack(spacing:0) {
            Button(action:fit) {
                Text("适配").foregroundStyle(Color.tabIndicator)
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel("适配拓扑")
            Button { adjust(-0.2) } label: {
                Image(systemName:"minus").frame(width:44,height:44).contentShape(Rectangle())
            }.disabled(zoom <= minimum).accessibilityLabel("缩小拓扑")
            Text(percentage).monospacedDigit().frame(minWidth:38)
                .accessibilityLabel("拓扑缩放比例").accessibilityValue(percentage)
            Button { adjust(0.2) } label: {
                Image(systemName:"plus").frame(width:44,height:44).contentShape(Rectangle())
            }.disabled(zoom >= 2).accessibilityLabel("放大拓扑")
        }.buttonStyle(.plain).font(.copy)
            .frame(maxWidth:.infinity,alignment:.trailing)
    }
}

enum TaskDiagram {
    static func route(_ start: CGRect, _ end: CGRect, rows: [CGRect], from: Int, to: Int) -> [CGPoint] {
        let a = CGPoint(x:start.midX,y:start.maxY)
        let b = CGPoint(x:end.midX,y:end.minY)
        guard to > from else { return [] }
        let exit = rows[from].maxY + 9
        let entry = rows[to].minY - 9
        if to == from + 1 {
            return [a, CGPoint(x:a.x,y:exit), CGPoint(x:b.x,y:exit), b]
        }
        let between = rows[(from+1)..<to]
        let lane = b.x >= a.x ? between.map(\.maxX).max()! + 7 : between.map(\.minX).min()! - 7
        return [a,CGPoint(x:a.x,y:exit),CGPoint(x:lane,y:exit),
                CGPoint(x:lane,y:entry),CGPoint(x:b.x,y:entry),b]
    }

    static func requirement(_ current: String?, _ fallback: String?) -> String? {
        [current,fallback].compactMap { $0?.trimmingCharacters(in:.whitespacesAndNewlines) }.first { !$0.isEmpty }
    }
}

struct TaskGraphScale {
    private let nodeWidth: CGFloat
    let fit: CGFloat
    let minimum: CGFloat

    init(viewport: CGFloat, columns: Int, statusWidth: CGFloat) {
        nodeWidth = max(142,statusWidth + 20)
        minimum = max(0.6,(statusWidth + 20) / nodeWidth)
        let count = CGFloat(max(1,columns))
        let available = viewport - 8 * (count + 1)
        fit = viewport > 0 ? min(1,max(minimum,available / (count * nodeWidth))) : 1
    }

    func clamp(_ value: CGFloat) -> CGFloat { min(2,max(minimum,value)) }
    // Reflow the title below 100% so zooming out never shrinks text or the tap target.
    func width(at zoom: CGFloat) -> CGFloat { nodeWidth * min(1,zoom) }
}

struct TaskDetailView: View {
    @Environment(\.dynamicTypeSize) private var size
    var store: AppStore
    let task: BoardTask
    var entry: ArtifactTarget?
    private let section: VoiceTaskSection
    @State private var openedEntry = false
    @State private var tab = 0
    @State private var snapshot: TaskSnapshot.Detail?
    @State private var meta: [String: JSONValue] = [:]
    @State private var files: [WorkspaceFile] = []
    @State private var filesFailed = false
    @State private var workbench: TaskWorkbench?
    @State private var failures: [String] = []
    @State private var selected: TaskNode?
    @State private var focusedNode: String?
    @ScaledMetric(relativeTo:.caption2) private var graphStatusWidth: CGFloat = 54
    @GestureState private var pinch: CGFloat = 1
    @State private var scale: CGFloat?
    @State private var diagramSize: CGSize = .zero
    @State private var panReset = 0
    @State private var viewport: CGFloat = 0
    @State private var refresh = 0
    @State private var trace = TaskTraceLoad()
    @State private var loading = true

    init(store: AppStore, task: BoardTask, entry: ArtifactTarget? = nil, section: VoiceTaskSection = .overview) {
        self.store = store
        self.task = task
        self.entry = entry
        self.section = section
        _tab = State(initialValue:section.tab)
    }

    @State private var hintID = 0
    @State private var hint: String?
    private var sourceRoom: String? { record?.source_room_id ?? meta["source_room_id"]?.string }
    private var collaborationRoom: String? {
        TaskRecord.collaborationRoom(record?.room_id ?? snapshot?.roomId ?? task.roomID, source:sourceRoom)
    }
    @State private var roomCheck = 0
    private func showPreparation() {
        if collaborationRoom != nil {
            roomCheck += 1
            return
        }
        let stage = TaskStage(status:displayStatus)
        if snapshot?.handoffFailed == true && stage == .pending {
            hint = "任务启动失败，请查看任务事件"
        } else if stage == .pending {
            hint = "协作房间尚未创建，请稍后重试"
        } else {
            hint = "暂无可用的协作会话"
        }
        hintID += 1
        if !loading { refresh += 1 }
    }

    private var revision: [String] {
        let records = store.taskIndex.filter { task.belongsToSameProject(as:$0) && $0.main_task_id == task.taskID }
        return [String(refresh),record?.status ?? task.status,record?.room_id ?? ""] + records.map { $0.task_id + "/" + ($0.status ?? "") }.sorted()
    }
    private var nodes: [TaskNode] { snapshot?.nodes ?? [] }
    private var displayStatus: String {
        let indexed = record?.status ?? task.status
        if ["completed","cancelled","blocked","revision"].contains(indexed) { return indexed }
        let status = snapshot?.status ?? indexed
        return TaskPersist.taskStatus(status,watch:snapshot == nil ? record?.persist : snapshot?.persist)
    }
    private var record: TaskRecord? { store.taskIndex.first { task.belongsToSameProject(as:$0) && $0.task_id == task.taskID } }

    private var title: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
        return layout {
            Text(snapshot?.title ?? task.title).font(.section).lineLimit(size.isAccessibilitySize ? nil : 2)
                .accessibilityAddTraits(.isHeader)
            if !size.isAccessibilitySize { Spacer() }
            let state = displayStatus
            let tint = TaskStage(status:state).color
            Status(value:state).foregroundStyle(tint)
                .padding(.horizontal,7).padding(.vertical,3).background(tint.opacity(0.09),in:Capsule())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tab != 0 && !size.isAccessibilitySize { title.padding(.horizontal,14).padding(.top,6) }
            TaskActions(store:store,room:collaborationRoom,name:task.title,task:task,main:record?.task_kind == "main",
                        tab:$tab,source:sourceRoom,
                        originEvent:snapshot?.originEventId,preparing:showPreparation)
                .padding(.horizontal,14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if tab != 0 && size.isAccessibilitySize { title }
                    if loading { ProgressView() }
                    if !loading, let entry, entry.nodeID != nil, snapshot != nil, entry.node(in:nodes) == nil {
                        ErrorBanner(text:"原执行节点已不在当前计划中。")
                    }
                    if !failures.isEmpty {
                        ForEach(failures, id: \.self) { ErrorBanner(text: $0) }
                        Button("重新加载") { refresh += 1 }.buttonStyle(ActionStyle(primary: false))
                    }
                    switch tab {
                    case 1: graph
                    case 2: events
                    default: overview
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }.background(tab == 0 ? Color.canvas : Color.surface).id(tab).refreshable { refresh += 1 }
        }.background(Color.surface).detailBar("任务详情")
        .overlay(alignment:.bottom) {
            if let hint {
                Text(hint).font(.copy).multilineTextAlignment(.center).foregroundStyle(Color.ink)
                    .padding(.horizontal,18).padding(.vertical,12)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).shadow(color:.black.opacity(0.09),radius:8,y:3)
                    .padding(20).allowsHitTesting(false)
                    .task(id:hintID) {
                        do { try await Task.sleep(for:.seconds(4)) } catch { return }
                        withAnimation { self.hint = nil }
                    }
            }
        }
        .task(id:roomCheck) {
            guard roomCheck > 0, let room = collaborationRoom, let session = store.session else { return }
            do {
                let joined = try await store.api.joinedRooms(session).contains(room)
                guard !Task.isCancelled, store.session?.id == session.id, collaborationRoom == room else { return }
                if joined && store.matrix.rooms[room] != nil {
                    store.openRoom(room,name:task.title)
                    return
                }
                hint = TaskRecord.roomAccessHint(joined:joined,invited:store.matrix.invites[room] != nil)
                if joined { store.syncRetry = UUID() }
            } catch {
                guard !Task.isCancelled, store.session?.id == session.id, collaborationRoom == room else { return }
                hint = "暂时无法确认房间权限，请检查连接后重试"
            }
            hintID += 1
        }
        .task(id:revision) { await load() }
        .task(id:trace.request) { if let request = trace.request { await loadTrace(request) } }
        .onChange(of:store.session?.id) { trace = TaskTraceLoad() }
        .onChange(of:task.id) { trace = TaskTraceLoad(); workbench = nil }
        .onChange(of:selected?.taskId) { _, id in if let id { focusedNode = id } }
        .sheet(item: $selected) { node in
            NodePage(store: store, task: task, node: node, nodes: nodes, root:meta, focused:$focusedNode)
        }
    }

    private var overviewCard: some View {
        let state = displayStatus
        let stage = TaskStage(status:state)
        let progress = nodes.isEmpty ? store.taskProgress[task.id] : TaskProgress(nodes:nodes)
        let detail = BoardDates.detail(meta,stage:stage)
        let dates = BoardDates(created:detail.created ?? TaskEvent.date(record?.created_at),
                               finished:detail.finished ?? TaskEvent.date(record?.completed_at ?? record?.cancelled_at))
        let admin = store.teams.first { team in
            guard let id = task.teamID, !id.isEmpty else { return false }
            return team.name == id || team.teamName == id
        }?.admin
        let people = TaskAccounts(admin: admin?.matrixUserId ?? admin?.name,
            requester: meta["task_origin"]?.object?["requester"]?.string ?? meta["requester"]?.string)
        let owner = snapshot?.assignedTo ?? task.assignee
        let group = task.projectID.isEmpty ? task.teamID ?? "" : task.projectTitle
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
        return VStack(alignment:.leading,spacing:12) {
            layout {
                if !group.isEmpty {
                    Label(group,systemImage:task.projectID.isEmpty ? "person.2" : "folder")
                        .font(.meta).foregroundStyle(Color.muted)
                }
                if !size.isAccessibilitySize { Spacer() }
                Status(value:state).foregroundStyle(stage.color)
                    .padding(.horizontal,8).padding(.vertical,4).background(stage.color.opacity(0.09),in:Capsule())
            }
            Text(snapshot?.title ?? task.title).font(.title3.weight(.semibold))
                .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
            Text(people.summary).font(.meta).foregroundStyle(Color.muted)
            layout {
                HStack(spacing:6) {
                    Text("负责 Agent").foregroundStyle(Color.muted)
                    Avatar(store:store,roomID:task.roomID,userID:owner,side:22)
                    Text(TaskAccounts.account(owner) ?? "未分配")
                }
                if let created = dates.created {
                    if !size.isAccessibilitySize { Spacer() }
                    Text("创建 " + created.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()))
                        .foregroundStyle(Color.muted)
                }
            }.font(.meta)
            if let p = progress, p.total > 0 {
                ProgressView(value:Double(p.completed),total:Double(p.total)).tint(Color.rgb(0x19B768))
            }
            layout {
                if let p = progress, p.total > 0 {
                    Text("子任务 · \(p.completed) / \(p.total)")
                    Text("\(Int((Double(p.completed)*100/Double(p.total)).rounded()))%").foregroundStyle(Color.muted)
                    if !size.isAccessibilitySize { Spacer() }
                }
                TimelineView(.animation(minimumInterval:1,paused:stage != .active)) { context in
                    if let elapsed = dates.elapsed(stage:stage,now:context.date) {
                        Text((stage == .active ? "已用 " : "耗时 ") + elapsed)
                    }
                }
            }.font(.copy).monospacedDigit()
            if let room = collaborationRoom { RoomTokenMeter(api:store.api,session:store.session,room:room).id(room) }
            if let step = progress?.step(parent:state) {
                Divider()
                if let node = nodes.first(where:{ $0.id == progress?.currentNodeID }) {
                    let current = TaskStage(status:node.status ?? "")
                    Button { selected = node } label: {
                        HStack {
                            Label(step,systemImage:current.boardSymbol).font(.copy)
                                .foregroundStyle(current.boardTint).multilineTextAlignment(.leading)
                            Spacer(minLength:4)
                            Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("task.currentStep")
                } else {
                    Label(step,systemImage:stage.boardSymbol).font(.copy).foregroundStyle(stage.boardTint)
                }
            }
        }.padding(5).panel()
    }

    private var taskDescription: some View {
        let owner = snapshot?.assignedTo ?? task.assignee
        let spec = snapshot?.spec ?? meta["spec"]?.string ?? ""
        return DisclosureGroup {
            VStack(alignment:.leading,spacing:6) {
                if !spec.isEmpty { Text(spec) }
                Text(owner).font(.meta).foregroundStyle(Color.muted)
                Text(task.taskID).font(.meta.monospaced()).foregroundStyle(Color.muted)
            }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
        } label: { Text(spec.isEmpty ? "任务信息" : "任务说明").font(.bar).frame(minHeight:44) }
            .panel()
    }

    private var overview: some View {
        let stage = TaskStage(status:displayStatus)
        let tags = snapshot?.workbenches ?? meta["workbenches"]?.strings ?? record?.workbenches
        let hints = [task.title, snapshot?.spec ?? "", snapshot?.title ?? ""] + nodes.compactMap(\.title)
        let choices = tags.map(TaskWorkbench.selected) ?? TaskWorkbench.discover(
            hints:hints,filenames:files.filter { !$0.sensitive }.map(\.name))
        let other = tags == nil && (meta["task_kind"]?.string ?? record?.task_kind) == "main"
            ? TaskWorkbench.allCases.filter { !choices.contains($0) } : []
        return VStack(alignment: .leading, spacing: 12) {
            overviewCard
            if !choices.isEmpty || !other.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text("任务工作台").font(.bar)
                    ScrollView(.horizontal, showsIndicators:false) {
                        HStack(spacing:8) {
                            ForEach(choices, id:\.self) { choice in
                                Button(choice.title) { workbench = workbench == choice ? nil : choice }
                                    .buttonStyle(ActionStyle(primary:workbench == choice))
                                    .accessibilityAddTraits(workbench == choice ? .isSelected : [])
                            }
                            if !other.isEmpty {
                                Menu {
                                    ForEach(other,id:\.self) { choice in
                                        Button(choice.title) { workbench = choice }
                                    }
                                    if let workbench, other.contains(workbench) {
                                        Button("收起工作台") { self.workbench = nil }
                                    }
                                } label: {
                                    Label(workbench.flatMap { other.contains($0) ? $0.title : nil } ?? "更多工作台",
                                          systemImage:"ellipsis.circle").frame(minHeight:44)
                                }
                            }
                        }
                    }
                    if let workbench, choices.contains(workbench) || other.contains(workbench) {
                        let matches = files.filter(workbench.accepts)
                        if matches.isEmpty {
                            Text(loading ? "正在读取交付文件…" : filesFailed ? "交付文件读取失败" : "暂无相关交付文件").font(.meta).foregroundStyle(Color.muted)
                        } else {
                            fileRows(matches)
                        }
                        if let room = collaborationRoom, !store.readOnly.contains(room),
                           store.matrix.rooms[room] != nil, store.allowsRoom(room) {
                            Button("在协作会话中反馈") { store.openRoom(room,name:task.title) }
                                .buttonStyle(ActionStyle(primary:false))
                        }
                    }
                }.padding(4).panel()
            }
            #if os(iOS)
            if (meta["task_kind"]?.string ?? record?.task_kind) == "main", snapshot != nil,
               stage != .completed, stage != .cancelled, displayStatus != "revision" {
                PersistControls(store:store, task:task, snapshot:$snapshot).id(task.id)
            }
            #endif
            if stage != .blocked { taskDescription }
            if let dependencies = record?.depends_on, !dependencies.isEmpty {
                let names = dependencies.map { id in
                    store.taskIndex.first { $0.task_id == id && task.belongsToSameProject(as:$0) }?.title ?? id
                }
                LabeledContent("前置依赖",value:names.joined(separator:"、"))
            }
            if let result = snapshot?.resultStatus ?? meta["result_status"]?.string {
                let labels = ["SUCCESS":"成功","SUCCESS_WITH_NOTES":"成功（附注）","REVISION_NEEDED":"需修订","BLOCKED":"阻塞"]
                LabeledContent("执行结果",value:labels[result] ?? result)
            }
            if let summary = [meta["result_summary"]?.string,snapshot?.summary,meta["summary"]?.string,task.summary]
                .compactMap({ $0 }).first(where:{ !$0.isEmpty }) {
                VStack(alignment:.leading,spacing:8) {
                    Text(stage == .blocked ? "受阻原因" : "任务结果").font(.bar)
                    MarkdownContent(source:summary).textSelection(.enabled)
                }.padding(4).panel()
            }
            if stage == .blocked { taskDescription }
            if !files.isEmpty {
                VStack(alignment:.leading,spacing:6) {
                    Text("交付文件").font(.bar)
                    fileRows(files)
                }.padding(4).panel()
            }
            if !nodes.isEmpty { nodeList(TaskNode.layers(nodes),title:"子任务").padding(4).panel() }
            if snapshot?.handoffFailed == true && stage == .pending {
                ErrorBanner(text:"任务启动失败，请查看任务事件。")
            }
        }
    }

    @ViewBuilder private func fileRows(_ rows: [WorkspaceFile]) -> some View {
        if rows.isEmpty && !loading { Text("暂无产物").foregroundStyle(Color.muted) }
        let origins = ArtifactOrigins(nodes:snapshot?.nodes ?? [])
        ForEach(rows) { file in FileRow(store:store,file:file,origin:origins.title(file)) }
    }

    private func nodeList(_ layers:[[TaskNode]], title:String) -> some View {
        let order = TaskStepOrder(layers:layers)
        return VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(title).font(.bar).accessibilityAddTraits(.isHeader)
                Spacer()
                if order.hasParallel { Text("同号可并行").font(.meta).foregroundStyle(Color.muted) }
            }.padding(.bottom,6)
            ForEach(order.rows) { row in
                let node = row.node
                Button { selected = node } label: {
                    HStack(spacing:8) {
                        Text(String(format:"%02d",row.number)).font(.meta.monospacedDigit().weight(.medium))
                            .foregroundStyle(Color.muted).accessibilityLabel("第 \(row.number) 项")
                        VStack(alignment:.leading,spacing:4) {
                            Text(node.title ?? node.id).font(.copy.weight(.medium)).multilineTextAlignment(.leading)
                            if let person = node.assignedTo, !person.isEmpty {
                                Text(person.components(separatedBy:":").first ?? person).font(.meta).foregroundStyle(Color.muted)
                            }
                        }.padding(.vertical,9)
                        Spacer(minLength:0)
                        Status(value:node.status ?? "").foregroundStyle(TaskStage(status:node.status ?? "").color)
                        Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if row.id != order.rows.last?.id { Color.line.frame(height:0.5) }
            }
        }
    }

    @ViewBuilder private var graph: some View {
        if nodes.isEmpty { Text("暂无依赖信息") }
        else {
            let layers = TaskNode.layers(nodes)
            let limits = TaskGraphScale(viewport:viewport,columns:layers.map(\.count).max() ?? 1,statusWidth:graphStatusWidth)
            let zoom = limits.clamp((scale ?? limits.fit) * pinch)
            let magnification = max(1,zoom)
            GraphToolbar(zoom:zoom,minimum:limits.minimum,
                         fit:{ scale = nil; panReset += 1 },
                         adjust:{ scale = limits.clamp(zoom + $0) })
            let canvasHeight = min(438,max(180,diagramSize.height))
            ScrollView([.horizontal,.vertical]) {
                VStack(spacing: 24) {
                    ForEach(layers.indices, id: \.self) { i in
                        HStack(alignment: .center, spacing: 8) {
                            ForEach(layers[i]) { node in
                                Button { selected = node } label: {
                                    graphCard(node,width:limits.width(at:zoom),selected:node.taskId == focusedNode)
                                    .anchorPreference(key:NodeAnchors.self,value:.bounds) { [node.taskId:$0] }
                                    .frame(minHeight:44)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .accessibilityAddTraits(node.taskId == focusedNode ? .isSelected : [])
                            }
                        }
                    }
                }.padding(.horizontal,10).padding(.vertical,16).backgroundPreferenceValue(NodeAnchors.self) { anchors in
                    GeometryReader { proxy in
                        Path { path in
                            let rows = layers.map { layer in
                                layer.compactMap { anchors[$0.taskId].map { proxy[$0] } }.reduce(CGRect.null) { $0.union($1) }
                            }
                            let levels = Dictionary(layers.enumerated().flatMap { i, layer in
                                layer.map { ($0.taskId,i) }
                            }, uniquingKeysWith: { first,_ in first })
                            for node in nodes {
                                guard let anchor = anchors[node.taskId], let to = levels[node.taskId] else { continue }
                                for parent in node.dependsOn ?? [] {
                                    guard let source = anchors[parent], let from = levels[parent] else { continue }
                                    path.addLines(TaskDiagram.route(proxy[source],proxy[anchor],rows:rows,from:from,to:to))
                                }
                            }
                        }.stroke(Color.muted.opacity(0.65),style:StrokeStyle(lineWidth:1.2,lineCap:.round,lineJoin:.round))
                    }
                }
                .fixedSize()
                .onGeometryChange(for:CGSize.self) { $0.size } action: { diagramSize = $0 }
                .scaleEffect(magnification,anchor:.topLeading)
                .frame(width:zoom > 1 ? diagramSize.width * magnification : nil,
                       height:zoom > 1 ? diagramSize.height * magnification : nil,alignment:.topLeading)
                .frame(minWidth:viewport,minHeight:canvasHeight)

            }
            .defaultScrollAnchor(.top)
            .id(viewport == 0 ? -1 : panReset)
            .frame(height:canvasHeight)
            .background(Color.canvas,in:RoundedRectangle(cornerRadius:12))
            .clipShape(RoundedRectangle(cornerRadius:12))
            .onGeometryChange(for:CGFloat.self) { $0.size.width } action: { viewport = $0 }
            .accessibilityIdentifier("task.topology")
            .accessibilityHint("单指拖动平移，双指捏合缩放")
            .highPriorityGesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in scale = limits.clamp((scale ?? limits.fit) * value.magnification) })
            nodeList(layers,title:"节点列表")
        }
    }

    private func graphCard(_ node:TaskNode,width:CGFloat,selected:Bool) -> some View {
        let status = node.status ?? ""
        let stage = TaskStage(status:status)
        let owner = node.assignedTo ?? ""
        let agent = store.allAssistants.first { !owner.isEmpty && ($0.matrixUserID == owner || $0.name == owner) }
        let name = agent?.name ?? String(owner.split(separator:":",maxSplits:1).first ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"@"))
        let label = TaskStage.label(status)
        return VStack(alignment:.leading,spacing:5) {
            Text(node.title ?? node.id).font(.copy.weight(.semibold))
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:4) {
                if !name.isEmpty && width >= 115 {
                    Avatar(store:store,roomID:task.roomID,userID:agent?.matrixUserID ?? owner,side:16,assignedAgent:name)
                }
                Text(name.isEmpty ? "待分配" : name).fixedSize(horizontal:false,vertical:true)
            }.font(.meta).foregroundStyle(Color.muted)
            HStack(spacing:4) {
                Circle().fill(stage.color).frame(width:5,height:5)
                Text(label).font(.meta).foregroundStyle(stage.color)
            }
        }.padding(.horizontal,10).padding(.vertical,8).frame(minHeight:54)
            .frame(width:width,alignment:.leading)
            .background(Color.surface,in:RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(stage.color.opacity(selected ? 1 : 0.26),lineWidth:selected ? 1.5 : 0.7) }
            .clipShape(RoundedRectangle(cornerRadius:10))
            .shadow(color:.black.opacity(0.08),radius:2,y:1)
            .accessibilityLabel(node.title ?? node.id)
            .accessibilityValue([label,name].filter { !$0.isEmpty }.joined(separator:"，"))
    }

    @ViewBuilder private var events: some View {
        TaskTraceSection(state:$trace)
        Divider()
        if !loading {
            TaskEventList(store:store,task:task,root:meta,nodes:nodes,selected:$selected,
                          attempts:TaskAttempt.history(root:meta,current:Set(nodes.map(\.taskId))))
        }
    }

    private func loadTrace(_ request: UUID) async {
        guard let s = store.session else { return }
        do {
            let main = (meta["task_kind"]?.string ?? record?.task_kind) == "main"
            let data = try await store.api.taskTraces(s,task:task,main:main)
            guard !Task.isCancelled, s.id == store.session?.id else { return }
            let report = try TaskTraceReport(data,taskID:task.taskID,teamID:task.teamID,projectID:task.projectID)
            trace.finish(.success(report),for:request)
        } catch {
            guard !Task.isCancelled, s.id == store.session?.id else { return }
            trace.finish(.failure(error),for:request)
        }
    }

    private func load() async {
        guard let s = store.session else { return }
        loading = true; failures = []; filesFailed = false
        defer { if !Task.isCancelled { loading = false } }
        do {
            let value = try await store.api.detail(TaskSnapshot.self, s, task: task).task
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            guard value.matches(task) else { throw APIError.invalidResponse }
            snapshot = value
            if !openedEntry, case .subtask(let name) = section {
                openedEntry = true
                let matches = VoiceNavigationAction.matches(name,in:nodes) { [$0.title ?? "",$0.taskId,$0.id] }
                if matches.count == 1 { selected = matches.first }
                else { failures.append(matches.isEmpty ? "未找到子任务，请在拓扑中查看。" : "有多个匹配的子任务，请在拓扑中选择。") }
            }
            if !openedEntry, let entry, let node = entry.node(in:nodes) {
                openedEntry = true
                tab = 1
                selected = node
            }
        } catch { if !Task.isCancelled { failures.append("概要 · " + error.localizedDescription) } }
        guard !Task.isCancelled else { return }
        do { meta = try await store.api.taskMetadata(s,task:task) }
        catch { if !Task.isCancelled { failures.append("事件 · " + error.localizedDescription) } }
        guard !Task.isCancelled else { return }
        var artifacts = snapshot?.artifacts ?? []
        do { artifacts += try await store.api.detail(ArtifactList.self, s, task: task, part: "files").files ?? [] }
        catch { filesFailed = true; failures.append("产物 · " + error.localizedDescription) }
        files = task.outputFiles(artifacts,resultPath:meta["result_path"]?.string)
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
    let root: [String:JSONValue]
    @Binding var focused: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            page(nodes.first { $0.taskId == node.taskId } ?? node).navigationDestination(for:String.self) { id in
                if let target = nodes.first(where:{ $0.taskId == id }) { page(target) }
            }
        }.font(.copy)
    }

    private func page(_ item: TaskNode) -> some View {
        NodeDetails(store:store,task:task,node:item,nodes:nodes,root:root,focused:$focused,scope:item.taskId)
            .detailBar("节点详情").toolbar { Button("完成") { dismiss() } }
    }
}

private struct NodeDetails: View {
    let store: AppStore
    let task: BoardTask
    let node: TaskNode
    let nodes: [TaskNode]
    let root: [String:JSONValue]
    @Binding var focused: String?
    @State var scope: String?
    @State private var tab = 0
    @State private var catalog = NodeOutputCatalog()

    var body: some View {
        let current = nodes.first { $0.taskId == scope } ?? node
        VStack(spacing:0) {
            Tabs(labels:["子任务概要","节点产物"],selected:$tab).padding(.horizontal,14)
            if tab == 0 {
                NodeSummary(store:store,task:task,node:current,nodes:nodes,
                            attempts:TaskAttempt.history(root:root,current:[current.taskId]))
                    .id(current.taskId)
            } else {
                NodeOutputs(store:store,task:task,nodes:nodes,scope:$scope,catalog:$catalog)
            }
        }.onAppear { focused = current.taskId }
        .onChange(of:current.taskId) { _,id in focused = id }
    }
}

private struct NodeSummary: View {
    let store: AppStore
    let task: BoardTask
    let node: TaskNode
    let nodes: [TaskNode]
    let attempts: [TaskAttempt]
    @Environment(\.dynamicTypeSize) private var size
    @State private var requirement: String?
    @State private var summary: String?
    @State private var summaryError: String?
    @State private var loading = true
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:8) {
                Text(node.title ?? node.id).font(.bar)
                let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
                line {
                    Status(value:node.status ?? "")
                    Text(node.assignedTo ?? "未分配").foregroundStyle(Color.muted)
                }
                Divider().padding(.vertical,4)
                Text("任务要求").font(.bar)
                if let spec = TaskDiagram.requirement(requirement,node.spec) {
                    MarkdownContent(source:spec).textSelection(.enabled)
                } else if !loading && summaryError == nil {
                    Text("暂未填写节点说明").font(.copy).foregroundStyle(Color.muted)
                }
                if let summary, !summary.isEmpty {
                    if TaskStage(status:node.status ?? "") == .blocked || node.status == "revision" {
                        Text(node.status == "revision" ? "修订说明" : "执行说明").font(.bar)
                        MarkdownContent(source:summary).textSelection(.enabled)
                    } else {
                        DisclosureGroup { MarkdownContent(source:summary).textSelection(.enabled) } label: { Text("执行结果").frame(minHeight:44) }
                    }
                }
                if let summaryError {
                    ErrorBanner(text:"节点详情 · " + summaryError)
                    Button("重试") { retry += 1 }.buttonStyle(ActionStyle(primary:false))
                }
                PriorAttempts(store:store,task:task,attempts:attempts,history:[:])
                dependencies("上游",ids:node.dependsOn ?? [])
                dependencies("下游",ids:nodes.filter { $0.dependsOn?.contains(node.taskId) == true }.map(\.taskId))
                if loading { ProgressView().controlSize(.small) }
                Text("节点编号 · " + node.taskId).font(.meta.monospaced()).foregroundStyle(Color.muted).textSelection(.enabled)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
        }.task(id:[node.taskId,node.status ?? "",String(retry)]) {
            guard let s = store.session else { return }
            loading = true; summaryError = nil; requirement = nil; summary = nil
            defer { if !Task.isCancelled { loading = false } }
            do {
                let meta = try await store.api.taskMetadata(s,task:task,node:node.taskId)
                guard !Task.isCancelled, s.id == store.session?.id else { return }
                requirement = meta["spec"]?.string
                summary = meta["summary"]?.string
            } catch { if !Task.isCancelled { summaryError = connectionMessage(error) } }
        }
    }

    @ViewBuilder private func dependencies(_ label: String, ids: [String]) -> some View {
        if ids.isEmpty { Text(label + " · 无").font(.meta).foregroundStyle(Color.muted) }
        else {
            Text(label).font(.bar)
            ForEach(ids,id:\.self) { id in
                if let item = nodes.first(where:{ $0.taskId == id }) {
                    NavigationLink(value:id) {
                        HStack {
                            Text(item.title ?? item.id).multilineTextAlignment(.leading)
                            Spacer()
                            Status(value:item.status ?? "")
                            Image(systemName:"chevron.right").font(.meta)
                        }.frame(minHeight:44)
                    }.buttonStyle(.plain)
                } else { Text(id).font(.meta) }
            }
        }
    }
}

extension TaskStage {
    var color: Color {
        switch self {
        case .pending, .cancelled, .unknown: return .muted
        case .active: return .running
        case .review, .paused: return .waiting
        case .completed: return .success
        case .blocked: return .danger
        }
    }
}
