import SwiftUI
import ATCore

struct AgentCards: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let message: ChatMessage
    let tools: [Object]
    var body: some View {
        if !tools.isEmpty {
            ToolProcess(steps:tools.enumerated().map { ToolActivity($0.element,index:$0.offset) },
                        phase:store.feeds[room.id]?.phases[message.id],expanded:Binding(get:{
                            store.expandedTools[room.id]?.contains(message.id) == true
                        },set:{ open in
                            if open { store.expandedTools[room.id,default:[]].insert(message.id) }
                            else { store.expandedTools[room.id]?.remove(message.id) }
                        }))
        }
        if message.taskArtifact == nil,let task = store.linkedTask(message,in:room.id) {
            AssignmentCard(store:store,task:task,room:room,message:message)
        } else if message.assignment != nil {
            HStack {
                Label("任务已派发，详情待同步",systemImage:"briefcase")
                Button("刷新") {
                    if let s = store.session { Task { await store.refresh(s) } }
                }
            }.font(.caption)
        }
        ForEach(Array(message.blocks.enumerated()),id:\.offset) { _,block in
            if let review = ReviewReport(block) {
                ReviewCard(store:store,room:room.id,message:message,report:review)
                    .id(feedVersion)
            } else if ["workflow","progress","task"].contains(block.text("type")) {
                let steps = block.rows("steps") + block.rows("subagents")
                DisclosureGroup(block["title"]?.string ?? "任务进度") {
                    if !steps.isEmpty {
                        ForEach(Array(steps.enumerated()),id:\.offset) { _,step in
                            HStack {
                                Text(step["title"]?.string ?? step.text("name"))
                                Spacer()
                                Text(WorkItemRecord(step).stage)
                            }
                        }
                    } else { Text(JSONValue.object(block).formatted).textSelection(.enabled) }
                }
            }
        }
        if let approval = Approval(message:message,roomID:room.id) {
            DecisionCard(store:store,decision:.approval(approval),message:message)
        }
        ForEach(QuestionRequest.parse(message,roomID:room.id)) { request in
            DecisionCard(store:store,decision:.question(request),message:message)
        }
    }
    private var feedVersion: String { store.feeds[room.id]?.latestID[message.id] ?? message.id }
}

private struct AssignmentCard:View {
    let store:Workspace
    let task:WorkItemRecord
    let room:ChatRoom
    let message:ChatMessage

