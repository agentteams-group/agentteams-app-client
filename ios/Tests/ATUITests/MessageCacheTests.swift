import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct MessageCacheTests {
    private func event(_ n:Int) -> MatrixEvent {
        MatrixEvent(event_id:"$\(n)",sender:"@a:s",type:"m.room.message",origin_server_ts:Double(n),
                    state_key:nil,redacts:nil,content:["body":.string("消息\(n)")])
    }

    @Test func cachedWindowKeepsEditsAndCanFetchBeyondTheCut() throws {
        var room = ChatRoom(id:"!a:s")
        room.ingest((1001...1050).map(event))
        room.previousBatch = "1000"
        for start in stride(from:1000,through:50,by:-50) {
            room.prepend(((start-49)...start).reversed().map(event),end:start == 50 ? nil : "\(start-50)",from:"\(start)")
        }
        let edit = MatrixEvent(event_id:"$edit",sender:"@a:s",type:"m.room.message",origin_server_ts:1051,
                               state_key:nil,redacts:nil,content:ChatMessage.editContent(event:"$1050",text:"已改"))
        room.ingest([edit,event(1052)])
        let snapshot = try #require(room.cachedHistory())
        var reopened = ChatRoom(id:room.id)
        reopened.ingest([edit,event(1052),event(1053)])
        reopened.restoreHistory(snapshot)
        #expect(reopened.messages.first?.id == "$52")
        #expect(reopened.messages.count == 1001)
        #expect(reopened.messages.first { $0.id == "$1050" }?.body == "已改")
        #expect(reopened.previousBatch == "100")
        reopened.prepend((51...100).reversed().map(event),end:"50",from:"100")
        #expect(reopened.messages.first?.id == "$51")
        #expect(reopened.messages.count == 1002)
        reopened.trimHistory()
        #expect(reopened.messages.count == 1000)
        #expect(reopened.messages.first?.id == "$53")
    }

    @Test func freshSyncWinsAndGapsCannotReviveStaleContent() throws {
        var old = ChatRoom(id:"!a:s")
        old.ingest([event(1),event(2)])
        let history = try #require(old.cachedHistory())
        var live = ChatRoom(id:old.id)
        live.ingest([event(4)])
        live.previousBatch = "gap"
        live.restoreHistory(history)
        #expect(live.messages.map(\.id) == ["$4"])
        #expect(live.previousBatch == "gap")
        live.ingest([event(2),MatrixEvent(event_id:"$delete",sender:"@a:s",type:"m.room.redaction",
                                         origin_server_ts:3,state_key:nil,redacts:"$1",content:[:])])
        live.restoreHistory(history)
        #expect(live.messages.map(\.id) == ["$2","$4"])
        live.encrypted = true
        #expect(live.cachedHistory() == nil)
    }

    @Test func isolatedStorageAndClearingAlsoOrderPendingWrites() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let cache = MessageCache(directory:folder)
        let account = UUID()
        var room = ChatRoom(id:"!a:s")
        room.ingest([event(1)])
        cache.save(room,account:account)
        #expect(await cache.read(account:UUID(),joined:[room.id]).isEmpty)
        #expect(await cache.read(account:account,joined:[room.id]).count == 1)
        cache.remove(room.id,account:account)
        #expect(await cache.read(account:account,joined:[room.id]).isEmpty)
        cache.save(room,account:account)
        #expect(await cache.read(account:account,joined:[]).isEmpty)
        #expect(await cache.read(account:account,joined:[room.id]).isEmpty)
        cache.save(room,account:account)
        cache.removeAccount(account)
        #expect(await cache.read(account:account,joined:[room.id]).isEmpty)
        cache.save(room,account:account)
        try await cache.clear()
        #expect(await cache.read(account:account,joined:[room.id]).isEmpty)
    }

    @MainActor @Test func leavingTheRoomTrimsHistoryAndClearKeepsLoginAndDrafts() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let cache = MessageCache(directory:folder)
        let address = try ServerAddress("https://test.invalid")
        let account = AccountSession(matrix:address,controller:address,accessToken:"local",userID:"@a:s")
        let store = AppStore(session:account,api:APIClient(),messageCache:cache)
        var room = ChatRoom(id:"!a:s")
        room.previousBatch = "page"
        room.prepend((1...1001).reversed().map(event),end:nil,from:"page")
        store.matrix.rooms[room.id] = room
        store.path = [.room(RoomDestination(id:room.id,name:"测试",target:nil))]
        store.drafts[room.id + "|"] = Draft(text:"未发送")
        #expect(store.matrix.rooms[room.id]?.messages.count == 1001)
        store.path = []
        #expect(store.matrix.rooms[room.id]?.messages.count == 1000)
        #expect(await cache.read(account:account.id,joined:[room.id]).count == 1)
        let retry = store.syncRetry
        try await store.clearMessageCache()
        #expect(store.matrix.rooms.isEmpty && store.syncRetry != retry)
        #expect(store.session?.id == account.id)
        #expect(store.drafts[room.id + "|"]?.text == "未发送")
        #expect(await cache.read(account:account.id,joined:[room.id]).isEmpty)
    }
}
