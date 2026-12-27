import SwiftUI
import ATCore

enum Decision {
    case approval(Approval)
    case question(QuestionRequest)

    var roomID: String {
        switch self { case .approval(let a): return a.roomID; case .question(let q): return q.roomID }
    }
    var key: String {
        switch self {
        case .approval(let a): return "approval/" + a.id
        case .question(let q): return "question/" + q.id
        }
    }
    var deadline: Date? {
        let ms: Double?
        switch self { case .approval(let a): ms = a.expiresAt; case .question(let q): ms = q.responseDeadline }
        return ms.map { Date(timeIntervalSince1970:$0 / 1000) }
    }

    func ownReply(_ message: ChatMessage,user: String) -> Bool {
        guard message.sender == user,let value = message.content["com.agentteams.answer"]?.object else { return false }
        let id = value.text("confirmation_id")
        // Dashboard uses m.reference. A thread root by itself does not answer a card.
        let relation = message.content["m.relates_to"]?.object
        let target = message.reply ?? (relation?.text("rel_type") == "m.reference" ? relation?.text("event_id") : nil)
        switch self {
        case .approval(let a):
            guard a.taskID == nil, target == a.eventID,id == a.requestID,["approved","rejected"].contains(value.text("answer")),
                  value["agent_id"] == nil || value.text("agent_id") == a.sender else { return false }
            return !a.structuredReply || (value.text("kind") == "tool_approval" &&
                value.text("agent_id") == a.sender && value.text("context_id") == a.contextID)
        case .question(let q):
            return target == q.eventID && value.text("kind") == "ask_user" &&
                id == q.requestID && value.text("agent_id") == q.sender
        }
    }

    func recipient(_ source:ChatMessage) -> String? {
        guard case .question(let q) = self else { return nil }
        let block = source.content["org.agentteams.run"]?.object?.rows("blocks").first {
            $0.text("type") == "confirmation" && $0.text("confirmation_id") == q.requestID
        }
        guard let target = block?["requested_of"]?.string,!target.isEmpty else { return nil }
        return target
    }

    func receipt(_ message: ChatMessage) -> DecisionStatus? {
        switch self {
        case .approval(let a):
            guard message.sender == a.sender,let d = message.content["org.agentteams.approval"]?.object,
                  d["version"] == .number(1),d.text("request_id") == a.requestID,
                  d.text("runtime") == a.runtime,d.text("context_id") == a.contextID else { return nil }
            return ["approved":.approved,"rejected":.rejected,"expired":.expired,"cancelled":.cancelled][d.text("status")]
        case .question(let q):
            guard message.sender == q.sender,let run = message.content["org.agentteams.run"]?.object,
                  run.text("version") == "1" else { return nil }
            for block in run.rows("blocks") where block.text("type") == "confirmation" && block.text("confirmation_id") == q.requestID {
                if let result = ["answered":DecisionStatus.answered,"expired":.expired,"cancelled":.cancelled][block.text("status")] {
                    return result
                }
            }
            return nil
        }
    }
}

enum DecisionStatus: String {
    case pending = "待处理", sending = "正在提交…", submitted = "已提交 · 等待回执"
    case approved = "已批准", rejected = "已拒绝", answered = "已答复", expired = "已过期", cancelled = "已取消"
    case archived = "已归档", unavailable = "请求已更新或不可用", retry = "上次提交失败，可重试"
    case readOnly = "只读 · 无法提交"
    case otherRecipient = "等待指定成员答复"
    var actionable: Bool { self == .pending || self == .retry }
}

struct QuestionDraft {
    var selected: [String:Set<String>] = [:]
    var custom: [String:String] = [:]
}

