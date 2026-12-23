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
        openRoom(entry.room)
        inboxJump = InboxJump(room:entry.room,event:entry.message.id,
                              mention:entry.unread && entry.message.notice(for:user)?.isMention == true)
    }
}

struct InboxButton: View {
    let store: Workspace
    @State private var open = false
    @State private var clock = Date()

    var body: some View {
        let rooms = store.conversations
        let entries = rooms.flatMap { store.inbox($0.id) }.sorted {
            if $0.pending != $1.pending { return $0.pending }
            return $0.message.timestamp > $1.message.timestamp
        }
        let deadline = entries.compactMap(\.deadline).filter { $0 > clock }.min()
        let reviews = store.pendingReviews(store.homeTasks,excluding:entries.filter(\.pending))
        let pending = reviews.count + entries.filter(\.pending).count
        let unread = entries.filter { !$0.pending && $0.unread }.count
        Button { open.toggle() } label: {
            Image(systemName:"bell").font(.system(size:15)).frame(width:30,height:30)
                .overlay(alignment:.topTrailing) {
                    if pending > 0 {
                        Text(pending > 99 ? "99+" : String(pending)).font(.system(size:10,weight:.medium))
                            .foregroundStyle(.white).padding(.horizontal,3).frame(minWidth:15,minHeight:15)
                            .background(Color.red,in:Capsule()).offset(x:3,y:-2)
                    } else if unread > 0 {
                        Circle().fill(Color.red).frame(width:7,height:7).padding(3)
                    }
                }
        }.buttonStyle(.plain).help("待处理与提醒").accessibilityLabel("待处理与提醒，\(pending) 项待处理，\(unread) 条未读")
            .popover(isPresented:$open) {
                InboxList(store:store,rooms:rooms,entries:entries,reviews:reviews) { entry in
                    open = false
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
    var reviews: [WorkItemRecord] = []
    @Environment(\.dismiss) private var dismiss
    let select: (InboxEntry) -> Void

    var body: some View {
        let health = ModelHealthNotice.collect(store.managers.compactMap { manager -> Assistant? in
            guard manager["modelHealthReminders"] != nil, let data = try? JSONEncoder().encode(manager) else { return nil }
            return try? JSONDecoder().decode(Assistant.self, from: data)
        }, user: store.user)
        VStack(alignment:.leading,spacing:10) {
            Text("待处理与提醒").fontWeight(.medium)
            if health.isEmpty && entries.isEmpty && reviews.isEmpty { Text("已加载的消息中暂无待处理项或提醒").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    LazyVStack(spacing:12) {
                        ForEach(health) { notice in
                            VStack(alignment: .leading) {
                                Text(notice.title).font(.headline)
                                Text(notice.detail)
                                Text(notice.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(reviews) { task in
                            Button { dismiss(); store.openTask(task) } label: {
                                HStack {
                                    Text(task.title).lineLimit(2)
                                    Spacer()
                                    Text("待验收").font(.caption).foregroundStyle(Color.pendingTool)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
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
