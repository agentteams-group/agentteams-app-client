import ATCore
import Foundation

private struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
}

// The Go fixture creates both endpoints and all identities for this single run.
@MainActor func checkIsolatedLifecycle() async throws {
    let input = try JSONDecoder().decode([String:String].self,from:FileHandle.standardInput.readDataToEndOfFile())
    guard let matrix = input["matrix"],let controller = input["controller"],
          [matrix,controller].allSatisfy({ $0.wholeMatch(of:#/http:\/\/127\.0\.0\.1:[0-9]+/#) != nil }),
          let room = input["room"],room.hasSuffix(":mac-lifecycle.invalid"),
          let decline = input["decline"],decline.hasSuffix(":mac-lifecycle.invalid"),
          let password = input["password"],let token = input["fixtureToken"],let peerToken = input["peerToken"]
    else { throw APIError.invalidResponse }
    let api = APIClient()
    func login(_ name:String) async throws -> AccountSession {
        let session = try await api.macLogin(matrix:ServerAddress(matrix),controller:ServerAddress(controller),user:name,password:password)
        guard session.userID == "@\(name):mac-lifecycle.invalid" else { throw APIError.invalidResponse }
        return session
    }
    func workspace(_ session:AccountSession) async throws -> Workspace {
        let store = Workspace(restore:false,api:api)
        store.signed = LoginSession(account:session,cookie:nil)
        store.profile = try await api.me(session)
        store.teams = try await api.list(session,"teams")
        store.apply(try await api.macSync(session,since:nil).sync)
        store.archived = try await api.controllerJSON(session,["task-rooms","archived"]).rows("rooms")
        return store
    }
    let alice = try await login("alice"), bob = try await login("bob")
    let admin = try await workspace(alice), member = try await workspace(bob)
    try await checkPreviewLimits(alice)
    guard member.visibleInvites.contains(room),member.visibleInvites.contains(decline),
          member.inviters[room] == alice.userID,member.matrix.invites[room] == "Mac lifecycle"
    else { throw CheckFailure("invitation name or sender") }
    try await api.rejectInvite(bob,room:decline)
    try await api.join(bob,room:room)
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard member.visibleInvites.isEmpty,member.inviters.isEmpty,member.conversations.contains(where:{ $0.id == room }),
          member.matrix.rooms[decline] == nil else { throw CheckFailure("invitation sync") }
    print("PASS · invitation sender, name, join, decline and incremental sync")
    let photo = try Attachment.image(samplePhoto)
    let uri = try await photo.upload(alice,transport:.shared,progress:Progress(totalUnitCount:1))
    _ = try await api.matrixJSON(alice,["profile",alice.userID,"avatar_url"],method:"PUT",body:["avatar_url":.string(uri)])
    guard let ownLogin = admin.signed,await admin.accountPortrait.load(ownLogin) != nil,
          admin.portrait(alice.userID,in:ChatRoom(id:room)) == admin.accountPortrait else {
        throw CheckFailure("account sidebar Matrix profile fallback")
    }
    print("PASS · account sidebar uses Matrix profile when Dashboard avatars are unavailable")
    _ = try await api.send(alice,room:room,body:"After avatar update",transactionID:UUID().uuidString)
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard let chat = member.matrix.rooms[room],let signed = member.signed,
          member.portrait(alice.userID,in:chat).mxc == uri,
          let picture = member.pictures(chat).first,picture.mxc == uri,
          await picture.load(signed) != nil else { throw CheckFailure("Matrix member avatar") }
    _ = try await api.matrixJSON(alice,["rooms",room,"state","m.room.avatar"],method:"PUT",body:["url":.string(uri)])
    member.apply(try await api.macSync(bob,since:member.matrix.nextBatch).sync)
    guard let updatedRoom = member.matrix.rooms[room],
          member.pictures(updatedRoom) == [Portrait(kind:nil,name:room,mxc:uri)]
    else { throw CheckFailure("Matrix room avatar precedence") }
    print("PASS · Matrix profile and room avatar update, member thumbnail and room precedence")
    let fixture = AccountSession(matrix:alice.matrix,controller:alice.controller,accessToken:token,
                                 userID:"@fixture:mac-lifecycle.invalid")
    let second = try await workspace(login("bob"))
    try await checkDecisionSync(api,fixture:fixture,first:member,second:second)
    let peer = AccountSession(matrix:alice.matrix,controller:alice.controller,accessToken:peerToken,
                              userID:"@peer:mac-lifecycle.invalid")
    try await checkGroupSync(api,fixture:fixture,peer:peer,store:member)
    if let image = ProcessInfo.processInfo.environment["MAC_TEST_CODEX_IMAGE"],!image.isEmpty {
        for action in ["steer","stop"] {
            try await checkNativeDirect(api,fixture:fixture,store:member,image:image,action:action)
        }
    }
    let path = ["task-rooms",room,"archive"]
    let rights = try await api.controllerJSON(alice,path), other = try await api.controllerJSON(bob,path)
    guard RoomOperation.archive.allowed(rights,room:room,records:[]),
          !RoomOperation.archive.allowed(other,room:room,records:[]) else { throw CheckFailure("archive rights") }
    do {
        try await member.changeRoom(.archive,room:room,session:bob)
        throw APIError.invalidResponse
    } catch APIError.http(409,_) {}
    print("PASS · two Human logins, Team Admin and ordinary member have distinct rights")
    admin.tasks = try await api.list(alice,"tasks")
    guard let main = admin.records.first(where:{ $0.key == "main" && $0.room == room }),
          let child = admin.records.first(where:{ $0.key == "t1" && $0.root == main.key }),
          let report = try await api.outputs(alice,task:child).first,
          let login = admin.signed else { throw CheckFailure("active task or report") }
    let original = try await report.read(login)
    let detail = try await api.controllerJSON(alice,main.path,query:main.query)["task"]?.object ?? [:]
    guard original == Data("Verified report\n".utf8),
          main.canCancel(detail,level:admin.profile?.permissionLevel,teams:admin.teams)
    else { throw CheckFailure("report bytes or cancellation permissions") }
    let reason = "Mac lifecycle acceptance"
    guard AssignmentProgress(task:main,records:admin.records,complete:true).current?.key == "t2"
    else { throw CheckFailure("missing blocked step before cancellation") }
    let result = try await api.cancelTask(alice,task:main,reason:reason)
    let updated = try await api.controllerJSON(alice,main.path,query:main.query)["task"]?.object ?? [:]
    admin.tasks = try await api.list(alice,"tasks")
    guard result == .applied,updated.text("status") == "cancelled",
          updated["cancellation"]?.object?.text("reason") == reason,
          admin.records.contains(where:{ $0.id == child.id && $0.status == "completed" }),
          try await report.read(login) == original else { throw CheckFailure("cancellation projection") }
    print("PASS · main cancellation, reason, accepted execution and exact artifact bytes")
    guard let cancelled = admin.records.first(where:{ $0.id == main.id }),
          let cancelledAt = updated["cancellation"]?.object?["cancelledAt"]?.string,
          !cancelledAt.isEmpty,cancelled.endTime(detail:updated,meta:[:]) == cancelledAt,
          admin.records.contains(where:{ $0.key == "t2" && $0.status == "blocked" })
    else { throw CheckFailure("cancelled task timing or review") }
    let progress = AssignmentProgress(task:cancelled,records:admin.records,complete:true)
    guard progress.current == nil,!progress.awaitingReview,progress.done == 1,progress.total == 2
    else { throw CheckFailure("cancelled task still recommends a retained blocked step") }
    print("PASS · cancelled task retains blocked child, completion count and cancellation timestamp without suggesting a next step")
    let first = try await api.send(alice,room:room,body:"Before archive",transactionID:UUID().uuidString)
    try await admin.changeRoom(.archive,room:room,session:alice)
    let archived = try await workspace(bob)
    guard let entry = archived.archived.first(where:{ $0.text("room_id") == room }),
          ArchiveScope.member.matches(entry,user:bob.userID),ArchiveScope.admin.matches(entry,user:alice.userID),
          entry["can_delete"] == .bool(false),archived.matrix.rooms[room] == nil,
          !admin.canPost(room),try await report.read(login) == original else { throw CheckFailure("archive visibility or artifact") }
    await archived.openHistory(room)
    guard archived.feeds[room]?.bubbles.contains(where:{ $0.id == first }) == true,
          !archived.canPost(room) else { throw CheckFailure("archived history") }
    print("PASS · archived room hidden from sync, readable history, retained file and member/admin filters")
    try await admin.changeRoom(.unarchive,room:room,session:alice)
    let restored = try await api.macSync(bob,since:archived.matrix.nextBatch).sync
    guard restored.rooms?.join?[room] != nil,admin.canPost(room) else { throw CheckFailure("restored membership") }
    let next = try await api.send(bob,room:room,body:"After restore",transactionID:UUID().uuidString)
    admin.apply(try await api.macSync(alice,since:nil).sync)
    guard admin.feeds[room]?.bubbles.contains(where:{ $0.id == next }) == true else { throw CheckFailure("restored message") }
    print("PASS · unarchive, member incremental sync and new message visible to admin")
    try await admin.changeRoom(.archive,room:room,session:alice)
    archived.apply(restored)
    await archived.refresh(bob)
    guard archived.records.contains(where:{ $0.id == child.id }),
          let memberReport = try await api.outputs(bob,task:child).first,let memberLogin = archived.signed,
          try await memberReport.read(memberLogin) == original else { throw CheckFailure("member task access") }
    archived.work.select(main)
    archived.work.outputs.task = child.id
    archived.preview = memberReport
    archived.submitted = ["approval/\(room)/test":("one","response",[:]),"question/\(decline)/test":("two","response",[:])]
    admin.work.select(main)
    admin.preview = report
    admin.work.outputs.task = child.id
    try await admin.changeRoom(.delete,room:room,session:alice)
    let delta = try await api.request(SyncResponse.self,server:bob.matrix,path:["_matrix","client","v3","sync"],
        token:bob.accessToken,query:["timeout":"0","since":restored.next_batch])
    archived.apply(delta)
    await archived.refresh(bob)
    guard archived.matrix.rooms[room] == nil,!archived.canPost(room),archived.feeds[room] == nil
    else { throw CheckFailure("deleted room on second client, leave event = \(delta.rooms?.leave?[room] != nil)") }
    guard archived.preview == nil,archived.work.outputs.task.isEmpty,archived.work.task == nil,
          Set(archived.submitted.keys) == ["question/\(decline)/test"]
    else { throw CheckFailure("stale selection on second client, index complete = \(archived.taskIndexComplete)") }
    let remaining = try await api.list(alice,"tasks")
    let final = try await workspace(bob)
    guard !remaining.contains(where:{ ["main","t1","t2"].contains($0.text("task_id")) }),
          admin.work.task == nil,admin.preview == nil,admin.work.outputs.task.isEmpty,admin.matrix.rooms[room] == nil,
          final.matrix.rooms[room] == nil,!final.isArchived(room) else { throw CheckFailure("post-delete state") }
    print("PASS · delete removed the test room, main task, execution, output selection and preview")
}

// A scripted account supplies protocol events. There is no Agent runtime in this test.
@MainActor private func checkDecisionSync(_ api:APIClient,fixture:AccountSession,first:Workspace,second:Workspace) async throws {
    guard let a = first.session,let b = second.session,a.userID == b.userID,a.accessToken != b.accessToken
    else { throw CheckFailure("two distinct devices required") }
    let room = try await api.matrixJSON(fixture,["createRoom"],method:"POST",body:[
        "preset":.string("private_chat"),"invite":.array([.string(a.userID)])
    ]).text("room_id")
    try await api.join(a,room:room)
    func emit(_ body:String,_ content:Object) async throws -> String {
        try await api.send(fixture,room:room,body:body,transactionID:UUID().uuidString,extra:content)
    }
    func approval(_ status:String) -> Object {
        ["org.agentteams.approval":.object(["version":.number(1),"runtime":.string("codex"),
            "request_id":.string("request"),"tool_name":.string("read"),"context_id":.string("context"),
            "status":.string(status),"reply_format":.string("com.agentteams.answer")])]
    }
    func question(_ status:String) -> Object {
        ["org.agentteams.run":.object(["version":.string("1"),"blocks":.array([.object([
            "type":.string("confirmation"),"status":.string(status),"confirmation_id":.string("scope"),
            "requested_of":.string(a.userID),"questions":.array([.object([
                "id":.string("team"),"question":.string("开放范围"),"multi_select":.bool(true),
                "options":.array([.object(["id":.string("alpha"),"label":.string("支持组")]),
                                  .object(["id":.string("beta"),"label":.string("研发组")])])])])
        ])])])]
    }
    func sync(_ store:Workspace,_ account:AccountSession) async throws {
        store.workers = [["matrixUserID":.string(fixture.userID)]]
        store.apply(try await api.macSync(account,since:store.matrix.nextBatch).sync)
    }
    let askID = try await emit("Question",question("pending"))
    let toolID = try await emit("Approval",approval("pending"))
    try await sync(first,a)
    try await sync(second,b)
    guard first.inbox(room).filter(\.pending).count == 2,second.inbox(room).filter(\.pending).count == 2,
          let ask = first.feeds[room]?.messages.first(where:{ $0.id == askID }),
          let tool = first.feeds[room]?.messages.first(where:{ $0.id == toolID }),
          let q = QuestionRequest.parse(ask,roomID:room).first,let t = Approval(message:tool,roomID:room),
          let reply = q.response(selected:["team":["beta","alpha"]],custom:["team":"仅内测"],actor:a.userID)
    else { throw CheckFailure("two concurrent requests") }
    let questionItem = Decision.question(q),toolItem = Decision.approval(t)
    await first.submit(questionItem,source:ask,sessionID:a.id,body:reply.0,data:reply.1)
    guard first.status(questionItem,source:ask) == .submitted,
          let answer = first.answer(questionItem,source:ask),q.summary(answer)["team"] == "支持组；研发组；仅内测"
    else { throw CheckFailure("submitted answer before sync") }
    try await sync(second,b)
    guard second.status(questionItem,source:ask) == .submitted,second.answer(questionItem,source:ask) == answer,
          second.inbox(room).filter(\.pending).map(\.id) == [toolItem.key]
    else { throw CheckFailure("other device did not reconcile question") }
    await second.submit(questionItem,source:ask,sessionID:b.id,body:reply.0,data:reply.1)
    await second.submit(toolItem,source:tool,sessionID:b.id,body:t.command(approve:false),data:t.answerContent(approve:false,actor:b.userID))
    try await sync(first,a)
    guard first.status(toolItem,source:tool) == .submitted,first.answer(toolItem,source:tool)?.text("answer") == "rejected",
          let sent = first.feeds[room]?.messages.filter({ $0.content["com.agentteams.answer"] != nil }),
          sent.count == 2,sent.allSatisfy({ $0.content["m.mentions"]?.object?["user_ids"]?.strings == [fixture.userID] })
    else { throw CheckFailure("duplicate, mention or rejected tool reply") }
    print("PASS · two Matrix devices, independent pending cards, exact mentions, answers and duplicate suppression")
    _ = try await emit("Question received",question("answered"))
    _ = try await emit("Tool denied",approval("rejected"))
    for (store,account) in [(first,a),(second,b)] {
        try await sync(store,account)
        guard store.status(questionItem,source:ask) == .answered,store.status(toolItem,source:tool) == .rejected,
              store.answer(questionItem,source:ask) == answer,!store.inbox(room).contains(where:\.pending)
        else { throw CheckFailure("receipt or reply history on second device") }
    }
    print("PASS · scripted owner receipts settle both cards on both devices with original answers")
    try handler("decision",["room":room,"token":fixture.accessToken])
    try await sync(first,a)
    guard let entry = first.inbox(room).first(where:\.pending),case .question(let request) = entry.decision,
          let response = request.response(selected:["decision":["test"]],custom:[:],actor:a.userID),
          let rejection = sent.first(where:{ toolItem.ownReply($0,user:a.userID) })
    else { throw CheckFailure("TeamHarness notification or reply") }
    let decision = Decision.question(request)
    await first.submit(decision,source:entry.message,sessionID:a.id,body:response.0,data:response.1)
    guard let event = first.submitted[decision.key]?.event else { throw CheckFailure("attention submit") }
    try handler("decision",["room":room,"token":fixture.accessToken,"answer":event,"tool":rejection.id])
    for (store,account) in [(first,a),(second,b)] {
        try await sync(store,account)
        guard store.status(decision,source:entry.message) == .answered,
              !store.inbox(room).contains(where:\.pending) else { throw CheckFailure("TeamHarness receipt") }
    }
    print("PASS · real TeamHarness notification, Mac answer, in-memory task resolution, Matrix receipt and runtime rejection parser")
    let root = try await emit("Thread root",[:])
    let replyID = try await emit("Thread reply",["com.agentteams.read_audience":.object([
        "version":.number(1),"members":.array([.object(["kind":.string("human"),"user_id":.string(a.userID)])])]),
        "m.relates_to":.object([
        "rel_type":.string("m.thread"),"event_id":.string(root),"is_falling_back":.bool(true),
        "m.in_reply_to":.object(["event_id":.string(root)])])])
    try await sync(first,a)
    guard let feed = first.feeds[room],feed.receipt == replyID else { throw CheckFailure("thread feed") }
    try await api.markRead(a,room:room,event:replyID)
    second.apply(try await api.macSync(b,since:second.matrix.nextBatch))
    let sender = Workspace(restore:false,api:api)
    sender.signed = LoginSession(account:fixture,cookie:nil)
    sender.apply(try await api.macSync(fixture,since:nil))
    guard second.markers[room] == replyID,let chat = sender.matrix.rooms[room],
          let timeline = sender.feeds[room],let reply = timeline.messages.first(where:{ $0.id == replyID }),
          let positions = sender.receipts[room],timeline.readers(reply,in:chat,positions:positions,
              agents:[],humans:[]).first?.read == true else { throw CheckFailure("thread read marker or public receipt") }
    print("PASS · thread marker on another device and receipt seen by the original sender")
    let mainDraft = Draft(text:"保留在主会话 👋")
    first.drafts[room] = mainDraft
    first.switchThread(in:room,to:root)
    first.drafts[room]?.text = "第一行 👋\n第二行"
    first.switchThread(in:room,to:nil)
    guard first.drafts[room]?.transaction == mainDraft.transaction else { throw CheckFailure("main draft overwritten") }
    first.switchThread(in:room,to:root)
    await first.send(room)
    guard first.drafts[room]?.thread == root,first.drafts[room]?.text == "" else { throw CheckFailure("thread submit") }
    first.switchThread(in:room,to:nil)
    guard first.drafts[room]?.text == mainDraft.text else { throw CheckFailure("lost main draft after thread reply") }
    await first.send(room)
    try await sync(second,b)
    let own = second.feeds[room]?.messages.filter { $0.sender == a.userID && $0.content["com.agentteams.answer"] == nil }
    guard let inThread = own?.filter({ $0.body == "第一行 👋\n第二行" }),inThread.count == 1,
          inThread[0].content.thread == root,inThread[0].reply == nil,
          let relation = inThread[0].content["m.relates_to"]?.object,relation["is_falling_back"] == .bool(true),
          relation["m.in_reply_to"]?.object?.text("event_id") == root,
          let inRoom = own?.filter({ $0.body == mainDraft.text }),inRoom.count == 1,
          inRoom[0].content["m.relates_to"] == nil else { throw CheckFailure("wrong thread destination or multiline body") }
    print("PASS · second device received one multiline reply in the thread and one separate room message")
    first.switchThread(in:room,to:root)
    let original = Draft(text:"后续草稿",target:fixture.userID,quote:reply,thread:root,attempt:.message)
    first.drafts[room] = original.editing(inThread[0])
    first.drafts[room]?.text = "取消这次编辑"
    first.drafts[room]?.cancelContext()
    guard first.drafts[room]?.text == original.text,first.drafts[room]?.quote?.id == replyID,
          first.drafts[room]?.transaction == original.transaction else { throw CheckFailure("edit cancel lost draft") }
    first.drafts[room] = original.editing(inThread[0])
    first.drafts[room]?.text = "修订 👋"
    first.switchThread(in:room,to:nil)
    first.switchThread(in:room,to:root)
    await first.send(room)
    try await sync(second,b)
    guard let restored = first.drafts[room],restored.transaction == original.transaction,restored.attempt != nil,
          restored.text == original.text,restored.target == fixture.userID,restored.quote?.id == replyID,
          restored.thread == root,restored.edit == nil,
          let edited = second.feeds[room]?.messages.first(where:{ $0.id == inThread[0].id }),
          edited.body == "修订 👋",edited.content.thread == root,edited.reply == nil
    else { throw CheckFailure("thread edit inherited mention or lost pending reply") }
    print("PASS · cancel and submit preserve draft, quote, recipient and retry ID while edited reply stays in its thread")
}

private func handler(_ name:String,_ arguments:[String:String]) throws {
    guard let directory = ProcessInfo.processInfo.environment["MAC_TEST_HANDLERS"] else { throw APIError.invalidResponse }
    let process = Process(),pipe = Pipe()
    process.executableURL = URL(fileURLWithPath:"/usr/bin/env")
    process.arguments = ["python3","\(directory)/\(name).py"]
    process.standardInput = pipe
    try process.run()
    try pipe.fileHandleForWriting.write(contentsOf:JSONEncoder().encode(arguments))
    try pipe.fileHandleForWriting.close()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CheckFailure("\(name) handler") }
}

@MainActor private func checkGroupSync(_ api:APIClient,fixture:AccountSession,peer:AccountSession,store:Workspace) async throws {
    guard let user = store.session else { throw APIError.invalidResponse }
    let id = try await api.matrixJSON(fixture,["createRoom"],method:"POST",body:[
        "preset":.string("private_chat"),"invite":.array([.string(user.userID),.string(peer.userID)])
    ]).text("room_id")
    try await api.join(user,room:id)
    try await api.join(peer,room:id)
    store.workers = [fixture,peer].map { ["matrixUserID":.string($0.userID)] }
    func sync() async throws { store.apply(try await api.macSync(user,since:store.matrix.nextBatch)) }
    func run(_ step:String,steer:String? = nil,stop:String? = nil) throws {
        var args = ["room":id,"fixture":fixture.accessToken,"peer":peer.accessToken,"step":step]
        args["steer"] = steer
        args["stop"] = stop
        try handler("group",args)
    }
    try run("start")
    try await sync()
    await store.loadState(id)
    guard let room = store.matrix.rooms[id] else { throw CheckFailure("group room") }
    let runs = Execution.active(room,user:user.userID,agents:store.agentIDs)
    guard runs.count == 2,let target = runs.first(where:{ $0.agent == fixture.userID }),target.media,target.stop
    else { throw CheckFailure("two concurrent group controls") }
    for text in ["queued one","queued two"] {
        store.drafts[id] = Draft(text:text,target:target.agent)
        store.enqueue(id,run:target)
    }
    store.drafts[id] = Draft(file:try Attachment.image(samplePhoto),text:"check caption",target:target.agent)
    await store.send(id,run:target)
    await store.send(id,run:target,stop:true)
    try await sync()
    guard let steer = store.feeds[id]?.messages.first(where:{ $0.content.text("action") == "steer" }),
          let stop = store.stopping[id]?.first?.event,let sent = store.matrix.rooms[id],
          store.feeds[id]?.supplementStatus(steer.id,in:sent,agents:store.agentIDs) == .waiting
    else { throw CheckFailure("group control send") }
    try run("refuse",steer:steer.id,stop:stop)
    try await sync()
    await store.drain(id)
    guard !store.isStopping(target,in:id),store.queues[id]?.count == 2,
          store.feeds[id]?.supplementStatus(steer.id,in:sent,agents:store.agentIDs) == .accepted
    else { throw CheckFailure("steer acknowledgement or stop rejection") }
    print("PASS · GroupRun admitted the addressed image and caption only, refused stop released controls but not queue")
    await store.send(id,run:target,stop:true)
    guard let retry = store.stopping[id]?.first?.event,retry != stop else { throw CheckFailure("stop retry") }
    try run("confirm",stop:retry)
    try await sync()
    await store.drain(id)
    guard store.isStopping(target,in:id),store.queues[id]?.count == 2 else { throw CheckFailure("early release") }
    try run("end")
    for text in ["gap","latest"] { _ = try await api.send(peer,room:id,body:text,transactionID:UUID().uuidString) }
    let limited = try await api.request(MacSync.self,server:user.matrix,path:["_matrix","client","v3","sync"],
        token:user.accessToken,query:["timeout":"0","since":store.matrix.nextBatch ?? "",
        "filter":#"{"room":{"timeline":{"limit":1}}}"#])
    store.apply(limited)
    await store.drain(id)
    guard store.missingHistory(id),store.queues[id]?.count == 2 else { throw CheckFailure("queue crossed sync gap") }
    await store.loadState(id)
    await store.drain(id)
    guard !store.missingHistory(id),!store.isStopping(target,in:id),store.queues[id]?.isEmpty == true,
          let restored = store.matrix.rooms[id],
          Execution.active(restored,user:user.userID,agents:store.agentIDs).map(\.agent) == [peer.userID]
    else { throw CheckFailure("group terminal recovery") }
    let history = try await api.request(MessagePage.self,server:peer.matrix,
        path:["_matrix","client","v3","rooms",id,"messages"],token:peer.accessToken,query:["dir":"b","limit":"50"])
    let queued = (history.chunk ?? []).reversed().filter { $0.content.text("body").contains("queued ") }
    guard queued.map({ $0.content.text("body") }) == ["\(target.agent) queued one","\(target.agent) queued two"],
          queued.allSatisfy({ $0.type == "m.room.message" && $0.content["m.mentions"]?.object?["user_ids"]?.strings == [target.agent] })
    else { throw CheckFailure("queue count, order or address") }
    print("PASS · stopped receipt alone held queue, recovered terminal after limited sync released once in order and kept peer active")
}

@MainActor private func checkNativeDirect(_ api:APIClient,fixture:AccountSession,store:Workspace,image:String,action:String) async throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = store.session,let container = env["MAC_TEST_MATRIX_CONTAINER"],
          let dir = env["MAC_TEST_HANDLERS"],let model = env["MAC_TEST_MODEL"] else { throw APIError.invalidResponse }
    let id = try await api.matrixJSON(fixture,["createRoom"],method:"POST",body:[
        "preset":.string("private_chat"),"invite":.array([.string(user.userID)])
    ]).text("room_id")
    try await api.join(user,room:id)
    store.apply(try await api.macSync(user,since:store.matrix.nextBatch))
    await store.loadState(id)
    store.drafts[id] = Draft(text:"ORIGINAL_TASK")
    await store.send(id)
    let process = Process(),pipe = Pipe()
    process.executableURL = URL(fileURLWithPath:"/usr/bin/env")
    process.arguments = ["docker","run","--pull=never","--rm","-i","--network","container:" + container,
                         "-v",dir + "/direct.py:/tmp/direct.py:ro","-v",model + ":/tmp/native_model_fixture.py:ro",
                         "--entrypoint","timeout",image,"65","python3","-u","/tmp/direct.py"]
    process.standardInput = pipe
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    let args = ["token":fixture.accessToken,"room":id,"action":action]
    try pipe.fileHandleForWriting.write(contentsOf:JSONEncoder().encode(args))
    try pipe.fileHandleForWriting.close()
    func waitFor(_ label:String,_ done:(ChatRoom)->Bool) async throws {
        let deadline = Date().addingTimeInterval(40)
        repeat {
            let batch = try await api.request(MacSync.self,server:user.matrix,path:["_matrix","client","v3","sync"],
                token:user.accessToken,query:["since":store.matrix.nextBatch ?? "","timeout":"500"])
            store.apply(batch)
            if let room = store.matrix.rooms[id],done(room) { return }
        } while process.isRunning && Date() < deadline
        throw CheckFailure("Codex \(action) · \(label)")
    }
    func active(_ room:ChatRoom) -> Execution? {
        Execution.active(room,user:user.userID,agents:store.agentIDs).first
    }
    try await waitFor("running") { active($0) != nil }
    guard let room = store.matrix.rooms[id],let run = active(room),!run.group,run.steer,run.stop,
          room.events[run.id]?.content.text("body") == "ORIGINAL_TASK" else { throw CheckFailure("direct capabilities") }
    if action == "stop" {
        store.drafts[id] = Draft(text:"QUEUED_FOLLOWUP")
        store.enqueue(id,run:run)
        await store.send(id,run:run,stop:true)
        await store.drain(id)
        guard store.isStopping(run,in:id),store.queues[id]?.count == 1 else { throw CheckFailure("early stop") }
    } else {
        store.drafts[id] = Draft(text:"SUPPLEMENT_HANGZHOU")
        await store.send(id,run:run)
        guard store.drafts[id]?.text == "" else { throw CheckFailure("steer not sent") }
    }
    let expected = action == "stop" ? "stopped" : "completed"
    try await waitFor(expected) { run.confirmation(in:$0,user:user.userID) == expected && active($0) == nil }
    let phases = store.matrix.rooms[id]?.events.values.sorted(by:MatrixEvent.earlier).compactMap { event -> String? in
        guard event.sender == run.agent,let update = event.content["com.agentteams.execution"]?.object,
              update.text("run_id") == run.id else { return nil }
        return update.text("status")
    }
    guard phases == (action == "stop" ? ["running","stopping","stopped"] : ["running","completed"])
    else { throw CheckFailure("Codex \(action) execution sequence") }
    if action == "stop" {
        await store.drain(id)
        guard !store.isStopping(run,in:id),let held = store.queues[id]?.first,held.failed else {
            throw CheckFailure("stopped run did not hold the queued follow-up")
        }
        await store.send(id,queued:held)
        guard store.queues[id]?.isEmpty == true else { throw CheckFailure("manual follow-up not sent") }
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CheckFailure("Codex \(action) process") }
    try await waitFor("reply") { room in
        room.messages.contains { $0.sender == fixture.userID && $0.body.contains("CONTINUED_OK") }
    }
    print("PASS · Mac → Matrix → Codex App Server \(action) → \(expected), native tool and follow-up verified")
}

private func checkPreviewLimits(_ alice:AccountSession) async throws {
    let loginSession = LoginSession(account:alice,cookie:nil)
    for path in ["declared.bin","streamed.bin"] {
        let unknown = WorkFile(source:.personal("alice"),path:path,size:0)
        do {
            _ = try await unknown.read(loginSession,limit:65536)
            throw CheckFailure("oversize preview accepted")
        } catch CocoaError.fileReadTooLarge {}
    }
    let exact = WorkFile(source:.personal("alice"),path:"exact.bin",size:0)
    guard try await exact.read(loginSession,limit:65536) == Data(count:65536) else { throw CheckFailure("exact preview limit") }
    let forbidden = WorkFile(source:.personal("alice"),path:"forbidden.bin",size:0)
    do {
        _ = try await forbidden.read(loginSession,limit:1)
        throw CheckFailure("forbidden preview accepted")
    } catch APIError.http(403,_) {}
    let slow = WorkFile(source:.personal("alice"),path:"cancel.bin",size:0)
    let reading = Task { try await slow.read(loginSession,limit:WorkFile.previewLimit) }
    try await Task.sleep(for:.milliseconds(50))
    reading.cancel()
    do {
        _ = try await reading.value
        throw CheckFailure("preview ignored cancellation")
    } catch is CancellationError {}
    let original = WorkFile(source:.personal("alice"),path:"original.bin",size:0)
    guard try await original.read(loginSession) == Data(count:8*1024*1024) else { throw CheckFailure("original was truncated") }
    print("PASS · preview limit, exact boundary, forbidden response, cancellation and full original")
}
