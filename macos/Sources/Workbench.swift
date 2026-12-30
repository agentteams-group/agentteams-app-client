import SwiftUI
import ATCore

enum WorkPage: String, CaseIterable {
    case tasks = "任务", outputs = "产物", files = "文件"
}

struct WorkSelection {
    var page = WorkPage.tasks
    var task: String?
    var boardTop: String?
    var project = ""
    var query = ""
    var stageFilter: BoardStage?
    var ownerFilter: String?
    var oldestFirst = false
    var archive = false
    var archiveScope = ArchiveScope.all
    var tab = "概要"
    var files = FileLocation()
    var outputs = FileLocation()
    var graphNode: String?
    var graphTab = "节点概要"
    var graphZoom: Double?

    mutating func select(_ item: WorkItemRecord) {
        if task != item.id { graphNode = nil; graphZoom = nil; graphTab = "节点概要" }
        task = item.id
        tab = "概要"
    }

    mutating func filterProject(_ next: String) {
        project = next
        boardTop = nil
    }

    func boardItems(_ records:[WorkItemRecord]) -> [WorkItemRecord] {
        let scoped = records.filter { project.isEmpty || $0.group == project }
        if stageFilter != nil || ownerFilter != nil {
            return sorted(scoped.filter { item in
                (stageFilter == nil || BoardStage(item) == stageFilter) &&
                (ownerFilter == nil || item.owner == ownerFilter) && item.matches(query)
            })
        }
        func sorted(_ items:[WorkItemRecord]) -> [WorkItemRecord] {
            items.sorted {
                let a = TaskEvent.date($0.raw["created_at"]), b = TaskEvent.date($1.raw["created_at"])
                if let a,let b,a != b { return oldestFirst ? a < b : a > b }
                if (a == nil) != (b == nil) { return a != nil }
                return $0.title < $1.title
            }
        }
        if archive { return sorted(scoped.filter { $0.matches(query) }) }
        let index = Dictionary(scoped.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        func parent(_ item:WorkItemRecord) -> WorkItemRecord? {
            item.parent == item.key ? nil : index[item.group + "/" + item.parent]
        }
        let roots = scoped.filter { parent($0) == nil }
        if query.isEmpty { return sorted(roots) }
        let matches = Set(scoped.filter { $0.matches(query) }.compactMap { item -> String? in
            var current = item
            var seen:Set<String> = [item.id]
            while let next = parent(current) {
                guard seen.insert(next.id).inserted else { return nil }
                current = next
            }
            return current.id
        })
        return sorted(roots.filter { matches.contains($0.id) })
    }
}

enum BoardStage: String {
    case paused = "已暂停"
    case pending = "待办", assigned = "已派发", active = "进行中", review = "待验收", completed = "已完成"
    case blocked = "阻塞", revision = "需修订", failed = "失败", cancelled = "已取消", unknown = "未知"

    init(_ item:WorkItemRecord) {
        switch item.status {
        case "assigned","delegated","acknowledged": self = .assigned
        default:
            switch item.stage {
            case "待开始": self = .pending
            case "受阻": self = .blocked
            default: self = Self(rawValue:item.stage) ?? .unknown
            }
        }
    }

    var color: Color {
        switch self {
        case .assigned,.review: return Color(rgb:0x527da5)
        case .active,.paused: return Color(rgb:0xcb9300)
        case .completed: return Color(rgb:0x00966a)
        case .blocked: return Color(rgb:0x8b5535)
        case .revision: return Color(rgb:0x94689b)
        case .failed: return Color(rgb:0xca3d48)
        default: return Color(rgb:0x767d84)
        }
    }
}

struct TaskNavigationButton: View {
    let store: Workspace
    var body: some View {
        let label = store.taskNavigationExpanded ? "收起导航" : "展开导航"
        Button { store.taskNavigationExpanded.toggle() } label: { Image(systemName:"sidebar.left") }
            .buttonStyle(.plain).help(label).accessibilityLabel(Text(label))
    }
}

private struct ArchivedTaskHistory: View {
    let store: Workspace
    @State private var rows: [TaskRecord] = []
    @State private var failed = false