    var body:some View {
        let progress = AssignmentProgress(task:task,records:store.records,complete:store.taskIndexComplete)
        VStack(alignment:.leading,spacing:6) {
            Button { store.openTask(task) } label: {
                HStack {
                    Label(task.title,systemImage:"briefcase").multilineTextAlignment(.leading)
                    Spacer(minLength:4)
                    Text(progress.awaitingReview ? "等待负责人验收" : task.stage).font(.caption).foregroundStyle(.secondary).fixedSize()
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("查看任务详情")
            if message.assignment != nil || message.body.contains("TASK_ASSIGNED:") {
                let by = room.members[message.sender] ?? message.sender
                Text(task.owner.isEmpty ? "\(by) 派发" : "\(by) 派发给 \(task.owner)").font(.caption).foregroundStyle(.secondary)
            } else if !task.owner.isEmpty {
                Text("负责人 · " + task.owner).font(.caption).foregroundStyle(.secondary)
            }
            if let current = progress.current {
                Text(current.stage + " · " + current.title).font(.caption).lineLimit(2)
            }
            if let total = progress.total {
                HStack {
                    ProgressView(value:Double(progress.done),total:Double(total)).tint(Color.running)
                    Text("\(progress.done) / \(total) 步已完成").monospacedDigit().fixedSize()
                }.font(.caption)
            }
            let source = task.sourceRoom
            if !source.isEmpty || (!task.room.isEmpty && task.room != room.id) {
                HStack {
                    if source == room.id { Text("来源 · 本会话").foregroundStyle(.secondary) }
                    else if !source.isEmpty,source != task.room,store.matrix.rooms[source] != nil,store.canAccessRoom(source) {
                        Button("来源会话") { store.openRoom(source) }
                    }
                    if !task.room.isEmpty,task.room != room.id,store.canAccessRoom(task.room),
                       store.matrix.rooms[task.room] != nil || store.isArchived(task.room) {
                        Button("协作房间") { Task { await store.openHistory(task.room) } }
                    }
                }.font(.caption).controlSize(.small)
            }
        }.padding(10).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
    }
}

extension Workspace {
    func task(for link: CollaborationLink) -> WorkItemRecord? {
        let matches = records.filter { $0.key == link.key && $0.room == link.room }
        return matches.count == 1 ? matches.first : nil
    }

    func chatFile(_ message:ChatMessage,in room:String) -> WorkFile? {
        guard let data = message.taskArtifact,agentIDs.contains(message.sender),
              let task = linkedTask(message,in:room),!task.workflowNode,
              WorkFile.safePath(data.text("name")) != nil,
              data.text("artifactId").wholeMatch(of:#/[0-9a-f]{64}/#) != nil,
              data.text("version").wholeMatch(of:#/[0-9a-f]{64}/#) != nil else { return message.media }
        if data["sensitive"] == .bool(true) {
            guard !data.text("team").isEmpty else { return nil }
        } else {
            guard data.text("kind") == "output",message.content.text("msgtype") == "m.file",
                  message.media?.name == (data.text("name") as NSString).lastPathComponent else { return message.media }
        }
        return WorkFile(source:.task(task,data),path:data.text("name"),size:data["size"]?.bytes ?? message.media?.size ?? 0)
    }

    func linkedTask(_ message: ChatMessage,in room: String) -> WorkItemRecord? {
        if let notice = message.assignment {
            let key = notice.text("task_id"),root = notice.text("main_task_id"),project = notice.text("project_id")
            let matching = records.filter {
                $0.key == key && (root.isEmpty || $0.root == root) && (project.isEmpty || $0.project == project)
                    && ($0.room == room || $0.sourceRoom == room)
            }
            return matching.count == 1 ? matching.first : nil
        }
        if message.content["org.agentteams.task_artifact"] == nil,let link = message.collaboration {
            return task(for:link)
        }
        guard let id = message.mentionedTask else { return nil }
        let matches = records.filter { $0.key == id }
        let scoped = matches.filter { $0.room == room || $0.sourceRoom == room }
        if let artifact = message.taskArtifact {
            let team = artifact.text("team")
            let owners = scoped.filter { team.isEmpty || $0.team == team }
            return owners.count == 1 ? owners.first : nil
        }
        return scoped.count == 1 ? scoped.first : matches.count == 1 ? matches.first : nil
    }
}

struct QuestionView: View {
    let request: QuestionRequest
    let actor: String
    @Binding var draft: QuestionDraft
    let submit: (String,Object)->Void

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            ForEach(request.questions) { question in
                HStack {
                    Text(question.text)
                    if question.multiSelect { Text("可多选").font(.caption).foregroundStyle(.secondary) }
                }
                if !question.options.isEmpty {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:125),alignment:.leading)],alignment:.leading,spacing:5) {
                        ForEach(question.options) { option in
                            let active = draft.selected[question.id]?.contains(option.id) == true
                            Button {
                                if active { draft.selected[question.id]?.remove(option.id) }
                                else if question.multiSelect { draft.selected[question.id,default:[]].insert(option.id) }
                                else { draft.selected[question.id] = [option.id] }
                            } label: {
                                Label(option.label,systemImage:question.multiSelect ? (active ? "checkmark.square.fill" : "square") : (active ? "largecircle.fill.circle" : "circle"))
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(6)
                                    .background(active ? Color.lime.opacity(0.24) : Color.surface,in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(.plain).accessibilityValue(active ? "已选中" : "未选中")
                        }
                    }
                }
                TextField(question.options.isEmpty ? "请输入答复" : "补充说明",text:Binding(get:{draft.custom[question.id] ?? ""},set:{draft.custom[question.id] = $0}),axis:.vertical)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder)
            }
            let response = request.response(selected:draft.selected,custom:draft.custom,actor:actor)
            Button("提交答复") {
                if let response,!request.expired { submit(response.0,response.1) }
            }.buttonStyle(Primary()).controlSize(.small).disabled(response == nil).frame(maxWidth:.infinity,alignment:.trailing)
        }
    }
}
