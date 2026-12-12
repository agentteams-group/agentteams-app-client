import SwiftUI
import ATCore

struct TaskActions: View {
    let store: AppStore
    let task: BoardTask
    let main: Bool
    @State private var confirm = false
    @State private var reason = ""
    @State private var busy = false
    @State private var result: String?
    private var allowed: Bool {
        guard let profile = store.profile, main || !task.projectID.isEmpty,
              task.stage != .unknown, !["completed","cancelled","canceled","blocked","revision","failed"].contains(task.status)
        else { return false }
        return profile.permissionLevel == 1 || (profile.permissionLevel == 2 &&
            (profile.accessibleTeams?.contains(task.teamID ?? "") == true ||
             store.teams.contains { $0.name == task.teamID && store.isAdmin($0) }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let result { Text(result).foregroundStyle(Color.muted) }
            if allowed && !store.readOnly.contains(task.roomID ?? "") {
                Button("取消任务", role: .destructive) { confirm = true }.frame(minHeight: 44)
                    .disabled(busy)
                    .alert("取消任务？", isPresented: $confirm) {
                        TextField("必填原因", text: $reason)
                        Button("返回", role: .cancel) {}
                        Button("确认取消", role: .destructive) { Task { await cancel() } }
                            .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } message: { Text(task.title + "\n已完成的结果会保留。") }
            }
            if let room = task.roomID { ArchiveActions(store: store, room: room) }
        }
    }

    private func cancel() async {
        guard let session = store.session, allowed, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let reply = try await store.api.cancel(session, task: task, main: main, reason: reason)
            guard store.session?.id == session.id else { return }
            result = reply["projection"] == .string("pending") ? "取消已受理，仍在同步执行状态。" : "请求已受理，以刷新后的任务和执行状态为准。"
            await store.refresh()
        } catch { result = error.localizedDescription }
    }
}

struct ArchiveList: View {
    let store: AppStore
    @State private var team = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Picker("团队", selection: $team) {
                    Text("全部可访问团队").tag("")
                    ForEach(store.teams) { Text($0.title).tag($0.id) }
                }
                let rooms = store.archived.filter { team.isEmpty || $0.room_meta?["teamName"]?.string == team }
                if rooms.isEmpty { Text("暂无归档房间") }
                ForEach(rooms) { room in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(room.name ?? room.id).font(.bar)
                        HStack {
                            Button("回看消息") { dismiss(); Task { await store.openArchive(room) } }
                            if let task = store.tasks.first(where: { $0.roomID == room.id }) {
                                Button("任务与产物") { dismiss(); store.path.append(.task(task.id)) }
                            }
                        }.buttonStyle(ActionStyle(primary: false))
                        ArchiveActions(store: store, room: room.id)
                    }
                }
            }.refreshable { await store.refresh() }
            .detailBar("已归档").toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct ArchiveActions: View {
    let store: AppStore
    let room: String
    @State private var status: RoomArchiveStatus?
    @State private var pending: RoomAction?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure {
                ErrorBanner(text: failure)
                Button("刷新权限") { Task { await load() } }.buttonStyle(ActionStyle(primary: false))
            }
            if let status, status.is_task_room {
                HStack {
                    if status.archived { Text("已归档 · 只读").foregroundStyle(Color.muted) }
                    if status.permits(.archive) { Button("归档") { pending = .archive } }
                    if status.permits(.unarchive) { Button("恢复") { pending = .unarchive } }
                    if status.permits(.delete) { Button("永久删除", role: .destructive) { pending = .delete } }
                }.buttonStyle(ActionStyle(primary: false)).disabled(busy)
            }
        }
        .task(id: room) { await load() }
        .confirmationDialog("确认操作", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { action in
            Button(action == .delete ? "永久删除" : action == .archive ? "确认归档" : "恢复房间",
                   role: action == .delete ? .destructive : nil) {
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        try await store.mutate(room, action: action)
                        if action != .delete { await load() }
                    } catch { failure = error.localizedDescription }
                }
            }
        } message: { action in
            Text(action == .delete ? "该房间的消息和关联任务文件将永久删除，无法恢复。请先保存需要的产物。"
                 : action == .archive ? "归档后所有成员将停止同步，消息与产物仍可查看。" : "恢复后可以继续协作。")
        }
    }

    private func load() async {
        guard let session = store.session else { return }
        do {
            let value = try await store.api.archiveStatus(session, room: room)
            guard session.id == store.session?.id else { return }
            status = value
            if value.archived { store.readOnly.insert(room) }
            failure = nil
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}
