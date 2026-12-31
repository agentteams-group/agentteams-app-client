import Foundation
import Testing
@testable import ATCore

@Test func chatOriginalSurvivesPreviewAndRespectsAccountAndClear() async throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let server = try ServerAddress("https://matrix.example.com")
    let session = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@a:test")
    let other = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@b:test")
    let uri = "mxc://example.com/a"
    let bytes = Data("full original".utf8)
    let cache = ChatMediaCache(directory:folder)
    let file = try await cache.original(session,mxc:uri,name:"a.mp4") {
        try FileDownload(previewing:bytes,name:"a.mp4")
    }
    try FileManager.default.removeItem(at:file.url)
    let fresh = ChatMediaCache(directory:folder)
    let offline: @Sendable () async throws -> FileDownload = { throw URLError(.notConnectedToInternet) }
    let replay = try await fresh.original(session,mxc:uri,name:"b.mp4",load:offline)
    #expect(try Data(contentsOf:replay.url) == bytes)
    await #expect(throws:URLError.self) { try await fresh.original(other,mxc:uri,name:"a",load:offline) }
    await #expect(throws:CocoaError.self) { try await fresh.original(session,mxc:uri,name:"a",limit:1,load:offline) }
    await fresh.clear(session.id)
    await #expect(throws:URLError.self) { try await fresh.original(session,mxc:uri,name:"a",load:offline) }
}

@Test func mutableAudioRevalidatesPrivateCopiesAndRejectsRevokedAccess() async throws {
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let server = try ServerAddress("https://files.example.com")
    let session = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@a:test")
    let other = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@b:test")
    let url = URL(string:"https://files.example.com/personal/a/song.mp3")!
    @Sendable func read(_ code: Int, _ expected: String?, account: AccountSession, path: URL,
                        body: String = "", tag: String = "v1", policy: String = "private") async throws -> FileDownload {
        let cache = ChatMediaCache(directory:folder)
        return try await cache.validated(account,request:URLRequest(url:path),name:"song.mp3") { request in
            #expect(request.value(forHTTPHeaderField:"If-None-Match") == expected)
            let temp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data(body.utf8).write(to:temp)
            return (temp,HTTPURLResponse(url:path,statusCode:code,httpVersion:nil,
                headerFields:["ETag":tag,"Cache-Control":policy,"Content-Length":String(body.utf8.count)])!)
        }
    }
    let first = try await read(200,nil,account:session,path:url,body:"original")
    try FileManager.default.removeItem(at:first.url)
    let replay = try await read(304,"v1",account:session,path:url)
    #expect(try String(contentsOf:replay.url,encoding:.utf8) == "original")
    _ = try await read(200,nil,account:other,path:url,body:"other")
    _ = try await read(200,nil,account:session,path:url.appendingPathExtension("copy"),body:"other")
    _ = try await read(200,"v1",account:session,path:url,body:"updated",tag:"v2")
    let updated = try await read(304,"v2",account:session,path:url,tag:"v2")
    #expect(try String(contentsOf:updated.url,encoding:.utf8) == "updated")
    await #expect(throws:APIError.self) { try await read(403,"v2",account:session,path:url) }
    _ = try await read(200,nil,account:session,path:url,body:"private",policy:"no-store")
    await #expect(throws:APIError.self) { try await read(304,nil,account:session,path:url) }
}
