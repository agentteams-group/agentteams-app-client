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
        if Self.requests.count == 1 {
            client?.urlProtocol(self,didFailWithError:URLError(.timedOut))
            return
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(#"{"event_id":"$sent"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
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
}
