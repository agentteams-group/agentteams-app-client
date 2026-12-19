import SwiftUI
import ATCore

struct InboxEntry: Identifiable {
    let room: String
    let message: ChatMessage
    let decision: Decision?
    let unread: Bool
    let title: String
    let detail: String

    var id:String { decision?.key ?? room + "/" + message.id }
    var pending:Bool { decision != nil }
    var deadline:Date? { decision?.deadline }
}

struct InboxJump: Equatable {
    let room: String
    let event: String
    var mention: Bool = false
}

extension Workspace {
    func inbox(_ id:String) -> [InboxEntry] {
        guard canAccessRoom(id),let room = matrix.rooms[id],!room.encrypted,let feed = feeds[id] else { return [] }
        let agents = agentIDs
        let unread = Set(feed.unreadNotices(for:user,after:markers[id],in:room).map(\.id))
        var pending:[InboxEntry] = [], notices:[InboxEntry] = []
        var seen = Set<String>()
        for row in feed.bubbles.reversed() {
            let message = row.message
            var requested = false
            func add(_ decision:Decision,title:String,detail:String) {
                guard status(decision,source:message).actionable else { return }
                requested = true
                guard seen.insert(decision.key).inserted else { return }
                pending.append(InboxEntry(room:id,message:message,decision:decision,unread:unread.contains(message.id),
                                          title:title,detail:detail))
            }
            if agents.contains(message.sender) {
                if let approval = Approval(message:message,roomID:id) {
                    let summary = ApprovalSummary(tool:approval.tool,data:message.content["org.agentteams.approval"]?.object ?? [:])
                    add(.approval(approval),title:"工具审批 · " + summary.title,detail:summary.fields.first?.value ?? message.body)
                }
                for question in QuestionRequest.parse(message,roomID:id) {
                    add(.question(question),title:"请答复",detail:question.questions.map(\.text).joined(separator:" / "))
                }
            }
            if !requested,let notice = message.notice(for:user), notice.reminder != nil || unread.contains(message.id) {
                notices.append(InboxEntry(room:id,message:message,decision:nil,unread:unread.contains(message.id),
                                          title:notice.title,detail:message.body))
            }
        }
        return pending + notices
    }

    func openInbox(_ entry:InboxEntry) {
        guard canAccessRoom(entry.room),matrix.rooms[entry.room]?.encrypted == false else { return }
        if selected != entry.room { openRoom(entry.room) }
        inboxJump = InboxJump(room:entry.room,event:entry.message.id,
                              mention:entry.unread && entry.message.notice(for:user)?.isMention == true)
    }
}

struct InboxButton: View {
    let store: Workspace
    let rooms: [Conversation]
    let aggregate: Bool
    var onSelect: (() -> Void)?
    @State private var open = false
    @State private var clock = Date()

    var body: some View {
        let entries = rooms.flatMap { store.inbox($0.id) }.sorted {
            if $0.pending != $1.pending { return $0.pending }
            return $0.message.timestamp > $1.message.timestamp
        }
        let deadline = entries.compactMap(\.deadline).filter { $0 > clock }.min()
        let pending = entries.filter(\.pending).count
        let unread = Set(entries.filter(\.unread).map(\.message.id)).count
        let label = aggregate ? "待处理和提醒" : "本会话的待处理和提醒"
        Button { open.toggle() } label: {
            HStack(spacing:4) {
                Image(systemName:aggregate ? (unread > 0 ? "tray.full" : "tray") : (unread > 0 ? "bell.badge.fill" : "bell"))
                if pending > 0 { Text("\(pending)").monospacedDigit().font(.caption).foregroundStyle(Color.pendingTool) }
            }
        }.help(label).accessibilityLabel("\(label)，\(pending) 项待处理，\(unread) 条未读提醒")
            .popover(isPresented:$open) {
                InboxList(store:store,rooms:rooms,entries:entries) { entry in
                    open = false
                    onSelect?()
                    store.openInbox(entry)
                }
            }
            .task(id:deadline) {
                guard let deadline else { return }
                do { try await Task.sleep(for:.seconds(max(0,deadline.timeIntervalSinceNow))) } catch { return }
                clock = Date()
            }
    }
}

struct InboxList: View {
    let store: Workspace
    let rooms: [Conversation]
    let entries: [InboxEntry]
    let select: (InboxEntry) -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("待处理和提醒").fontWeight(.medium)
            if entries.isEmpty { Text("已加载的消息中暂无待处理项或提醒").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    LazyVStack(spacing:12) {
                        ForEach(entries) { entry in
                            if let room = store.matrix.rooms[entry.room] {
                                let message = entry.message
                                let name = room.members[message.sender] ?? message.sender
                                Button { select(entry) } label: {
                                    HStack(alignment:.top,spacing:9) {
                                        Avatar(store:store,name:name,pictures:[store.portrait(message.sender,in:room)],size:28)
                                        VStack(alignment:.leading,spacing:3) {
                                            HStack {
                                                Text(entry.title).lineLimit(1)
                                                Spacer(minLength:4)
                                                if entry.pending { Text("待处理").foregroundStyle(Color.pendingTool).font(.caption) }
                                                if entry.unread { Text("未读").font(.caption) }
                                            }
                                            if !entry.detail.isEmpty { Text(entry.detail).font(.callout).lineLimit(2) }
                                            HStack {
                                                let title = rooms.first { $0.id == entry.room }?.title
                                                Text(title == name ? name : [title,name].compactMap { $0 }.joined(separator:" · ")).lineLimit(1)
                                                Spacer(minLength:3)
                                                Text(Date(timeIntervalSince1970:message.timestamp/1000),format:.dateTime.month().day().hour().minute())
                                            }.font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(maxHeight:320)
            }
        }.frame(width:335).padding(14)
    }
}
