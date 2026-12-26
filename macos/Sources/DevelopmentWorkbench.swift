import SwiftUI
import ATCore

struct TaskWorkspaceView: View {
    @Bindable var store: Workspace
    let context: TaskWorkspaceContext
    let room: ChatRoom
    let row: Conversation
    @State private var focus = false
    @State private var slideJump: SlideJump?
    @State private var musicJump: MusicJump?
    @State private var layout = FilmLayout.list
    @State private var jump: FilmJump?
    @State private var expanded = false
    @State private var events: [DevelopmentEdit] = []
    private var edits: [DevelopmentEdit] {
        events.filter { $0.submission == nil || output($0) != nil }
    }
    @State private var branch: DevelopmentEdit.Checkout?
    @State private var selected: DevelopmentEdit.File?
    @State private var chat = false
    @State private var loading = false
    @State private var updatedDetail: Object?
    @State private var previews: [DevelopmentOutput:String] = [:]
    private func output(_ edit: DevelopmentEdit) -> DevelopmentOutput? {
        DevelopmentOutput(edit,detail:updatedDetail ?? context.detail,team:context.item.team)
    }
    private var current: WorkItemRecord { store.records.first { $0.id == context.item.id } ?? context.item }
    private var children: [WorkItemRecord] {
        store.records.filter { $0.group == context.item.group && $0.parent == context.item.key }
    }
    private var accepted: [String] {
        children.filter { $0.stage == "已完成" }.map(\.key).sorted()
    }
    private var scoped: [DevelopmentEdit] { edits.filter { branch == nil || $0.file.checkout == branch } }
    private var files: [DevelopmentEdit] {
        var seen = Set<DevelopmentEdit.File>()
        return scoped.filter { seen.insert($0.file).inserted }
    }
    private var editors: [DevelopmentEdit] {
        let latest = files
        if let selected, let file = latest.first(where:{ $0.file == selected }) { return [file] }
        var seen = Set<String>()
        let delivered = current.finished ? latest.filter {
            DevelopmentOutput($0,detail:updatedDetail ?? context.detail,team:context.item.team,finalOnly:true) != nil
        } : []
        return (latest.filter { $0.status == "running" } + delivered + latest.filter { $0.submission == nil } + latest)
            .filter { seen.insert($0.agent).inserted }.prefix(4).sorted { $0.agent < $1.agent }
    }

