import SwiftUI
import ATCore

struct TaskActions: View {
    let store: AppStore
    let room: String?
    let name: String
    var task: BoardTask?
    var main = false
    var tab: Binding<Int>?
    var source: String?
    var originEvent: String?
    var preparing: (() -> Void)?
    var closeBar: (() -> Void)?
    @State private var loaded = false
    @State private var status: RoomArchiveStatus?
    @State private var pending: RoomAction?
    @State private var failure: String?
    @State private var confirm = false
    @State private var reason = ""
    @State private var busy = false
    @State private var result: String?
    private var allowed: Bool {
        guard let task, let profile = store.profile, let session = store.session, result == nil || failed,
              !store.readOnly.contains(task.roomID ?? "") else { return false }
        return task.mayCancel(profile:profile,userID:session.userID,teams:store.teams,main:main)
    }
    @State private var failed = false

    private var cancellationStatus: String? {
        guard let task, result != nil, !failed, task.stage == .cancelled else { return result }
        if main {
            guard store.taskIndexComplete else { return "主任务已取消，执行节点状态尚未全部同步。" }
            let remaining = task.unsettledExecutions(in:store.taskIndex)
            if !remaining.isEmpty { return "主任务已取消，仍有 \(remaining.count) 个节点等待同步。" }
        }
        return "已确认任务状态为已取消，已完成的结果仍保留。"
    }

    private var unfinished: Bool {
        guard let room else { return false }
        return RoomArchiveStatus.hasUnfinishedTasks(room:room, tasks:store.tasks + [task].compactMap { $0 }, index:store.taskIndex)
    }

    private var deletionHint: String {
        status?.permits(.unarchive) == true
            ? "任务或子任务尚未结束，暂不能永久删除。可先恢复房间，再取消任务或等待完成。"
            : "任务或子任务尚未结束，暂不能永久删除。请联系任务负责人。"
    }

    private var roomActions: [RoomAction] {
        guard let status else { return [] }
        return [.archive, .unarchive, .delete].filter { status.permits($0) && ($0 != .delete || !unfinished) }
    }

    private var archiveButtons: some View {
        ForEach(roomActions) { action in
            switch action {
            case .archive: Button("归档", systemImage:"archivebox") { pending = action }
            case .unarchive: Button("恢复", systemImage:"arrow.uturn.backward") { pending = action }
            case .delete: Button("永久删除", systemImage:"trash", role:.destructive) { pending = action }
            }
        }
    }

    private var shortcuts: some View {
        HStack(spacing:0) {
            if room.map({ !store.readOnly.contains($0) }) ?? (preparing != nil) {
                Button {
                    if let room, store.matrix.rooms[room] != nil {
                        store.openRoom(room,name:name)
                    } else {
                        preparing?()
                    }
                } label: {
                    shortcut("进入任务房间","text.bubble")
                }
            }
            if let source, !source.isEmpty {
                Button {
                    let id = source.hasPrefix("room:") ? String(source.dropFirst(5)) : source
                    store.openRoom(id,event:originEvent)
                } label: {
                    shortcut(originEvent == nil ? "进入来源会话" : "进入来源会话并定位来源消息","arrowshape.turn.up.left")
                }
            }
            if allowed || !roomActions.isEmpty {
                Menu {
                    archiveButtons
                    if allowed {
                        Button("取消任务", systemImage:"xmark.circle", role:.destructive) { confirm = true }
                    }
                } label: { shortcut("更多任务操作","ellipsis") }
                .disabled(busy)
            }
        }.buttonStyle(.plain).foregroundStyle(Color.muted)
    }

    private func shortcut(_ title: String, _ icon: String) -> some View {
        Image(systemName:icon).font(.system(size:16,weight:.medium))
            .frame(width:44,height:44).contentShape(Rectangle()).accessibilityLabel(title)
    }

