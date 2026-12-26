import Foundation
import ATCore

// No live room writes. The first request times out so the retry must reuse its transaction.
private final class StubMatrix: URLProtocol {
    static var requests: [URL] = []
    static var decisions: [Object] = []
    static var queuedBodies: [Object] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid")
        Self.requests.append(url)
        let queued = ["first","second"].contains(url.lastPathComponent)
        if url.path.contains("!decisions:s") || queued {
            var data = request.httpBody ?? Data()
            if data.isEmpty,let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating:0,count:1024)
                while true {
                    let count = stream.read(&bytes,maxLength:bytes.count)
                    if count <= 0 { break }
                    data.append(contentsOf:bytes.prefix(count))
                }
            }
            let body = try! JSONDecoder().decode(Object.self,from:data)
            if queued { Self.queuedBodies.append(body) }
            else { Self.decisions.append(body) }
        }
        if Self.requests.count == 1 || Self.requests.count == 5 {
            client?.urlProtocol(self,didFailWithError:URLError(.timedOut))
            return
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(#"{"event_id":"$sent"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkGroupControls() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubMatrix.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    let id = "!group:s",user = "@me:s",agent = "@first:s",other = "@second:s"
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:user),cookie:nil)
    store.workers = [agent,other].map { ["matrixUserID":.string($0)] }
    store.hydrated.insert(id)
    func event(_ name:String,_ state:String,from:String = "@first:s",owner:String = "@me:s",
               target:String = "turn",edit:Bool = false) throws -> MatrixEvent {
        var data:Object = ["com.agentteams.execution":.object(["run_id":.string("same"),"message_run_id":.string(target),
            "controllers":.array([.string(owner)]),"status":.string(state),
            "capabilities":.array([.string("group_stop"),.string("group_steer")])])]
        if edit { data["m.relates_to"] = .object(["rel_type":.string("m.replace"),"event_id":.string("$a")]) }
        return try sampleEvent(name,state == "running" ? 10 : 20,data,from:from)
    }
    var room = ChatRoom(id:id)
    room.members = [agent:"助手甲",other:"助手乙",user:"本人"]
    room.ingest([try event("$a","running"),try event("$b","running",from:other)])
    let runs = Execution.active(room,user:user,agents:store.agentIDs)
    precondition(runs.count == 2 && runs[0].agent == agent)
    var pair = room
    pair.members[other] = nil
    precondition(Execution.active(pair,user:user,agents:store.agentIDs) == [runs[0]])
    pair.ingest([try sampleEvent("$dm",5,["com.agentteams.execution":.object(["run_id":.string("direct"),
        "capabilities":.array([.string("stop"),.string("steer")]),"status":.string("running")])],from:agent)])
    let direct = Execution.active(pair,user:user,agents:store.agentIDs)
    precondition(direct.count == 1 && !direct[0].group)
    pair.ingest([try sampleEvent("$done",16,["com.agentteams.execution":.object(["run_id":.string("direct"),
        "capabilities":.array([.string("stop"),.string("steer")]),"status":.string("completed")])],from:agent)])
    precondition(Execution.active(pair,user:user,agents:store.agentIDs) == [runs[0]])
    let run = runs[0],before = StubMatrix.requests.count
    store.matrix.rooms[id] = room
    store.drafts[id] = Draft(text:"稍后",target:agent)
    store.enqueue(id,run:run)
    room.ingest([try event("$wrong-user","completed",owner:"@else:s"),try event("$wrong-turn","failed",target:"old"),
        try event("$edit","stopped",edit:true),try event("$gone","completed"),
        try sampleEvent("$redact",25,["redacts":.string("$gone")],from:agent,type:"m.room.redaction")])
    store.matrix.rooms[id] = room
    precondition(Execution.active(room,user:user,agents:store.agentIDs) == runs)
    await store.drain(id)
    precondition(StubMatrix.requests.count == before && store.queues[id]?.count == 1)
    store.drafts[id] = Draft(text:"补充",target:other)
    await store.send(id,run:run)
    precondition(StubMatrix.requests.count == before && store.drafts[id]?.text == "补充")
    await store.send(id,run:runs[1])
    precondition(StubMatrix.requests.count == before + 1 && StubMatrix.requests.last!.path.contains("/send/com.agentteams.group_control/agentteams_group_"))
    await store.send(id,run:run,stop:true)
    await store.send(id,run:runs[1],stop:true)
    await store.send(id,run:run,stop:true)
    precondition(StubMatrix.requests.count == before + 3)
    precondition(store.isStopping(run,in:id) && store.isStopping(runs[1],in:id))
    func refusal(_ name:String,from:String = "@first:s",request:String = "$sent",turn:String = "same") throws -> MatrixEvent {
        try sampleEvent(name,17,["version":.number(1),"request_event_id":.string(request),
            "run_id":.string(turn),"status":.string("rejected")],from:from,type:"com.agentteams.group_control_ack")
    }
    room.ingestMac([try refusal("$wrong-sender",from:"@stranger:s"),try refusal("$wrong-key",request:"$old"),
                    try refusal("$wrong-run",turn:"other"),try refusal("$withdrawn"),
                    try sampleEvent("$removed",18,["redacts":.string("$withdrawn")],from:agent,type:"m.room.redaction")])
    store.matrix.rooms[id] = room
    store.rebuild(id)
    precondition(store.isStopping(run,in:id) && store.isStopping(runs[1],in:id))
    room.ingestMac([try refusal("$refusal",from:other)])
    store.matrix.rooms[id] = room
    store.rebuild(id)
    precondition(store.isStopping(run,in:id) && !store.isStopping(runs[1],in:id))
    precondition(store.error?.contains("助手乙") == true && store.queues[id]?.count == 1)
    print("PASS · rejected stop restores only the exact Agent and request, stale and withdrawn receipts ignored")
    room.ingest([try event("$stopping","stopping"),try event("$end-b","stopped",from:other)])
    store.matrix.rooms[id] = room
    store.rebuild(id)
    await store.drain(id)
    precondition(StubMatrix.requests.count == before + 3 && store.queues[id]?.count == 1)
    precondition(store.isStopping(run,in:id) && !store.isStopping(runs[1],in:id))
    room.ingest([try event("$end-a","stopped")])
    store.matrix.rooms[id] = room
    store.rebuild(id)
    await store.drain(id)
    precondition(StubMatrix.requests.count == before + 4 && store.queues[id]?.isEmpty == true)
    precondition(store.stopping[id] == nil)
    room.events["$end-a"] = nil
    room.ingest([try event("$lost","unavailable")])
    store.matrix.rooms[id] = room
    store.drafts[id] = Draft(text:"保留",target:agent)
    store.enqueue(id,run:run)
    await store.drain(id)
    precondition(StubMatrix.requests.count == before + 4 && store.queues[id]?.first?.failed == true)
    let readOnly = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$readonly","type":"m.room.power_levels","origin_server_ts":50,"state_key":"","content":{"events":{"m.room.message":40},"users_default":10}}"#.utf8))
    store.matrix.rooms[id]?.ingestMac([readOnly])
    store.drafts[id] = Draft(text:"未发送正文")
    await store.send(id)
    precondition(StubMatrix.requests.count == before + 4 && store.drafts[id]?.text == "未发送正文")
    let writable = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$write","type":"m.room.power_levels","origin_server_ts":60,"state_key":"","content":{"events_default":40,"users":{"@me:s":40},"events":{"com.agentteams.group_control":50}}}"#.utf8))
    store.matrix.rooms[id]?.ingestMac([writable])
    precondition(store.canPost(id) && !store.canPost(id,event:"com.agentteams.group_control"))
    store.archived = [["room_id":.string(id)]]
    precondition(!store.canPost(id))
    print("PASS · read-only room, restored write access, distinct control rights and archived drafts")
    print("PASS · scoped group controls, changed mentions, duplicate stop, concurrent agents and queued release after confirmation")
}

