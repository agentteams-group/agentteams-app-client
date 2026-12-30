import SwiftUI
import ATCore

struct RoomInfo: View {
    let store: Workspace
    let room: ChatRoom
    let row: Conversation
    @Binding var open: Bool
    @Binding var destination: String?
    @Binding var tab:String
    @State private var taskStage = "全部"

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
            .onChange(of:tab,initial:true) { _,value in
                if value == "任务" { store.taskUpdates.pending[room.id] = nil }
            }
    }

    @ViewBuilder var members: some View {
        Text("会话成员 · \(room.members.count)").font(.caption).foregroundStyle(.secondary)
        ForEach(room.members.keys.sorted(),id:\.self) { id in
            HStack {
                let name = room.members[id] ?? id
                Avatar(store:store,name:name,pictures:[store.portrait(id,in:room)],size:30)
                VStack(alignment:.leading,spacing:2) {
                    Text(name).lineLimit(1)
                    if store.managers.first?.text("matrixUserID") != id {
                        Text(id).font(.caption).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                    }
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
            return store.managers.contains(where:{ $0.text("matrixUserID") == id }) ? "AgentTeams 平台助手" : "Worker"
        }
        let account = id == store.user ? store.profile?.name : store.humans.first(where:{ $0.text("matrixUserID") == id })?["name"]?.string
        if store.teams.contains(where:{
            ($0.text("teamRoomID") == room.id || $0.text("leaderDMRoomID") == room.id)
            && $0.administered(by:id,account:account)
        }) { return "团队管理员" }
        return id == store.user ? "你" : "成员"
    }

    @ViewBuilder var tasks: some View {
        let records = store.records
        Picker("任务状态",selection:$taskStage) {
            ForEach(["全部","进行中","待验收","已完成"],id:\.self) { Text($0) }
        }.labelsHidden().pickerStyle(.segmented)
        let children = Dictionary(grouping:records.filter { !$0.parent.isEmpty }) { $0.group + "/" + $0.parent }
        let items = store.roomTasks(room.id).map { item in
            let progress = AssignmentProgress(task:item,records:children[item.id] ?? [],complete:store.taskIndexComplete)
            return (item:item,progress:progress,stage:progress.awaitingReview ? "待验收" : item.stage)
        }.filter { taskStage == "全部" || $0.stage == taskStage }
        if items.isEmpty { Text("暂无关联任务").foregroundStyle(.secondary) }
        ForEach(items,id:\.item.id) { row in
            let item = row.item
            let progress = row.progress
            Button {
                open = false
                store.openTask(item)
            } label: {
                VStack(alignment:.leading,spacing:3) {
                    HStack {
                        Label(item.title,systemImage:item.parent.isEmpty ? "briefcase" : "arrow.turn.down.right").lineLimit(2)
                        Spacer()
                        if row.stage == "已完成" { Image(systemName:"checkmark.circle").foregroundStyle(Color(red:0.16,green:0.79,blue:0.40)) }
                        if row.stage == "进行中" { ProgressView().controlSize(.small) }
                        Text(row.stage).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text([item.owner,item.team].filter { !$0.isEmpty }.joined(separator:" · "))
                        Spacer()
                        if let total = progress.total { Text("\(progress.done) / \(total) 个节点") }
                    }.font(.caption).foregroundStyle(Color.muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    var messages: [ChatMessage] { room.encrypted ? [] : store.feeds[room.id]?.bubbles.map(\.message) ?? [] }

    @ViewBuilder var files: some View {
        let entries = messages.reversed().filter { store.chatFile($0,in:room.id) != nil }
        Text("已加载的会话附件和产物 · \(entries.count)").font(.caption).foregroundStyle(.secondary)
        ForEach(entries) { message in
            if let file = store.chatFile(message,in:room.id) {
                VStack(alignment:.leading,spacing:2) {
                    FileRow(file:file) { open = false; store.preview = file }
                    HStack {
                        Text(room.members[message.sender] ?? message.sender).lineLimit(1)
                        Text(Date(timeIntervalSince1970:message.timestamp/1000),format:.dateTime.month().day().hour().minute())
                    }.font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
        if room.previousBatch != nil {
            Button("加载更早消息") { Task { await store.older(room.id) } }
                .disabled(store.hydrating.contains(room.id))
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