    private func reviewTab(_ title:String,selected:Bool,action:@escaping () -> Void) -> some View {
        Button(title,action:action).buttonStyle(.plain).frame(height:55).padding(.horizontal,5)
            .foregroundStyle(selected ? Color.primary : Color.muted)
            .overlay(alignment:.bottom) { if selected { Color.tabIndicator.frame(height:2) } }
    }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 980
            VStack(spacing:0) {
                HStack {
                    TaskNavigationButton(store:store)
                    ReturnButton(store:store)
                    if context.kind != .development {
                        Text("任务详情  /  \(context.kind.title)  /").foregroundStyle(Color.muted)
                        Text(current.title).lineLimit(1).bold().frame(maxWidth:240,alignment:.leading)
                        Spacer()
                        if context.kind == .ppt {
                            reviewTab("逐页审稿",selected:!focus) { focus = false }
                            reviewTab("专注阅读",selected:focus) { focus = true }
                        } else if context.kind == .video {
                            ForEach(FilmLayout.allCases,id:\.self) { mode in
                                reviewTab(mode.rawValue,selected:layout == mode) { layout = mode }
                            }
                        }
                        Spacer()
                        if !narrow { Text("任务协作 · 消息发送至原房间").foregroundStyle(Color.muted).font(.caption) }
                    } else { Text(context.kind.title).bold() }
                    if context.kind == .development {
                        Divider().frame(height:16)
                        branchPicker
                    }
                    Spacer()
                    if narrow {
                        Button(chat ? "返回预览" : "任务群聊") { chat.toggle() }
                    }
                    Button { store.goBack() } label: { Image(systemName:"xmark") }.help("返回任务")
                }.padding(.horizontal,16).frame(height:context.kind == .development ? 48 : 56)
                Divider()
                HStack(spacing:0) {
                    if context.kind == .development {
                        if !narrow || !chat {
                            overview.frame(width:min(245,geo.size.width * 0.19))
                            Divider()
                            center
                        }
                    } else {
                        let hidden = narrow && chat
                        MediaReview(store:store,context:context,children:children,layout:layout,jump:jump,focus:focus,slideJump:slideJump,musicJump:musicJump)
                            .overlay(alignment:.topTrailing) {
                                ReviewActivity(store:store,room:room).padding(.top,62).padding(.trailing,20)
                            }
                            .frame(width:hidden ? geo.size.width : nil)
                            .frame(width:hidden ? 0 : nil).clipped()
                            .allowsHitTesting(!hidden).accessibilityHidden(hidden)
                    }
                    if !narrow || chat {
                        Divider()
                        Timeline(store:store,room:room,row:row,compact:true,listHidden:.constant(true),embedded:true,
                                 slideJump:context.kind == .ppt ? { point in slideJump = point; chat = false } : nil,
                                 filmJump:context.kind == .video ? { point in jump = point; chat = false } : nil,
                                 musicJump:context.kind == .music ? { point in musicJump = point; chat = false } : nil)
                            .frame(width:narrow ? nil : max(330,geo.size.width * 0.31))
                    }
                }
            }
        }.background(Color.surface)
        .background(DevelopmentWindow())
        .task(id:[store.developmentRevision,loading ? 1 : 0]) {
            guard context.kind == .development, !loading else { return }
            let snapshot = room, agents = store.agentIDs
            try? await Task.sleep(for:.milliseconds(80))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority:.userInitiated) {
                DevelopmentEdit.collect(snapshot,agents:agents)
            }.value
            guard !Task.isCancelled else { return }
            events = result
            if let selected, !result.contains(where:{ $0.file == selected }) { self.selected = nil }
            if let branch, !result.contains(where:{ $0.file.checkout == branch }) { self.branch = nil }
            // A disconnected worker may never send its terminal event. Expire locally without polling.
            for time in Set(result.filter { $0.status == "running" }.map(\.time)).sorted() {
                let delay = Double(time)/1000 + 120 - Date().timeIntervalSince1970
                if delay > 0 { try? await Task.sleep(for:.seconds(delay)) }
                guard !Task.isCancelled else { return }
                for index in events.indices where events[index].time == time && events[index].status == "running" {
                    events[index].status = "unknown"
                }
            }
        }
        .task {
            if context.kind == .development && room.events.count < 800 { await history() }
        }
        .task(id:[current.status] + accepted) {
            // Catalogs change on acceptance. Matrix updates alone never trigger a metadata request.
            let detail = updatedDetail ?? context.detail
            let known = Set(detail.rows("acceptedResults").map { $0.text("id") })
            let finished = current.finished && current.status != detail.text("status")
            guard context.kind == .development, finished || !Set(accepted).isSubset(of:known), let s = store.session else { return }
            let info = try? await store.api.controllerJSON(s,current.path,query:current.query)
            guard !Task.isCancelled, info?["task"]?.object?.text("id") == current.key else { return }
            updatedDetail = info?["task"]?.object
        }
        .task(id:editors.compactMap(output)) {
            guard let session = store.session else { return }
            for key in editors.compactMap(output) where previews[key] == nil {
                let text = try? await key.read(store.api,session:session)
                guard !Task.isCancelled else { return }
                previews[key] = text ?? ""
            }
        }
    }

    private func history() async {
        guard context.kind == .development, !loading else { return }
        loading = true
        defer { loading = false }
        for _ in 0..<4 {
            guard !Task.isCancelled, store.selected == room.id,
                  let cursor = store.room?.previousBatch, await store.older(room.id),
                  store.room?.previousBatch != cursor else { return }
        }
    }

    private var branchPicker: some View {
        let groups = Set(edits.map(\.file.checkout)).sorted { $0.label < $1.label }
        let focus = scoped.first { $0.file == selected } ?? scoped.first { $0.status == "running" }
            ?? scoped.first { !$0.file.branch.isEmpty } ?? scoped.first
        return HStack(spacing:6) {
            Image(systemName:"arrow.triangle.branch")
            if let edit = focus, !edit.file.branch.isEmpty {
                if !edit.base.isEmpty { Text(edit.base).foregroundStyle(Color.muted); Image(systemName:"arrow.right") }
                Text(edit.file.branch).foregroundStyle(Color.running).help(edit.file.branch)
            } else {
                Text("未上报分支").foregroundStyle(Color.muted)
            }
            if groups.count > 1 {
                Picker("工作区",selection:$branch) {
                    Text("全部分支").tag(nil as DevelopmentEdit.Checkout?)
                    ForEach(groups,id:\.self) { value in
                        Text(value.label).tag(Optional(value))
                    }
                }.labelsHidden().frame(maxWidth:175).onChange(of:branch) { selected = nil }
            }
        }.lineLimit(1).truncationMode(.middle)
    }

    private var overview: some View {
        let nodes = context.detail.rows("nodes")
        let tasks = children
        let spec = context.detail.text("spec")
        let done = tasks.isEmpty ? nodes.filter { $0.text("status") == "completed" }.count : tasks.filter { $0.stage == "已完成" }.count
        let count = tasks.isEmpty ? nodes.count : tasks.count
        return ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text("任务概要").font(.headline)
                Text(current.title).bold().lineLimit(3).help(current.title)
                HStack {
                    let stage = BoardStage(current)
                    Text(stage.rawValue).foregroundStyle(stage.color)
                    person(current.owner)
                }
                if !spec.isEmpty {
                    Text(spec).lineLimit(expanded ? nil : 6).foregroundStyle(Color.muted).textSelection(.enabled)
                    if spec.count > 32 || spec.contains("\n") {
                        Button(expanded ? "收起" : "展开详情") { expanded.toggle() }.buttonStyle(.link)
                    }
                }
                Divider()
                HStack { Text(context.kind == .development ? "开发计划" : "任务计划").bold(); Spacer(); Text("\(done)/\(count)").monospacedDigit() }
                if count > 0 { ProgressView(value:Double(done),total:Double(count)).tint(Color.tabIndicator) }
                if tasks.isEmpty {
                    ForEach(nodes.indices,id:\.self) { i in
                        let node = nodes[i]
                        step(node.text("title"),node.text("assignedTo"),TaskStage(status:node.text("status")).rawValue)
                    }
                } else {
                    ForEach(tasks) { task in step(task.title,task.owner,task.stage) }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
        }
    }

    private func person(_ owner: String) -> some View {
        let name = String(owner.split(separator:":").first ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"@"))
        let id = store.agentIDs.first { $0.hasPrefix("@"+name+":") }
        return HStack(spacing:4) {
            if let id { Avatar(store:store,name:name,pictures:[store.portrait(id,in:room)],size:19) }
            Text(name).lineLimit(1).truncationMode(.middle)
        }
    }

    private func step(_ title:String,_ owner:String,_ stage:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).lineLimit(2).help(title)
            HStack {
                Text(stage).foregroundStyle(stage == "进行中" ? BoardStage.active.color : Color.muted)
                person(owner)
            }.font(.caption)
        }
    }

    private var center: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                let all = files
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text("文件 · \(all.count)").bold()
                        Button("跟随编辑") { selected = nil }.buttonStyle(.link).disabled(selected == nil)
                        let folders = Dictionary(grouping:all) { $0.file.path.split(separator:"/").dropLast().joined(separator:"/") }
                        let visible = Set(editors.map(\.file))
                        ForEach(folders.keys.sorted(),id:\.self) { folder in
                            if !folder.isEmpty {
                                Label(folder,systemImage:"folder").lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(Color.muted).help(folder)
                            }
                            ForEach((folders[folder] ?? []).sorted { $0.file.path < $1.file.path },id:\.file) { edit in
                                Button { selected = edit.file } label: {
                                    Label(String(edit.file.path.split(separator:"/").last ?? ""),systemImage:"doc.text")
                                        .foregroundStyle(visible.contains(edit.file) ? Color.running : Color.primary)
                                        .lineLimit(1).truncationMode(.middle).padding(.leading,folder.isEmpty ? 0 : 10)
                                }.buttonStyle(.plain).help([edit.name,edit.file.branch,edit.file.path].joined(separator:"  "))
                            }
                        }
                        if room.previousBatch != nil {
                            Button("更早记录") { Task { await history() } }.disabled(loading)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                }.frame(width:155).background(Color.canvas)
                Divider()
                VStack(spacing:0) {
                    if edits.isEmpty {
                        ContentUnavailableView(loading ? "正在读取编辑记录" : "暂无文件变更",systemImage:"chevron.left.forwardslash.chevron.right")
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                    } else {
                        ForEach(editors,id:\.agent) { edit in
                            EditorPane(store:store,room:room,edit:edit,preview:output(edit).flatMap { previews[$0] } ?? "")
                            Divider()
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Divider()
            activity.frame(height:134)
        }
    }

    private var activity: some View {
        VStack(alignment:.leading,spacing:9) {
            Label("编辑动态",systemImage:"waveform.path.ecg").font(.headline)
            ScrollView {
                LazyVStack(spacing:7) {
                    ForEach(scoped.prefix(80)) { edit in
                        HStack {
                            Text(Date(timeIntervalSince1970:Double(edit.time)/1000),format:.dateTime.hour().minute().second())
                                .monospacedDigit().foregroundStyle(Color.muted)
                            Text(edit.name)
                            Text(edit.label).foregroundStyle(Color.muted)
                            Text(edit.file.path).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                        }.font(.caption).lineLimit(1)
                    }
                }
            }
        }.padding(12)
    }
}