extension QuestionRequest {
    func summary(_ answer:Object) -> [String:String] {
        var lines:[String:String] = [:]
        for response in answer.rows("responses") {
            guard let question = questions.first(where:{ $0.id == response.text("id") }) else { continue }
            let selected = Set(response["selected"]?.strings ?? [])
            var parts = question.options.filter { selected.contains($0.id) }.map(\.label)
            let text = response.text("custom").trimmingCharacters(in:.whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
            if !parts.isEmpty { lines[question.id] = parts.joined(separator:"；") }
        }
        return lines
    }
}

extension Workspace {
    func answer(_ item:Decision,source:ChatMessage) -> Object? {
        guard canAccessRoom(item.roomID),let room = matrix.rooms[item.roomID],!room.encrypted,
              let feed = feeds[item.roomID],agentIDs.contains(source.sender),
              feed.messages.contains(where:{ $0.id == source.id && $0.sender == source.sender && $0.content == source.content })
        else { return nil }
        if let reply = feed.messages.first(where:{ $0.timestamp >= source.timestamp && item.ownReply($0,user:user) }) {
            return reply.content["com.agentteams.answer"]?.object
        }
        // Bridge the send response to /sync. Never replace a redaction with local text.
        guard let sent = submitted[item.key],sent.source == source.id,room.events[sent.event] == nil,
              !room.events.values.contains(where:{ $0.type == "m.room.redaction" && ($0.redacts ?? $0.content["redacts"]?.string) == sent.event })
        else { return nil }
        return sent.answer
    }

    func status(_ item: Decision,source: ChatMessage) -> DecisionStatus {
        let id = item.roomID
        guard let feed = feeds[id],agentIDs.contains(source.sender),
              let current = feed.messages.first(where: { $0.id == source.id }),
              current.sender == source.sender,current.content == source.content else { return .unavailable }
        var delivered = submitted[item.key]?.source == source.id
        for message in feed.messages where message.timestamp >= source.timestamp {
            if let receipt = item.receipt(message) { return receipt }
            if item.ownReply(message,user:user) { delivered = true }
        }
        if let deadline = item.deadline,deadline <= Date() { return .expired }
        if delivered { return .submitted }
        if submitting.contains(item.key) { return .sending }
        if archived.contains(where:{ $0.text("room_id") == id }) { return .archived }
        if !canAccessRoom(id) || matrix.rooms[id]?.encrypted != false { return .unavailable }
        if !canPost(id) { return .readOnly }
        if let target = item.recipient(source),target != user,profile?.isControllerAdmin != true { return .otherRecipient }
        return attempts[item.key] != nil ? .retry : .pending
    }

    func submit(_ decision: Decision,source: ChatMessage,sessionID: UUID,body: String,data: Object,taskChoice: Bool? = nil) async {
        let key = decision.key
        guard let s = session,s.id == sessionID,status(decision,source:source).actionable,
              submitting.insert(key).inserted else { return }
        defer { if session?.id == sessionID { submitting.remove(key) } }
        if case .approval(let card) = decision, card.taskID != nil {
            guard let choice = taskChoice else { return }
            await perform { _ in
                try await api.decideTask(s, approval: card, allow: choice)
                guard session?.id == sessionID else { return }
                submitted[key] = (source.id, source.id, [:])
            }
            return
        }
        let transaction = attempts[key].flatMap { $0.0 == data ? $0.1 : nil } ?? UUID().uuidString
        attempts[key] = (data,transaction)
        await perform { _ in
            let target = source.sender
            let prefix = target.prefix { $0 != ":" }
            var content = data
            if var answer = content["com.agentteams.answer"]?.object {
                answer["agent_id"] = .string(target)
                content["com.agentteams.answer"] = .object(answer)
            }
            let event = try await api.send(s,room:decision.roomID,body:"\(prefix) \(body)",transactionID:transaction,
                                           mention:target,extra:content)
            guard session?.id == sessionID,matrix.rooms[decision.roomID] != nil else { return }
            submitted[key] = (source.id,event,content["com.agentteams.answer"]?.object ?? [:])
            attempts[key] = nil
            questionDrafts[key] = nil
        }
    }
}

struct DecisionCard: View {
    @Bindable var store: Workspace
    let decision: Decision
    let message: ChatMessage
    @State var expanded = false