@MainActor func checkTeamAccess() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubMatrix.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    let user = AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s")
    store.signed = LoginSession(account:user,cookie:nil)
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":1}"#.utf8))
    let dm = "!dm:s",group = "!group:s"
    store.matrix.rooms[dm] = ChatRoom(id:dm)
    store.matrix.rooms[group] = ChatRoom(id:group)
    var team:Object = ["name":.string("support"),"leaderDMRoomID":.string(dm),"teamRoomID":.string(group),
                       "admin":.object(["name":.string("me"),"matrixUserId":.string("@me:other")])]
    store.teams = [team]
    store.tasks = [["room_id":.string(dm),"title":.string("私聊")]]
    precondition(store.conversations.map(\.id) == [group] && store.reminderScope(dm) == nil)
    store.openRoom(dm)
    precondition(store.selected == nil)
    store.drafts[dm] = Draft(text:"不同域的同名账号")
    let count = StubMatrix.requests.count
    await store.send(dm)
    precondition(StubMatrix.requests.count == count)
    team["admin"] = .object(["name":.string("old"),"matrixUserId":.string(user.userID)])
    store.teams = [team]
    precondition(store.conversations.filter(\.assistant).map(\.id) == [dm] && store.reminderScope(dm) != nil)
    team["admin"] = .object(["name":.string("me")])
    store.teams = [team]
    precondition(store.conversations.filter(\.assistant).map(\.id) == [dm])
    let location = ExpiredLocation(store,account:user)
    team["admin"] = .object(["name":.string("other")])
    store.teams = [team]
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":3}"#.utf8))
    location.restore(store)
    precondition(store.drafts[dm] == nil && store.conversations.map(\.id) == [group])
    store.matrix.rooms[dm] = nil
    store.matrix.invites[dm] = "私聊"
    store.matrix.invites["!public:s"] = "普通群聊"
    precondition(store.visibleInvites == ["!public:s"])
    print("PASS · team assistant full identity, legacy name, role loss, invitation, group and direct access")

    let task = "!task:s", child = "!child:s", archived = "!archive:s"
    for id in [task,child,archived] { store.matrix.rooms[id] = ChatRoom(id:id) }
    store.tasks = [
        ["team_id":.string("support"),"task_id":.string("one"),"room_id":.string(task)],
        ["team_id":.string("support"),"task_id":.string("two"),"room_id":.string("room:" + child),"parent_task_id":.string("one")],
        ["team_id":.string("other"),"task_id":.string("one"),"source_room_id":.string(group)],
        ["team_id":.string("support"),"task_id":.string("old"),"room_id":.string(archived)]
    ]
    store.archived = [["room_id":.string(archived)]]
    let worker = "!worker:s", removed = "!deleted-team:s", other = "!other:s"
    store.workers = [["name":.string("helper"),"roomID":.string(worker)]]
    for id in [worker,removed,other] { store.matrix.rooms[id] = ChatRoom(id:id) }
    store.teams.append(["name":.string("removed"),"teamRoomID":.string(removed)])
    precondition(Set(store.listedRooms(store.conversations).map(\.id)) == [group,removed])
    store.teams.removeLast()
    precondition(store.listedRooms(store.conversations).map(\.id) == [group])
    precondition(store.visibleInvites == ["!public:s"])
    let linked = store.roomTasks(group)
    precondition(linked.map(\.id) == ["support//one","support//two"])
    precondition(store.roomTasks(task).map(\.key) == ["one"])
    store.switchSection(.teams)
    precondition(store.selected == group)
    store.openTask(linked[0])
    precondition(store.section == .work && store.work.task == linked[0].id)
    for id in [task,child,archived,worker,removed,other] {
        store.openRoom(id)
        precondition(store.selected == id)
        store.switchSection(.teams)
        precondition(store.selected == group)
    }
    store.teams = []
    store.switchSection(.teams)
    precondition(store.selected == nil)
    print("PASS · team list only includes current groups, related tasks respect team scope and direct navigation")
}

