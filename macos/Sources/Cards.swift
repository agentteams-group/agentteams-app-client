import SwiftUI
import ATCore

struct AgentCards: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let message: ChatMessage
    let all: [ChatMessage]
    var body: some View {
        let tools = message.blocks.filter { ["tool_call","tool_result","thinking","error"].contains($0.text("type")) }
        if !tools.isEmpty {
            DisclosureGroup {
                ForEach(Array(tools.enumerated()),id:\.offset) { _, block in
                    ToolStep(block:block)
                }
            } label: {
                HStack {
                    Label("执行过程",systemImage:"wrench.and.screwdriver")
                    Spacer()
                    if let active = tools.last(where:{$0.text("status") == "running"}) {
                        Text(active.text("tool_name") + " · 进行中").lineLimit(1)
                    }
                    let failures = tools.filter { $0.text("status") == "failed" || $0.text("type") == "error" }.count
                    Text("\(tools.filter { $0.text("type") == "tool_call" }.count) 次调用").foregroundStyle(.secondary)
                    if failures > 0 { Text("\(failures) 异常").foregroundStyle(.orange) }
                }.font(.system(size:13))
            }.padding(.horizontal,10).padding(.vertical,7).overlay(RoundedRectangle(cornerRadius:9).stroke(Color.secondary.opacity(0.22)))
        }
        if let task = linkedTask {
            Button { store.openTask(task) } label: {
                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        Label(task.title,systemImage:"briefcase")
                        Spacer()
                        Text(task.stage).foregroundStyle(.secondary)
                    }
                    Text(task.owner).font(.caption)
                    let children = store.records.filter { $0.parent == task.key && $0.group == task.group }
                    if !children.isEmpty {
                        let count = children.filter { $0.stage == "已完成" }.count
                        ProgressView("\(count) / \(children.count) 步已完成",value:Double(count),total:Double(children.count)).font(.caption)
                    }
                }.padding(10).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
            }.buttonStyle(.plain)
            if let file = message.content["org.agentteams.task_artifact"]?.object {
                let entry = WorkFile(source:.task(task,file),path:file.text("name"),size:file["size"]?.bytes ?? 0)
                FileRow(file:entry) { store.preview = entry }
            }
        }
        ForEach(Array(message.blocks.enumerated()),id:\.offset) { _,block in
            if block.text("type") == "review.report" {
                ReviewCard(store:store,room:room.id,report:block)
            } else if ["workflow","progress","task"].contains(block.text("type")) {
                let steps = block.rows("steps") + block.rows("subagents")
                DisclosureGroup(block["title"]?.string ?? "任务进度") {
                    if !steps.isEmpty {
                        ForEach(Array(steps.enumerated()),id:\.offset) { _,step in
                            HStack {
                                Text(step["title"]?.string ?? step.text("name"))
                                Spacer()
                                Text(TaskStage(status:step.text("status")).rawValue)
                            }
                        }
                    } else { Text(JSONValue.object(block).formatted).textSelection(.enabled) }
                }
            }
        }
        if let approval = Approval(message:message,roomID:room.id) {
            VStack(alignment:.leading,spacing:9) {
                Label("工具审批 · \(approval.tool)",systemImage:"checkmark.shield").fontWeight(.medium)
                if !approval.parameters.isEmpty {
                    DisclosureGroup("查看工具参数") { Text(approval.parameters).textSelection(.enabled) }.font(.caption)
                }
                if let status = terminal(approval) {
                    Text(status).foregroundStyle(.secondary)
                } else if approval.expired { Text("已过期") }
                else if store.submitting.contains(approval.id) { Text("正在提交…") }
                else if store.submitted.contains(approval.id) || answered(approval.requestID) {
                    Text("已提交 · 等待回执")
                } else {
                    HStack {
                        Button("拒绝") { decide(approval,false) }
                        Spacer()
                        Button("允许本次") { decide(approval,true) }.buttonStyle(Primary())
                    }
                }
            }.padding(12).background(Color.orange.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
        }
        ForEach(QuestionRequest.parse(message,roomID:room.id)) { request in
            if request.resolved(in:all) { Text("提问已结束") }
            else if request.expired { Text("提问已过期") }
            else if store.submitted.contains(request.id) || answered(request.requestID) { Text("答复已提交") }
            else {
                QuestionView(request:request,actor:store.user) { text,data in submit(request.id,text,data) }
                    .disabled(store.submitting.contains(request.id))
                if store.submitting.contains(request.id) { Text("正在提交…") }
            }
        }
    }

    func answered(_ request:String) -> Bool {
        all.contains { $0.sender == store.user && $0.reply == message.id &&
            $0.content["com.agentteams.answer"]?.object?.text("confirmation_id") == request }
    }
    var linkedTask: WorkItemRecord? {
        guard let id = message.mentionedTask else { return nil }
        let matches = store.records.filter { $0.key == id }
        let scoped = matches.filter { $0.room == room.id || $0.raw.text("source_room_id") == room.id }
        return scoped.count == 1 ? scoped.first : matches.count == 1 ? matches.first : nil
    }
    func terminal(_ approval:Approval) -> String? {
        let names = ["approved":"已批准","rejected":"已拒绝","expired":"已过期","cancelled":"已取消"]
        for other in all where other.sender == message.sender {
            guard let d = other.content["org.agentteams.approval"]?.object,
                  d.text("request_id") == approval.requestID, d.text("runtime") == approval.runtime,
                  d.text("context_id") == approval.contextID, let name = names[d.text("status")] else { continue }
            return name
        }
        return nil
    }
    func decide(_ approval: Approval,_ allow: Bool) {
        guard !approval.expired,terminal(approval) == nil else { return }
        submit(approval.id,approval.command(approve:allow),approval.answerContent(approve:allow,actor:store.user))
    }
    func submit(_ key:String,_ body:String,_ data:Object) {
        guard let session = store.session, !store.submitted.contains(key), store.submitting.insert(key).inserted else { return }
        if store.attempts[key]?.0 != data { store.attempts[key] = (data,UUID().uuidString) }
        let transaction = store.attempts[key]!.1
        Task {
            defer { if session.id == store.session?.id { store.submitting.remove(key) } }
            await store.perform { s in
                guard s.id == session.id else { return }
                _ = try await store.api.send(s,room:room.id,body:body,transactionID:transaction,extra:data)
                guard store.session?.id == s.id else { return }
                store.submitted.insert(key)
                store.attempts[key] = nil
            }
        }
    }
}

struct QuestionView: View {
    let request: QuestionRequest
    let actor: String
    let submit: (String,Object)->Void
    @State private var selected: [String:Set<String>] = [:]
    @State private var custom: [String:String] = [:]

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            ForEach(request.questions) { question in
                Text(question.text).fontWeight(.medium)
                ForEach(question.options) { option in
                    let active = selected[question.id]?.contains(option.id) == true
                    Button {
                        if active { selected[question.id]?.remove(option.id) }
                        else if question.multiSelect { selected[question.id,default:[]].insert(option.id) }
                        else { selected[question.id] = [option.id] }
                    } label: {
                        Label(option.label,systemImage:active ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain)
                }
                TextField("补充说明",text:Binding(get:{custom[question.id] ?? ""},set:{custom[question.id] = $0}))
            }
            let response = request.response(selected:selected,custom:custom,actor:actor)
            Button("提交答复") {
                if let response,!request.expired { submit(response.0,response.1) }
            }.buttonStyle(Primary()).disabled(response == nil)
        }.padding(12).background(Color.orange.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
    }
}