    private func quickButton(_ text:String, _ icon:String, _ color:Color, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:icon)
                Text(text)
            }.font(.system(size:14,weight:.medium)).foregroundStyle(color)
                .frame(width:78,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("board.action." + text)
    }

    private var quickBar: some View {
        HStack(spacing:0) {
            if busy || !loaded {
                ProgressView().frame(width:78,height:44)
            } else if let result {
                Text(result).font(.meta).padding(10)
            } else {
                let chat = room.flatMap { id in
                    store.matrix.rooms[id] != nil && store.allowsRoom(id) && !store.readOnly.contains(id) && status?.archived != true ? id : nil
                }
                let archive = roomActions.contains(.archive)
                let delete = roomActions.contains(.delete)
                let separator = Divider().frame(height:16)
                if let chat {
                    quickButton("协作","text.bubble",.tabIndicator) {
                        closeBar?()
                        store.openRoom(chat,name:name)
                    }
                }
                if archive {
                    if chat != nil { separator }
                    quickButton("归档","archivebox",.ink) { pending = .archive }
                }
                if allowed {
                    if chat != nil || archive { separator }
                    quickButton("取消","xmark.circle",.danger) { confirm = true }
                }
                if delete {
                    if chat != nil || archive || allowed { separator }
                    quickButton("删除","trash",.danger) { pending = .delete }
                }
                if chat == nil && !archive && !delete && !allowed && failure == nil {
                    Text("暂无可用操作").font(.meta).padding(12)
                }
            }
        }
    }

    var body: some View {
        VStack(alignment:.leading, spacing:5) {
            if closeBar != nil { quickBar }
            else if let tab {
                let tabs = Tabs(labels:["概要","拓扑","事件"],selected:tab)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:0) {
                        tabs
                        shortcuts.background(alignment:.bottom) { Color.line.frame(height:0.5) }
                    }
                    VStack(alignment:.trailing,spacing:0) {
                        tabs
                        shortcuts
                    }
                }
            }
            if closeBar == nil, let cancellationStatus { Text(cancellationStatus).foregroundStyle(failed ? Color.waiting : Color.muted) }
            if let failure {
                ErrorBanner(text: failure)
                Button("刷新状态") { Task { await store.refresh(); await load() } }.buttonStyle(ActionStyle(primary: false))
            }
            if closeBar == nil, status?.archived == true { Text("已归档 · 只读").foregroundStyle(Color.muted) }
            if closeBar == nil, failure == nil, status?.permits(.delete) == true, unfinished {
                Text(deletionHint).font(.copy).foregroundStyle(Color.muted)
            }
            if task == nil {
                HStack { archiveButtons }.labelStyle(.titleOnly).buttonStyle(ActionStyle(primary:false)).disabled(busy)
            }
        }
        .alert("取消任务？", isPresented:$confirm) {
            TextField("必填原因", text:$reason)
            Button("返回", role:.cancel) {}
            Button("确认取消", role:.destructive) { Task { await cancel() } }
                .disabled(reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        } message: { Text(name + "\n已完成的结果会保留。") }
        .task(id: room) { await load() }
        .alert(pending == .delete ? "永久删除房间？" : pending == .archive ? "归档房间？" : "恢复房间？",
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { action in
            Button("返回", role: .cancel) {}
            Button(action == .delete ? "永久删除" : action == .archive ? "确认归档" : "恢复房间",
                   role: action == .delete ? .destructive : nil) {
                guard let room else { return }
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        guard action != .delete || !unfinished else { failure = deletionHint; return }
                        try await store.mutate(room, name:name, action:action)
                        if closeBar != nil { closeBar?() }
                        else if action != .delete { await load() }
                    } catch APIError.http(409, let detail) where action == .delete && detail.contains("cancel or finish the task") {
                        failure = deletionHint
                    } catch { failure = error.localizedDescription }
                }
            }
        } message: { action in
            Text(confirmationMessage(action))
        }
    }

    private func confirmationMessage(_ action: RoomAction) -> String {
        let detail: String
        switch action {
        case .delete: detail = "该房间的消息和关联任务文件将永久删除，无法恢复。请先保存需要的产物。"
        case .archive:
            detail = "归档后所有成员将停止同步，消息与产物仍可查看。" +
                (unfinished ? "归档不会取消任务。任务和子任务结束后才能永久删除。" : "")
        case .unarchive: detail = "恢复后可以继续协作。"
        }
        return "\(name)\n\(room ?? "")\n\(detail)"
    }

    private func load() async {
        status = nil
        failure = nil
        defer { loaded = true }
        guard let room, let session = store.session else { return }
        do {
            let value = try await store.api.archiveStatus(session, room: room)
            guard !Task.isCancelled, session.id == store.session?.id else { return }
            status = value
            if value.archived { store.readOnly.insert(room) }
            failure = nil
        } catch { if !Task.isCancelled { status = nil; failure = error.localizedDescription } }
    }

    private func cancel() async {
        guard let task, let session = store.session, allowed, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            failed = false; result = nil
            let reply = try await store.api.cancel(session, task: task, main: main, reason: reason)
            guard store.session?.id == session.id else { return }
            result = reply["projection"] == .string("pending") ? "取消已受理，仍在同步执行状态。" : "请求已受理，以刷新后的任务和执行状态为准。"
            await store.refresh()
        } catch { failed = true; result = error.localizedDescription }
    }
}