    var body: some View {
        if let deadline = decision.deadline, deadline > Date() {
            TimelineView(.explicit([Date(),deadline])) { _ in sizedCard }
        } else { sizedCard }
    }

    @ViewBuilder private var sizedCard: some View {
        switch decision {
        case .approval:
            card.frame(maxWidth:420,alignment:.leading)
        case .question:
            card
        }
    }

    var card: some View {
        let status = store.status(decision,source:message)
        return VStack(alignment:.leading,spacing:5) {
            switch decision {
            case .approval(let a):
                approvalBody(a,status:status)
            case .question(let q):
                HStack {
                    Label("请确认",systemImage:"bubble.left")
                    Spacer()
                    statusLabel(status)
                }.font(.system(size:13,weight:.medium))
                if let target = decision.recipient(message) {
                    Text("指定答复人 · " + (target == store.user ? "你" : target))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if status.actionable || status == .sending {
                    let draft = Binding(get:{ store.questionDrafts[decision.key] ?? QuestionDraft() },
                                        set:{ store.questionDrafts[decision.key] = $0 })
                    QuestionView(request:q,actor:store.user,draft:draft) {
                        submit($0,$1)
                    }.disabled(status == .sending)
                } else {
                    let lines = q.summary(store.answer(decision,source:message) ?? [:])
                    let answers = Group {
                        ForEach(q.questions) { question in
                            VStack(alignment:.leading,spacing:3) {
                                Text(question.text).foregroundStyle(.secondary)
                                if let line = lines[question.id] {
                                    Text("你的答复 · " + line).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    let summary = q.questions.compactMap { lines[$0.id] }.joined(separator:" · ")
                    if status == .answered && !summary.isEmpty {
                        DisclosureGroup { answers } label: {
                            Text("你的答复 · " + summary).lineLimit(1)
                        }.disclosureGroupStyle(CompactDisclosure())
                    } else { answers }
                }
            }
            if case .question = decision,status.actionable,let deadline = decision.deadline {
                Text("截止 \(deadline.formatted())").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal,10).padding(.vertical,7)
            .background(status.actionable ? Color.pendingTool.opacity(0.07) : .canvas,in:RoundedRectangle(cornerRadius:9))
    }

    @ViewBuilder private func statusLabel(_ status:DecisionStatus) -> some View {
        if status == .answered || status == .approved {
            Label(status.rawValue,systemImage:"checkmark.circle").font(.system(size:12)).foregroundStyle(Color.running)
        } else {
            Text(status.rawValue).font(.system(size:12)).foregroundStyle(status.actionable ? Color.pendingTool : .muted)
        }
    }

    @ViewBuilder private func approvalBody(_ a:Approval,status:DecisionStatus) -> some View {
        let details = message.content["org.agentteams.approval"]?.object ?? [:]
        let summary = ApprovalSummary(tool:a.tool,data:details)
        let previewCount = min(2,summary.fields.count)
        let extra = summary.fields.count - previewCount
        let tone = ["严重风险","高风险"].contains(summary.severity ?? "") ? Color.danger : Color.pendingTool
        HStack(alignment:.firstTextBaseline,spacing:7) {
            Image(systemName:"checkmark.shield").foregroundStyle(tone)
            Text(summary.title).font(.system(size:14,weight:.medium)).lineLimit(expanded ? nil : 2).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            if status == .pending {
                Text("待审批").font(.system(size:12)).foregroundStyle(Color.pendingTool).fixedSize()
            } else { statusLabel(status).layoutPriority(1) }
        }.accessibilityLabel("工具审批，" + summary.title + "，" + status.rawValue)
        VStack(alignment:.leading,spacing:4) {
            if summary.source != summary.title {
                approvalField("工具",summary.source)
            }
            ForEach(summary.fields.indices.prefix(expanded ? summary.fields.count : previewCount),id:\.self) { index in
                let field = summary.fields[index]
                approvalField(field.label,field.value)
            }
            if summary.fields.isEmpty {
                Text(summary.parameters.isEmpty || summary.parameters == "{}" ? "未提供操作参数，无法确认具体范围。" : "请展开完整参数核对操作范围。")
                    .foregroundStyle(Color.pendingTool)
            }
            if summary.severity != nil || !summary.risk.isEmpty {
                HStack(alignment:.firstTextBaseline,spacing:7) {
                    Text(summary.severity ?? "风险说明").foregroundStyle(summary.severity == "低风险" ? Color.running : tone)
                        .frame(width:54,alignment:.leading)
                    if !summary.risk.isEmpty {
                        Text(verbatim:summary.risk).lineLimit(expanded ? nil : 2).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }
            if status.actionable,let deadline = decision.deadline { approvalField("截止",deadline.formatted()) }
        }.font(.system(size:13)).textSelection(.enabled).padding(.vertical,2)
        Divider()
        HStack(alignment:.top,spacing:6) {
            DisclosureGroup(isExpanded:$expanded) {
                VStack(alignment:.leading,spacing:5) {
                    approvalField("发起方",a.sender)
                    if a.tool != summary.source { approvalField("原始工具",a.tool) }
                    approvalField("运行时",a.runtime)
                    approvalField("请求",a.requestID)
                    if !a.contextID.isEmpty { approvalField("上下文",a.contextID) }
                    if !summary.parameters.isEmpty {
                        Text(verbatim:summary.parameters).font(.system(size:12,design:.monospaced))
                            .frame(maxWidth:.infinity,alignment:.leading).padding(7)
                            .background(Color.surface,in:RoundedRectangle(cornerRadius:6))
                    }
                }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            } label: {
                Text(expanded ? "收起详情" : extra > 0 ? "展开详情 · 另 \(extra) 项" : "展开详情")
                    .foregroundStyle(Color.muted)
            }.font(.system(size:12)).disclosureGroupStyle(CompactDisclosure())
            if status.actionable && !expanded { actions(a).padding(.top,2) }
        }
        if status.actionable && expanded {
            actions(a).frame(maxWidth:.infinity,alignment:.trailing)
        }
        if status == .submitted,let answer = store.answer(decision,source:message)?.text("answer"),
           ["approved","rejected"].contains(answer) {
            Text(answer == "approved" ? "你的选择 · 允许本次" : "你的选择 · 拒绝").font(.caption)
        }
    }

    private func approvalField(_ label:String,_ value:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:8) {
            Text(label).foregroundStyle(Color.muted).frame(width:54,alignment:.leading)
            Text(verbatim:value).font(.system(size:13,design:label == "命令" ? .monospaced : .default))
                .lineLimit(expanded ? nil : label == "命令" ? 2 : 1)
                .fixedSize(horizontal:false,vertical:true)
        }
    }

    func actions(_ a:Approval) -> some View {
        HStack(spacing:10) {
            Button { answer(a,false) } label: {
                Text("拒绝").font(.system(size:13)).padding(.horizontal,10).frame(height:26)
                    .background(Color.surface,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).stroke(Color.secondary.opacity(0.25)))
            }.buttonStyle(.plain)
            Button("允许本次") { answer(a,true) }.buttonStyle(Primary()).controlSize(.small)
        }.fixedSize()
    }

    func answer(_ a: Approval,_ allow: Bool) {
        if a.taskID != nil {
            guard let id = store.session?.id else { return }
            Task { await store.submit(decision,source:message,sessionID:id,body:"",data:[:],taskChoice:allow) }
        } else {
            submit(a.command(approve:allow),a.answerContent(approve:allow,actor:store.user))
        }
    }
    func submit(_ body: String,_ data: Object) {
        guard let id = store.session?.id else { return }
        Task { await store.submit(decision,source:message,sessionID:id,body:body,data:data) }
    }
}