    var body: some View {
        let filtered = rows.filter { row in
            store.work.query.isEmpty || (row.title ?? row.task_id).localizedCaseInsensitiveContains(store.work.query)
        }
        VStack(spacing:0) {
            if failed { Text("无法读取历史任务") }
            if !filtered.isEmpty {
                DisclosureGroup("历史任务（只读） · " + String(filtered.count)) {
                    ScrollView {
                        LazyVStack(alignment:.leading) {
                            ForEach(filtered.indices,id:\.self) { i in
                                let row = filtered[i]
                                Text(row.title ?? row.task_id)
                                Text((row.team_id ?? "") + " · 原状态 " + (row.legacy_status ?? "未知")).font(.caption)
                            }
                        }
                    }.frame(maxHeight:180)
                }.padding(.horizontal,20)
            }
        }.task(id:store.session?.id) {
            rows = []
            failed = false
            guard let session = store.session else { return }
            do {
                let items = try await store.api.taskHistory(session)
                guard !Task.isCancelled, store.session?.id == session.id else { return }
                rows = items
            } catch {
                if !Task.isCancelled, store.session?.id == session.id { failed = true }
            }
        }
    }
}

struct Workbench: View {
    @Bindable var store: Workspace
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:22) {
                if store.focusedTask != nil { TaskNavigationButton(store:store) }
                ReturnButton(store:store)
                ForEach(WorkPage.allCases,id:\.self) { page in
                    Button(page.rawValue) {
                        if page == .tasks && store.work.page == .tasks { store.showTaskBoard() }
                        store.work.page = page
                    }
                        .font(.system(size:15,weight:.medium)).buttonStyle(.plain)
                        .foregroundStyle(store.work.page == page ? .primary : .secondary)
                        .frame(height:55).overlay(alignment:.bottom) {
                            if store.work.page == page { Color.tabIndicator.frame(height:2) }
                        }
                }
                Spacer()
                Button("刷新",systemImage:"arrow.clockwise") {
                    if let s = store.session { Task { await store.refresh(s) } }
                    refresh = UUID()
                }.buttonStyle(.plain)
            }.padding(.horizontal,22)
            Divider()
            if store.changingTask || store.taskNotice != nil {
                HStack {
                    if store.changingTask { ProgressView().controlSize(.small) }
                    Text(store.taskNotice ?? "正在确认服务端结果…").font(.callout)
                    Spacer()
                    if !store.changingTask {
                        Button("关闭提示",systemImage:"xmark") { store.taskNotice = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }.padding(.horizontal,20).padding(.vertical,9).background(Color.canvas)
            }
            switch store.work.page {
            case .tasks: tasks
            case .outputs: Library(store:store,outputs:true).id(refresh)
            case .files: Library(store:store,outputs:false).id(refresh)
            }
        }
    }
    @State private var refresh = UUID()

    @ViewBuilder var tasks: some View {
        if let task = store.records.first(where:{ $0.id == store.work.task }) {
            VStack(alignment:.leading,spacing:0) {
                Button("返回看板",systemImage:"chevron.left") { store.showTaskBoard() }
                    .buttonStyle(.plain).padding([.horizontal,.top],16)
                TaskPanel(store:store,item:task).id(task.id + refresh.uuidString)
            }
        } else {
            board
        }
    }

