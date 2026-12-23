import SwiftUI
import ATCore

struct InboxItem: Identifiable {
    enum Kind { case decision, work, reminder, mention }
    let id: String
    let room: String
    let event: String?
    let kind: Kind
    var title: String
    var count = 1
    var deadline: Date?

    static func reminderTitle(_ message: ChatMessage) -> String {
        let title = message.content["org.agentteams.assistant_reminder"]?.object?["title"]?.string ?? "助手提醒"
        let paragraph = message.body.trimmingCharacters(in:.whitespacesAndNewlines)
            .split(omittingEmptySubsequences:false,whereSeparator:\.isNewline)
            .prefix { !$0.allSatisfy(\.isWhitespace) }.joined(separator:" ")
        let plain = paragraph.replacingOccurrences(of:#"\[([^\]]+)\]\([^)]+\)"#,with:"$1",options:.regularExpression)
        let summary = plain.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        guard !summary.isEmpty else { return title }
        return title + " · " + (summary.count > 160 ? String(summary.prefix(159)) + "…" : summary)
    }
}

extension Array where Element == InboxItem {
    var total: Int { reduce(0) { $0 + $1.count } }

    func visible(at now: Date) -> Self {
        var items = filter { $0.kind != .work && ($0.deadline ?? .distantFuture) > now }
        for var work in self where work.kind == .work {
            if let event = work.event, items.contains(where: {
                $0.room == work.room && $0.event == event && ($0.kind == .decision || $0.kind == .work)
            }) { continue }
            if let deadline = work.deadline, now >= deadline { work.title = "已超时 · " + work.title }
            items.append(work)
        }
        return items
    }
}

extension AppStore {
    func teamRoomIDs(_ team: Team) -> Set<String> {
        var ids = Set(tasks.filter { $0.teamID == team.id }.compactMap(\.roomID))
        if let id = team.teamRoomID { ids.insert(id) }
        if isAdmin(team), let id = team.leaderDMRoomID { ids.insert(id) }
        return ids
    }

    var inboxItems: [InboxItem] {
        guard let user = session?.userID else { return [] }
        let joined = rooms.filter { !$0.encrypted && !readOnly.contains($0.id) }
        let allowed = Set(joined.map(\.id))
        var items = questions.map {
            InboxItem(id:"question/" + $0.id,room:$0.roomID,event:$0.eventID,kind:.decision,
                      title:$0.questions.first?.text ?? "待回答",deadline:Date(timeIntervalSince1970:$0.responseDeadline / 1000))
        }
        for item in approvals {
            items.append(InboxItem(id:"approval/" + item.id,room:item.roomID,event:item.eventID,kind:.decision,
                                   title:"审批 · " + item.tool,deadline:item.expiresAt.map { Date(timeIntervalSince1970:$0 / 1000) }))
        }
        for room in joined {
            for message in room.reminders(for:user) {
                let title = InboxItem.reminderTitle(message)
                items.append(InboxItem(id:"reminder/" + message.id,room:room.id,event:message.id,kind:.reminder,title:title))
            }
            let mentions = room.mentionSummary(for:user)
            if mentions.count > 0 {
                items.append(InboxItem(id:"mention/" + room.id,room:room.id,event:mentions.event,kind:.mention,
                                       title:"@我 · \(room.name) · \(mentions.count) 条",count:mentions.count))
            }
        }
        for (index,work) in attention.enumerated() where !work.item.resolved {
            guard let id = work.item.room_id, allowed.contains(id) else { continue }
            let event = work.item.event_id.flatMap { matrix.rooms[id]?.canonicalID($0) ?? $0 }
            let key = event == nil ? work.id + "/\(index)" : work.id
            items.append(InboxItem(id:"work/" + key,room:id,event:event,kind:.work,
                                   title:work.item.question,deadline:TaskEvent.date(work.item.expires_at)))
        }
        return items
    }
}

private struct InboxRows: View {
    let store: AppStore
    let items: [InboxItem]

