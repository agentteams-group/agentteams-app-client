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
        switch self { case .approval(let a): ms = a.expiresAt; case .question(let q): ms = q.expiresAt }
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
            guard target == a.eventID,id == a.requestID,["approved","rejected"].contains(value.text("answer")),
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
        if delivered { return .submitted }
        if submitting.contains(item.key) { return .sending }
        if let deadline = item.deadline,deadline <= Date() { return .expired }
        if archived.contains(where:{ $0.text("room_id") == id }) { return .archived }
        if !canAccessRoom(id) || matrix.rooms[id]?.encrypted != false { return .unavailable }
        if !canPost(id) { return .readOnly }
        if let target = item.recipient(source),target != user,profile?.isControllerAdmin != true { return .otherRecipient }
        return attempts[item.key] != nil ? .retry : .pending
    }

    func submit(_ decision: Decision,source: ChatMessage,sessionID: UUID,body: String,data: Object) async {
        let key = decision.key
        guard let s = session,s.id == sessionID,status(decision,source:source).actionable,
              submitting.insert(key).inserted else { return }
        defer { if session?.id == sessionID { submitting.remove(key) } }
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
            TimelineView(.explicit([Date(),deadline])) { _ in card }
        } else { card }
    }

    var card: some View {
        let status = store.status(decision,source:message)
        return VStack(alignment:.leading,spacing:5) {
            HStack {
                switch decision {
                case .approval(let a):
                    Label("工具审批 · \(a.tool)",systemImage:"checkmark.shield")
                case .question:
                    Label("请确认",systemImage:"bubble.left")
                }
                Spacer()
                if status == .answered || status == .approved {
                    Label(status.rawValue,systemImage:"checkmark.circle").font(.system(size:12)).foregroundStyle(Color.running)
                } else {
                    Text(status.rawValue).font(.system(size:12)).foregroundStyle(status.actionable ? Color.pendingTool : .muted)
                }
            }
            .font(.system(size:13,weight:.medium))
            switch decision {
            case .approval(let a):
                let details = message.content["org.agentteams.approval"]?.object ?? [:]
                ForEach(["severity","risk_details","external_files"],id:\.self) { key in
                    if !details.text(key).isEmpty { Text(details.text(key)).textSelection(.enabled) }
                }
                HStack {
                    DisclosureGroup("查看工具参数",isExpanded:$expanded) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(a.sender + " · " + a.runtime)
                            Text("请求 " + a.requestID)
                            if !a.contextID.isEmpty { Text("上下文 " + a.contextID) }
                            if let value = details["parameters"] { Text(verbatim:value.formatted).monospaced() }
                        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                    }.font(.system(size:12)).disclosureGroupStyle(CompactDisclosure())
                    if status.actionable && !expanded { actions(a) }
                }
                if status.actionable && expanded {
                    actions(a).frame(maxWidth:.infinity,alignment:.trailing)
                }
                if status == .submitted,let answer = store.answer(decision,source:message)?.text("answer"),
                   ["approved","rejected"].contains(answer) {
                    Text(answer == "approved" ? "你的选择 · 允许本次" : "你的选择 · 拒绝").font(.caption)
                }
            case .question(let q):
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
            if status.actionable,let deadline = decision.deadline {
                Text("截止 \(deadline.formatted())").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal,10).padding(.vertical,7)
            .background(status.actionable ? Color.pendingTool.opacity(0.07) : .canvas,in:RoundedRectangle(cornerRadius:9))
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
        submit(a.command(approve:allow),a.answerContent(approve:allow,actor:store.user))
    }
    func submit(_ body: String,_ data: Object) {
        guard let id = store.session?.id else { return }
        Task { await store.submit(decision,source:message,sessionID:id,body:body,data:data) }
    }
}
