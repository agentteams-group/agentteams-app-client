import SwiftUI
import ATCore

struct AssistantIdentity: View {
    let store: AppStore
    let roomID: String
    let name: String
    let role: String
    let online: Bool?
    var staticAvatar = false
    let onTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var nodding = false

    var body: some View {
        let peer = store.assistantRooms.first { $0.id == roomID }?.target
        let agent = store.allAssistants.first { $0.matrixUserID == peer }
        let (mode,until) = activity(agent)
        let still = staticAvatar || reduceMotion || scene != .active || mode != .working
        Button {
            onTap()
            guard !still, !nodding else { return }
            nodding = true
        } label: {
            VStack(spacing:2) {
                TimelineView(.animation(minimumInterval:1/24,paused:still)) { clock in
                    let phase = still ? 0 : clock.date.timeIntervalSinceReferenceDate * .pi / 0.945
                    AssistantMotionView(api:store.api,session:store.session,name:agent?.name ?? "",motion:mode,workingUntil:until,size:32) {
                        Avatar(store:store,roomID:roomID,side:32)
                    }.id([roomID,agent?.name,store.session?.id.uuidString,store.session?.dashboardID?.uuidString])
                        .shadow(color:.black.opacity(0.12),radius:5,y:2)
                        .rotation3DEffect(.degrees(14 * sin(phase)),axis:(x:0,y:1,z:0))
                        .rotation3DEffect(.degrees(nodding && !still ? -20 : 5 * sin(phase * 2)),axis:(x:1,y:0,z:0))
                        .offset(y:nodding && !still ? 2 : sin(phase * 2) * 1.5)
                        .animation(.spring(duration:0.32),value:nodding)
                }
                Text(name).font(.meta).fontWeight(.semibold).lineLimit(1)
                    .frame(maxWidth:staticAvatar ? 106 : nil)
                    .padding(.horizontal,9).padding(.vertical,2).foregroundStyle(Color.ink).background(Color.surface,in:Capsule())
                    .overlay { Capsule().strokeBorder(Color.line) }
            }.padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .fixedSize(horizontal:true,vertical:true)
            .offset(y:7)
            .accessibilityIdentifier("chat.heading").accessibilityLabel(name + "、" + role)
            .accessibilityHint(online == false ? "助手不在线，轻点查看设置" : "助手设置")
            .task(id:nodding) {
                guard nodding else { return }
                try? await Task.sleep(for:.milliseconds(220))
                nodding = false
            }
    }

    private func activity(_ agent:Assistant?) -> (AssistantMotion,Date) {
        guard online == true, !store.reconnecting, store.matrix.nextBatch != nil, let agent, let peer = agent.matrixUserID,
              let room = store.matrix.rooms[roomID], let user = store.session?.userID else { return (.still,.distantPast) }
        let runs = store.active(roomID).filter { $0.agent == peer }
        let messages = room.messages
        let waiting = runs.contains { store.stopping($0,room:roomID) } || messages.reversed().contains { message in
            guard message.sender == peer else { return false }
            if let a = Approval(message:message,roomID:roomID), store.status(a) == .pending { return true }
            return QuestionRequest.parse(message,roomID:roomID).contains { store.status($0) == .pending }
        }
        let pending = room.awaitingAssistantReply(in:messages,user:user,agents:[peer])
        let busy = !runs.isEmpty || (messages.last?.sender == peer && messages.last?.streaming == true)
        let until = max(room.typingUntil[peer] ?? .distantPast,pending?.assistantWaitDeadline ?? .distantPast)
        return (.resolve(online:true,status:agent.agentStatus,count:agent.runningTaskCount,active:busy,waiting:waiting),until)
    }
}

extension AppStore {
    func conversationStage(_ task: BoardTask) -> TaskStage {
        if ["in_progress","in-progress","active","running"].contains(task.status),
           let progress = taskProgress[task.id], progress.total > 0,
           progress.completed == progress.total { return .review }
        return task.stage
    }
}

struct ConversationStagePicker: View {
    let count: Int
    @Binding var filter: TaskStage?

    var body: some View {
        Picker("任务状态",selection:$filter) {
            Text("全部 \(count)").tag(TaskStage?.none)
            ForEach([TaskStage.active,.review,.completed],id:\.self) { state in
                Text(state.rawValue).tag(Optional(state))
            }
        }.pickerStyle(.segmented)
    }
}

struct ConversationTaskSection: View {
    let store: AppStore
    let tasks: [BoardTask]
    let roomID: String
    @Binding var context: Bool
    @State private var filter: TaskStage?

    var body: some View {
        let visible = tasks.filter { filter == nil || store.conversationStage($0) == filter }
        Section("关联任务") {
            ConversationStagePicker(count:tasks.count,filter:$filter)
            if visible.isEmpty { Text("暂无对应任务").foregroundStyle(Color.muted) }
            ForEach(visible) { task in
                card(task).buttonStyle(.borderless)
            }
        }
    }

    private func card(_ task: BoardTask) -> some View {
        let state = store.conversationStage(task)
        let records = store.taskIndex.filter { task.belongsToSameProject(as:$0) }
        let children = records.filter { ($0.main_task_id ?? $0.parent_task_id) == task.taskID && $0.task_kind == "execution" }
        let record = records.first { $0.task_id == task.taskID }
        let tint: Color = state == .completed ? .rgb(0x29CA65) : state == .review ? .orange : state == .active ? .blue : state.color
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                if state == .active { ProgressView().controlSize(.small).tint(tint) }
                if state == .completed { Image(systemName:"checkmark.circle") }
                Text(state == .review ? state.rawValue : TaskStage.label(task.status))
                    .foregroundStyle(state == .completed ? Color.paired(0x107637, 0x69E695) : tint)
                Spacer()
                if let created = TaskEvent.date(record?.created_at) {
                    Text(created,format:.dateTime.month().day().hour().minute()).foregroundStyle(Color.muted)
                }
            }.font(.meta).foregroundStyle(tint)
            Text(task.title).font(.bar).lineLimit(2)
            if let progress = store.taskProgress[task.id], progress.total > 0 {
                ProgressView(value:Double(progress.completed),total:Double(progress.total)).tint(tint)
                DisclosureGroup("子任务 \(progress.completed)/\(progress.total)") {
                    ForEach(children,id:\.task_id) { child in
                        HStack {
                            Status(value:child.status ?? "")
                            Text(child.title ?? child.task_id)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.font(.meta).disabled(children.isEmpty)
            }
            HStack {
                if let id = task.roomID, id != roomID, store.matrix.rooms[id] != nil {
                    Button("进入协作房间") { context = false; store.openRoom(id,name:task.title) }
                }
                Spacer()
                Button("查看详情") { context = false; store.path.append(.task(task.id)) }
            }.font(.meta)
        }.padding(.vertical,4)
    }
}