    var body: some View {
        ForEach(items) { item in
            Button {
                store.openRoom(item.room,event:item.event,mention:item.kind == .mention)
            } label: {
                Label(item.title,systemImage:item.kind == .mention ? "at" : "bell")
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
            }.accessibilityIdentifier("inbox." + item.id)
        }
    }
}

struct InboxSheet: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let inbox = store.inboxItems
        let health = ModelHealthNotice.collect(store.managers, user: store.session?.userID ?? "")
        NavigationStack {
            TimelineView(.explicit([Date.distantPast] + inbox.compactMap(\.deadline).sorted())) { _ in
                let visible = inbox.visible(at:.now)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(health) { notice in
                            VStack(alignment: .leading) {
                                Text(notice.title).font(.headline)
                                Text(notice.detail)
                                Text(notice.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if visible.isEmpty && health.isEmpty { Text("暂无待处理与提醒").foregroundStyle(Color.muted) }
                        section("待处理",visible.filter { $0.kind == .decision || $0.kind == .work })
                        section("提醒",visible.filter { $0.kind == .mention || $0.kind == .reminder })
                    }.padding(16)
                }.background(Color.canvas)
            }.detailBar("待处理与提醒")
            .toolbar { Button("关闭") { dismiss() } }
        }
    }

    @ViewBuilder private func section(_ title:String,_ rows:[InboxItem]) -> some View {
        if !rows.isEmpty {
            Text("\(title) · \(rows.total)").font(.bar).accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                Button {
                    dismiss()
                    store.openRoom(row.room,event:row.event,mention:row.kind == .mention)
                } label: {
                    HStack {
                        Label(row.title,systemImage:row.kind == .mention ? "at" : "bell")
                            .lineLimit(3).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName:"chevron.right").font(.meta).foregroundStyle(Color.muted)
                    }.frame(minHeight:44).panel()
                }.buttonStyle(.plain).accessibilityIdentifier("inbox." + row.id)
            }
        }
    }
}

enum VoiceInboxFilter: Hashable {
    case all, approvals, reminders, mentions, questions, expiring, unread, failedMessages

    var title: String {
        switch self {
        case .questions: "待回答"
        case .expiring: "审批截止时间"
        case .unread: "未读会话"
        case .failedMessages: "发送失败的会话"
        case .all: "待处理与提醒"
        case .approvals: "待审批"
        case .reminders: "提醒"
        case .mentions: "提到我的消息"
        }
    }

    func includes(_ item: InboxItem) -> Bool {
        switch self {
        case .questions: item.id.hasPrefix("question/")
        case .expiring: item.id.hasPrefix("approval/") && item.deadline != nil
        case .unread, .failedMessages: false
        case .all: true
        case .approvals: item.id.hasPrefix("approval/")
        case .reminders: item.kind == .reminder
        case .mentions: item.kind == .mention
        }
    }
}

struct VoiceInboxView: View {
    let store: AppStore
    let filter: VoiceInboxFilter

    var body: some View {
        if filter == .unread || filter == .failedMessages {
            let rooms = store.rooms.filter { room in
                if filter == .unread { return room.unread > 0 }
                return store.queues[room.id]?.contains(where: \.failed) == true ||
                    store.drafts.contains { $0.key.hasPrefix(room.id + "|") && $0.value.failed }
            }
            List {
                ForEach(rooms,id: \.id) { room in
                    Button { store.openRoom(room.id) } label: {
                        HStack {
                            Text(room.name)
                            Spacer()
                            if filter == .unread { Text(String(room.unread)) }
                        }
                    }
                }
                if rooms.isEmpty { Text("暂无" + filter.title) }
            }.detailBar(filter.title)
        } else {
            pendingItems
        }
    }

    private var pendingItems: some View {
        let items = store.inboxItems.filter(filter.includes)
        return TimelineView(.explicit([.distantPast] + items.compactMap(\.deadline).sorted())) { _ in
            let visible = items.visible(at:.now)
            List {
                if filter == .questions || filter == .expiring {
                    Text("仅显示已同步消息中的请求").font(.meta)
                }
                if filter == .expiring {
                    ForEach(visible.sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }) { item in
                        Button { store.openRoom(item.room,event:item.event) } label: {
                            VStack(alignment:.leading) {
                                Text(item.title)
                                if let deadline = item.deadline { Text(deadline.formatted()).font(.meta) }
                            }
                        }
                    }
                } else {
                    InboxRows(store:store,items:visible)
                }
                if visible.isEmpty { Text("暂无\(filter.title)").foregroundStyle(Color.muted) }
            }
        }.refreshable { await store.refresh() }.detailBar(filter.title)
    }
}
