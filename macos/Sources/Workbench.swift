import SwiftUI
import ATCore

enum WorkPage: String, CaseIterable {
    case tasks = "任务看板", outputs = "产物", files = "我的文件"
}

struct WorkSelection {
    var page = WorkPage.tasks
    var task: String?
    var boardTop: String?
    var collapsedStages:Set<String> = []
    var project = ""
    var query = ""
    var descending = false
    var archive = false
    var archiveScope = ArchiveScope.all
    var tab = "概要"
    var files = FileLocation()
    var outputs = FileLocation()
    var graphNode: String?
    var graphTab = "节点概要"
    var graphZoom: Double?
    private var taskByProject: [String:String] = [:]

    mutating func select(_ item: WorkItemRecord) {
        if task != item.id { graphNode = nil; graphZoom = nil; graphTab = "节点概要" }
        task = item.id
        collapsedStages.remove(item.stage)
        tab = "概要"
        taskByProject[item.group] = item.id
        taskByProject[project] = item.id
    }

    mutating func switchProject(_ next: String,records: [WorkItemRecord]) {
        if let task { taskByProject[project] = task }
        project = next
        let matches = records.filter { (next.isEmpty || $0.group == next) && $0.matches(query) }
        if let item = matches.first(where:{ $0.id == taskByProject[next] }) ?? matches.first { select(item) }
        else { task = nil }
        boardTop = task
    }
}

