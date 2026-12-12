import SwiftUI
import ATCore

struct RoomInfo: View {
    let store: Workspace
    let room: ChatRoom
    let row: Conversation
    @Binding var open: Bool
    @Binding var destination: String?
    @State private var tab = "成员"

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(row.title).fontWeight(.medium).lineLimit(1)
                Spacer()
                Button("返回聊天") { open = false }.controlSize(.small)
            }
            Picker("会话详情",selection:$tab) {
                ForEach(["成员","任务","文件","活动"],id:\.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    switch tab {
                    case "任务": tasks
                    case "文件": files
                    case "活动": activity
                    default: members
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(room.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
        }.frame(width:334,height:346).padding()
    }

    @ViewBuilder var members: some View {
        Text("会话成员 · \(room.members.count)").font(.caption).foregroundStyle(.secondary)
        ForEach(room.members.keys.sorted(),id:\.self) { id in
            HStack {
                let name = room.members[id] ?? id
                Avatar(store:store,name:name,pictures:[store.portrait(id,in:room)],size:30)
                VStack(alignment:.leading,spacing:2) {
                    Text(name).lineLimit(1)
                    Text(id).font(.caption).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                }
                Spacer()
                Text(role(id)).font(.caption).foregroundStyle(.secondary)
            }
        }
        if row.assistant,let scope = store.reminderScope(room.id) {
            Divider()
            ReminderSettings(store:store,roomID:room.id,scope:scope).id(scope)
        }
    }

    func role(_ id: String) -> String {
        if let agent = (store.managers + store.workers).first(where:{ $0.text("matrixUserID") == id }) {
            if store.teams.contains(where:{ $0.text("leaderName") == agent.text("name") }) { return "团队助手" }
            return store.managers.contains(where:{ $0.text("matrixUserID") == id }) ? "平台助手" : "Worker"
        }
        let account = id == store.user ? store.profile?.name : store.humans.first(where:{ $0.text("matrixUserID") == id })?["name"]?.string
        if store.teams.contains(where:{
            ($0.text("teamRoomID") == room.id || $0.text("leaderDMRoomID") == room.id)
            && ($0["admin"]?.object?.text("matrixUserID") == id ||
                (account != nil && $0["admin"]?.object?["name"]?.string == account))
        }) { return "团队管理员" }
        return id == store.user ? "你" : "成员"
    }

    @ViewBuilder var tasks: some View {
        let items = store.records.filter { $0.room == room.id || $0.raw.text("source_room_id") == room.id }
        if items.isEmpty { Text("暂无关联任务").foregroundStyle(.secondary) }
        ForEach(items) { item in
            Button {
                open = false
                store.openTask(item)
            } label: {
                HStack {
                    Label(item.title,systemImage:item.parent.isEmpty ? "briefcase" : "arrow.turn.down.right").lineLimit(2)
                    Spacer()
                    Text(item.stage).font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    var messages: [ChatMessage] { room.encrypted ? [] : store.feeds[room.id]?.bubbles.map(\.message) ?? [] }

    @ViewBuilder var files: some View {
        let entries = messages.reversed().compactMap { item -> WorkFile? in
            if let media = item.media { return media }
            guard store.agentIDs.contains(item.sender),let data = item.content["org.agentteams.task_artifact"]?.object,
                  let task = store.linkedTask(item,in:room.id) else { return nil }
            return WorkFile(source:.task(task,data),path:data.text("name"),size:data["size"]?.bytes ?? 0)
        }
        Text("已加载的会话附件和产物 · \(entries.count)").font(.caption).foregroundStyle(.secondary)
        ForEach(Array(entries.enumerated()),id:\.offset) { _,file in
            FileRow(file:file) { open = false; store.preview = file }
        }
    }

    @ViewBuilder var activity: some View {
        let events = messages.reversed().filter { item in
            item.notice(for:store.user) != nil || item.mentionedTask != nil ||
                item.content["org.agentteams.approval"] != nil || !item.blocks.isEmpty || item.media != nil
        }
        Text("已加载的会话活动 · \(events.count)").font(.caption).foregroundStyle(.secondary)
        ForEach(events) { item in
            Button {
                open = false
                destination = item.id
            } label: {
                HStack {
                    let name = room.members[item.sender] ?? item.sender
                    Avatar(store:store,name:name,pictures:[store.portrait(item.sender,in:room)],size:26)
                    VStack(alignment:.leading,spacing:3) {
                        HStack {
                            Text(name).lineLimit(1)
                            Spacer()
                            Text(Date(timeIntervalSince1970:item.timestamp/1000),style:.date).font(.caption)
                        }
                        Text(item.body.isEmpty ? (item.media?.name ?? "执行过程") : item.body)
                            .lineLimit(2).foregroundStyle(.secondary).font(.callout)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}