private struct EditorPane: View {
    let store: Workspace
    let room: ChatRoom
    let edit: DevelopmentEdit
    let preview: String
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Avatar(store:store,name:edit.name,pictures:[store.portrait(edit.agent,in:room)],size:23)
                Text(edit.name).bold().truncationMode(.middle).help(edit.name)
                Spacer()
                if !edit.file.branch.isEmpty {
                    Text((edit.base.isEmpty ? "" : edit.base + " → ") + edit.file.branch).font(.caption).foregroundStyle(Color.muted).truncationMode(.middle)
                }
                if edit.status == "running" { ProgressView().controlSize(.small) }
                Text(edit.label).foregroundStyle(edit.status == "failed" ? Color.danger : edit.status == "unknown" ? Color.muted : Color.running)
            }
            HStack {
                Text(edit.file.path).font(.system(.caption,design:.monospaced)).truncationMode(.middle)
                Spacer()
                Text(preview.isEmpty ? edit.source : "交付版本").font(.caption).foregroundStyle(Color.muted)
            }
            ScrollView([.vertical,.horizontal]) {
                if !preview.isEmpty || !edit.snippet.isEmpty {
                    Text(preview.isEmpty ? edit.snippet : preview).lineLimit(nil).font(.system(size:12,design:.monospaced)).lineSpacing(4).textSelection(.enabled)
                } else if !edit.widths.isEmpty {
                    VStack(alignment:.leading,spacing:7) {
                        ForEach(edit.widths.indices,id:\.self) { i in
                            Capsule().fill(Color.tabIndicator.opacity(0.24)).frame(width:CGFloat(edit.widths[i])*4,height:6)
                        }
                    }.accessibilityLabel("变更行宽")
                } else { Label("未上报变更片段",systemImage:"doc.text").foregroundStyle(Color.muted) }
            }.id(edit.file).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.lineLimit(1).padding(12)
    }
}

