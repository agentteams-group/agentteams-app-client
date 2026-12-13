import SwiftUI
import ATCore

struct TaskActions: View {
    let store: Workspace
    let room: String
    let title: String
    let permissions: Object
    var targets: [WorkItemRecord] = []
    var reload: (() async -> Void)?
    @State private var reason = ""
    @State private var operation: RoomOperation?
    @State private var cancelling = false
    @State private var confirmed: [WorkItemRecord] = []

    private var affected: [WorkItemRecord] { RoomOperation.affected(room,records:store.records) }
    private var allowDelete: Bool { RoomOperation.delete.allowed(permissions,room:room,records:store.records) }
    var body: some View {
        let canArchive = RoomOperation.archive.allowed(permissions,room:room,records:store.records)
        let canRestore = RoomOperation.unarchive.allowed(permissions,room:room,records:store.records)
        if canArchive || canRestore || allowDelete || !targets.isEmpty {
            Menu {
                if !targets.isEmpty {
                    Button("取消任务",role:.destructive) { confirmed = targets; cancelling = true }
                }
                if canArchive {
                    Button("归档协作房间") { operation = .archive }
                }
                if canRestore {
                    Button("恢复协作房间") { operation = .unarchive }
                }
                if allowDelete {
                    Button("永久删除",role:.destructive) { operation = .delete }
                }
            } label: {
                Image(systemName:"ellipsis.circle").frame(width:22,height:24)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(store.changingTask)
            .accessibilityLabel("任务操作").help("任务操作")
            .alert("取消未完成任务",isPresented:$cancelling) {
                TextField("必填取消原因",text:$reason)
                Button("返回",role:.cancel) {}
                Button("确认取消",role:.destructive) {
                    let items = confirmed, text = reason
                    Task { await cancel(items,reason:text) }
                }.disabled(reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            } message: {
                Text("将取消「\(title)」中的未完成工作，保留已有结果。\n" + confirmed.map(\.title).joined(separator:"、"))
            }
            .alert(operation?.title ?? "",isPresented:Binding(get:{operation != nil},set:{if !$0 { operation = nil }}),
                   presenting:operation) { change in
                Button("返回",role:.cancel) {}
                Button(change.title,role:change == .delete ? .destructive : nil) {
                    Task { await modify(change) }
                }
            } message: { change in
                let label = "「\(title)」\n\(room)\n"
                switch change {
                case .archive: Text(label + "归档后所有成员只能回看消息和产物，排队消息暂停。归档不会取消正在执行的任务。")
                case .unarchive: Text(label + "恢复后成员可以继续协作。暂停的排队消息需要手动重试。")
                case .delete: Text(label + "将永久删除房间全部消息及关联任务文件，无法恢复。\n" + affected.map(\.title).joined(separator:"、"))
                }
            }
        }
    }

    @MainActor private func modify(_ change:RoomOperation) async {
        guard let s = store.session,!store.changingTask else { return }
        store.changingTask = true; store.taskNotice = nil
        defer { if store.session?.id == s.id { store.changingTask = false } }
        await store.perform { s in try await store.changeRoom(change,room:room,session:s) }
        guard store.session?.id == s.id else { return }
        await store.refresh(s)
        if store.session?.id == s.id && change != .delete { await reload?() }
    }

    @MainActor private func cancel(_ items:[WorkItemRecord],reason:String) async {
        guard let s = store.session,!store.changingTask,!items.isEmpty else { return }
        guard items.map(\.id) == targets.map(\.id) else { store.error = "待取消任务已变化，请重新确认。"; return }
        store.changingTask = true; store.taskNotice = nil
        defer { if store.session?.id == s.id { store.changingTask = false } }
        var count = 0
        // Project nodes share one workflow revision. Never cancel them concurrently.
        await store.perform { s in
            for item in items {
                guard store.session?.id == s.id else { return }
                guard store.records.contains(where:{ $0.id == item.id && $0.status == item.status }),
                      !store.isArchived(item.room) else { throw APIError.http(409,"任务已变化，请先刷新。") }
                let result = try await store.api.cancelTask(s,task:item,reason:reason)
                guard store.session?.id == s.id else { return }
                count += 1
                store.taskNotice = items.count > 1 ? "已确认取消 \(count) / \(items.count) 个任务，保留已有结果。" : result.description
            }
        }
        guard store.session?.id == s.id else { return }
        if count == items.count { self.reason = "" }
        await store.refresh(s)
        if store.session?.id == s.id { await reload?() }
    }
}
