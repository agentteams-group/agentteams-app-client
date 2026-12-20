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
