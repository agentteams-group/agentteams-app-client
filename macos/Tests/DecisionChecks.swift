import ATCore
import Foundation

// Replay the original Matrix events without publishing a decision or changing the live workspace.
@MainActor func checkDecisionHistory(_ store: Workspace,history:MatrixState) {
    let replay = Workspace(restore:false)
    replay.signed = store.signed
    replay.profile = store.profile
    replay.workers = store.workers
    replay.managers = store.managers
    replay.teams = store.teams
    var requests = 0, submitted = 0, confirmed = 0
    for room in history.rooms.values where store.canAccessRoom(room.id) && !room.encrypted {
        let feed = RoomFeed(room,agents:store.agentIDs)
        for source in feed.messages where store.agentIDs.contains(source.sender) {
            var decisions = QuestionRequest.parse(source,roomID:room.id).map(Decision.question)
            if let approval = Approval(message:source,roomID:room.id) { decisions.append(.approval(approval)) }
            for item in decisions {
                requests += 1
                guard let reply = feed.messages.first(where:{
                    $0.timestamp >= source.timestamp && item.ownReply($0,user:store.user)
                }) else { continue }
                submitted += 1
                var events = room
                events.events = room.events.filter { $0.value.timestamp < reply.timestamp || $0.key == reply.id || $0.key == source.id }
                replay.matrix.rooms[room.id] = events
                replay.rebuild(room.id)
                let expired = item.deadline.map { $0 <= Date() } ?? false
                precondition(replay.status(item,source:source) == (expired ? .expired : .submitted))
                precondition(!replay.inbox(room.id).contains { $0.id == item.key })
                if let receipt = feed.messages.first(where:{ $0.timestamp >= reply.timestamp && item.receipt($0) != nil }) {
                    replay.matrix.rooms[room.id] = room
                    replay.rebuild(room.id)
                    precondition(replay.status(item,source:source) == item.receipt(receipt))
                    precondition(!replay.inbox(room.id).contains { $0.id == item.key })
                    confirmed += 1
                }
            }
        }
    }
    print("Local decisions · \(requests) requests, \(submitted) matched own replies, \(confirmed) owner receipts after reply")
}

