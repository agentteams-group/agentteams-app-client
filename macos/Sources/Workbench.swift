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
    var team = ""
    var directories: [String:String] = [:]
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
                    Picker("项目",selection:$store.work.project) {
                        Text("所有项目").tag("")
                        ForEach(Set(records.map(\.group)).sorted(),id:\.self) { key in
                            Text(key.hasSuffix("/") ? key + "独立任务" : key).tag(key)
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
                                    Button { store.work.task = item.id; store.work.tab = "概要" } label: {
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                            Text([item.owner,item.team].filter { !$0.isEmpty }.joined(separator:" · "))
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
            if !ids.contains(store.work.task ?? "") { store.work.task = ids.first }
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
    @State private var zoom = 1.0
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
                ForEach(["概要","拓扑","事件","Trace"],id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(errors,id:\.self) { Text($0).foregroundStyle(.orange).font(.caption) }
                    switch store.work.tab {
                    case "拓扑": graph
                    case "事件": events
                    case "Trace": traces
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
                let source = item.raw.text("source_room_id")
                if !source.isEmpty && source != item.room { Button("来源会话") { store.openRoom(source) } }
            }
        }
        if let next = children.first(where: { !$0.finished }) {
            Button("下一步 · " + next.title) { store.openTask(next) }.buttonStyle(.plain)
        }
        if !item.dependencies.isEmpty { Text("依赖 · " + item.dependencies.joined(separator:"、")) }
        ForEach(["spec","summary","resultStatus","handoff"],id:\.self) { key in
            if let value = detail[key] ?? meta[key], value != .null, !value.formatted.isEmpty {
                Text(["spec":"任务说明","summary":"结果摘要","resultStatus":"结果状态","handoff":"交接"][key] ?? key).fontWeight(.medium)
                Text(value.formatted).lineSpacing(4).textSelection(.enabled)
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
    var graph: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("适配") { zoom = 1 }
                Slider(value:$zoom,in:0.75...1.5).frame(width:110)
                Text("依赖 → 当前节点").font(.caption)
            }
            ScrollView(.horizontal) {
                VStack(alignment:.leading,spacing:7) {
                    ForEach(related) { task in
                        HStack {
                            let upstream = related.filter { task.dependencies.contains($0.key) }
                            if !upstream.isEmpty {
                                VStack { ForEach(upstream) { dep in node(dep).frame(width:180 * zoom) } }
                                Image(systemName:"arrow.right")
                            }
                            node(task).frame(width:230 * zoom)
                        }
                    }
                }.font(.system(size:13 * zoom))
            }
            Text("全部节点 · \(related.count)").fontWeight(.medium)
            ForEach(related) { task in node(task) }
        }
    }
    @ViewBuilder var events: some View {
        let history = meta.rows("history")
        if history.isEmpty { Text("暂无事件").foregroundStyle(.secondary) }
        ForEach(Array(history.enumerated()),id:\.offset) { _,event in
            VStack(alignment:.leading,spacing:6) {
                Label(event.text("action") + " · " + event.text("actor"),systemImage:"clock")
                Text([event.text("ts"),event.text("from"),event.text("to"),event.text("reason")].filter{ !$0.isEmpty }.joined(separator:"  "))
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
