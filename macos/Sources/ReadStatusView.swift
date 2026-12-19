import SwiftUI
import ATCore

struct ReadStatus: View {
    let store: Workspace
    let room: ChatRoom
    let feed: RoomFeed
    let item: ChatMessage
    var group = false
    @State private var open = false
    @State private var unavailable = false
    @State private var loading = false
    var target: String { feed.latestID[item.id] ?? item.id }
    var body: some View {
        let readers = feed.readers(item,in:room,positions:store.receipts[room.id] ?? [:],
                                   agents:store.agentIDs,humans:store.humanIDs,includeUnconfirmed:group)
        let count = readers.filter(\.read).count
        let status = feed.supplementStatus(item.id,in:room,agents:store.agentIDs)
        let summary = status?.rawValue ?? (group ? (readers.isEmpty ? "已发送" : "已读 \(count)")
            : (readers.isEmpty ? "已发送" : readers.count == 1 ? (count == 1 ? "已读" : "未读") : "已读 \(count)/\(readers.count)"))
        let color:Color = status == .rejected || status == .ended ? .pendingTool : .secondary
        if group ? readers.isEmpty : room.events[item.id]?.content["com.agentteams.read_audience"] == nil {
            Text(summary).font(.caption).foregroundStyle(color)
        } else {
            Button(summary) { open = true }
                .buttonStyle(.plain).font(.caption).foregroundStyle(color)
                .help("查看阅读详情").accessibilityLabel("阅读详情，" + summary)
                .popover(isPresented:$open) {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Text("阅读详情").fontWeight(.medium)
                            Spacer()
                            if loading { ProgressView().controlSize(.small) }
                        }
                        if !readers.isEmpty {
                            ScrollView {
                                VStack(spacing:8) {
                                    ForEach(readers.filter(\.read) + readers.filter { !$0.read }) { reader in
                                        HStack(spacing:8) {
                                            Avatar(store:store,name:reader.name,pictures:[store.portrait(reader.id,in:room)],size:24)
                                            Text(reader.name).lineLimit(1).help(reader.id)
                                            Spacer()
                                            Text(reader.read ? "已读" : "未读").foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }.frame(height:min(256,CGFloat(readers.count)*32))
                        } else if !loading && !unavailable {
                            Text("尚无可确认的阅读状态").foregroundStyle(.secondary)
                        }
                        if unavailable {
                            HStack {
                                Text("部分回执暂不可用").foregroundStyle(.secondary)
                                Button("重试") { Task { await reload() } }
                            }
                        }
                    }.padding(14).frame(width:252).task(id:target) { await reload() }
                }
        }
    }

    private func reload() async {
        guard let s = store.session,!loading else { return }
        let event = target
        unavailable = false
        loading = true
        defer { loading = false }
        do {
            let events = try await store.api.sessionReceipts(s,room:room.id,target:event)
            guard !Task.isCancelled,store.session?.id == s.id,store.feeds[room.id]?.latestID[item.id] == event,
                  !events.isEmpty else { return }
            store.matrix.rooms[room.id]?.ingestMac(events)
            store.rebuild(room.id)
        } catch { if !Task.isCancelled { unavailable = true } }
    }
}
