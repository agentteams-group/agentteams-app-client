import Foundation
import ATCore

private final class TaskService: URLProtocol {
    static var steps: [(String,String,Int,String)] = []
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid")
        let (method,expected,status,json) = Self.steps.removeFirst()
        precondition(request.httpMethod == method && url.path == expected)
        if expected.contains("/tasks/") { precondition(url.query == "team=support") }
        if expected.contains("/assistant/") { precondition(url.query == "team=support") }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkLifecycle() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [TaskService.self]
    let api = APIClient(transport:URLSession(configuration:config))
    let store = Workspace(restore:false,api:api)
    let server = try ServerAddress("https://example.invalid")
    let s = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@me:s")
    store.signed = LoginSession(account:s,cookie:nil)
    let id = "!r:s"
    let active:Object = ["is_task_room":.bool(true),"archived":.bool(false),"can_archive":.bool(true)]
    let archived:Object = ["is_task_room":.bool(true),"archived":.bool(true),"can_archive":.bool(true),"can_delete":.bool(true)]
    let row:Object = ["room_id":.string(id),"room_meta":.object(["teamAdmin":.object(["userId":.string("@me:s")]),
                      "humanMembers":.array([.object(["userId":.string("@other:s")])])])]
    precondition(ArchiveScope.admin.matches(row,user:s.userID) && !ArchiveScope.member.matches(row,user:s.userID))
    precondition(!ArchiveScope.admin.matches(row,user:"@me:other") && ArchiveScope.member.matches(row,user:"@other:s"))
    func task(_ status:String,team:String = "support") -> WorkItemRecord {
        WorkItemRecord(["team_id":.string(team),"task_kind":.string("main"),"task_id":.string("A"),
                        "room_id":.string(team == "support" ? "room:" + id : "!o:s"),"status":.string(status)])
    }
    let main = task("in_progress")
    let child = WorkItemRecord(["team_id":.string("support"),"task_kind":.string("execution"),"task_id":.string("B"),
                                "main_task_id":.string("A"),"status":.string("in_progress")])
    let other = task("in_progress",team:"ops")
    let done = task("completed")
    let detail:Object = ["id":.string("A"),"team":.string("support"),"status":.string("in_progress"),"kind":.string("main")]
    precondition(main.canCancel(detail,level:1,teams:[]))
    precondition(!main.canCancel(detail,level:2,teams:[]) && main.canCancel(detail,level:2,teams:[["name":.string("support")]]))
    precondition(!main.canCancel(detail,level:3,teams:[]) && !other.canCancel(detail,level:1,teams:[]))
    for status in ["blocked","revision","cancelled","completed","unknown"] {
        precondition(!task(status).canCancel(detail,level:1,teams:[]))
    }
    precondition(RoomOperation.archive.allowed(active,room:id,records:[main]))
    precondition(!RoomOperation.delete.allowed(active,room:id,records:[done]))
    precondition(!RoomOperation.delete.allowed(archived,room:id,records:[done,child]))
    precondition(RoomOperation.delete.allowed(archived,room:id,records:[done,other]))
    precondition(!RoomOperation.unarchive.allowed(["archived":.bool(true)],room:id,records:[done]))
    print("PASS · exact archive roles, cancellation scope and child-aware deletion eligibility")

