import Foundation
import ATCore

// No live room writes. The first request times out so the retry must reuse its transaction.
private final class StubMatrix: URLProtocol {
    static var requests: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid")
        Self.requests.append(url)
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
}

@MainActor func checkWorkspace() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubMatrix.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
    let id = "!r:s"
    var room = ChatRoom(id:id)
    room.members = ["@me:s":"用户","@bot:s":"助手"]
    store.matrix.rooms[id] = room
    store.managers = [["name":.string("default"),"roomID":.string(id),"matrixUserID":.string("@bot:s")]]
    store.drafts[id] = Draft(text:"测试重试")
    let transaction = store.drafts[id]!.transaction
    await store.send(id)
    precondition(store.failed[id] == transaction && store.drafts[id]?.text == "测试重试")
    await store.send(id)
    precondition(StubMatrix.requests.count == 2 && StubMatrix.requests[0] == StubMatrix.requests[1])
    precondition(store.drafts[id]?.text == "" && store.failed[id] == nil)

    let run = Execution(id:"run",agent:"@bot:s",group:false,capabilities:["stop","steer"])
    store.drafts["!other:s"] = Draft(text:"其他会话")
    for text in ["first","second"] {
        store.drafts[id] = Draft(text:text,transaction:text)
        store.enqueue(id,run:run)
    }
    await store.drain(id)
    precondition(StubMatrix.requests.count == 2)
    let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"{"event_id":"$end","type":"m.room.message","sender":"@bot:s","content":{"com.agentteams.execution":{"run_id":"run","status":"completed","capabilities":["stop","steer"]}}}"#.utf8))
    store.matrix.rooms[id]?.ingest([event])
    await store.drain(id)
    precondition(StubMatrix.requests.suffix(2).map(\.lastPathComponent) == ["first","second"])
    precondition(store.queues[id]?.isEmpty == true && store.drafts["!other:s"]?.text == "其他会话")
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
    store.openRoom(id)
    store.reading[id] = "$start"
    let main = WorkItemRecord(["task_id":.string("A"),"room_id":.string(id),"team_id":.string("one")])
    let child = WorkItemRecord(["task_id":.string("B"),"room_id":.string(id),"team_id":.string("one")])
    store.tasks = [main.raw,child.raw]
    store.openTask(main)
    store.work.tab = "拓扑"
    store.work.query = "A"
    store.openTask(child)
    precondition(store.work.query.isEmpty && store.work.tab == "概要" && store.work.task == child.id)
    store.openRoom(id)
    store.goBack()
    precondition(store.work.task == child.id && store.section == .work)
    store.goBack()
    precondition(store.work.query == "A" && store.work.tab == "拓扑" && store.work.task == main.id)
    store.goBack()
    precondition(store.selected == id && store.section == .assistant && store.reading[id] == "$start")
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
    store.teams = [["name":.string("blue")]]
    store.showCopy(WorkFile(source:.team("blue"),path:"report.md",size:2))
    precondition(store.section == .work && store.work.page == .files && store.work.files.selected == "team/blue/report.md")
    store.showCopy(WorkFile(source:.team("unavailable"),path:"report.md",size:2))
    precondition(store.work.files.team == "blue")
    print("PASS · navigate to saved file, reject inaccessible team")
}