    var board: some View {
        let records = store.records
        let projects = Set(records.map(\.group))
        let archives = Set(store.archived.map { $0.text("room_id") })
        let scoped = store.archived.filter { store.work.archiveScope.matches($0,user:store.user) }
        let visible = Set(scoped.map { $0.text("room_id") })
        let candidates = records.filter {
            store.work.archive ? visible.contains($0.room) : !archives.contains($0.room)
        }
        let matching = store.work.boardItems(candidates)
        let grouped = Dictionary(grouping:matching,by:BoardStage.init)
        let unlisted = scoped.filter { row in
            let id = row.text("room_id")
            return store.work.archive && store.work.project.isEmpty && !id.isEmpty && !records.contains { $0.room == id } &&
                (store.work.query.isEmpty || row.text("name").localizedCaseInsensitiveContains(store.work.query))
        }
        return VStack(spacing:0) {
            boardFilters(records)
            if store.work.archive && store.work.archiveScope == .all && store.work.project.isEmpty {
                ArchivedTaskHistory(store:store).id(refresh)
            }
            if matching.isEmpty && unlisted.isEmpty {
                ContentUnavailableView(store.work.query.isEmpty ? "暂无任务" : "未找到匹配任务",systemImage:"briefcase")
            } else {
                GeometryReader { area in
                    let columns = area.size.width >= 1040 ? 5 : area.size.width >= 680 ? 3 : 2
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment:.leading,spacing:18) {
                                if !matching.isEmpty {
                                    boardGroup("任务流程",stages:[.pending,.assigned,.active,.review,.completed],columns:columns,items:grouped)
                                    let other: [BoardStage] = grouped[.unknown] == nil ? [] : [.unknown]
                                    boardGroup("需要关注",stages:[.paused,.blocked,.revision,.failed] + other,columns:min(3,columns),items:grouped)
                                    if grouped[.cancelled] != nil {
                                        boardGroup("已取消",stages:[.cancelled],columns:columns,items:grouped)
                                    }
                                }
                                ForEach(unlisted.indices,id:\.self) { index in
                                    let entry = unlisted[index]
                                    let id = entry.text("room_id")
                                    let name = entry.text("name").isEmpty ? "归档房间" : entry.text("name")
                                    let flags = entry.merging(["archived":.bool(true),"is_task_room":.bool(true)]) { old,_ in old }
                                    HStack {
                                        Button(name) { Task { await store.openHistory(id) } }.buttonStyle(.plain).help(id)
                                        Spacer()
                                        if flags["can_archive"] == .bool(true) || flags["can_delete"] == .bool(true) {
                                            TaskActions(store:store,room:id,title:name,permissions:flags).id(id)
                                        }
                                    }.padding(8)
                                }
                            }.padding(.horizontal,16).padding(.bottom,16)
                        }
                        .defaultScrollAnchor(.top)
                        .onAppear {
                            if let item = matching.first(where:{ $0.id == store.work.boardTop }) {
                                scroll.scrollTo(BoardStage(item),anchor:.top)
                            }
                        }
                    }
                }
            }
        }.onChange(of:projects,initial:true) { _,ids in
            if store.taskIndexComplete,!store.work.project.isEmpty,!ids.contains(store.work.project) {
                store.work.filterProject("")
            }
        }
    }

    private func boardFilters(_ records:[WorkItemRecord]) -> some View {
        HStack(spacing:10) {
            Label("任务",systemImage:"rectangle.split.3x1").font(.headline).fixedSize()
            Spacer(minLength:0)
            if let label = store.work.stageFilter?.rawValue ?? store.work.ownerFilter {
                Button {
                    store.work.stageFilter = nil
                    store.work.ownerFilter = nil
                } label: { Label(label,systemImage:"xmark.circle") }.help("清除筛选")
            }
            TextField("搜索任务、负责人或 Run ID",text:$store.work.query)
                .textFieldStyle(.roundedBorder).frame(minWidth:140,maxWidth:320)
                .accessibilityLabel("搜索任务")
            Button("按创建时间排序",systemImage:"arrow.up.arrow.down") {
                store.work.oldestFirst.toggle()
                store.work.boardTop = nil
            }.labelStyle(.iconOnly).help(store.work.oldestFirst ? "时间 旧→新" : "时间 新→旧")
            Toggle("归档",isOn:$store.work.archive).toggleStyle(.button)
            if store.work.archive {
                Picker("归档范围",selection:$store.work.archiveScope) {
                    ForEach(ArchiveScope.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().accessibilityLabel("归档范围")
            }
        }.controlSize(.small).padding(16)
    }

    private func boardGroup(_ title:String,stages:[BoardStage],columns:Int,items:[BoardStage:[WorkItemRecord]]) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.subheadline).foregroundStyle(Color.muted).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:columns),alignment:.leading,spacing:10) {
                ForEach(stages,id:\.self) { stage in
                    boardColumn(stage,items:items[stage] ?? []).id(stage)
                }
            }
        }
    }

    private func boardColumn(_ stage:BoardStage,items:[WorkItemRecord]) -> some View {
        VStack(spacing:0) {
            HStack(spacing:7) {
                Circle().fill(stage.color).frame(width:8,height:8).accessibilityHidden(true)
                Text(stage.rawValue).fontWeight(.semibold)
                Spacer()
                Text("\(items.count)").monospacedDigit().foregroundStyle(Color.muted)
            }.font(.subheadline).padding(10).background(Color.surface)
                .accessibilityElement(children:.combine)
            Divider()
            if items.isEmpty {
                Text("暂无任务").font(.caption).foregroundStyle(Color.muted).padding(.top,14)
                Spacer(minLength:0)
            } else {
                ScrollView {
                    LazyVStack(spacing:8) {
                        ForEach(items) { item in boardCard(item).id(item.id) }
                    }.scrollTargetLayout().padding(8)
                }.defaultScrollAnchor(.top)
                    .scrollPosition(id:Binding(get:{
                        items.contains(where:{ $0.id == store.work.boardTop }) ? store.work.boardTop : nil
                    },set:{ _ in }),anchor:.top)
            }
        }.frame(height:288)
            .background(Color.canvas.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius:10))
            .overlay { RoundedRectangle(cornerRadius:10).strokeBorder(Color.chosen) }
    }

    private func boardCard(_ item:WorkItemRecord) -> some View {
        let progress = AssignmentProgress(task:item,records:store.records,complete:store.taskIndexComplete)
        let owner = store.matrix.rooms[item.room]?.members[item.owner] ?? item.owner
        let name = owner.hasPrefix("@") ? String(owner.dropFirst().prefix { $0 != ":" }) : owner
        return Button {
            store.work.boardTop = item.id
            store.openTask(item)
        } label: {
            VStack(alignment:.leading,spacing:6) {
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Text(item.title).font(.system(size:13,weight:.medium)).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength:0)
                    if item.projectSummary { Text("项目").font(.caption).foregroundStyle(Color.muted) }
                }
                if let total = progress.total {
                    ProgressView("子任务 \(progress.done)/\(total) 已完成",value:Double(progress.done),total:Double(total))
                        .tint(Color.running).font(.caption).controlSize(.small)
                }
                if progress.awaitingReview { Text("等待验收").font(.caption).foregroundStyle(Color.pendingTool) }
                VStack(alignment:.leading,spacing:3) {
                    if item.key != item.title { Text(item.key).monospaced().lineLimit(1).truncationMode(.middle) }
                    let ownerLine = [name,item.team].filter { !$0.isEmpty }.joined(separator:" · ")
                    if !ownerLine.isEmpty { Text(ownerLine).lineLimit(1) }
                    if let date = TaskEvent.date(item.raw["created_at"]) { Text(date,style:.relative) }
                }.font(.caption).foregroundStyle(Color.muted)
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.surface,in:RoundedRectangle(cornerRadius:8))
                .overlay { RoundedRectangle(cornerRadius:8).strokeBorder(Color.chosen) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(item.title).accessibilityValue(BoardStage(item).rawValue)
    }
}

