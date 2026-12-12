import ATCore
import Foundation

@MainActor func checkDecisions(_ store: Workspace) async throws {
    let roomID = "!decisions:s"
    let bot = "@bot:s"
    let server = store.session!.id
    func approval(_ status:String,context:String = "ctx") -> Object {
        ["org.agentteams.approval":.object(["version":.number(1),"request_id":.string("req"),
            "runtime":.string("codex"),"context_id":.string(context),"tool_name":.string("read"),
            "status":.string(status),"reply_format":.string("com.agentteams.answer")])]
    }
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
    precondition(store.status(decision,source:original) == .pending)
    let spoof = try sampleEvent("$spoof",13,reply,from:"@other:s")
    store.matrix.rooms[roomID]?.ingest([spoof])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .pending)
    let own = try sampleEvent("$own",14,reply,from:store.user)
    store.matrix.rooms[roomID]?.ingest([own])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .submitted)
    let ack = try sampleEvent("$ack",15,approval("approved"),from:bot)
    store.matrix.rooms[roomID]?.ingest([ack])
    store.rebuild(roomID)
    precondition(store.status(decision,source:original) == .approved)
    await store.submit(decision,source:original,sessionID:server,body:"duplicate",data:reply)
    precondition(!store.submitted.contains(decision.key))
    let question = #"""
    {"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","questions":[
      {"id":"one","question":"选一项","options":[{"id":"a","label":"甲"},{"id":"b","label":"乙"}]},
      {"id":"two","multi_select":true,"question":"可多选","options":[{"id":"c","label":"丙"},{"id":"d","label":"丁"}]},
      {"id":"three","question":"补充说明"}]}]}}
    """#
    let data = try JSONDecoder().decode(Object.self,from:Data(question.utf8))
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
    precondition(store.status(decisionQ,source:message) == .pending)
    let power = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$power","type":"m.room.power_levels","state_key":"","content":{"events_default":20}}"#.utf8))
    store.matrix.rooms[roomID]?.ingestMac([power])
    precondition(!store.status(decisionQ,source:message).actionable)
    store.matrix.rooms[roomID]?.events["$power"] = nil
    precondition(store.status(decisionQ,source:message) == .pending)
    let receipt: Object = ["org.agentteams.run":.object(["version":.string("1"),"blocks":.array([.object([
        "type":.string("confirmation"),"confirmation_id":.string("q"),"status":.string("cancelled")])])])]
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
    await reject()
    precondition(store.status(retry,source:retrySource) == .submitted)
    await reject()
    store.matrix.rooms[roomID]?.ingest([try sampleEvent("$denied",20,approval("rejected",context:"retry"),from:bot)])
    store.rebuild(roomID)
    precondition(store.status(retry,source:retrySource) == .rejected)
    print("PASS · scoped owner receipts, other device, duplicate response guard, expiry, multi-question and cancellation")
}
