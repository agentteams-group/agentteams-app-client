import ATCore
import Foundation

private final class HistoryPages:URLProtocol {
    static var requests:[String] = []
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "example.invalid")
        var response = "[]"
        if url.lastPathComponent == "messages" {
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems!
            precondition(query.contains(URLQueryItem(name:"dir",value:"f")) && query.contains(URLQueryItem(name:"to",value:"third")))
            let cursor = query.first { $0.name == "from" }!.value!
            Self.requests.append(cursor)
            switch cursor {
            case "sync1":
                response = #"{"chunk":[{"type":"m.room.message","event_id":"$2","sender":"@bot:s","origin_server_ts":2,"content":{"body":"二"}}],"end":"between"}"#
            case "between":
                if Self.requests.filter({ $0 == cursor }).count == 1 {
                    client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost))
                    return
                }
                // Already present from the second sync. Keep going until the server's boundary.
                response = #"{"chunk":[{"type":"m.room.message","event_id":"$3","sender":"@bot:s","origin_server_ts":3,"content":{"body":"三"}}],"end":"edge"}"#
            case "edge":
                response = #"{"chunk":[]}"#
            default: preconditionFailure("unexpected history cursor")
            }
        } else { precondition(url.lastPathComponent == "state") }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor func checkHistory() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [HistoryPages.self]
    let store = Workspace(restore:false,api:APIClient(transport:URLSession(configuration:config)))
    let server = try ServerAddress("https://example.invalid")
    store.signed = LoginSession(account:AccountSession(matrix:server,controller:server,accessToken:"",userID:"@me:s"),cookie:nil)
    let id = "!room:s"
    func sync(_ time:Int,_ text:String,_ cursor:String,limited:Bool) throws {
        let value = """
        {"next_batch":"sync\(time)","rooms":{"join":{"!room:s":{"timeline":{"limited":\(limited),"prev_batch":"\(cursor)","events":[
        {"type":"m.room.message","event_id":"$\(time)","sender":"@bot:s","origin_server_ts":\(time),"content":{"body":"\(text)"}}
        ]}}}}}
        """
        store.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(value.utf8)))
    }
    try sync(1,"一","older",limited:false)
    try sync(3,"三","second",limited:true)
    try sync(4,"四","third",limited:true)
    store.reading[id] = ["":ReadingSpot(id:"$1")]
    store.drafts[id] = Draft(text:"未发送")
    await store.loadState(id)
    precondition(HistoryPages.requests == ["sync1","between"])
    precondition(store.error == nil && store.roomLoadErrors[id] != nil && !store.hydrated.contains(id))
    try sync(5,"五","live",limited:false)
    await store.loadState(id)
    precondition(HistoryPages.requests == ["sync1","between","between","edge"])
    precondition(store.feeds[id]?.bubbles.map(\.text) == ["一","二","三","四","五"])
    precondition(store.hydrated.contains(id) && store.matrix.rooms[id]?.previousBatch == "older")
    precondition(store.roomLoadErrors[id] == nil)
    precondition(store.reading[id]?[""]?.id == "$1" && store.drafts[id]?.text == "未发送")
    print("PASS · repeated sync gaps, overlapping pages, failed history retry and concurrent live updates")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let account = UUID()
    let cache = MessageCache(directory:folder)
    let original = store.matrix.rooms[id]!
    cache.save(original,account:account)
    let loaded = await cache.read(account:account,joined:[id])
    var fresh = ChatRoom(id:id)
    fresh.ingest([original.events["$5"]!])
    fresh.restoreHistory(loaded[id]!)
    store.matrix.rooms[id] = fresh
    store.rebuild(id)
    precondition(store.feeds[id]?.bubbles.map(\.text) == ["一","二","三","四","五"])
    cache.remove(id,account:account)
    let remaining = await cache.read(account:account,joined:[id])
    precondition(remaining.isEmpty)
    print("PASS · cached room feed restored from disk and deleted")
}