struct TaskPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reducePersistMotion
    @Bindable var store: Workspace
    let item: WorkItemRecord
    @State private var detail: Object = [:]
    @State private var meta: Object = [:]
    @State private var permissions: Object = [:]
    @State private var files: [WorkFile] = []
    @State private var trace: Object?
    @State private var traceError: String?
    @State private var errors: [String] = []
    @State private var traceOpen = false
    var related: [WorkItemRecord] { store.records.filter { item.related($0) } }
    var archived: Bool { permissions["archived"] == .bool(true) || store.isArchived(item.room) }
    var targets: [WorkItemRecord] {
        guard !archived else { return [] }
        if item.projectSummary {
            return related.filter { $0.workflowNode && !store.isArchived($0.room)
                && $0.canCancel($0.raw,level:store.profile?.permissionLevel,teams:store.teams) }
        }
        return item.canCancel(detail,level:store.profile?.permissionLevel,teams:store.teams) ? [item] : []
    }
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(item.title).font(.system(size:19,weight:.medium)).lineLimit(2)
                Spacer()
                let stage = BoardStage(item)
                Text(stage.rawValue).font(.system(size:13)).foregroundStyle(stage.color)
            }
            if !archived {
                HStack {
                    ForEach(TaskWorkspaceKind.allCases,id:\.self) { kind in
                        if let context = TaskWorkspaceContext(item,detail:detail,kind:kind,files:files) {
                            Button { store.openWorkspace(context) } label: {
                                Label(kind.title,systemImage:kind.symbol)
                            }
                        }
                    }
                    let other = TaskWorkspaceKind.allCases.compactMap { kind in
                        TaskWorkspaceContext(item,detail:detail,kind:kind,files:files,manual:true)
                    }
                    if !other.isEmpty {
                        Menu("更多工作台") {
                            ForEach(other,id:\.kind) { context in
                                Button(context.kind.title) { store.openWorkspace(context) }
                            }
                        }.fixedSize()
                    }
                }
            }
            ViewThatFits(in:.horizontal) {
                HStack {
                    detailTabs
                    Spacer(minLength:4)
                    detailActions
                }
                VStack(alignment:.trailing,spacing:4) {
                    detailTabs.frame(maxWidth:.infinity,alignment:.leading)
                    detailActions
                }
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(errors,id:\.self) { Text($0).foregroundStyle(Color.danger).font(.caption) }
                    if !errors.isEmpty { Button("重试") { Task { await load() } } }
                    switch store.work.tab {
                    case "拓扑": DependencyMap(store:store,graph:TaskGraph(item,records:related),item:item)
                    case "事件":
                        events
                        if !item.projectSummary {
                            DisclosureGroup("Trace",isExpanded:$traceOpen) {
                                if traceOpen { traces.padding(.vertical,8) }
                            }
                        }
                    default: overview
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
        .task(id:[item.status,item.room,String(store.isArchived(item.room))]) { await load() }
    }

    private var detailTabs: some View {
        Picker("详情",selection:$store.work.tab) {
            ForEach(["概要","拓扑","事件"],id:\.self) { Text($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var detailActions: some View {
        let taskRoom = item.room.isEmpty ? WorkItemRecord.roomID(detail.text("roomId")) : item.room
        let origin = meta["task_origin"]?.object
        let source = [item.sourceRoom,meta.text("source_room_id"),origin?.text("room_id") ?? ""]
            .first { !$0.isEmpty }.map(WorkItemRecord.roomID) ?? ""
        let event = detail["originEventId"]?.string ?? (WorkItemRecord.roomID(origin?.text("room_id") ?? "") == source
            ? origin?.text("event_id") ?? "" : "")
        return HStack {
            if !archived, !taskRoom.isEmpty {
                Button {
                    if store.conversations.contains(where:{ $0.id == taskRoom }) {
                        store.openRoom(taskRoom)
                    } else {
                        store.error = TaskRecord.roomAccessHint(joined: store.matrix.rooms[taskRoom] != nil,
                                                                invited: store.matrix.invites[taskRoom] != nil)
                    }
                } label: {
                    Image(systemName:"text.bubble").frame(width:22,height:24)
                }.help("进入任务房间").accessibilityLabel("进入任务房间")
            }
            if store.conversations.contains(where:{ $0.id == source }) {
                let label = event.hasPrefix("$") ? "进入来源会话并定位来源消息" : "进入来源会话"
                Button {
                    store.openRoom(source)
                    if store.selected == source,event.hasPrefix("$") {
                        store.inboxJump = InboxJump(room:source,event:event)
                    }
                } label: { Image(systemName:"arrowshape.turn.up.left").frame(width:22,height:24) }
                    .help(label).accessibilityLabel(Text(label))
            }
            TaskActions(store:store,room:item.room,title:item.title,permissions:permissions,targets:targets,reload:load)
        }.buttonStyle(.plain).fixedSize()
    }

    func load() async {
        #if SNAPSHOT
        detail = item.raw
        meta = item.raw
        permissions = item.raw["samplePermissions"]?.object ?? [:]
        return
        #else
        guard let s = store.session else { return }
        errors = []; detail = [:]; permissions = [:]; meta = [:]; files = []
        if !item.room.isEmpty {
            do { permissions = try await store.api.controllerJSON(s,["task-rooms",item.room,"archive"]) }
            catch { errors.append("房间权限 · " + error.localizedDescription) }
        }
        if item.projectSummary { detail = item.raw; return }
        if item.workflowNode {
            meta = item.raw
            do {
                let info = try await store.api.controllerJSON(s,item.path,query:item.query)
                guard info.text("task_id") == item.key,info.text("project_id") == item.project else { throw APIError.invalidResponse }
                meta.merge(info) { _,value in value }
                detail = meta
            } catch { errors.append("项目节点 · " + error.localizedDescription) }
            files = WorkItemRecord(meta).projectFiles
            return
        }
        do {
            let info = try await store.api.controllerJSON(s,item.path,query:item.query)
            guard !Task.isCancelled, store.session?.id == s.id else { return }
            guard let task = info["task"]?.object,task.text("id") == item.key,task.text("team") == item.team else {
                throw APIError.invalidResponse
            }
            applyWatch(task)
        } catch { errors.append("概要 · " + error.localizedDescription) }
        do { meta = try await store.api.controllerJSON(s,item.path + ["meta"],query:item.query) }
        catch { errors.append("事件 · " + error.localizedDescription) }
        do { files = try await store.api.outputs(s,task:item) }
        catch { errors.append("产物 · " + error.localizedDescription) }
        #endif
    }
    @State private var persistGoal = ""
    @State private var savingWatch = false
    @State private var watchError: String?
    @State private var watchRevision = 0

    @State private var persistLimits = PersistDraft()
    private var watch: TaskPersist? { TaskPersist.decode(detail["persist"]) }
    private var canControl: Bool {
        !archived && !item.terminal && (detail["persist"]?.object == nil || watch != nil) &&
            item.canManage(detail,level:store.profile?.permissionLevel,teams:store.teams)
    }

    private func applyWatch(_ task: Object) {
        detail = task
        guard item.main, task.text("kind") == "main", !task.text("status").isEmpty,
              let index = store.tasks.firstIndex(where:{ WorkItemRecord($0).id == item.id }),
              !WorkItemRecord(store.tasks[index]).terminal else { return }
        if store.tasks[index]["status"] != task["status"] || store.tasks[index]["persist"] != task["persist"] {
            var updated = store.tasks[index]
            updated["status"] = task["status"]
            updated["persist"] = task["persist"]
            store.tasks[index] = updated
        }
    }

    func updateWatch(_ mode: String) async {
        guard let session = store.session, !savingWatch, canControl else { return }
        savingWatch = true
        watchRevision += 1
        defer { savingWatch = false }
        do {
            let body = try TaskPersist.requestBody(mode:mode,goal:persistGoal.trimmingCharacters(in:.whitespacesAndNewlines),
                current:watch,deadline:persistLimits.selectedDeadline(watch),maxTokens:mode == "off" ? nil : try persistLimits.tokens())
            let response = try await store.api.controllerJSON(session,item.path + ["persist"],query:item.query,
                method:"POST",body:body)
            guard store.session?.id == session.id,
                  let task = response["task"]?.object,task.text("id") == item.key,task.text("team") == item.team,
                  (task["persist"]?.object?.text("mode") ?? "off") == mode else { throw APIError.invalidResponse }
            let updated = TaskPersist.decode(task["persist"])
            guard task.text("status") != "paused", updated?.paused != true,
                  mode == "off" || updated != nil,
                  body["goal"] == .string("") || updated?.goal == body["goal"]?.string,
                  body["maxTokens"] == nil || task["persist"]?.object?["maxTokens"] == body["maxTokens"],
                  body["deadline"] == nil || updated?.deadlineDate?.ISO8601Format() == body["deadline"]?.string
            else { throw APIError.invalidResponse }
            applyWatch(task)
            persistLimits = PersistDraft()
            persistGoal = ""
            watchError = nil
        } catch { watchError = error.localizedDescription }
    }

    var persistPanel: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                if let watch {
                    let paused = reducePersistMotion || item.terminal || watch.paused || ["usage_unavailable","unavailable"].contains(watch.state)
                    TimelineView(.animation(minimumInterval: 1.0 / 24, paused: paused)) { time in
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(Color.primary)
                            .rotationEffect(.degrees(paused ? 0 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) * 72))
                            .accessibilityHidden(true)
                    }.fixedSize()
                }
                Text("持续模式")
                Text(item.status == "blocked" ? "已暂停" : watch?.progress ?? "未开启")
                    .foregroundStyle(Color.muted)
                Spacer()
                if canControl, let watch {
                    Button(watch.paused ? "关闭并解除暂停" : "关闭巡检") { Task { await updateWatch("off") } }
                }
            }
            if let watch {
                Text([watch.goal,watch.checkedAt,watch.limitsSummary].compactMap { $0 }
                    .filter { !$0.isEmpty }.joined(separator:" · ")).textSelection(.enabled)
                if watch.paused && !item.terminal {
                    Text("暂停派发新步骤，进行中的步骤仍可提交结果。关闭持续模式会解除暂停并移除限制。")
                } else if watch.state == "usage_unavailable" {
                    Text("暂时无法核实 Token 用量。请检查 Langfuse 上报，系统会自动重试。")
                }
            }
            if canControl && (watch == nil || watch?.paused == true) {
                if watch == nil { TextField("目标与验收条件（留空沿用任务目标）",text:$persistGoal) }
                if watch?.needsDeadline != true { Toggle("设置截止时间",isOn:$persistLimits.limitTime) }
                if watch?.needsDeadline == true || persistLimits.limitTime {
                    DatePicker("截止时间",selection:$persistLimits.deadline,in:Date()...,displayedComponents:[.date,.hourAndMinute])
                }
                TextField(watch?.needsBudget == true ? "新的 Token 总预算（必填）" : "Token 总预算（选填）",text:$persistLimits.budget)
                Text(watch == nil ? "设置预算需启用 Langfuse 用量上报。" : "恢复时沿用原目标和已用额度，未修改的限制保留。")
                Button(watch == nil ? "开启持续模式" : "恢复任务") { Task { await updateWatch("follow_up") } }
            }
            if let watchError { Text(watchError).foregroundStyle(.red) }
        }.font(.callout).disabled(savingWatch)
        .onChange(of:watch?.generation) { persistLimits = PersistDraft() }
        .task(id:item.id) {
            guard let session = store.session else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for:.seconds(5))
                    if savingWatch { continue }
                    let revision = watchRevision
                    let info = try await store.api.controllerJSON(session,item.path,query:item.query)
                    guard !Task.isCancelled,store.session?.id == session.id,revision == watchRevision,let task = info["task"]?.object,
                          task.text("id") == item.key,task.text("team") == item.team else { continue }
                    applyWatch(task)
                } catch { if Task.isCancelled { return } }
            }
        }
    }

    private func account(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let name = raw.components(separatedBy: ":")[0]
        return name.hasPrefix("@") ? name : "@" + name
    }
    @ViewBuilder var overview: some View {
        if item.main, detail.text("kind") == "main", !archived,
           ["planned","assigned","in_progress","submitted"].contains(detail.text("status")) || detail["persist"]?.object != nil {
            persistPanel
        }
        let children = related.filter { $0.parent == item.key }
        let progress = AssignmentProgress(task:item,records:children,complete:store.taskIndexComplete)
        if let total = progress.total {
            ProgressView("子任务进度 · \(progress.done) / \(total)",value:Double(progress.done),total:Double(total)).tint(Color.running)
        }
        let admin = store.teams.first { !item.team.isEmpty && ($0.text("name") == item.team || $0.text("teamName") == item.team) }?["admin"]?.object
        let person = account(admin?.text("matrixUserId").nonEmptyValue ?? admin?.text("name"))
        let source = account(meta["task_origin"]?.object?.text("requester").nonEmptyValue ?? meta.text("requester"))
        Text(!person.isEmpty && person == source ? "负责人兼发起人 " + person :
             "负责人 " + (person.isEmpty ? "未指定" : person) + (source.isEmpty ? "" : "  ·  发起人 " + source))
            .font(.callout).foregroundStyle(Color.muted).textSelection(.enabled)
        Text(["负责 Agent " + (item.owner.isEmpty ? "未分配" : account(item.owner)),item.team].filter { !$0.isEmpty }.joined(separator:"  ·  "))
            .font(.callout).foregroundStyle(Color.muted).textSelection(.enabled)
        if !item.room.isEmpty {
            RoomTokenMeter(api:store.api,session:store.session,room:item.room).id(item.room)
        }
        DisclosureGroup("任务说明") {
            VStack(alignment:.leading,spacing:6) {
                Text(item.key).font(.caption.monospaced()).textSelection(.enabled)
                if let spec = detail["spec"] ?? meta["spec"],spec != .null {
                    MarkdownDocument(text:spec.object?["note"]?.string ?? spec.formatted).textSelection(.enabled)
                        .environment(\.openURL,OpenURLAction { url in
                            ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                        })
                }
                Button("刷新详情") { Task { await load() } }.controlSize(.small)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        if let cancellation = detail["cancellation"]?.object {
            Text("取消原因 · " + cancellation.text("reason")).textSelection(.enabled)
            if let stage = CancellationProjection(rawValue:detail.text("cancellationProjection")) {
                Text(stage.description).font(.caption).foregroundStyle(.secondary)
            }
        }
        if progress.awaitingReview {
            Text("等待负责人验收").foregroundStyle(.secondary)
        } else if let next = progress.current {
            Button("下一步 · " + next.title + "（" + next.stage + "）") { store.openTask(next) }.buttonStyle(.plain)
        }
        if !item.dependencies.isEmpty {
            let names = item.dependencies.map { key in related.first { $0.key == key }?.title ?? key }
            Text("前置依赖 · " + names.joined(separator:"、"))
        }
        let end = item.endTime(detail:detail,meta:meta)
        if let duration = WorkItemRecord.duration(start:meta.text("created_at"),end:end) {
            Text("总耗时 · " + duration).font(.callout)
        }
        ForEach(["summary","resultStatus","handoff"],id:\.self) { key in
            if let value = detail[key] ?? meta[key] ?? (key == "resultStatus" ? meta["result_status"] : nil), value != .null, !value.formatted.isEmpty {
                Text(["summary":"结果摘要","resultStatus":"结果状态","handoff":"交接"][key] ?? key).fontWeight(.medium)
                let text = value.object?["note"]?.string ?? value.formatted
                if key == "summary" {
                    MarkdownDocument(text:text).textSelection(.enabled)
                        .environment(\.openURL,OpenURLAction { url in
                            ["https","http","mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                        })
                } else { Text(text).lineSpacing(4).textSelection(.enabled) }
            }
        }
        if !meta.text("created_at").isEmpty {
            Text(meta.text("created_at") + " → " + (end.isEmpty ? (item.finished ? "结束时间未知" : "至今") : end))
                .font(.caption).foregroundStyle(.secondary)
        }
        if !files.isEmpty {
            Text("任务产物").fontWeight(.medium)
            ForEach(files) { file in FileRow(file:file,chatStore:store) { store.preview = file } }
        }
        ForEach(children) { child in node(child) }
    }

    func node(_ task: WorkItemRecord) -> some View {
        Button { store.openTask(task) } label: {
            HStack {
                Text(task.title).multilineTextAlignment(.leading)
                Spacer()
                Text(task.stage).foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.caption)
            }.padding(10).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain)
    }
    @ViewBuilder var events: some View {
        let history = meta.rows("history").sorted { ($0["seq"]?.bytes ?? 0,$0.text("ts")) < ($1["seq"]?.bytes ?? 0,$1.text("ts")) }
        if history.isEmpty { Text("暂无事件").foregroundStyle(.secondary) }
        ForEach(Array(history.enumerated()),id:\.offset) { _,event in
            VStack(alignment:.leading,spacing:6) {
                Label(event.text("action") + " · " + event.text("actor"),systemImage:"clock")
                Text([event.text("ts"),event.text("from"),event.text("to"),event.text("reason"),event.text("note")].filter{ !$0.isEmpty }.joined(separator:"  "))
                    .font(.caption).foregroundStyle(.secondary)
            }.textSelection(.enabled)
            Divider()
        }
    }
    var traces: some View {
        VStack(alignment:.leading,spacing:10) {
            if let trace {
                let rows = trace.rows("traces")
                if rows.isEmpty { Text("暂无 Trace 记录") }
                ForEach(Array(rows.enumerated()),id:\.offset) { _,entry in
                    DisclosureGroup(entry.text("task_id") + " · \(entry.rows("observations").count) 项") {
                        Text(JSONValue.object(entry).formatted).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
                    }
                }
            } else if let traceError {
                Text(traceError).foregroundStyle(.secondary)
                Button("重试") { Task { await loadTrace() } }
            } else { ProgressView() }
        }.task { await loadTrace() }
    }
    func loadTrace() async {
        guard let s = store.session else { return }
        traceError = nil
        do { trace = try await store.api.controllerJSON(s,item.tracePath,query:item.query) }
        catch APIError.http(503,_) { traceError = "Trace 暂不可用，请检查服务端可观测性配置。" }
        catch { traceError = error.localizedDescription }
    }
}

private extension String { var nonEmptyValue: String? { isEmpty ? nil : self } }
