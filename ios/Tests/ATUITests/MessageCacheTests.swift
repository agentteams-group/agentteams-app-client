import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct MessageCacheTests {
    @Test func secureReceiptOnlyFoldsIntoItsOwnCard() throws {
        let address = try ServerAddress("https://test.invalid")
        let account = AccountSession(matrix:address,controller:address,accessToken:"local",userID:"@a:s")
        let context = ManagerChatContext(session:account,room:"!a:s",manager:"@m:s",api:APIClient(),active:{ true })
        let id = String(repeating:"a",count:32)
        let card = MatrixEvent(event_id:"$card",sender:"@m:s",type:"m.room.message",origin_server_ts:1,
            state_key:nil,redacts:nil,content:["body":.string("[secure_input:\(id)]"),"msgtype":.string("m.text")])
        func receipt(_ n:Int, tag:String? = nil) -> MatrixEvent {
            var content:[String:JSONValue] = ["msgtype":.string("m.text"),
                "body":.string("安全输入 · demo-worker · API_KEY · 已保存，请验证连接。"),
                "m.mentions":.object(["user_ids":.array([.string("@m:s")])])]
            if let tag { content[SecureReceipt.key] = .string(tag) }
            return MatrixEvent(event_id:"$r\(n)",sender:"@a:s",type:"m.room.message",origin_server_ts:Double(n),
                               state_key:nil,redacts:nil,content:content)
        }
        var legacy = receipt(2)
        legacy.unsigned = .init(transaction_id:.string("secure-input-\(id)-receipt"))
        var room = ChatRoom(id:"!a:s")
        room.ingest([legacy,receipt(3),receipt(4,tag:id),receipt(5,tag:String(repeating:"b",count:32))])
        #expect(context.inputs(in:room.messages,events:room.events).hidden.isEmpty)
        room.ingest([card])
        let result = context.inputs(in:room.messages,events:room.events)
        #expect(result.hidden == ["$r2","$r4"])
        #expect(SecureReceipt(legacy,user:"@a:s",manager:"@m:s")?.target == "demo-worker · API_KEY")
        #expect(SecureReceipt(legacy,user:"@other:s",manager:"@m:s") == nil)
    }

    private func event(_ n:Int) -> MatrixEvent {
        MatrixEvent(event_id:"$\(n)",sender:"@a:s",type:"m.room.message",origin_server_ts:Double(n),
                    state_key:nil,redacts:nil,content:["body":.string("消息\(n)")])
    }

    @Test func cacheJoinsOnTimelineIDWhenLatestEditWasSuperseded() throws {
        var old = ChatRoom(id:"!a:s")
        old.previousBatch = "old"
        func edit(_ n:Int) -> MatrixEvent {
            MatrixEvent(event_id:"$e\(n)",sender:"@a:s",type:"m.room.message",origin_server_ts:Double(n),
                        state_key:nil,redacts:nil,content:ChatMessage.editContent(event:"$2",text:"v\(n)"))
        }
        old.ingest([event(1),event(2),edit(3)])
        let saved = try #require(old.historySnapshot())
        var room = ChatRoom(id:old.id)
        room.previousBatch = "gap"
        room.ingest([edit(4)])
        room.restoreOriginals([event(2)])
        room.restoreHistory(saved,timeline:[edit(4)])
        #expect(room.pendingHistory != nil)
        room.prepend([event(2)],end:"more",from:"gap")
        #expect(room.messages.map(\.body) == ["消息1","v4"])
        #expect(room.previousBatch == "old")
        var reopened = ChatRoom(id:old.id)
        let sync = [event(2),edit(4)]
        reopened.ingest(sync)
        reopened.restoreHistory(saved,timeline:sync)
        #expect(reopened.messages.map(\.body) == ["消息1","v4"])
        #expect(reopened.pendingHistory == nil)
    }

    @Test func diskKeepsRecentlyViewedPagesWhileAnOlderGapRemains() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let account = UUID()
        let cache = MessageCache(directory:folder)
        var old = ChatRoom(id:"!a:s")
        old.ingest([event(1),event(2)])
        old.historyExhausted = true
        var room = ChatRoom(id:old.id)
        room.previousBatch = "start"
        room.ingest([event(20)])
        room.restoreHistory(try #require(old.cachedHistory()),timeline:[event(20)])
        room.prepend((10...19).reversed().map(event),end:"gap",from:"start")
        cache.save(room,account:account)
        let saved = await cache.read(account:account,joined:[old.id])
        var reopened = ChatRoom(id:old.id)
        reopened.ingest([event(20)])
        reopened.restoreHistory(try #require(saved[old.id]),timeline:[event(20)])
        #expect(reopened.messages.map(\.id) == (10...20).map { "$\($0)" })
        #expect(reopened.previousBatch == "gap")
        reopened.prepend((2...9).reversed().map(event),end:"extra",from:"gap")
        #expect(reopened.pendingHistory == nil)
        #expect(reopened.historyExhausted)
        #expect(reopened.messages.map(\.id) == (1...20).map { "$\($0)" })
    }

    @Test func historyOverlapAndLateEditKeepLiveTail() throws {
        var old = ChatRoom(id:"!a:s")
        old.ingest((1...40).map(event))
        let disk = try #require(old.cachedHistory())
        let cache = TimelineCache()
        func tail(_ room:ChatRoom) -> String? {
            cache.rows(in:room,agents:[],thread:nil,assistant:true).last?.message.id
        }
        #expect(tail(old) == "$40")
        var live = ChatRoom(id:old.id)
        let batch = [event(40),event(41)]
        live.ingest(batch)
        live.restoreHistory(disk,timeline:batch)
        #expect(live.messages.count == 41)
        #expect(live.latestEventID == "$41")
        #expect(tail(live) == "$41")
        // Revising older content advances the receipt cursor, not the visible tail.
        live.ingest([MatrixEvent(event_id:"$edit",sender:"@a:s",type:"m.room.message",origin_server_ts:42,
                     state_key:nil,redacts:nil,content:ChatMessage.editContent(event:"$12",text:"修订"))])
        #expect(live.latestEventID == "$edit")
        #expect(tail(live) == "$41")
        live.ingest([event(43)])
        #expect(tail(live) == "$43")
    }

    @Test func cachedWindowKeepsEditsAndCanFetchBeyondTheCut() async throws {
        var room = ChatRoom(id:"!a:s")
        room.ingest((2001...2050).map(event))
        room.previousBatch = "2000"
        for start in stride(from:2000,through:50,by:-50) {
            room.prepend(((start-49)...start).reversed().map(event),end:start == 50 ? nil : "\(start-50)",from:"\(start)")
        }
        let edit = MatrixEvent(event_id:"$edit",sender:"@a:s",type:"m.room.message",origin_server_ts:2051,
                               state_key:nil,redacts:nil,content:ChatMessage.editContent(event:"$2050",text:"已改"))
        room.ingest([edit,event(2052)])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let account = UUID()
        let cache = MessageCache(directory:folder)
        cache.save(room,account:account)
        let written = await cache.read(account:account,joined:[room.id])
        #expect(written[room.id] != nil)
        let disk = MessageCache(directory:folder)
        let loaded = await disk.read(account:account,joined:[room.id])
        let snapshot = try #require(loaded[room.id])
        var reopened = ChatRoom(id:room.id)
        reopened.ingest([edit,event(2052),event(2053)])
        reopened.restoreHistory(snapshot)
        #expect(reopened.messages.first?.id == "$52")
        #expect(reopened.messages.count == 2001)
        #expect(reopened.messages.first { $0.id == "$2050" }?.body == "已改")
        #expect(reopened.previousBatch == "100")
        reopened.prepend((51...100).reversed().map(event),end:"50",from:"100")
        #expect(reopened.messages.first?.id == "$51")
        #expect(reopened.messages.count == 2002)
        reopened.trimHistory()
        #expect(reopened.messages.count == 2000)
        #expect(reopened.messages.first?.id == "$53")
    }

    @Test func completedRunSurvivesDiskAndAnEditOnlySyncGap() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let account = UUID()
        let cache = MessageCache(directory:folder)
        var old = ChatRoom(id:"!a:s")
        old.previousBatch = "older"
        let blocks: JSONValue = .array([
            .object(["type":.string("thinking"),"content":.string("分析")]),
            .object(["type":.string("tool_call"),"tool_name":.string("read"),"result":.string("结果")])
        ])
        func edit(_ n:Int, root:String) -> MatrixEvent {
            var content = ChatMessage.editContent(event:root,text:"版本\(n)")
            var body = content["m.new_content"]!.object!
            body["org.agentteams.run"] = .object(["blocks":blocks])
            content["m.new_content"] = .object(body)
            return MatrixEvent(event_id:"$e\(n)",sender:"@a:s",type:"m.room.message",origin_server_ts:Double(n),
                               state_key:nil,redacts:nil,content:content)
        }
        let last = edit(4,root:"$2")
        old.ingest([event(1),event(2),edit(3,root:"$2"),last])
        cache.save(old,account:account)
        let saved = await cache.read(account:account,joined:[old.id])
        let history = try #require(saved[old.id])
        #expect(Set(history.events.keys) == ["$1","$2","$e4"])
        var live = ChatRoom(id:old.id)
        live.previousBatch = "gap"
        live.ingest([edit(6,root:"$5")])
        live.restoreHistory(history)
        cache.save(live,account:account)
        #expect(await cache.read(account:account,joined:[old.id])[old.id]?.latest == "$e4")
        live.prepend([event(5)],end:"middle",from:"gap")
        #expect(live.messages.map(\.id) == ["$5"])
        live.prepend([last],end:"overlap",from:"middle")
        #expect(live.pendingHistory == nil)
        #expect(live.previousBatch == "older")
        #expect(live.messages.map(\.body) == ["消息1","版本4","版本6"])
        #expect(live.messages[1].content["org.agentteams.run"]?.object?["blocks"] == blocks)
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
        let cache = MessageCache(directory:folder.appendingPathComponent("messages"))
        let media = ChatMediaCache(directory:folder.appendingPathComponent("media"))
        let address = try ServerAddress("https://test.invalid")
        let account = AccountSession(matrix:address,controller:address,accessToken:"local",userID:"@a:s")
        let store = AppStore(session:account,api:APIClient(mediaCache:media),messageCache:cache)
        var room = ChatRoom(id:"!a:s")
        room.previousBatch = "page"
        room.prepend((1...2001).reversed().map(event),end:nil,from:"page")
        store.matrix.rooms[room.id] = room
        store.path = [.room(RoomDestination(id:room.id,name:"测试",target:nil))]
        store.drafts[room.id + "|"] = Draft(text:"未发送")
        #expect(store.matrix.rooms[room.id]?.messages.count == 2001)
        store.path = []
        #expect(store.matrix.rooms[room.id]?.messages.count == 2000)
        #expect(await cache.read(account:account.id,joined:[room.id]).count == 1)
        let retry = store.syncRetry
        try await store.clearMessageCache()
        #expect(store.matrix.rooms.isEmpty && store.syncRetry != retry)
        #expect(store.session?.id == account.id)
        #expect(store.drafts[room.id + "|"]?.text == "未发送")
        #expect(await cache.read(account:account.id,joined:[room.id]).isEmpty)
    }

    @MainActor @Test func clearingOneStorePreservesAnotherStoresOfflineOriginal() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let address = try ServerAddress("https://test.invalid")
        let account = AccountSession(matrix:address,controller:address,accessToken:"test",userID:"@a:s")
        let first = ChatMediaCache(directory:folder.appendingPathComponent("first"))
        let other = ChatMediaCache(directory:folder.appendingPathComponent("other"))
        let uri = "mxc://test.invalid/file"
        let bytes = Data("original".utf8)
        for cache in [first, other] {
            _ = try await cache.original(account,mxc:uri,name:"file") {
                try FileDownload(previewing:bytes,name:"file")
            }
        }
        let store = AppStore(session:account,api:APIClient(mediaCache:first))
        try await store.clearMessageCache()
        let offline: @Sendable () async throws -> FileDownload = { throw URLError(.notConnectedToInternet) }
        await #expect(throws:URLError.self) {
            try await first.original(account,mxc:uri,name:"file",load:offline)
        }
        let reopened = try await other.original(account,mxc:uri,name:"file",load:offline)
        #expect(try Data(contentsOf:reopened.url) == bytes)
    }
}