struct RoomDeletionNotice: View {
    let store: AppStore
    var body: some View {
        if let name = store.deletedRoom {
            HStack {
                Label("已删除「\(name)」及关联任务文件",systemImage:"checkmark.circle")
                Spacer()
                Button("关闭") { store.deletedRoom = nil }.frame(minHeight:44)
            }.padding(.horizontal,14)
        }
    }
}

struct ArchiveList: View {
    @State private var history: [TaskRecord] = []
    @State private var historyError: String?
    private func loadHistory() async {
        history = []
        historyError = nil
        guard let session = store.session else { return }
        do {
            let rows = try await store.api.taskHistory(session)
            guard !Task.isCancelled, session.id == store.session?.id else { return }
            history = rows
        } catch {
            if !Task.isCancelled, session.id == store.session?.id { historyError = "无法读取历史任务" }
        }
    }

    let store: AppStore
    @State private var team = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                RoomDeletionNotice(store:store)
                Picker("团队", selection: $team) {
                    Text("全部可访问团队").tag("")
                    ForEach(store.teams) { Text($0.title).tag($0.id) }
                }
                let selected = store.teams.first { $0.name == team }
                let rooms = store.archived.filter { room in
                    guard !team.isEmpty else { return true }
                    guard let name = room.room_meta?["teamName"]?.string else { return false }
                    return name == team || name == selected?.title
                }
                if let failure = store.archiveError {
                    ErrorBanner(text:failure)
                    Button("重新加载") { Task { await store.refresh() } }.disabled(store.loading)
                } else if rooms.isEmpty {
                    if store.loading { ProgressView("读取归档…") }
                    else { Text(team.isEmpty ? "暂无归档房间" : "该团队暂无归档房间") }
                }
                ForEach(rooms) { room in
                    let task = store.tasks.first { $0.roomID == room.id }
                    let name = task?.title ?? room.name ?? room.id
                    VStack(alignment: .leading, spacing: 8) {
                        Text(name).font(.bar)
                        HStack {
                            Button("回看消息") { dismiss(); Task { await store.openArchive(room) } }
                            if let task {
                                Button("任务与产物") { dismiss(); store.path.append(.task(task.id)) }
                            }
                        }.buttonStyle(ActionStyle(primary: false))
                        TaskActions(store: store, room: room.id, name:name)
                    }
                }
                if let historyError { ErrorBanner(text:historyError) }
                let snapshots = history.filter { team.isEmpty || $0.team_id == team }
                if !snapshots.isEmpty {
                    Section("历史任务（只读）") {
                        ForEach(snapshots.indices,id: \.self) { i in
                            let row = snapshots[i]
                            VStack(alignment:.leading,spacing:4) {
                                Text(row.title ?? row.task_id)
                                Text((row.team_id ?? "") + " · 原状态 " + (row.legacy_status ?? "未知")).font(.caption)
                            }
                        }
                    }
                }
            }.task(id:store.session?.id) { await loadHistory() }
            .refreshable { await store.refresh(); await loadHistory() }
            .detailBar("已归档").toolbar { Button("完成") { dismiss() } }
        }
    }
}
