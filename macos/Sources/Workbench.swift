import SwiftUI
import ATCore

enum WorkPage: String, CaseIterable {
    case tasks = "任务看板", outputs = "产物", files = "我的文件"
}

struct WorkSelection {
    var page = WorkPage.tasks
    var task: String?
    var project = ""
    var query = ""
    var descending = false
    var archive = false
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
                            if store.work.page == page { Color.lime.frame(height:3) }
                        }
                }
                Spacer()
                Button("刷新",systemImage:"arrow.clockwise") {
                    if let s = store.session { Task { await store.refresh(s) } }
                    refresh = UUID()
                }.buttonStyle(.plain)
            }.padding(.horizontal,22)
            Divider()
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
        let matching = records.filter { item in
            (store.work.project.isEmpty || item.group == store.work.project) &&
            archives.contains(item.room) == store.work.archive && item.matches(store.work.query)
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
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        ForEach(["进行中","待验收","需修订","受阻","待开始","失败","已完成","已取消","未知状态"],id:\.self) { stage in
                            if let items = grouped[stage] {
                                Text("\(stage)  ·  \(items.count)").font(.caption).foregroundStyle(.secondary).padding(8)
                                ForEach(items) { item in
                                    Button { store.work.select(item) } label: {
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                            Text([item.owner,item.team].filter { !$0.isEmpty }.joined(separator:" · "))
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            let children = records.filter { $0.group == item.group && $0.parent == item.key }
                                            if !children.isEmpty {
                                                let done = children.filter { $0.stage == "已完成" }.count
                                                HStack {
                                                    ProgressView(value:Double(done),total:Double(children.count)).tint(.green)
                                                    Text("\(done)/\(children.count)").font(.caption).monospacedDigit()
                                                }
                                            }
                                        }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
                                        .background(store.work.task == item.id ? Color.chosen : .clear,in:RoundedRectangle(cornerRadius:8))
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        if matching.isEmpty { Text("没有匹配的任务").foregroundStyle(.secondary).padding() }
                        if store.work.archive {
                            ForEach(store.archived.map { $0.text("room_id") }.filter { id in !records.contains { $0.room == id } },id:\.self) { id in
                                Button("查看归档房间") { store.openRoom(id) }.help(id)
                            }
                        }
                    }
                }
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
    @State private var reason = ""
    @State private var action = ""
    @State private var busy = false
    var related: [WorkItemRecord] { store.records.filter { item.related($0) } }
    var archived: Bool { permissions["archived"] == .bool(true) }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(item.title).font(.system(size:19,weight:.medium)).lineLimit(2)
                Spacer()
                Text(item.stage).foregroundStyle(.secondary)
                Menu("操作") {
                    if item.main && !item.finished && !archived && store.profile != nil && !detail.isEmpty {
                        Button("取消任务",role:.destructive) { action = "cancel" }
                    }
                    if permissions["can_archive"] == .bool(true) {
                        Button(archived ? "恢复任务" : "归档任务") { action = archived ? "unarchive" : "archive" }
                    }
                    if archived && permissions["can_delete"] == .bool(true) {
                        Button("永久删除",role:.destructive) { action = "delete" }
                    }
                    Button("刷新详情") { Task { await load() } }
                }.fixedSize().disabled(busy)
            }
            Text([item.team,item.owner,item.key].filter{ !$0.isEmpty }.joined(separator:"  ·  "))
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Picker("详情",selection:$store.work.tab) {
                ForEach(["概要","拓扑","事件"],id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(errors,id:\.self) { Text($0).foregroundStyle(.orange).font(.caption) }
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
        .task(id:item.status) { await load() }
        .alert(actionTitle,isPresented:Binding(get:{!action.isEmpty},set:{if !$0 { action = "" }})) {
            if action == "cancel" { TextField("必填取消原因",text:$reason) }
            Button("返回",role:.cancel) {}
            Button("确认",role:.destructive) {
                let operation = action
                Task { await perform(operation) }
            }.disabled(action == "cancel" && reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        } message: {
            Text(action == "delete" ? "将永久删除关联协作房间及任务文件，无法恢复。" : item.title)
        }
    }
    var actionTitle: String {
        ["cancel":"取消未完成任务并保留已有结果","delete":"永久删除任务","archive":"归档协作房间","unarchive":"恢复协作房间"][action] ?? ""
    }
    func perform(_ operation: String) async {
        guard !busy, !operation.isEmpty else { return }
        busy = true
        defer { busy = false }
        await store.perform { s in
            if operation == "cancel" {
                _ = try await store.api.controllerJSON(s,item.path + ["cancel"],query:item.query,method:"POST",body:["reason":.string(reason)])
            } else {
                let url = s.controller.url(["api","v1","task-rooms",item.room,operation])
                _ = try await Dashboard.fetch(url,token:s.accessToken,method:"POST",body:Data("{}".utf8))
            }
            guard store.session?.id == s.id else { return }
            await store.refresh(s)
            await load()
        }
    }

    func load() async {
        #if SNAPSHOT
        detail = item.raw
        return
        #else
        guard let s = store.session else { return }
        errors = []
        if item.projectSummary { detail = item.raw; return }
        if item.workflowNode {
            detail = item.raw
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
            detail = info["task"]?.object ?? [:]
        } catch { errors.append("概要 · " + error.localizedDescription) }
        do { meta = try await store.api.controllerJSON(s,item.path + ["meta"],query:item.query) }
        catch { errors.append("事件 · " + error.localizedDescription) }
        do { files = try await store.api.outputs(s,task:item) }
        catch { errors.append("产物 · " + error.localizedDescription) }
        if !item.room.isEmpty {
            permissions = (try? await store.api.controllerJSON(s,["task-rooms",item.room,"archive"])) ?? [:]
        }
        #endif
    }
    @ViewBuilder var overview: some View {
        let children = related.filter { $0.parent == item.key }
        if !children.isEmpty {
            let done = children.filter { $0.stage == "已完成" }.count
            ProgressView("子任务进度 · \(done) / \(children.count)",value:Double(done),total:Double(children.count))
        }
        ViewThatFits {
            HStack {
                if !item.room.isEmpty { Button("打开协作房间") { store.openRoom(item.room) }.buttonStyle(Primary()) }
                let source = item.sourceRoom
                if !source.isEmpty && source != item.room { Button("来源会话") { store.openRoom(source) } }
            }
        }
        let pending = children.filter { !$0.finished }
        let next = pending.first { ["待验收","需修订","受阻"].contains($0.stage) }
            ?? pending.first { $0.stage == "进行中" } ?? pending.first
        if let next {
            Button("下一步 · " + next.title) { store.openTask(next) }.buttonStyle(.plain)
        }
        if !item.dependencies.isEmpty {
            let names = item.dependencies.map { key in related.first { $0.key == key }?.title ?? key }
            Text("前置依赖 · " + names.joined(separator:"、"))
        }
        if let duration = WorkItemRecord.duration(start:meta.text("created_at"),end:meta.text("completed_at")) {
            Text("总耗时 · " + duration).font(.callout)
        }
        ForEach(["spec","summary","resultStatus","handoff"],id:\.self) { key in
            if let value = detail[key] ?? meta[key] ?? (key == "resultStatus" ? meta["result_status"] : nil), value != .null, !value.formatted.isEmpty {
                Text(["spec":"任务说明","summary":"结果摘要","resultStatus":"结果状态","handoff":"交接"][key] ?? key).fontWeight(.medium)
                Text(value.object?["note"]?.string ?? value.formatted).lineSpacing(4).textSelection(.enabled)
            }
        }
        if !meta.text("created_at").isEmpty {
            Text(meta.text("created_at") + " → " + (meta.text("completed_at").isEmpty ? "至今" : meta.text("completed_at")))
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
