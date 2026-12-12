import SwiftUI
import ATCore

struct AgentCards: View {
    @Bindable var store: Workspace
    let room: ChatRoom
    let message: ChatMessage
    let all: [ChatMessage]
    var body: some View {
        let tools = message.blocks.filter { ["tool_call","tool_result","thinking","workflow","progress","task"].contains($0.text("type")) }
        if !tools.isEmpty {
            DisclosureGroup {
                ForEach(Array(tools.enumerated()),id:\.offset) { _, block in
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Text(block["name"]?.string ?? block["tool_name"]?.string ?? block["title"]?.string ?? block.text("type"))
                            Spacer()
                            Text(block.text("status")).foregroundStyle(block.text("status") == "failed" ? Color.red : .secondary)
                        }
                        ForEach(["content","text","arguments","input","result","output","error"],id:\.self) { key in
                            if let value = block[key] {
                                Text(value.string ?? String(decoding:(try? JSONEncoder().encode(value)) ?? Data(),as:UTF8.self))
                                    .font(.system(size:12,design:.monospaced)).textSelection(.enabled)
                            }
                        }
                    }.padding(.vertical,4)
                }
            } label: {
                Label("执行过程 · \(tools.count) 项",systemImage:"wrench.and.screwdriver")
            }.padding(11).overlay(RoundedRectangle(cornerRadius:10).stroke(Color.secondary.opacity(0.22)))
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