struct Workbench: View {
    @Bindable var store: Workspace
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:22) {
                ReturnButton(store:store)
                ForEach(WorkPage.allCases,id:\.self) { page in
                    Button(page.rawValue) { store.work.page = page }
                        .font(.system(size:15,weight:.medium)).buttonStyle(.plain)
                        .foregroundStyle(store.work.page == page ? .primary : .secondary)
                        .frame(height:55).overlay(alignment:.bottom) {
                            if store.work.page == page { Color.adaptive(0x798b2b,0xdaee7b).frame(height:2) }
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
            case .tasks: board
            case .outputs: Library(store:store,outputs:true).id(refresh)
            case .files: Library(store:store,outputs:false).id(refresh)
            }
        }
    }
    @State private var refresh = UUID()

    var board: some View {
        let records = store.records
        let archives = Set(store.archived.map { $0.text("room_id") })
        let scoped = store.archived.filter { store.work.archiveScope.matches($0,user:store.user) }
        let visible = Set(scoped.map { $0.text("room_id") })
        let unlisted = scoped.filter { row in
            let id = row.text("room_id")
            return store.work.archive && store.work.project.isEmpty && !id.isEmpty && !records.contains { $0.room == id } &&
                (store.work.query.isEmpty || row.text("name").localizedCaseInsensitiveContains(store.work.query))
        }
        let matching = records.filter { item in
            (store.work.project.isEmpty || item.group == store.work.project) &&
            (store.work.archive ? visible.contains(item.room) : !archives.contains(item.room)) && item.matches(store.work.query)
        }.sorted { store.work.descending ? $0.title > $1.title : $0.title < $1.title }
        let grouped = Dictionary(grouping:matching,by:\.stage)
        return HStack(spacing:0) {
            VStack(spacing:9) {
                TextField("搜索任务、负责人、项目或 Run ID",text:$store.work.query).textFieldStyle(.roundedBorder)
                HStack {
                    Picker("项目",selection:Binding(get:{ store.work.project },set:{ store.work.switchProject($0,records:records) })) {
                        Text("所有项目").tag("")
                        ForEach(Set(records.map(\.group)).sorted(),id:\.self) { key in
                            let task = records.first { $0.group == key }
                            Text([task?.team,task?.projectName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")).tag(key)
                        }
                    }.labelsHidden()
                    Button("排序",systemImage:"arrow.up.arrow.down") { store.work.descending.toggle() }.labelStyle(.iconOnly)
                    Toggle("归档",isOn:$store.work.archive).toggleStyle(.button)
                }.controlSize(.small)
                if store.work.archive {
                    Picker("归档范围",selection:$store.work.archiveScope) {
                        ForEach(ArchiveScope.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.controlSize(.small)
                }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        ForEach(["进行中","待验收","需修订","受阻","待开始","失败","已完成","已取消","未知状态"],id:\.self) { stage in
                            if let items = grouped[stage] {
                                let collapsed = store.work.collapsedStages.contains(stage) && store.work.query.isEmpty
                                Button {
                                    if collapsed { store.work.collapsedStages.remove(stage) }
                                    else { store.work.collapsedStages.insert(stage) }
                                } label: {
                                    HStack {
                                        Text("\(stage)  ·  \(items.count)")
                                        Spacer()
                                        if store.work.query.isEmpty { Image(systemName:collapsed ? "chevron.right" : "chevron.down") }
                                    }.font(.caption).foregroundStyle(Color.muted).padding(8).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(!store.work.query.isEmpty)
                                ForEach(collapsed ? [] : items) { item in
                                    Button { store.work.select(item) } label: {
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                            let progress = AssignmentProgress(task:item,records:records,complete:store.taskIndexComplete)
                                            let owner = store.matrix.rooms[item.room]?.members[item.owner] ?? item.owner
                                            let name = owner.hasPrefix("@") ? String(owner.dropFirst().prefix { $0 != ":" }) : owner
                                            HStack(spacing:5) {
                                                Text([item.team,name].filter { !$0.isEmpty }.joined(separator:" · ")).lineLimit(1)
                                                if item.stage == "已完成" {
                                                    Spacer(minLength:0)
                                                    Image(systemName:"checkmark.circle").foregroundStyle(Color.running)
                                                    if let total = progress.total {
                                                        Text("\(progress.done)/\(total)").monospacedDigit().fixedSize()
                                                    }
                                                }
                                            }.font(.system(size:12)).foregroundStyle(Color.muted)
                                            if let current = progress.current {
                                                Text(current.title).lineLimit(1).font(.caption).foregroundStyle(Color.muted)
                                            }
                                            if item.stage != "已完成",let total = progress.total {
                                                HStack {
                                                    ProgressView(value:Double(progress.done),total:Double(total)).tint(Color.running)
                                                        .accessibilityHidden(true)
                                                    Text("\(progress.done)/\(total)").font(.caption).monospacedDigit()
                                                        .accessibilityLabel("已完成 \(progress.done) 步，共 \(total) 步")
                                                    if progress.awaitingReview { Text("等待验收").font(.caption).fixedSize() }
                                                }
                                            }
                                        }.padding(7).frame(maxWidth:.infinity,alignment:.leading)
                                        .background(store.work.task == item.id ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:8))
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    .help([item.title,item.owner].joined(separator:" · "))
                                    .accessibilityValue(item.stage)
                                    .accessibilityAddTraits(store.work.task == item.id ? .isSelected : [])
                                    .id(item.id)
                                }
                            }
                        }
                        if matching.isEmpty && unlisted.isEmpty { Text("没有匹配的任务").foregroundStyle(.secondary).padding() }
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
                    }.scrollTargetLayout()
                }.scrollPosition(id:$store.work.boardTop,anchor:.top)
            }.padding(12).frame(width:254)
            Divider()
            if let task = matching.first(where:{$0.id == store.work.task}) ?? matching.first {
                TaskPanel(store:store,item:task).id(task.id + refresh.uuidString)
            } else {
                ContentUnavailableView("暂无任务",systemImage:"briefcase")
            }
        }.onChange(of:matching.map(\.id),initial:true) { _,ids in
            if !ids.contains(store.work.task ?? "") {
                if let item = matching.first { store.work.select(item) }
                else { store.work.task = nil }
            }
            if let top = store.work.boardTop,!ids.contains(top) { store.work.boardTop = store.work.task }
        }
    }
}

struct TaskPanel: View {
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
                Text(item.stage).font(.system(size:13)).foregroundStyle(stageColor(item.stage))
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
            if !archived,store.conversations.contains(where:{ $0.id == taskRoom }) {
                Button { store.openRoom(taskRoom) } label: {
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
            guard let task = info["task"]?.object,task.text("id") == item.key,task.text("team") == item.team else {
                throw APIError.invalidResponse
            }
            detail = task
        } catch { errors.append("概要 · " + error.localizedDescription) }
        do { meta = try await store.api.controllerJSON(s,item.path + ["meta"],query:item.query) }
        catch { errors.append("事件 · " + error.localizedDescription) }
        do { files = try await store.api.outputs(s,task:item) }
        catch { errors.append("产物 · " + error.localizedDescription) }
        #endif
    }
    @ViewBuilder var overview: some View {
        let children = related.filter { $0.parent == item.key }
        let progress = AssignmentProgress(task:item,records:children,complete:store.taskIndexComplete)
        if let total = progress.total {
            ProgressView("子任务进度 · \(progress.done) / \(total)",value:Double(progress.done),total:Double(total)).tint(Color.running)
        }
        Text([item.owner,item.team].filter { !$0.isEmpty }.joined(separator:"  ·  "))
            .font(.callout).foregroundStyle(Color.muted).textSelection(.enabled)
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
            ForEach(files) { file in FileRow(file:file) { store.preview = file } }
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