@MainActor func checkWorkspace() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubMatrix.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    if let address = ProcessInfo.processInfo.environment["AT_TEST_UNTRUSTED_LAN"] {
        for matrix in [address,server.base.absoluteString] {
            var prompted = false
            await store.login(matrix:matrix,controller:address,user:"test",password:"not-sent") { prompt in
                precondition(store.loading && prompt.address == address && !prompted)
                precondition(prompt.fingerprint.filter(\.isHexDigit).count == 64)
                prompted = true
                await store.login(matrix:"invalid",controller:"invalid",user:"test",password:"not-sent")
                precondition(store.loading && store.error == nil)
                return false
            }
            precondition(prompted && !store.loading && store.error == nil && store.session == nil)
            precondition(StubMatrix.requests.isEmpty)
        }
        print("PASS · declined LAN certificate stops login before authentication, including separate Controller")
    }
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
    let id = "!r:s"
    var room = ChatRoom(id:id)
    room.members = ["@me:s":"用户","@bot:s":"助手"]
    store.matrix.rooms[id] = room
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":1}"#.utf8))
    store.managers = [["name":.string("default"),"roomID":.string(id),"matrixUserID":.string("@bot:s")]]
    do {
        let topic = try JSONDecoder().decode(AssistantTopic.self, from:Data(#"{"id":"abc","roomId":"!topic:s","title":"Example","createdAt":1}"#.utf8))
        store.topicDirectories[id] = [topic]
        store.matrix.rooms[topic.roomId] = ChatRoom(id:topic.roomId)
        precondition(store.canAccessRoom(topic.roomId) && store.topicParent(topic.roomId) == id)
        precondition(store.conversations.first { $0.id == topic.roomId }?.assistant == true)
        precondition(!store.listedRooms(store.conversations).contains { $0.id == topic.roomId })
        let profile = store.profile
        store.profile = nil
        precondition(!store.canAccessRoom(topic.roomId))
        store.profile = profile
        store.matrix.rooms[topic.roomId] = nil
        store.topicDirectories = [:]
        print("PASS · assistant topics inherit access from the main conversation")
    }
    store.drafts[id] = Draft(text:"测试重试")
    let transaction = store.drafts[id]!.transaction
    await store.send(id)
    precondition(store.drafts[id]?.attempt != nil && store.drafts[id]?.transaction == transaction && store.drafts[id]?.text == "测试重试")
    let run = Execution(id:"run",agent:"@bot:s",group:false,capabilities:["stop","steer"])
    precondition(store.drafts[id]?.changesTarget(run) == true)
    await store.send(id,run:run)
    precondition(StubMatrix.requests.count == 1 && store.error?.contains("运行已变化") == true)
    await store.send(id)
    precondition(StubMatrix.requests.count == 2 && StubMatrix.requests[0] == StubMatrix.requests[1])
    precondition(store.drafts[id]?.text == "" && store.drafts[id]?.attempt == nil)

    let next = Execution(id:"new-run",agent:run.agent,group:false,capabilities:run.capabilities)
    store.drafts[id] = Draft(text:"补充到原运行",attempt:.supplement(run))
    let pending = store.drafts[id]!
    precondition(!pending.changesTarget(run) && pending.changesTarget(next) && pending.changesTarget(nil))
    await store.send(id)
    await store.send(id,run:next)
    store.enqueue(id,run:next)
    precondition(StubMatrix.requests.count == 2 && store.queues[id] == nil && store.drafts[id]?.transaction == pending.transaction)
    store.drafts[id]?.transaction = UUID().uuidString
    precondition(store.drafts[id]?.attempt == nil && store.drafts[id]?.text == pending.text)
    print("PASS · retry cannot silently switch between a message, a supplement, another run or queue")
    store.drafts["!other:s"] = Draft(text:"其他会话")
    do {
        let id = "!worker:s"
        var dm = ChatRoom(id:id)
        dm.members = ["@me:s":"用户","@bot:s":"助手"]
        store.matrix.rooms[id] = dm
        store.workers = [["roomID":.string(id),"matrixUserID":.string("@bot:s")]]
        func direct(_ name:String, _ time:Int, _ id:String, _ status:String) throws -> MatrixEvent {
            try sampleEvent(name,time,["com.agentteams.execution":.object(["run_id":.string(id),
                "status":.string(status),"capabilities":.array([.string("stop"),.string("steer")])])],from:"@bot:s")
        }
        store.matrix.rooms[id]?.ingest([try direct("$running",1,"run","running")])
        for text in ["first","second"] {
            store.drafts[id] = Draft(text:text,transaction:text)
            store.enqueue(id,run:run)
        }
        await store.drain(id)
        precondition(StubMatrix.requests.count == 2)
        let event = try direct("$end",2,"run","completed")
        store.matrix.rooms[id]?.ingest([event])
        await store.drain(id)
        precondition(StubMatrix.requests.count == 3 && store.queues[id]?.first?.id == "second",
                     "A single DM completion must release only one queued message")
        store.matrix.rooms[id]?.ingest([event,try direct("$stale",3,"earlier","completed")])
        await store.drain(id)
        precondition(StubMatrix.requests.count == 3)
        store.matrix.rooms[id]?.ingest([try direct("$next",4,"next","running")])
        await store.drain(id)
        precondition(StubMatrix.requests.count == 3)
        store.matrix.rooms[id]?.ingest([try direct("$next-end",5,"next","completed")])
        await store.drain(id)
        precondition(StubMatrix.requests.suffix(2).map(\.lastPathComponent) == ["first","second"])
        precondition(StubMatrix.queuedBodies.map { $0.text("body") } == ["first","second"])
        precondition(StubMatrix.queuedBodies.allSatisfy { $0["m.mentions"]?.object?["user_ids"]?.strings == ["@bot:s"] })
        store.workers = []
        precondition(store.queues[id]?.isEmpty == true && store.drafts["!other:s"]?.text == "其他会话")
        for status in ["stopped","failed"] {
            let halted = Execution(id:status,agent:"@bot:s",group:false,capabilities:["stop","steer"])
            store.matrix.rooms[id]?.ingest([try direct("$start-"+status,6,status,"running")])
            store.drafts[id] = Draft(text:"hold "+status,transaction:"hold-"+status)
            store.enqueue(id,run:halted)
            store.matrix.rooms[id]?.ingest([try direct("$end-"+status,7,status,status)])
            await store.drain(id)
            precondition(StubMatrix.requests.count == 4 && store.queues[id]?.first?.id == "hold-"+status &&
                         store.queues[id]?.first?.failed == true,
                         "Stopped or failed DM runs must not auto-send")
            store.queues[id] = nil
        }
        print("PASS · direct queue holds after stop or failure, one completion releases one addressed message")
    }
    store.archived = [["room_id":.string(id)]]
    store.drafts[id] = Draft(text:"归档后不允许发送")
    await store.send(id)
    precondition(StubMatrix.requests.count == 4 && store.error?.contains("归档") == true)
    print("PASS · retry identity, ordered queue after termination, isolated drafts, archive guard")
    let batch1 = #"""
    {"next_batch":"one","rooms":{"join":{"!r:s":{"timeline":{"prev_batch":"older","events":[
        {"type":"m.room.message","event_id":"$start","sender":"@bot:s","origin_server_ts":10,"content":{"body":"首段","streaming":true}}
    ]}}}}}
    """#
    let batch2 = #"""
    {"next_batch":"two","rooms":{"join":{"!r:s":{"timeline":{"limited":true,"prev_batch":"gap","events":[
        {"type":"m.room.message","event_id":"$update","sender":"@bot:s","origin_server_ts":12,"content":{"body":"* 终稿","m.new_content":{"body":"终稿"},"m.relates_to":{"rel_type":"m.replace","event_id":"$start"}}}
    ]}}}}}
    """#
    store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(batch1.utf8)))
    store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(batch2.utf8)))
    precondition(store.feeds[id]?.messages.first?.body == "终稿" && store.feeds[id]?.receipt == "$update")
    precondition(store.matrix.rooms[id]?.previousBatch == "older" && store.feeds[id]?.missing.isEmpty == true)
    print("PASS · limited reconnect preserves original, last edit and pagination cursor")
    try await checkDecisions(store)
    precondition(StubMatrix.requests.count == 6 && StubMatrix.requests[4] == StubMatrix.requests[5])
    precondition(StubMatrix.decisions.count == 2 && StubMatrix.decisions[0] == StubMatrix.decisions[1])
    let answer = StubMatrix.decisions[0]
    precondition(answer.text("body").hasPrefix("@bot ") && answer["m.mentions"]?.object?["user_ids"]?.strings == ["@bot:s"])
    precondition(answer["m.relates_to"]?.object?["m.in_reply_to"]?.object?.text("event_id") == "$retry")
    precondition(answer["com.agentteams.answer"]?.object?.text("context_id") == "retry")
    print("PASS · retry preserves decision payload, request reference and exact Matrix mention")
    store.openRoom(id)
    store.reading[id] = ["":ReadingSpot(id:"$start")]
    let main = WorkItemRecord(["task_id":.string("A"),"room_id":.string(id),"team_id":.string("one")])
    let child = WorkItemRecord(["task_id":.string("B"),"room_id":.string(id),"team_id":.string("one")])
    store.tasks = [main.raw,child.raw]
    store.openTask(main)
    precondition(store.work.boardTop == main.id)
    store.work.tab = "拓扑"
    store.work.query = "A"
    store.openTask(child)
    precondition(store.work.boardTop == child.id)
    store.work.boardTop = main.id
    precondition(store.work.query.isEmpty && store.work.tab == "概要" && store.work.task == child.id)
    store.openRoom(id)
    store.goBack()
    precondition(store.work.task == child.id && store.section == .work)
    precondition(store.work.boardTop == main.id)
    store.goBack()
    precondition(store.work.query == "A" && store.work.tab == "拓扑" && store.work.task == main.id)
    precondition(store.work.boardTop == main.id)
    store.goBack()
    precondition(store.selected == id && store.section == .assistant && store.reading[id]?[""]?.id == "$start")
    store.switchSection(.work)
    store.work.query = "A"
    store.work.project = "one/"
    store.openTask(main)
    store.openTask(child)
    store.showTaskBoard()
    precondition(store.work.task == nil && store.work.query == "A" && store.work.project == "one/")
    store.humans = [["matrixUserID":.string("@person:s"),"name":.string("name")]]
    precondition(store.portrait("@person:s",in:room).name == "name")
    precondition(store.portrait("@person:foreign",in:room).kind == nil)
    precondition(store.pictures(room).first?.name == "default")
    print("PASS · task and room return path, filter and tab restoration, exact directory portraits")
    let link = "#workbench/tasks/A/collaboration?room=%21r%3As"
    let reminder = try sampleEvent("$dispatch",22,["body":.string("已受理 [查看任务](\(link))")],from:"@bot:s")
    room.ingest([reminder])
    let dispatch = room.messages.first { $0.id == "$dispatch" }!
    let duplicate = WorkItemRecord(["task_id":.string("A"),"room_id":.string("!else:s"),"team_id":.string("two")])
    store.tasks.append(duplicate.raw)
    precondition(store.linkedTask(dispatch,in:"!source:s")?.id == main.id)
    precondition(CollaborationLink(link)?.room == id)
    precondition(CollaborationLink("https://example.com/" + link) == nil)
    precondition(CollaborationLink("#workbench/tasks/A/collaboration?room=") == nil)
    print("PASS · Dashboard collaboration link uses the exact task room across teams")
    let sync = #"""
    {"next_batch":"avatar","rooms":{"join":{"!r:s":{
        "state":{"events":[{"type":"m.room.member","state_key":"@bot:s","event_id":"$member","content":{"membership":"join","avatar_url":"mxc://s/bot"}}]},
        "timeline":{"events":[{"type":"com.agentteams.session_receipt","event_id":"$receipt","sender":"@bot:s","content":{"version":1,"status":"read","m.relates_to":{"rel_type":"com.agentteams.session_receipt","event_id":"$start"}}}]}
    }}}}
    """#
    store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(sync.utf8)))
    precondition(store.portrait("@bot:s",in:store.matrix.rooms[id]!).mxc == "mxc://s/bot")
    let current = store.matrix.rooms[id]!
    let bot = Portrait(kind:"agent",name:"default",mxc:"mxc://s/bot")
    precondition(store.pictures(current) == [bot])
    let teams = store.teams, managers = store.managers, workers = store.workers
    store.managers = []
    store.workers = managers
    store.teams = [["leaderDMRoomID":.string(id),"leaderName":.string("default")]]
    precondition(store.pictures(current) == [bot])
    store.teams = [["teamRoomID":.string(id),"leaderName":.string("default"),"workerNames":.array([.string("other")])]]
    precondition(store.pictures(current) == [bot,Portrait(kind:"agent",name:"other")])
    store.workers[0]["matrixUserID"] = .string("@bot:foreign")
    precondition(store.pictures(current).first?.mxc == nil)
    store.teams = teams; store.managers = managers; store.workers = workers
    let invite = #"""
    {"next_batch":"invite","rooms":{"invite":{"!invite:s":{"invite_state":{"events":[
        {"type":"m.room.avatar","state_key":"","content":{"url":"mxc://s/invite"}}
    ]}}}}}
    """#
    store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(invite.utf8)))
    precondition(store.invitationPictures["!invite:s"]?.mxc == "mxc://s/invite")
    store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(#"{"next_batch":"left","rooms":{"leave":{"!invite:s":{}}}}"#.utf8)))
    precondition(store.invitationPictures.isEmpty)
    print("PASS · exact Matrix avatar fallback for platform and team assistants, groups and invitations")
    precondition(store.feeds[id]?.evidence["$start"]?.first?.event_id == "$receipt")
    print("PASS · initial sync retains avatar and session receipt metadata")
    let location = ExpiredLocation(store,account:store.session!)
    precondition(location.matches(store.session!))
    let other = AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:other")
    precondition(!location.matches(other))
    let foreign = try ServerAddress("https://example.invalid/other")
    let otherHost = AccountSession(matrix:server,controller:foreign,accessToken:"",userID:"@me:s")
    precondition(!location.matches(otherHost))
    store.matrix.rooms = [:]
    store.drafts = [:]
    store.selections = [:]
    location.restore(store)
    precondition(store.selected == nil && store.drafts.isEmpty)
    print("PASS · expired session isolates identity, deployment and removed rooms")
    store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"me","permissionLevel":1}"#.utf8))
    store.teams = [["name":.string("blue"),"humanMembers":.array([.string("me")])],
                   ["name":.string("red"),"humanMembers":.array([.object(["name":.string("me")])])],
                   ["name":.string("foreign"),"admin":.object(["name":.string("me"),"matrixUserId":.string("@me:foreign")])]]
    precondition(store.copyTeams == ["blue","red"])
    store.showCopy(WorkFile(source:.team("blue"),path:"任务文件/report.md",size:2))
    precondition(store.section == .work && store.work.page == .files && store.work.files.selected == "team/blue/任务文件/report.md")
    precondition(store.work.files.prefix == "任务文件/")
    store.showCopy(WorkFile(source:.team("unavailable"),path:"report.md",size:2))
    precondition(store.work.files.team == "blue")
    print("PASS · navigate to saved file, reject inaccessible team")
}