    let cancelPath = "/api/v1/tasks/A/cancel"
    TaskService.steps = [("POST",cancelPath,200,#"{"task":{"id":"A","team":"support","status":"cancelled"},"cancellation":{"id":"c","reason":"stop"},"projection":"pending"}"#),
                         ("POST",cancelPath,200,#"{"task":{"id":"B","status":"cancelled"},"projection":"applied"}"#)]
    do { _ = try await api.cancelTask(s,task:main,reason:" \n "); preconditionFailure() } catch {}
    let pending = try await api.cancelTask(s,task:main,reason:" stop ")
    precondition(pending == .pending)
    do { _ = try await api.cancelTask(s,task:main,reason:"stop"); preconditionFailure() } catch {}
    let node = WorkItemRecord(["task_id":.string("N"),"project_id":.string("P"),"team_id":.string("support"),
                               "task_kind":.string("workflow"),"status":.string("submitted")])
    let meta:Object = ["task_id":.string("N"),"project_id":.string("P"),"submission_id":.string("v2")]
    precondition(node.cancellationBody("stop",meta:meta)["submissionId"] == .string("v2"))
    TaskService.steps = [("GET","/api/v1/tasks/N/meta",200,#"{"task_id":"N","project_id":"P","submission_id":"v2"}"#),
                         ("POST","/api/v1/projects/P/tasks/N/cancel",200,#"{"project_id":"P","nodes":[{"id":"N","status":"cancelled"}]}"#)]
    let result = try await api.cancelTask(s,task:node,reason:"stop")
    precondition(result == .applied && TaskService.steps.isEmpty)
    print("PASS · cancellation reason, pending projection, mismatched receipt and scoped project submission")

    store.tasks = [done.raw,other.raw]
    let path = "/api/v1/task-rooms/!r:s/"
    let open = #"{"is_task_room":true,"archived":false,"can_archive":true}"#
    let closed = #"{"is_task_room":true,"archived":true,"can_archive":true,"can_delete":true}"#
    TaskService.steps = [("GET",path+"archive",200,open),("POST",path+"archive",200,"{}"),("GET",path+"archive",200,closed),
                         ("GET","/_matrix/client/v3/rooms/!r:s/state",200,"[]"),
                         ("GET","/_matrix/client/v3/rooms/!r:s/messages",200,#"{"chunk":[{"type":"m.room.message","sender":"@other:s","event_id":"$1","content":{"body":"old"}}],"end":"earlier"}"#),
                         ("GET",path+"archive",200,closed),("POST",path+"unarchive",200,"{}"),("GET",path+"archive",200,open)]
    let run = Execution(id:"run",agent:"@bot:s",group:false,capabilities:["steer"])
    store.drafts[id] = Draft(text:"queued")
    store.enqueue(id,run:run)
    try await store.changeRoom(.archive,room:id,session:s)
    precondition(store.archived.count == 1 && store.tasks.count == 2)
    await store.openHistory(id)
    precondition(store.matrix.rooms[id]?.previousBatch == "earlier" && store.feeds[id]?.messages.first?.body == "old")
    try await store.changeRoom(.unarchive,room:id,session:s)
    precondition(store.queues[id]?.first?.failed == true && store.queues[id]?.first?.draft.text == "queued")
    precondition(store.archived.isEmpty && store.matrix.rooms[id] != nil && TaskService.steps.isEmpty)
    store.archived = [row]
    store.drafts[id] = Draft(text:"draft")
    store.drafts["!o:s"] = Draft(text:"safe")
    store.work.outputs.task = done.id
    TaskService.steps = [("GET",path+"archive",200,closed),("POST",path+"delete",409,#"{"error":"active"}"#),
                         ("GET",path+"archive",200,closed),("POST",path+"delete",200,"{}"),
                         ("GET",path+"archive",200,closed),("POST",path+"delete",200,#"{"deleted":true,"failed_to_kick_users":[]}"#)]
    for _ in 0..<2 {
        do { try await store.changeRoom(.delete,room:id,session:s); preconditionFailure() } catch {}
        precondition(store.archived.count == 1 && store.tasks.count == 2 && store.matrix.rooms[id] != nil)
    }
    try await store.changeRoom(.delete,room:id,session:s)
    precondition(store.archived.isEmpty && store.matrix.rooms[id] == nil && store.feeds[id] == nil && store.drafts[id] == nil)
    precondition(store.records.map(\.id) == [other.id] && store.drafts["!o:s"]?.text == "safe" && store.work.outputs.task.isEmpty)
    precondition(TaskService.steps.isEmpty)
    print("PASS · isolated archive and history, restore, conflict and unverifiable delete, confirmed room cleanup")

    let scope = ReminderScope.team("support")
    let contextPath = "/api/v1/assistant/context"
    let values = #"{"owner":"worker:A","roomId":"!r:s","recipient":"@me:s","revision":"","context":{"enabled":true,"everySeconds":30}}"#
    let updated = #"{"owner":"worker:A","roomId":"!r:s","recipient":"@me:s","revision":"v2","context":{"enabled":false,"everySeconds":90}}"#
    TaskService.steps = [("GET",contextPath,200,values),("PUT",contextPath,409,"{}"),
                         ("GET",contextPath,200,updated),("GET",contextPath,200,values),("PUT",contextPath,200,updated)]
    let current = try await api.reminders(s,scope:scope,room:id)
    precondition(current.enabled && current.seconds == 30 && current.revision.isEmpty)
    precondition(current.changes(enabled:false,minutes:0.1) == nil && current.changes(enabled:false,minutes:525601) == nil)
    let body = current.changes(enabled:false,minutes:1.5)!
    precondition(body == ["enabled":.bool(false),"everySeconds":.number(90),"owner":.string("worker:A"),"revision":.string("")])
    do { _ = try await api.reminders(s,scope:scope,room:id,changes:body); preconditionFailure() }
    catch APIError.http(409,_) {}
    let latest = try await api.reminders(s,scope:scope,room:id)
    precondition(latest.revision == "v2" && !latest.enabled && latest.seconds == 90)
    do { _ = try await api.reminders(s,scope:scope,room:"!other:s"); preconditionFailure() }
    catch APIError.invalidResponse {}
    let wrong = body.merging(["owner":.string("other")]) { _,next in next }
    do { _ = try await api.reminders(s,scope:scope,room:id,changes:wrong); preconditionFailure() }
    catch APIError.invalidResponse {}
    precondition(TaskService.steps.isEmpty)
    print("PASS · scoped reminder update, interval limits, version conflict, reload and mismatched owner or room")
}