// Expand just this workspace. Keep a user's own resize or move when leaving it.
private struct DevelopmentWindow: NSViewRepresentable {
    final class Anchor: NSView {
        weak var host: NSWindow?
        var original: NSRect?
        var expanded: NSRect?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, self.original == nil,
                      !window.styleMask.contains(.fullScreen), !window.inLiveResize,
                      let screen = window.screen else { return }
                let frame = window.frame
                let target = developmentFrame(frame,within:screen.visibleFrame)
                guard frame != target else { return }
                self.host = window
                self.original = frame
                window.setFrame(target,display:true)
                self.expanded = window.frame
            }
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor,context: Context) {}
    static func dismantleNSView(_ view: Anchor,coordinator: ()) {
        guard let window = view.host, let original = view.original,
              window.frame == view.expanded,!window.styleMask.contains(.fullScreen),!window.inLiveResize else { return }
        window.setFrame(original,display:true)
    }
}

func developmentFrame(_ frame: CGRect,within screen: CGRect) -> CGRect {
    let width = min(1460,screen.width - 32)
    guard width >= 1140, frame.width < width else { return frame }
    let height = min(screen.height - 32,max(frame.height,round(width * 9 / 16)))
    let x = min(screen.maxX - width,max(screen.minX,round(frame.midX - width / 2)))
    let y = min(screen.maxY - height,max(screen.minY,round(frame.midY - height / 2)))
    return CGRect(x:x,y:y,width:width,height:height)
}