@MainActor func checkDecisions(_ store: Workspace) async throws {
    let previousProfile = store.profile
    defer { store.profile = previousProfile }
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":2}"#.utf8))
    let cmd = ApprovalSummary(tool:"exec",data:[
        "parameters":.string(#"{"command":"check-access --scope support","cwd":"/docs"}"#),
        "severity":.string("warn"),"risk_details":.string("检查发布权限"),
        "external_files":.array([.string("report.pdf")])])
    precondition(cmd.title == "执行命令" && cmd.fields.map(\.value) == ["check-access --scope support","/docs","report.pdf"])
    precondition(cmd.severity == "中风险" && cmd.risk == "检查发布权限")
    let mcp = ApprovalSummary(tool:"mcp",data:["parameters":.string(
        #"{"serverName":"GitHub","_meta":{"tool_name":"push_files","tool_params":{"repo":"kb","owner":"support","branch":"release","files":[{"path":"docs/setup.md","content":"large body"}]}}}"#)])
    precondition(mcp.title == "推送文件到 GitHub" && mcp.source.contains("push_files"))
    precondition(mcp.fields.map(\.value) == ["support/kb","release","docs/setup.md"])
    let unknown = ApprovalSummary(tool:"read_file",data:[:])
    precondition(unknown.fields.isEmpty && unknown.severity == nil)
    let path = ApprovalSummary(tool:"write_file",data:["parameters":.object(["path":.string("report.md"),"content":.string("正文")])])
    precondition(path.title == "写入文件" && path.fields.first?.value == "report.md")
    let raw = ApprovalSummary(tool:"审批",data:["parameters":.string("文档目录 · 只读")])
    precondition(raw.fields.first?.value == "文档目录 · 只读" && raw.severity == nil)
    print("PASS · approval preview retains command, directory, risk, GitHub target, file and missing input")
    let roomID = "!decisions:s"
    let bot = "@bot:s"
    let server = store.session!.id
    func approval(_ status:String,context:String = "ctx") -> Object {
        ["org.agentteams.approval":.object(["version":.number(1),"request_id":.string("req"),
            "runtime":.string("codex"),"context_id":.string(context),"tool_name":.string("read"),
            "status":.string(status),"reply_format":.string("com.agentteams.answer")])]
    }
    func google(_ status:String, body:String? = nil) -> Object {
        var data = approval(status)["org.agentteams.approval"]!.object!
        data["runtime"] = .string("antigravity")
        return ["msgtype":.string("m.text"), "body":.string(body ?? "read · " + status),
                "org.agentteams.approval":.object(data)]
    }
    for status in ["approved","rejected","expired","cancelled"] {
        var room = ChatRoom(id:roomID)
        let pending = try sampleEvent("$pending",10,google("pending"),from:bot)
        let receipt = try sampleEvent("$receipt",11,google(status),from:bot)
        let other = try sampleEvent("$comment",12,google(status,body:"keep this comment"),from:bot)
        room.ingestMac([receipt])
        precondition(RoomFeed(room,agents:[bot]).bubbles.count == 1)
        room.ingestMac([pending,other])
        let feed = RoomFeed(room,agents:[bot])
        precondition(feed.messages.count == 3 && feed.owner["$receipt"] == "$pending")
        precondition(feed.bubbles.map(\.id) == ["$pending","$comment"])
    }
    print("PASS · Antigravity approvals retain receipts without duplicate bubbles")
    let request = try sampleEvent("$approve",10,approval("pending"),from:bot)
    let wrongAgent = try sampleEvent("$wrong",11,approval("approved"),from:"@other:s")
    let wrongContext = try sampleEvent("$other",12,approval("rejected",context:"elsewhere"),from:bot)
    let prior = try sampleEvent("$old",4,approval("approved"),from:bot)
    var room = ChatRoom(id:roomID)
    room.members = [store.user:"我",bot:"助手"]
    room.ingest([request,wrongAgent,wrongContext,prior])
    store.matrix.rooms[roomID] = room
    store.hydrated.insert(roomID)
    store.rebuild(roomID)
    let original = room.messages.first { $0.id == "$approve" }!
    let item = Approval(message:original,roomID:roomID)!
    let decision = Decision.approval(item)
    let reply = item.answerContent(approve:true,actor:store.user)
    let pending = store.inbox(roomID)
    precondition(pending.count == 1 && pending[0].pending && pending[0].message.id == original.id)
    func dashboardReply(_ payload:Object,target:String,relation:String = "m.reference") throws -> ChatMessage {
        var copy = payload, temp = ChatRoom(id:roomID)
        copy["m.relates_to"] = .object(["rel_type":.string(relation),"event_id":.string(target)])
        temp.ingest([try sampleEvent("$dashboard",17,copy,from:store.user)])
        return temp.messages[0]
    }
    let web = try dashboardReply(reply,target:item.eventID)
    let unrelated = try dashboardReply(reply,target:"$different")
    let thread = try dashboardReply(reply,target:item.eventID,relation:"m.thread")
    precondition(decision.ownReply(web,user:store.user) && !decision.ownReply(unrelated,user:store.user))
    precondition(!decision.ownReply(thread,user:store.user))
    precondition(store.status(decision,source:original) == .pending)
    let spoof = try sampleEvent("$spoof",13,reply,from:"@other:s")
    store.matrix.rooms[roomID]?.ingest([spoof])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .pending)
    let own = try sampleEvent("$own",14,reply,from:store.user)
    store.matrix.rooms[roomID]?.ingest([own])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .submitted)
    precondition(store.answer(decision,source:original)?.text("answer") == "approved")
    precondition(store.inbox(roomID).isEmpty)
    let ack = try sampleEvent("$ack",15,approval("approved"),from:bot)
    store.matrix.rooms[roomID]?.ingest([ack])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .approved)
    await store.submit(decision,source:original,sessionID:server,body:"duplicate",data:reply)
    precondition(store.submitted[decision.key] == nil)
    let question = #"""
    {"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","questions":[
      {"id":"one","question":"选一项","options":[{"id":"a","label":"甲"},{"id":"b","label":"乙"}]},
      {"id":"two","multi_select":true,"question":"可多选","options":[{"id":"c","label":"丙"},{"id":"d","label":"丁"}]},
      {"id":"three","question":"补充说明"}]}]}}
    """#
    let oldQuestion = question.replacingOccurrences(of:#""confirmation_id":"q""#,with:#""confirmation_id":"old""#)
    let stale = try JSONDecoder().decode(Object.self,from:Data(oldQuestion.utf8))
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$oldQuestion",15,stale,from:bot)])
    store.rebuild(roomID)
    let oldMessage = store.feeds[roomID]!.messages.first { $0.id == "$oldQuestion" }!
    let oldRequest = QuestionRequest.parse(oldMessage,roomID:roomID)[0]
    let oldDecision = Decision.question(oldRequest)
    precondition(store.status(oldDecision,source:oldMessage) == .expired, "Expired question must leave the inbox")
    let submitted = oldRequest.response(selected:["one":["a"],"two":["c"]],custom:["three":"yes"],actor:store.user)!
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$oldAnswer",15,submitted.1,from:store.user)])
    store.rebuild(roomID)
    let oldAnswer = store.feeds[roomID]!.messages.first { $0.id == "$oldAnswer" }!
    precondition(oldDecision.ownReply(oldAnswer,user:store.user))
    precondition(store.status(oldDecision,source:oldMessage) == .expired)
    let activeQuestion = question.replacingOccurrences(of:#""type":"confirmation""#,with:#""type":"confirmation","expires_at":4102444800000"#)
    let data = try JSONDecoder().decode(Object.self,from:Data(activeQuestion.utf8))
    let event = try sampleEvent("$question",16,data,from:bot)
    store.matrix.rooms[roomID]?.ingest([event])
    store.rebuild(roomID)
    let message = store.feeds[roomID]!.messages.last!
    let q = QuestionRequest.parse(message,roomID:roomID)[0]
    let choices: [String:Set<String>] = ["one":["a"],"two":["d","c"]]
    precondition(q.response(selected:choices,custom:[:],actor:store.user) == nil)
    precondition(q.response(selected:["one":["a","b"],"two":["c"]],custom:["three":"说明"],actor:store.user) == nil)
    let result = q.response(selected:choices,custom:["three":"说明"],actor:store.user)!
    let answer = result.1["com.agentteams.answer"]!.object!
    precondition(answer.text("agent_id") == bot && answer.rows("responses")[1]["selected"]?.strings == ["c","d"])
    let decisionQ = Decision.question(q)
    let webAnswer = try dashboardReply(result.1,target:q.eventID)
    precondition(decisionQ.ownReply(webAnswer,user:store.user))
    precondition(q.summary(answer) == ["one":"甲","two":"丙；丁","three":"说明"])
    precondition(q.summary(["responses":.array([.object(["id":.string("one"),"selected":.array([.string("unknown")])])])]).isEmpty)
    let directed = try JSONDecoder().decode(Object.self,from:Data(activeQuestion.replacingOccurrences(
        of:#""confirmation_id":"q""#,with:#""confirmation_id":"other","requested_of":"@me:elsewhere""#).utf8))
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$directed",16,directed,from:bot)])
    store.rebuild(roomID)
    let target = store.feeds[roomID]!.messages.first { $0.id == "$directed" }!
    let directedDecision = Decision.question(QuestionRequest.parse(target,roomID:roomID)[0])
    let profile = store.profile
    for level in [3,2,1] {
        store.profile = try JSONDecoder().decode(Profile.self,from:Data("{\"name\":\"me\",\"permissionLevel\":\(level)}".utf8))
        precondition(store.status(directedDecision,source:target).actionable == (level == 1))
    }
    store.profile = profile
    precondition(store.inbox(roomID).map(\.message.id) == ["$question"])
    print("PASS · Dashboard references, unrelated threads and full-ID question recipient with controller admin override")
    precondition(store.status(decisionQ,source:message) == .pending)
    let power = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$power","type":"m.room.power_levels","state_key":"","content":{"events_default":20}}"#.utf8))
    store.matrix.rooms[roomID]?.ingestMac([power])
    precondition(!store.status(decisionQ,source:message).actionable)
    precondition(store.inbox(roomID).isEmpty)
    store.matrix.rooms[roomID]?.events["$power"] = nil
    precondition(store.status(decisionQ,source:message) == .pending)
    let receipt: Object = ["org.agentteams.run":.object(["version":.string("1"),"blocks":.array([.object([
        "type":.string("confirmation"),"confirmation_id":.string("q"),"status":.string("cancelled")])])])]
    var invalid = receipt["org.agentteams.run"]!.object!
    invalid["version"] = .string("2")
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$invalid",17,["org.agentteams.run":.object(invalid)],from:bot)])
    store.rebuild(roomID)
    precondition(store.status(decisionQ,source:message) == .pending)
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$cancelled",17,receipt,from:bot)])
    store.rebuild(roomID)
    precondition(store.status(decisionQ,source:message) == .cancelled)
    var timed = approval("pending",context:"limited")["org.agentteams.approval"]!.object!
    timed["expires_at"] = .number(1000)
    let expiring = try sampleEvent("$expires",18,["org.agentteams.approval":.object(timed)],from:bot)
    store.matrix.rooms[roomID]?.ingest([expiring])
    store.rebuild(roomID)
    let expired = store.feeds[roomID]!.messages.last!
    let expiredDecision = Decision.approval(Approval(message:expired,roomID:roomID)!)
    precondition(store.status(expiredDecision,source:expired) == .expired)
    precondition(store.inbox(roomID).isEmpty)
    let oldVote = Approval(message:expired,roomID:roomID)!.answerContent(approve:true,actor:store.user)
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$oldVote",18,oldVote,from:store.user)])
    store.rebuild(roomID)
    precondition(store.status(expiredDecision,source:expired) == .expired)
    let lateReceipt = try sampleEvent("$lateVote",18,approval("approved",context:"limited"),from:bot)
    store.matrix.rooms[roomID]?.ingest([lateReceipt])
    store.rebuild(roomID)
    precondition(store.status(expiredDecision,source:expired) == .approved)
    print("PASS · expired questions and submitted approvals respect deadlines until the owner receipt")
    let retryEvent = try sampleEvent("$retry",19,approval("pending",context:"retry"),from:bot)
    store.matrix.rooms[roomID]?.ingest([retryEvent])
    store.rebuild(roomID)
    let retrySource = store.feeds[roomID]!.messages.last!
    let retryApproval = Approval(message:retrySource,roomID:roomID)!
    let retry = Decision.approval(retryApproval)
    let rejection = retryApproval.answerContent(approve:false,actor:store.user)
    func reject() async {
        await store.submit(retry,source:retrySource,sessionID:server,body:retryApproval.command(approve:false),data:rejection)
    }
    await reject()
    precondition(store.status(retry,source:retrySource) == .retry)
    precondition(store.inbox(roomID).map(\.message.id) == ["$retry"])
    await reject()
    precondition(store.status(retry,source:retrySource) == .submitted)
    precondition(store.answer(retry,source:retrySource)?.text("answer") == "rejected")
    let sentID = store.submitted[retry.key]!.event
    store.matrix.rooms[roomID]?.ingest([try sampleEvent(sentID,20,rejection,from:store.user)])
    store.rebuild(roomID)
    precondition(store.answer(retry,source:retrySource)?.text("answer") == "rejected")
    let redaction = try sampleEvent("$redact",20,["redacts":.string(sentID)],from:store.user,type:"m.room.redaction")
    store.matrix.rooms[roomID]?.ingest([redaction])
    store.rebuild(roomID)
    precondition(store.answer(retry,source:retrySource) == nil && store.status(retry,source:retrySource) == .submitted)
    print("PASS · redacted decision does not retain the visible answer or allow another submission")
    await reject()
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$denied",20,approval("rejected",context:"retry"),from:bot)])
    store.rebuild(roomID)
    precondition(store.status(retry,source:retrySource) == .rejected)
    let mention:Object = ["m.mentions":.object(["user_ids":.array([.string(store.user)])])]
    let tagged = approval("pending",context:"new").merging(mention) { first,_ in first }
    store.markers[roomID] = "$denied"
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$ask",21,tagged,from:bot),
        try sampleEvent("$ping",22,mention,from:"@other:s"),
        try sampleEvent("$unknown",23,approval("pending",context:"untrusted"),from:"@other:s")])
    store.rebuild(roomID)
    let entries = store.inbox(roomID)
    precondition(entries.map(\.message.id) == ["$ask","$ping"] && entries.allSatisfy(\.unread))
    precondition(entries.filter(\.pending).count == 1)
    store.matrix.rooms[roomID]?.receipts[store.user] = "$ping"
    precondition(store.inbox(roomID).map(\.message.id) == ["$ask"])
    store.matrix.rooms[roomID]?.receipts[store.user] = nil
    store.markers[roomID] = "$ping"
    precondition(store.inbox(roomID).map(\.message.id) == ["$ask"])
    precondition(store.inbox(roomID).allSatisfy { !$0.unread } && store.inbox(roomID).first?.pending == true)
    store.openInbox(entries[0])
    precondition(store.section == .teams && store.selected == roomID && store.inboxJump?.event == "$ask")
    store.inboxJump = nil
    store.teams = [["leaderDMRoomID":.string(roomID),"admin":.object(["matrixUserId":.string("@other:s")])]]
    store.openInbox(entries[1])
    precondition(store.inbox(roomID).isEmpty && store.inboxJump == nil)
    store.teams = []
    store.goBack()
    print("PASS · pending and unread are independent, one row for a mentioned request, room jump and access revoked")
    print("PASS · scoped owner receipts, other device, duplicate response guard, expiry, multi-question and cancellation")
}
