import Foundation
import Testing
@testable import ATCore
@testable import ATUI

@Suite(.serialized) @MainActor
struct QueueTests {
    @Test func matrixVideoPreloadsFullHDPosterWithinBudget() {
        func canLoad(_ size:Int64?) -> Bool {
            BrowserFile.workspace(WorkspaceFile(name:"clip.mp4",source:.matrix("mxc://host/video"),size:size,isVideo:true)).canPreloadVideoPoster
        }
        #expect(canLoad(20_777_434))
        #expect(!canLoad(nil))
        #expect(!canLoad(0))
        #expect(!canLoad(64 * 1024 * 1024 + 1))
    }

    @Test func artifactCoversShareOneRendererAndRespectSessionAndVersion() {
        let cache = ArtifactCoverCache<Int>()
        let user = UUID(), first = UUID(), second = UUID()
        func file(_ version:String) -> WorkspaceFile {
            WorkspaceFile(name:"clip.mp4",source:.artifact(task:"t",team:"a",id:"video",version:version),size:8800000)
        }
        let slot = cache.slot(file("v1"),account:user)
        #expect(slot.claim(first))
        let copy = cache.slot(file("v1"),account:user)
        #expect(!copy.claim(second))
        slot.finish(first)
        #expect(copy.claim(second))
        slot.finish(first,1)
        #expect(copy.image == nil)
        copy.finish(second,2)
        #expect(cache.slot(file("v1"),account:user).image == 2)
        #expect(!slot.claim(first))
        #expect(cache.slot(file("v2"),account:user).image == nil)
        #expect(cache.slot(file("v1"),account:UUID()).image == nil)
        cache.clear()
        #expect(cache.slot(file("v1"),account:user).image == nil)
    }

    let room = "!dm:s"

    private func setup(worker: Bool = false) throws -> AppStore {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [QueueProtocol.self]
        let server = try ServerAddress("https://example.invalid")
        let session = AccountSession(matrix:server,controller:server,accessToken:"test",userID:"@u:s")
        let store = AppStore(session:session,api:APIClient(transport:URLSession(configuration:config)))
        store.profile = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"u","permissionLevel":1}"#.utf8))
        let peer = try JSONDecoder().decode(Assistant.self,from:Data(#"{"name":"default","matrixUserID":"@a:s","roomID":"!dm:s"}"#.utf8))
        if worker { store.workers = [peer] } else { store.managers = [peer] }
        var chat = ChatRoom(id:room)
        chat.members = ["@u:s":"User","@a:s":"Leader"]
        store.matrix.rooms[room] = chat
        try ingest(store,"running","first",1)
        return store
    }

    private func ingest(_ store: AppStore, _ status: String, _ run: String, _ time: Int) throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data("""
        {"type":"m.room.message","event_id":"$\(time)","origin_server_ts":\(time),"sender":"@a:s",
         "content":{"com.agentteams.execution":{"run_id":"\(run)","message_run_id":"msg-\(run)",
           "controllers":["@u:s"],"capabilities":["group_steer","group_stop"],"status":"\(status)"}}}
        """.utf8))
        store.matrix.rooms[room]?.ingest([event])
    }

    private func enqueue(_ store: AppStore, _ text: String) throws -> QueuedMessage {
        let run = try #require(store.active(room).first)
        let item = QueuedMessage(id:UUID().uuidString,waitingFor:run,text:text,mention:run.agent,extra:[:])
        store.queues[room,default:[]].append(item)
        return item
    }

    private func echo(_ transaction: String, sender: String = "@u:s", type: String = "m.room.message") throws -> MatrixEvent {
        try JSONDecoder().decode(MatrixEvent.self,from:Data("""
        {"event_id":"$echo","sender":"\(sender)","type":"\(type)","unsigned":{"age":1,"transaction_id":"\(transaction)"},
         "content":{"body":"same","transaction_id":"spoof"}}
        """.utf8))
    }

    @Test func activeExecutionTracksMembershipAndPermissionsEvenWithUnchangedMessages() throws {
        let store = try setup()
        let running = try #require(store.active(room).first)
        let revision = store.matrix.rooms[room]?.messageRevision
        store.matrix.rooms[room]?.fullyRead = "$1"
        #expect(store.active(room) == [running])
        store.matrix.rooms[room]?.members["@a:s"] = nil
        store.matrix.rooms[room]?.members["@a:other"] = "Leader"
        #expect(store.active(room).isEmpty)
        store.matrix.rooms[room]?.members["@a:s"] = "Leader"
        #expect(store.active(room) == [running])
        let managers = store.managers
        store.managers = []
        #expect(store.active(room).isEmpty)
        store.managers = managers
        #expect(store.active(room) == [running])
        store.readOnly.insert(room)
        #expect(store.active(room).isEmpty)
        store.readOnly.remove(room)
        store.matrix.rooms[room]?.encrypted = true
        #expect(store.active(room).isEmpty)
        store.matrix.rooms[room]?.encrypted = false
        #expect(store.active(room) == [running])
        let profile = store.profile
        store.profile = nil
        #expect(store.active(room).isEmpty)
        #expect(store.matrix.rooms[room]?.messageRevision == revision)
        store.profile = profile
        #expect(store.active(room) == [running])
        let snapshot = store.matrix.rooms[room]
        try ingest(store,"completed","first",2)
        #expect(store.active(room).isEmpty)
        store.matrix.rooms[room] = snapshot
        #expect(store.active(room) == [running])
        store.matrix.rooms[room]?.events["$1"] = nil
        #expect(store.active(room).isEmpty)
    }

    @Test func readAudienceRequiresFullStateAndUsesExactMemberIDs() throws {
        let store = try setup()
        store.teams = try JSONDecoder().decode([Team].self,from:Data(#"""
        [{"name":"team","humanMembers":[{"matrixUserId":"@h:s"},{"matrixUserId":"@absent:s"}]}]
        """#.utf8))
        var chat = try #require(store.matrix.rooms[room])
        #expect(store.readAudience(chat,extra:[:]) == nil)
        let state = try ["@h:s","@h:other","@u:s","@a:s"].map { id in
            try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"type":"m.room.member","state_key":"\(id)","content":{"membership":"join","displayname":"Same"}}
            """.utf8))
        }
        chat.ingestRoomState(state)
        #expect(store.readAudience(chat,extra:ChatMessage.editContent(event:"$q",text:"new")) == nil)
        #expect(store.readAudience(chat,extra:["com.agentteams.control":.object(["action":.string("stop")])]) == nil)
        let snapshot = try #require(store.readAudience(chat,extra:[:])?.object)
        #expect(snapshot["version"] == .number(1))
        guard case .array(let members) = snapshot["members"] else { Issue.record("Missing audience"); return }
        #expect(members.compactMap { $0.object?["user_id"]?.string } == ["@a:s","@h:other","@h:s","@u:s"])
        #expect(members.compactMap { $0.object?["kind"]?.string } == ["agent","member","human","human"])
    }

    @Test func unaddressedGroupTextAndVoiceNeverSteerTheSoleWorker() throws {
        let store = try setup(worker:true)
        let destination = RoomDestination(id:room,name:"Task",target:nil)
        store.matrix.rooms[room]?.members["@leader:s"] = "Leader"
        let draft = Draft(text:"跟踪 PR 进度")
        let implicit = store.executionTarget(destination,targets:draft.targets)
        #expect(implicit == nil)
        #expect(store.sendRoute(draft,room:room,selected:implicit).eventType == "m.room.message")
        let run = try #require(store.executionTarget(destination,targets:["@a:s"]))
        #expect(store.sendRoute(Draft(text:"继续",mention:"@a:s"),room:room,selected:run).eventType == "com.agentteams.group_control")
    }

    @Test func multipleMentionsTravelWithTheExactGroupTargetsAndMembershipIsRechecked() async throws {
        let store = try setup()
        store.workers = [try JSONDecoder().decode(Assistant.self,from:Data(#"{"name":"b","matrixUserID":"@b:s"}"#.utf8))]
        store.matrix.rooms[room]?.members["@b:s"] = "B"
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$b","origin_server_ts":2,"sender":"@b:s",
         "content":{"com.agentteams.execution":{"run_id":"second","message_run_id":"msg-b",
         "controllers":["@u:s"],"capabilities":["group_steer","group_stop"],"status":"running"}}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([event])
        let state = try ["@a:s","@b:s","@u:s"].map { id in
            try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"type":"m.room.member","state_key":"\(id)","content":{"membership":"join"}}
            """.utf8))
        }
        store.matrix.rooms[room]?.ingestRoomState(state)
        let runs = store.active(room)
        try #require(runs.count == 2)
        let chat = try #require(store.matrix.rooms[room])
        var draft = Draft()
        for member in chat.mentionCandidates(excluding:"@u:s",query:"") { draft.insertMention(member) }
        #expect(store.sendRoute(draft,room:room,selected:nil) == .supplement(runs[0],others:[runs[1]]))
        draft.attachment = Attachment(name:"demo.png",mime:"image/png",data:Data())
        #expect(store.sendRoute(draft,room:room,selected:nil) == .message)
        draft.attachment = nil
        draft.mention = "@idle:s"
        #expect(store.sendRoute(draft,room:room,selected:nil) == .message)
        draft.mention = nil
        var text = draft.text + "继续"
        var extra = [String:JSONValue]()
        draft.address(&text,extra:&extra,room:chat,user:"@u:s",leader:nil)
        var calls = 0
        QueueProtocol.handle = { request in
            calls += 1
            #expect(request.url?.path.hasSuffix("/send/com.agentteams.group_control/agentteams_group_tx") == true)
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating:0,count:4096)
                let length = stream.read(&buffer,maxLength:buffer.count)
                if length > 0 { data = Data(buffer.prefix(length)) }
            }
            let body = try? JSONDecoder().decode([String:JSONValue].self,from:data)
            #expect(body?["m.mentions"]?.object?["user_ids"]?.strings == ["@a:s","@b:s"])
            #expect(body?["body"] == .string("@a @b 继续"))
            #expect(body?["com.agentteams.read_audience"]?.object?["version"] == .number(1))
            #expect(body?["targets"] == .array([
                .object(["agent_id":.string("@a:s"),"run_id":.string("first")]),
                .object(["agent_id":.string("@b:s"),"run_id":.string("second")])]))
            return 200
        }
        defer { QueueProtocol.handle = nil }
        let sent = await store.control(runs[0],room:room,stop:false,text:text,transaction:"tx",extra:extra,others:[runs[1]])
        #expect(sent)
        let stopped = await store.control(runs[0],room:room,stop:true,text:"",transaction:"stop",others:[runs[1]])
        #expect(!stopped)
        let stopA = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"event_id":"$stop-a","sender":"@u:s","type":"com.agentteams.group_control","origin_server_ts":3,
         "content":{"action":"stop","version":1,"targets":[{"agent_id":"@a:s","run_id":"first"}]}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([stopA])
        #expect(store.sendRoute(draft,room:room,selected:nil) == .message)
        #expect(store.stopping(runs[0],room:room))
        #expect(!store.stopping(runs[1],room:room))
        #expect(store.stoppableTargets(draft,room:room) == [runs[1]])
        store.matrix.rooms[room]?.members["@b:s"] = nil
        #expect(store.stoppableTargets(draft,room:room).isEmpty)
        let retry = await store.send(room:room,text:text,target:nil,transactionID:"retry",extra:extra)
        #expect(!retry && calls == 1)
        let edit: [String:JSONValue] = ["m.mentions":.object(["user_ids":.array([])]),"m.new_content":.object(extra)]
        let staleEdit = await store.send(room:room,text:"* 修改",target:nil,transactionID:"edit",extra:edit)
        #expect(!staleEdit && calls == 1)
    }

    @Test func confirmedSendSurvivesTimelineResetBeforeHTTPReturns() async throws {
        let store = try setup()
        let event = try echo("tx")
        QueueProtocol.handle = { _ in
            store.reconcileDeliveries(in:self.room,events:[event])
            store.matrix.rooms[self.room] = ChatRoom(id:self.room)
            return 503
        }
        defer { QueueProtocol.handle = nil }
        let sent = await store.send(room:room,text:"same",target:nil,transactionID:"tx")
        #expect(sent && !store.sending && store.error == nil)
    }

    @Test func syncedDeliveryWinsOverLostHTTPResponse() async throws {
        let store = try setup()
        let draft = Draft(text:"same")
        store.drafts[room + "|"] = draft
        let event = try echo(draft.transaction)
        QueueProtocol.handle = { _ in
            store.matrix.rooms[self.room]?.ingest([event])
            return 503
        }
        defer { QueueProtocol.handle = nil }
        let delivered = await store.send(room:room,text:draft.text,target:nil,transactionID:draft.transaction)
        #expect(delivered && store.error == nil)
    }

    @Test func lateSyncConfirmsOnlyTheFailedDraftFromThisRoomAndSender() async throws {
        let store = try setup()
        let key = room + "|$parent"
        var draft = Draft(text:"same")
        store.drafts[key] = draft
        QueueProtocol.handle = { _ in 503 }
        defer { QueueProtocol.handle = nil }
        let result = await store.send(room:room,text:draft.text,target:nil,transactionID:draft.transaction)
        #expect(!result && store.error == nil)
        #expect(store.drafts[key]?.deliveryError != nil)
        store.drafts[key]?.failed = true
        store.drafts[key]?.failedRoute = .message
        let tx = draft.transaction
        let event = try echo(tx)
        store.reconcileDeliveries(in:"!different:s", events:[event])
        let missing = try JSONDecoder().decode(MatrixEvent.self,from:Data("""
        {"event_id":"$x","type":"m.room.message","sender":"@u:s","content":{"body":"same","transaction_id":"\(tx)"}}
        """.utf8))
        var foreign = event
        foreign.room_id = "!different:s"
        store.reconcileDeliveries(in:room,events:[foreign,missing,try echo(tx,sender:"@u:other"),try echo("other"),
                                                 try echo(tx,type:"m.room.redaction"),try echo(tx,type:"com.agentteams.group_control")])
        #expect(store.drafts[key]?.transaction == tx)
        draft.edited()
        draft.text = "next"
        store.drafts[room + "|"] = draft
        store.reconcileDeliveries(in:room,events:[event,event])
        #expect(store.drafts[key] == nil)
        #expect(store.drafts[room + "|"]?.text == "next")
        store.drafts[key] = draft
        store.reconcileDeliveries(in:room,events:[event])
        #expect(store.drafts[key]?.text == "next")
    }

    @Test func lateEditEchoRestoresOnlyTheOriginalThreadDraft() throws {
        let store = try setup()
        let key = room + "|$thread"
        let chat = try #require(store.matrix.rooms[room])
        var draft = Draft(text:"草稿",reply:"$other")
        draft.beginEditing(ChatMessage(id:"$mine",sender:"@u:s",timestamp:2,body:"旧消息",content:[:]),in:chat,user:"@u:s")
        draft.failed = true
        draft.failedRoute = .message
        store.drafts[key] = draft
        store.drafts[room + "|"] = Draft(text:"外层")
        let receipt = try echo(draft.transaction)
        store.reconcileDeliveries(in:room,events:[receipt])
        store.reconcileDeliveries(in:room,events:[receipt])
        #expect(store.drafts[key]?.text == "草稿")
        #expect(store.drafts[key]?.reply == "$other")
        #expect(store.drafts[key]?.failed == false && store.drafts[key]?.edit == nil)
        #expect(store.drafts[room + "|"]?.text == "外层")
    }

    @Test func groupEchoOnlyRemovesItsFailedQueueEntry() async throws {
        let store = try setup()
        let item = try enqueue(store,"first")
        let next = try enqueue(store,"second")
        QueueProtocol.handle = { _ in 503 }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(item,room:room)
        let txn = "agentteams_group_" + item.id.replacingOccurrences(of:"-",with:"").lowercased()
        store.reconcileDeliveries(in:room,events:[try echo(item.id),try echo(txn),try echo(next.id)])
        #expect(store.queues[room]?.first?.failed == true)
        store.reconcileDeliveries(in:room,events:[try echo(txn,type:"com.agentteams.group_control")])
        #expect(store.queues[room]?.map(\.id) == [next.id])
    }

    @Test func reminderReplyCarriesVerifiedPlaintextForMessageAndGroupSteer() async throws {
        let store = try setup()
        let raw = #"{"type":"m.room.message","event_id":"$digest","room_id":"!dm:s","sender":"@a:s","content":{"msgtype":"m.text","body":"Issue #42\r\n是否跟进？","org.agentteams.assistant_reminder":{"recipient":"@u:s","requestId":"r"}}}"#
        let reminder = try JSONDecoder().decode(MatrixEvent.self,from:Data(raw.utf8))
        store.matrix.rooms[room]?.ingest([reminder])
        let relation = JSONValue.object(["m.in_reply_to":.object(["event_id":.string("$digest")])])
        let extra = ["m.relates_to":relation]
        var calls = 0, deliveries = [[String:JSONValue]]()
        var lookup = raw, status = 200
        QueueProtocol.handle = { request in
            if request.httpMethod == "GET" {
                #expect(request.url?.path.hasSuffix("/rooms/!dm:s/event/$digest") == true)
                calls += 1
                QueueProtocol.state = lookup
                return status
            } else {
                QueueProtocol.state = nil
                var data = request.httpBody ?? Data()
                if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    data = (try? JSONSerialization.data(withJSONObject:JSONSerialization.jsonObject(with:stream))) ?? Data()
                }
                deliveries.append((try? JSONDecoder().decode([String:JSONValue].self,from:data)) ?? [:])
            }
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        let run = try #require(store.active(room).first)
        let sent = await store.send(room:room,text:"好的",target:nil,transactionID:"reply",extra:extra)
        let steered = await store.control(run,room:room,stop:false,text:"好的",transaction:"control",extra:extra)
        #expect(sent && steered && calls == 2 && deliveries.count == 2)
        for item in deliveries {
            #expect(item["m.relates_to"] == relation)
            #expect(item["body"] == .string("> <@a:s> Issue #42\n> 是否跟进？\n\n好的"))
        }
        lookup = raw.replacingOccurrences(of:"@u:s",with:"@u:other")
        _ = await store.send(room:room,text:"ok",target:nil,transactionID:"other",extra:extra)
        #expect(deliveries.last?["body"] == .string("ok"))
        lookup = raw.replacingOccurrences(of:"\"sender\":",with:"\"unsigned\":{\"redacted_because\":{}},\"sender\":")
        _ = await store.send(room:room,text:"ok",target:nil,transactionID:"gone",extra:extra)
        #expect(deliveries.last?["body"] == .string("ok") && calls == 4)
        lookup = raw
        _ = await store.send(room:room,text:"file",target:nil,transactionID:"file",
                             extra:["m.relates_to":relation,"msgtype":.string("m.file")])
        #expect(deliveries.last?["body"] == .string("file") && calls == 4)
        let ordinary = JSONValue.object(["m.in_reply_to":.object(["event_id":.string("$1")])])
        _ = await store.send(room:room,text:"plain",target:nil,transactionID:"ordinary",extra:["m.relates_to":ordinary])
        #expect(deliveries.last?["body"] == .string("plain") && calls == 4)
        lookup = raw.replacingOccurrences(of:"!dm:s",with:"!other:s")
        _ = await store.send(room:room,text:"other",target:nil,transactionID:"different",extra:extra)
        #expect(deliveries.last?["body"] == .string("other") && calls == 5)
        status = 404
        lookup = raw
        _ = await store.send(room:room,text:"missing",target:nil,transactionID:"unavailable",extra:extra)
        #expect(deliveries.last?["body"] == .string("missing") && calls == 6)
        #expect(deliveries.last?["m.relates_to"] == relation)
        QueueProtocol.handle = { request in
            #expect(request.httpMethod == "GET")
            try? setPower(store,#"{"events_default":50}"#)
            QueueProtocol.state = raw
            return 200
        }
        let blocked = await store.send(room:room,text:"blocked",target:nil,transactionID:"revoked",extra:extra)
        #expect(!blocked && !store.canPost(room,event:"m.room.message"))
    }

    @Test func readRetryKeepsReminderAndNeverClearsANewerNotification() async throws {
        let store = try setup()
        func reminder(_ id: String, _ time: Double) -> MatrixEvent {
            MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:time,
                        state_key:nil,redacts:nil,content:["body":.string("digest"),
                            "org.agentteams.assistant_reminder":.object(["recipient":.string("@u:s"),"title":.string("助手")])])
        }
        store.matrix.rooms[room]?.ingest([reminder("$first",2)])
        store.matrix.rooms[room]?.unread = 1
        var calls = 0
        QueueProtocol.handle = { request in
            #expect(request.httpMethod == "POST" && request.url?.lastPathComponent == "read_markers")
            calls += 1
            if calls == 2 {
                store.matrix.rooms[room]?.ingest([reminder("$second",3)])
                store.matrix.rooms[room]?.unread = 2
            }
            return calls == 1 ? 503 : 200
        }
        defer { QueueProtocol.handle = nil }
        await #expect(throws:APIError.self) { try await store.markRead(room,through:"$first") }
        #expect(store.inboxItems.total == 1 && store.matrix.rooms[room]?.fullyRead == nil)
        try await store.markRead(room,through:"$first")
        #expect(store.matrix.rooms[room]?.unread == 2)
        #expect(store.inboxItems.contains { $0.event == "$second" })
        try await store.markRead(room,through:"$first")
        #expect(calls == 2)
        try await store.markRead(room,through:"$second")
        #expect(store.inboxItems.isEmpty && store.matrix.rooms[room]?.fullyRead == "$second")
    }

    @Test func digestUsesFirstParagraphWithoutLinkTargetsAndClearsOnRead() throws {
        let store = try setup()
        let body = " [PR #1](https://example.invalid)\r\n已完成\r\n \r\n第二段"
        let marker: JSONValue = .object(["recipient":.string("@u:s"),"title":.string("团队助手")])
        let message = MatrixEvent(event_id:"$digest",sender:"@a:s",type:"m.room.message",origin_server_ts:2,
            state_key:nil,redacts:nil,content:["body":.string(body),"org.agentteams.assistant_reminder":marker])
        store.matrix.rooms[room]?.ingest([message])
        store.matrix.rooms[room]?.unread = 1
        let item = try #require(store.inboxItems.first)
        #expect(item.title == "团队助手 · PR #1 已完成")
        #expect(item.event == "$digest")
        store.matrix.rooms[room]?.fullyRead = "$digest"
        #expect(store.inboxItems.isEmpty)
    }

    @Test func inboxKeepsDistinctDecisionsAndFoldsTheControllerCopyUntilTimeout() throws {
        let store = try setup()
        let now = Date.now
        let stamp = now.timeIntervalSince1970 * 1000
        let payload = try JSONDecoder().decode([String:JSONValue].self,from:Data("""
        {"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"a","context_id":"ctx:1","status":"pending","tool_name":"mcp","expires_at":\(stamp+60000)},
         "org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","question":"查阅？"}]}}
        """.utf8))
        store.matrix.rooms[room]?.ingest([MatrixEvent(event_id:"$ask",sender:"@a:s",type:"m.room.message",
            origin_server_ts:stamp,state_key:nil,redacts:nil,content:payload)])
        let project = try JSONDecoder().decode(Project.self,from:Data(#"{"project_id":"p","title":"项目","status":"active"}"#.utf8))
        let record = try JSONDecoder().decode(AttentionItem.self,from:Data(#"""
        {"task_id":"t","task_title":"任务","kind":"decision","question":"查阅？","room_id":"!dm:s",
         "event_id":"$ask","resolved":false,"expires_at":"2020-01-01T01:02:03.000Z"}
        """#.utf8))
        store.attention = [WorkItem(project:project,item:record)]
        let items = store.inboxItems
        let current = items.visible(at:now)
        #expect(current.count == 2 && Set(current.map(\.id)).count == 2)
        #expect(current.allSatisfy { $0.event == "$ask" && $0.room == room })
        #expect(items.visible(at:now.addingTimeInterval(65)).count == 1)
        let later = items.visible(at:now.addingTimeInterval(1801))
        #expect(later.count == 1 && later.first?.title.contains("已超时") == true)
        store.profile = nil
        #expect(store.inboxItems.isEmpty)
    }

    private func ping(_ id: String, _ time: Double) -> MatrixEvent {
        MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:time,
                    state_key:nil,redacts:nil,content:["body":.string("ping"),
                        "m.mentions":.object(["user_ids":.array([.string("@u:s")])])])
    }

    @Test func mentionJumpOnlyAcknowledgesTheVisibleTargetAndKeepsNewPings() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.ingest([ping("$ping",2)])
        try ingest(store,"running","later",3)
        store.matrix.rooms[room]?.unread = 2
        store.matrix.rooms[room]?.highlights = 1
        var calls = 0
        QueueProtocol.handle = { request in
            calls += 1
            #expect(request.url?.lastPathComponent == "read_markers")
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                data = (try? JSONSerialization.data(withJSONObject:JSONSerialization.jsonObject(with:stream))) ?? Data()
            }
            let fields = try? JSONDecoder().decode([String:String].self,from:data)
            #expect(fields == ["m.read":"$ping","m.fully_read":"$ping"])
            if calls == 1 { return 503 }
            store.matrix.rooms[room]?.ingest([ping("$new",4)])
            store.matrix.rooms[room]?.highlights = 2
            return 200
        }
        defer { QueueProtocol.handle = nil }
        try await store.markRead(room,through:"$3",mention:true)
        #expect(calls == 0)
        await #expect(throws:APIError.self) { try await store.markRead(room,through:"$ping",mention:true) }
        #expect(store.inboxItems.first?.event == "$ping")
        try await store.markRead(room,through:"$ping",mention:true)
        #expect(store.matrix.rooms[room]?.fullyRead == "$ping")
        #expect(store.matrix.rooms[room]?.unread != 0)
        #expect(store.inboxItems.total == 1 && store.inboxItems.first?.event == "$new")
        try await store.markRead(room,through:"$ping",mention:true)
        #expect(calls == 2)
    }

    @Test func mentionJumpClearsOnlyReadMentionsDespiteStaleServerCounts() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.ingest([ping("$ping",2)])
        try ingest(store,"running","later",3)
        store.matrix.rooms[room]?.unread = 2
        store.matrix.rooms[room]?.highlights = 1
        QueueProtocol.handle = { _ in 200 }
        defer { QueueProtocol.handle = nil }
        try await store.markRead(room,through:"$ping",mention:true)
        #expect(store.inboxItems.isEmpty)
        store.matrix.rooms[room]?.highlights = 1
        #expect(store.inboxItems.isEmpty)
        store.matrix.rooms[room]?.ingest([ping("$next",4)])
        #expect(store.inboxItems.first?.event == "$next")
        store.matrix.rooms[room]?.receipts["@u:s"] = "$next"
        #expect(store.inboxItems.isEmpty)
    }

    @Test func teamInboxUsesJoinedRoomsAndRoutesMentionsToTheOriginalEvent() throws {
        let store = try setup()
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"team","teamRoomID":"!group:s","leaderDMRoomID":"!private:s"}"#.utf8))
        store.teams = [team]
        var chat = ChatRoom(id:"!group:s")
        chat.highlights = 3
        chat.previousBatch = "older"
        chat.ingest([MatrixEvent(event_id:"$ping",sender:"@a:s",type:"m.room.message",origin_server_ts:2,
            state_key:nil,redacts:nil,content:["body":.string("@u"),"m.mentions":.object(["user_ids":.array([.string("@u:s")])])])])
        store.matrix.rooms[chat.id] = chat
        store.matrix.rooms["!private:s"] = ChatRoom(id:"!private:s")
        store.matrix.rooms["!private:s"]?.highlights = 4
        store.matrix.rooms[room]?.highlights = 2
        store.matrix.rooms[room]?.previousBatch = "older"
        let items = store.inboxItems.visible(at:.now)
        #expect(items.total == 5)
        let group = items.filter { store.teamRoomIDs(team).contains($0.room) }
        #expect(group.total == 3)
        let mention = try #require(group.first)
        store.openRoom(mention.room,event:mention.event,mention:mention.kind == .mention)
        guard case .room(let destination) = store.path.last else { Issue.record("Missing destination"); return }
        #expect(destination.id == chat.id && destination.event == "$ping" && destination.mention)
        store.readOnly.insert(chat.id)
        #expect(store.inboxItems.total == 2)
    }

    @Test func processWaitsOnlyForItsOwnPendingDecision() throws {
        let store = try setup()
        let now = Date.now.timeIntervalSince1970 * 1000
        func message(_ id:String, _ content:String, sender:String = "@a:s") throws -> MatrixEvent {
            MatrixEvent(event_id:id,sender:sender,type:"m.room.message",origin_server_ts:now,
                        state_key:nil,redacts:nil,content:try JSONDecoder().decode([String:JSONValue].self,from:Data(content.utf8)))
        }
        let action = try message("$step",#"{"org.agentteams.run_id":"codex:message:!dm:s:$request","body":"tool"}"#)
        let ask = #"{"org.agentteams.run":{"version":"1","run_id":"codex:message:!dm:s:$request","blocks":[{"type":"confirmation","confirmation_id":"q","question":"继续？","status":"pending"}]}}"#
        let approval = #"{"m.relates_to":{"m.in_reply_to":{"event_id":"$request"}},"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"p","context_id":"ctx","tool_name":"mcp","status":"pending"}}"#
        store.matrix.rooms[room]?.ingest([action,try message("$foreign",ask,sender:"@other:s"),
            try message("$other",approval.replacingOccurrences(of:"$request",with:"$other"))])
        let step = try #require(store.matrix.rooms[room]?.messages.first { $0.id == "$step" })
        #expect(store.runWait(step,room:room) == nil)
        store.matrix.rooms[room]?.ingest([try message("$ask",ask)])
        #expect(store.runWait(step,room:room)?.title == "等待答复")
        store.matrix.rooms[room]?.ingest([try message("$answer",ask.replacingOccurrences(of:"pending",with:"answered"))])
        #expect(store.runWait(step,room:room) == nil)
        store.matrix.rooms[room]?.ingest([try message("$permission",approval)])
        #expect(store.runWait(step,room:room)?.title == "等待审批")
        store.matrix.rooms[room]?.ingest([try message("$ok",approval.replacingOccurrences(of:"pending",with:"approved"))])
        #expect(store.runWait(step,room:room) == nil)
    }

    @Test func timedOutDecisionsCannotBePostedAndLateReceiptsRemainAuthoritative() async throws {
        let store = try setup()
        let raw = #"""
        {"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"a","context_id":"ctx:1","status":"pending","tool_name":"mcp","expires_at":1},
         "org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","question":"查阅？","status":"pending"}]}}
        """#
        func event(_ id: String, _ content: String) throws -> MatrixEvent {
            MatrixEvent(event_id:id,sender:"@a:s",type:"m.room.message",origin_server_ts:2,state_key:nil,redacts:nil,
                        content:try JSONDecoder().decode([String:JSONValue].self,from:Data(content.utf8)))
        }
        store.matrix.rooms[room]?.ingest([try event("$req",raw)])
        let message = try #require(store.matrix.rooms[room]?.messages.first { $0.id == "$req" })
        let question = try #require(QuestionRequest.parse(message,roomID:room).first)
        let approval = try #require(Approval(message:message,roomID:room))
        #expect(store.status(question) == .expired && store.status(approval) == .expired)
        #expect(store.approvals.isEmpty && store.questions.isEmpty)
        QueueProtocol.handle = { _ in Issue.record("Expired request sent"); return 200 }
        defer { QueueProtocol.handle = nil }
        let sent = await store.answer(question,selected:[:],custom:["0":"yes"],transactionID:"question")
        let approved = await store.answer(approval,approve:true,transactionID:"approval")
        #expect(!sent && !approved)
        let actor = try #require(store.session?.userID)
        let answer = MatrixEvent(event_id:"$sent",sender:actor,type:"m.room.message",origin_server_ts:3,
                                 state_key:nil,redacts:nil,content:[
            "body":.string("yes"),"msgtype":.string("m.text"),
            "m.relates_to":.object(["rel_type":.string("m.reference"),"event_id":.string("$req")]),
            "com.agentteams.answer":.object(["kind":.string("ask_user"),"agent_id":.string("@a:s"),
                "actor":.string(actor),"confirmation_id":.string("q"),"answer":.string("yes")])])
        store.matrix.rooms[room]?.ingest([answer])
        #expect(store.status(question) == .expired)
        store.matrix.rooms[room]?.ingest([try event("$receipt",raw.replacingOccurrences(of:"pending",with:"cancelled"))])
        #expect(store.status(question) == .cancelled && store.status(approval) == .cancelled)
    }

    @Test func decisionMustMatchCurrentParametersAndQuestionsAfterEdit() async throws {
        let store = try setup()
        let now = Date().timeIntervalSince1970 * 1000
        func request(_ value: String) throws -> [String:JSONValue] {
            try JSONDecoder().decode([String:JSONValue].self,from:Data("""
            {"org.agentteams.approval":{"version":1,"runtime":"codex","request_id":"a","context_id":"ctx:1","status":"pending","tool_name":"mcp","parameters":"\(value)"},
             "org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","question":"\(value)"}]}}
            """.utf8))
        }
        let original = MatrixEvent(event_id:"$ask",sender:"@a:s",type:"m.room.message",origin_server_ts:now,
                                   state_key:nil,redacts:nil,content:try request("first"))
        store.matrix.rooms[room]?.ingest([original])
        let approval = try #require(store.approvals.first)
        let question = try #require(store.questions.first)
        try setPower(store,#"{"events_default":50}"#)
        #expect(store.approvals.isEmpty && store.questions.isEmpty && !store.canAnswer(question))
        #expect(store.status(question) == .pending && store.status(approval) == .pending)
        try setPower(store,"{}")
        #expect(store.approvals.contains(approval) && store.questions.contains(question))
        let updated = MatrixEvent(event_id:"$update",sender:"@a:s",type:"m.room.message",origin_server_ts:now+1,
            state_key:nil,redacts:nil,content:["m.relates_to":.object(["rel_type":.string("m.replace"),"event_id":.string("$ask")]),
                                                "m.new_content":.object(try request("second"))])
        store.matrix.rooms[room]?.ingest([updated])
        var attempts: [String] = []
        QueueProtocol.handle = { request in
            attempts.append(request.url!.lastPathComponent)
            return attempts.count == 1 ? 503 : 200
        }
        defer { QueueProtocol.handle = nil }
        let stale = await store.answer(approval,approve:true,transactionID:"old")
        let oldText = await store.answer(question,selected:[:],custom:["0":"ok"],transactionID:"old-text")
        #expect(!stale && !oldText && attempts.isEmpty)
        let current = try #require(store.approvals.first)
        #expect(current.parameters == "second")
        let failed = await store.answer(current,approve:false,transactionID:"retry")
        #expect(!failed && store.status(current) == .pending)
        let accepted = await store.answer(current,approve:false,transactionID:"retry")
        let duplicate = await store.answer(current,approve:true,transactionID:"duplicate")
        #expect(accepted && !duplicate && store.status(current) == .submitted)
        #expect(attempts == ["retry","retry"])
        #expect(store.questions.count == 1)
    }

    @Test func droppedFileNeverReplacesExistingDraftOrEdits() async throws {
        let store = try setup()
        let key = room + "|"
        let bytes = Data("a".utf8)
        let file = Attachment(name:"original.txt",mime:"text/plain",data:bytes)
        let offer = NSItemProvider()
        offer.suggestedName = "other.txt"
        offer.registerDataRepresentation(forTypeIdentifier:"public.plain-text",visibility:.all) { done in
            done(bytes,nil)
            return nil
        }
        store.drafts[key] = Draft(attachment:file,text:"caption")
        let transaction = store.drafts[key]?.transaction
        await store.receiveAttachment([offer],for:key,imagesOnly:false)
        #expect(store.drafts[key]?.attachment?.id == file.id)
        #expect(store.drafts[key]?.transaction == transaction && store.error != nil)
        store.drafts[key] = Draft(text:"edit",edit:"$message")
        await store.receiveAttachment([offer],for:key,imagesOnly:false)
        #expect(store.drafts[key]?.attachment == nil)
        store.drafts[key] = Draft(text:"caption")
        await store.receiveAttachment([offer],for:key,imagesOnly:false)
        #expect(store.drafts[key]?.attachment?.name == "other.txt")
        #expect(store.drafts[key]?.text == "caption")
    }

    @Test func attachmentReadsRespectThreadAndChangedCaption() async throws {
        let store = try setup()
        let key = room + "|$thread"
        let file = Attachment(name:"照片.png",mime:"image/png",data:Data([42]))
        store.drafts[room + "|"] = Draft(text:"outside")
        try await store.readAttachment(for:key) {
            #expect(store.drafts[key]?.busy == true)
            store.drafts[key]?.text = "caption"
            return file
        }
        #expect(store.drafts[room + "|"]?.attachment == nil)
        #expect(store.drafts[key]?.text == "caption")
        #expect(store.drafts[key]?.attachment?.id == file.id)
        #expect(store.drafts[key]?.busy == false)
        try await store.readAttachment(for:key) {
            store.drafts[key] = Draft(text:"different draft")
            return file
        }
        #expect(store.drafts[key]?.attachment == nil)
    }

    @Test func captionChangeWhileUploadingKeepsBytesAndInvalidatesSend() async throws {
        let store = try setup()
        let key = room + "|"
        let file = Attachment(name:"photo.png",mime:"image/png",data:Data([42]))
        store.drafts[key] = Draft(attachment:file,text:"first")
        let original = try #require(store.drafts[key]?.transaction)
        var calls = 0
        QueueProtocol.handle = { _ in
            calls += 1
            #expect(store.drafts[key]?.busy == true)
            store.drafts[key]?.text = "second"
            store.drafts[key]?.edited()
            return 200
        }
        defer { QueueProtocol.handle = nil }
        _ = try await store.uploadAttachment(file,for:key,room:room,route:.message,queue:nil)
        let changed = try #require(store.drafts[key])
        #expect(changed.text == "second" && changed.transaction != original)
        #expect(changed.attachment?.mxc == "mxc://s/photo")
        #expect(!changed.failed && !changed.busy)
        let cached = try #require(changed.attachment)
        _ = try await store.uploadAttachment(cached,for:key,room:room,route:.message,queue:nil)
        #expect(calls == 1)
    }

    @Test func failedQueueUploadRetriesOnlyForOriginalRunAndReusesMedia() async throws {
        let store = try setup()
        let key = room + "|"
        let run = try #require(store.active(room).first)
        let file = Attachment(name:"photo.png",mime:"image/png",data:Data([42]))
        store.drafts[key] = Draft(attachment:file,text:"caption")
        let transaction = try #require(store.drafts[key]?.transaction)
        var calls = 0
        QueueProtocol.handle = { _ in calls += 1; return calls == 1 ? 413 : 200 }
        defer { QueueProtocol.handle = nil }
        do {
            _ = try await store.uploadAttachment(file,for:key,room:room,route:.message,queue:run)
            Issue.record("Expected upload failure")
        } catch APIError.http(413, _) {}
        let failed = try #require(store.drafts[key])
        #expect(failed.failed && !failed.busy)
        #expect(failed.failedQueue == run)
        #expect(failed.changedTarget(.message,selected:nil))
        #expect(!failed.changedTarget(.message,selected:run))
        #expect(failed.transaction == transaction && failed.text == "caption")
        #expect(failed.attachment?.mxc == nil)
        let uploaded = try await store.uploadAttachment(file,for:key,room:room,route:.message,queue:run)
        #expect(uploaded.content["url"] == .string("mxc://s/photo"))
        #expect(uploaded.content["msgtype"] == .string("m.image"))
        store.drafts[key]?.text = "new caption"
        let cached = try #require(store.drafts[key]?.attachment)
        _ = try await store.uploadAttachment(cached,for:key,room:room,route:.message,queue:run)
        #expect(calls == 2)
        #expect(store.drafts[key]?.busy == false)
    }

    @Test func unsupportedMediaIsNotSentAsTextControl() async throws {
        let store = try setup()
        let run = try #require(store.active(room).first)
        var count = 0
        QueueProtocol.handle = { _ in count += 1; return 200 }
        defer { QueueProtocol.handle = nil }
        let sent = await store.control(run,room:room,stop:false,text:"image",transaction:UUID().uuidString,
                                       extra:["url":.string("mxc://s/image")])
        #expect(!sent)
        #expect(count == 0)
    }

    @Test func completedWorkerDMAddressesQueuedFileWithoutChangingItsName() async throws {
        let store = try setup(worker:true)
        func update(_ time:Int, _ status:String) throws {
            let event = try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"type":"m.room.message","event_id":"$direct\(time)","sender":"@a:s","origin_server_ts":\(time),
             "content":{"com.agentteams.execution":{"run_id":"direct","status":"\(status)","capabilities":["stop","steer"]}}}
            """.utf8))
            store.matrix.rooms[room]?.ingest([event])
        }
        try update(2,"running")
        let run = try #require(store.active(room).first)
        let item = QueuedMessage(id:UUID().uuidString,waitingFor:run,text:"note.txt",mention:nil,
            extra:["msgtype":.string("m.file"),"url":.string("mxc://s/file")])
        store.queues[room] = [item]
        try update(3,"completed")
        var calls = 0
        QueueProtocol.handle = { request in
            calls += 1
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating:0,count:4096)
                let count = stream.read(&bytes,maxLength:bytes.count)
                if count > 0 { data = Data(bytes.prefix(count)) }
            }
            let body = try? JSONDecoder().decode([String:JSONValue].self,from:data)
            #expect(body?["body"] == .string("note.txt"))
            #expect(body?["m.mentions"]?.object?["user_ids"]?.strings == ["@a:s"])
            return 200
        }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(item,room:room,automatic:true)
        #expect(calls == 1 && store.queues[room] == nil)
    }

    @Test func directStopKeepsTheMatrixIDAndNeverReleasesAQueuedMessage() async throws {
        let store = try setup()
        let start = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$direct","sender":"@a:s","origin_server_ts":2,
         "content":{"com.agentteams.execution":{"run_id":"direct","status":"running","capabilities":["stop","steer"]}}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([start])
        let item = try enqueue(store,"next")
        let run = item.waitingFor
        var paths = [String]()
        QueueProtocol.handle = { request in paths.append(request.url!.path); return 200 }
        defer { QueueProtocol.handle = nil }
        let sent = await store.control(run,room:room,stop:true,text:"停止",transaction:"direct-stop")
        #expect(sent && store.stopping(run,room:room))
        await store.sendQueued(item,room:room,automatic:true)
        #expect(paths == ["/_matrix/client/v3/rooms/!dm:s/send/m.room.message/direct-stop"])
        #expect(store.queues[room]?.first?.id == item.id)
        let redaction = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.redaction","event_id":"$removed","sender":"@u:s","redacts":"$ok","content":{}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([redaction])
        #expect(!store.stopping(run,room:room))
    }

    @Test func stopOnAnotherDeviceBlocksActionsUntilRejectionAndAllowsOneRetry() async throws {
        let store = try setup()
        let run = try #require(store.active(room).first)
        var count = 0
        QueueProtocol.handle = { _ in count += 1; return 200 }
        defer { QueueProtocol.handle = nil }
        let request = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"event_id":"$q","sender":"@u:s","type":"com.agentteams.group_control","origin_server_ts":2,
         "content":{"action":"stop","version":1,"targets":[{"agent_id":"@a:s","run_id":"first"}]}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([request])
        #expect(store.stopping(run,room:room))
        let steps = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [{"type":"m.room.message","event_id":"$step","origin_server_ts":3,"sender":"@a:s",
          "content":{"org.agentteams.run_id":"msg-first","body":"tool"}},
         {"type":"m.room.message","event_id":"$other","origin_server_ts":4,"sender":"@a:s",
          "content":{"org.agentteams.run_id":"msg-other","body":"tool"}}]
        """#.utf8))
        store.matrix.rooms[room]?.ingest(steps)
        let rows = try #require(store.matrix.rooms[room]?.messages)
        let step = try #require(rows.first { $0.id == "$step" })
        let other = try #require(rows.first { $0.id == "$other" })
        #expect(store.runWait(step,room:room)?.title == "停止中")
        #expect(store.runWait(other,room:room) == nil)
        let repeated = await store.control(run,room:room,stop:true,text:"停止",transaction:"duplicate")
        let steer = await store.control(run,room:room,stop:false,text:"补充",transaction:"steer")
        #expect(!repeated && !steer && count == 0)
        func reject(_ target: String) throws -> MatrixEvent {
            try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"event_id":"$ack\(target)","sender":"@a:s","type":"com.agentteams.group_control_ack",
             "content":{"version":1,"request_event_id":"\(target)","run_id":"first","status":"rejected"}}
            """.utf8))
        }
        store.matrix.rooms[room]?.ingest([try reject("$q")])
        #expect(!store.stopping(run,room:room))
        #expect(store.runWait(step,room:room) == nil)
        let retry = await store.control(run,room:room,stop:true,text:"停止",transaction:"retry")
        #expect(retry && count == 1)
        #expect(store.stopping(run,room:room))
        store.matrix.rooms[room]?.ingest([try reject("$ok")])
        #expect(!store.stopping(run,room:room))
        try ingest(store,"stopping","first",4)
        let stopping = try #require(store.active(room).first)
        #expect(store.stopping(stopping,room:room))
        try ingest(store,"stopped","first",5)
        #expect(store.active(room).isEmpty)
    }

    @Test func stopRequiresRuntimeReceiptAndBlocksRepeatActions() async throws {
        let store = try setup()
        let run = try #require(store.active(room).first)
        var paths = [String]()
        QueueProtocol.handle = { request in paths.append(request.url!.path); return 200 }
        defer { QueueProtocol.handle = nil }
        let stop = await store.control(run,room:room,stop:true,text:"停止",transaction:UUID().uuidString)
        #expect(stop)
        #expect(store.active(room).first?.status == "running")
        #expect(store.stopping(run,room:room))
        let duplicate = await store.control(run,room:room,stop:true,text:"停止",transaction:UUID().uuidString)
        #expect(!duplicate)
        #expect(paths.count == 1)
        try ingest(store,"stopped","first",2)
        #expect(store.active(room).isEmpty)
    }

    @Test func queuedReferencesCannotOutliveTeamAccess() async throws {
        let original = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"dev","teamName":"blue"}"#.utf8))
        let renamed = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"dev","teamName":"green"}"#.utf8))
        let file = TeamFile(team:"dev",root:"teams/blue/shared/",components:["a.txt"],directory:false,size:7)
        var calls = 0
        QueueProtocol.handle = { _ in calls += 1; return 200 }
        defer { QueueProtocol.handle = nil }
        for automatic in [true,false] {
            let store = try setup()
            store.teams = [original]
            let run = try #require(store.active(room).first)
            let item = QueuedMessage(id:"tx",waitingFor:run,text:TeamFile.body("check",references:[file]),
                                     mention:nil,extra:[TeamFile.contentKey:TeamFile.payload([file])])
            store.queues[room] = [item]
            if automatic { try ingest(store,"completed","first",2) }
            let prior = calls
            store.teams = []
            await store.sendQueued(item,room:room,automatic:automatic)
            #expect(calls == prior)
            #expect(store.queues[room]?.first?.failed == true)
            #expect(store.queues[room]?.first?.deliveryError?.contains("团队文件区") == true)
            store.teams = [renamed]
            await store.sendQueued(item,room:room)
            #expect(calls == prior)
            #expect(store.queues[room]?.first?.id == item.id)
            store.teams = [original]
            await store.sendQueued(item,room:room)
            #expect(calls == prior + 1)
            #expect(store.queues[room] == nil)
        }
    }

    @Test func earlyDeliveryUsesSameTargetAndTransactionAndPreservesOrder() async throws {
        let store = try setup()
        let first = try enqueue(store,"first")
        let second = try enqueue(store,"second")
        let last = try enqueue(store,"third")
        var requests = [String]()
        QueueProtocol.handle = { request in
            requests.append(request.url!.path)
            return requests.count == 1 ? 503 : 200
        }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(second,room:room)
        let retry = try #require(store.queues[room]?[1])
        #expect(retry.failed)
        await store.sendQueued(retry,room:room)
        let txn = second.id.replacingOccurrences(of:"-",with:"").lowercased()
        #expect(requests == Array(repeating:"/_matrix/client/v3/rooms/!dm:s/send/com.agentteams.group_control/agentteams_group_" + txn,count:2))
        #expect(store.queues[room]?.map(\.id) == [first.id,last.id])
    }

    @Test func failedSupplementCannotBecomeOrdinaryMessageOrTargetNewExecution() async throws {
        let store = try setup()
        let item = try enqueue(store,"pending")
        var count = 0
        QueueProtocol.handle = { _ in count += 1; return 503 }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(item,room:room)
        try ingest(store,"completed","first",2)
        await store.sendQueued(item,room:room)
        try ingest(store,"running","next",3)
        await store.sendQueued(item,room:room)
        #expect(count == 1)
        #expect(store.queues[room]?.first?.failed == true)
        #expect(store.queues[room]?.first?.deliveryError?.contains("目标已变化") == true)
    }

    @Test func completionWhileOrdinarySendIsPendingReleasesOnce() async throws {
        let store = try setup()
        let first = try enqueue(store,"queued")
        let next = try enqueue(store,"later")
        var ids = [String]()
        QueueProtocol.handle = { request in
            ids.append(request.url!.lastPathComponent)
            if ids.count == 1 {
                try? self.ingest(store,"completed","first",2)
                store.checkQueue(in:self.room)
                store.checkQueue(in:self.room)
            }
            return 200
        }
        defer { QueueProtocol.handle = nil }
        let success = await store.send(room:room,text:"manual",target:nil,transactionID:"manual")
        #expect(success)
        for _ in 0..<100 where store.queues[room]?.count != 1 {
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(ids == ["manual",first.id])
        #expect(store.queues[room]?.map(\.id) == [next.id])
    }

    @Test func completionDuringAnInFlightSendRechecksQueueWithoutAnotherSync() async throws {
        let store = try setup()
        let first = try enqueue(store,"first")
        let second = try enqueue(store,"second")
        let third = try enqueue(store,"third")
        try ingest(store,"completed","first",2)
        var ids = [String]()
        QueueProtocol.handle = { request in
            ids.append(request.url!.lastPathComponent)
            if ids.count == 1 {
                #expect(store.sending(first,room:self.room))
                #expect(!store.sending(second,room:self.room))
                try? self.ingest(store,"running","next",3)
                try? self.ingest(store,"completed","next",4)
                store.checkQueue(in:self.room)
                store.checkQueue(in:self.room)
            }
            return 200
        }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(first,room:room,automatic:true)
        for _ in 0..<100 where store.queues[room]?.count != 1 {
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(ids == [first.id,second.id])
        #expect(store.queues[room]?.map(\.id) == [third.id])
    }

    @Test func failedQueueKeepsReasonAndBlocksTheNextEntryUntilResolved() async throws {
        let store = try setup()
        let first = try enqueue(store,"first")
        let second = try enqueue(store,"second")
        var ids = [String]()
        QueueProtocol.handle = { request in
            ids.append(request.url!.lastPathComponent)
            return ids.count == 1 ? 503 : 200
        }
        defer { QueueProtocol.handle = nil }
        try ingest(store,"completed","first",2)
        await store.sendQueued(first,room:room,automatic:true)
        let failed = try #require(store.queues[room]?.first)
        #expect(failed.deliveryError?.contains("503") == true)
        #expect(store.queues[room]?.last?.deliveryError == nil)
        try ingest(store,"running","next",3)
        try ingest(store,"completed","next",4)
        await store.sendQueued(failed,room:room,automatic:true)
        await store.sendQueued(second,room:room,automatic:true)
        #expect(ids == [first.id])
        store.removeQueued(failed,room:room)
        for _ in 0..<100 where store.queues[room] != nil {
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(ids == [first.id,second.id])
        #expect(store.queues[room] == nil)
    }

    private func setPower(_ store: AppStore, _ content: String) throws {
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data("""
        {"type":"m.room.power_levels","state_key":"","content":\(content)}
        """.utf8))
        store.matrix.rooms[room]?.ingest([event])
    }

    private func fill(_ store:AppStore, content:CGFloat, viewport:CGFloat = 700) async throws {
        guard let state = store.matrix.rooms[room],
              let page = HistoryFill(window:state.historyWindow,cursor:state.previousBatch,content:content,viewport:viewport) else { return }
        try await store.loadOpeningHistory(room,page:page)
    }

    @Test func fullCachedViewportSkipsHistoryRequest() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "older"
        let saved = try #require(store.matrix.rooms[room]?.cachedHistory())
        store.matrix.rooms[room]?.restoreHistory(saved)
        var calls = 0
        QueueProtocol.handle = { _ in calls += 1; return 503 }
        defer { QueueProtocol.handle = nil }
        try await fill(store,content:744)
        try await fill(store,content:1400)
        #expect(calls == 0)
        #expect(store.matrix.rooms[room]?.previousBatch == "older")
    }

    @Test func cachedContextReconnectsAcrossMoreThanEightPagesAndStopsAtOverlap() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "older"
        try ingest(store,"completed","first",2)
        let history = try #require(store.matrix.rooms[room]?.cachedHistory())
        store.matrix.rooms[room]?.events = [:]
        store.matrix.rooms[room]?.previousBatch = "start"
        try ingest(store,"running","second",30)
        store.matrix.rooms[room]?.restoreHistory(history)
        var calls = 0
        QueueProtocol.handle = { _ in
            calls += 1
            QueueProtocol.state = calls < 10
                ? #"{"chunk":[{"type":"m.reaction","event_id":"$r\#(calls)","content":{}}],"end":"page\#(calls)"}"#
                : #"{"chunk":[{"type":"m.room.message","event_id":"$2","origin_server_ts":2,"sender":"@a:s","content":{"body":"完成"}}],"end":"overlap"}"#
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        for _ in 0..<10 { try await fill(store,content:130) }
        try await fill(store,content:1000)
        #expect(calls == 10)
        #expect(store.matrix.rooms[room]?.previousBatch == "older")
        #expect(store.matrix.rooms[room]?.messages.map(\.id) == ["$1","$2","$30"])
    }

    @Test func reopeningSparseRoomLoadsReadableHistoryEvenWithRecentAnswers() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "recent"
        let recent = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$latest","sender":"@a:s","origin_server_ts":50,
         "content":{"msgtype":"m.text","body":"已提交，请检查"}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([recent])
        var cursors = [String]()
        QueueProtocol.handle = { request in
            let from = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "from" }?.value ?? ""
            cursors.append(from)
            switch from {
            case "recent": QueueProtocol.state = #"{"chunk":[],"end":"progress"}"#
            case "progress":
                QueueProtocol.state = #"{"chunk":[{"event_id":"$control","type":"m.room.message","sender":"@a:s","content":{"body":"running","org.agentteams.progress_only":true}}],"end":"context"}"#
            case "context":
                let messages = (1...4).map { i in
                    #"{"type":"m.room.message","event_id":"$past\#(i)","sender":"@u:s","origin_server_ts":\#(i),"content":{"body":"历史\#(i)"}}"#
                }
                QueueProtocol.state = #"{"chunk":[\#(messages.joined(separator:","))],"end":"older"}"#
            default: return 503
            }
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        for height:CGFloat in [100,100,160,850] { try await fill(store,content:height) }
        #expect(cursors == ["recent","progress","context"])
        #expect(store.matrix.rooms[room]?.previousBatch == "older")
        #expect(store.matrix.rooms[room]?.events["$past1"] != nil)
        #expect(store.matrix.rooms[room]?.events["$latest"] != nil)
    }

    @Test func taskWithOnlyToolUpdatesRecoversControlsAndStopsAtContext() async throws {
        let store = try setup()
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(#"[{"task_id":"t","room_id":"!dm:s"}]"#.utf8))
        store.tasks = TaskRecord.merge(records,workflow:[])
        store.matrix.rooms[room]?.events = [:]
        store.matrix.rooms[room]?.previousBatch = "a"
        let tool = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$tool","origin_server_ts":30,"sender":"@a:s",
         "content":{"org.agentteams.run":{"version":"1","run_id":"msg-first","blocks":[{"type":"tool_call","tool_name":"read","status":"running"}]}}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([tool])
        var calls = 0
        QueueProtocol.handle = { _ in
            calls += 1
            if calls == 3 { QueueProtocol.state = #"{"chunk":[]}"#; return 200 }
            QueueProtocol.state = calls == 1
                ? #"{"chunk":[{"type":"m.reaction","event_id":"$reaction","content":{}}],"end":"b"}"#
                : #"{"chunk":[{"type":"m.room.message","event_id":"$notice","origin_server_ts":20,"sender":"@a:s","content":{"com.agentteams.execution":{"run_id":"first","message_run_id":"msg-first","capabilities":["group_stop","group_steer"],"controllers":["@u:s"],"status":"running"}}},{"type":"m.room.message","event_id":"$goal","origin_server_ts":10,"sender":"@u:s","content":{"msgtype":"m.text","body":"任务目标"}}],"end":"c"}"#
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        #expect(store.active(room).isEmpty)
        for height:CGFloat in [100,100,280,280] { try await fill(store,content:height) }
        #expect(calls == 3)
        #expect(store.matrix.rooms[room]?.previousBatch == nil)
        #expect(store.active(room).first?.stop == true)
        #expect(store.matrix.rooms[room]?.conversation(agents:["@a:s"]).map(\.id) == ["$goal","$tool"])
    }

    @Test func locatePublishesOnlyOnceAndRetainsConcurrentSync() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "a"
        var cursors = [String]()
        QueueProtocol.handle = { request in
            let url = request.url!
            #expect(request.httpMethod == "GET" && url.lastPathComponent == "messages")
            let from = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "from" }?.value
            cursors.append(from ?? "")
            if from == "a" {
                QueueProtocol.state = #"{"chunk":[{"event_id":"$older","type":"m.room.message","sender":"@a:s","content":{"body":"first"}}],"end":"b"}"#
            } else {
                #expect(from == "b" && store.matrix.rooms[room]?.previousBatch == "a")
                #expect(store.matrix.rooms[room]?.events["$older"] == nil)
                try? ingest(store,"completed","first",10)
                store.matrix.rooms[room]?.unread = 2
                QueueProtocol.state = #"{"chunk":[{"event_id":"$hit","type":"m.room.message","sender":"@a:s","content":{"body":"second"}}],"end":"c"}"#
            }
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        try await store.olderMessages(room,until:"$hit")
        try await store.olderMessages(room,until:"$hit")
        let loaded = try #require(store.matrix.rooms[room])
        #expect(cursors == ["a","b"])
        #expect(loaded.previousBatch == "c" && loaded.unread == 2)
        #expect(loaded.events["$hit"] != nil && loaded.events["$older"] != nil)
        #expect(loaded.events["$10"] != nil && store.active(room).isEmpty)
    }

    @Test func historyPullSkipsReactionsAndEditsUntilTheirOriginalAppears() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "a"
        var cursors = [String]()
        QueueProtocol.handle = { request in
            let items = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems
            let from = items?.first { $0.name == "from" }?.value ?? ""
            cursors.append(from)
            switch from {
            case "a":
                QueueProtocol.state = #"{"chunk":[{"type":"m.reaction","event_id":"$reaction","content":{}}],"end":"b"}"#
            case "b":
                QueueProtocol.state = #"{"chunk":[{"type":"m.room.message","sender":"@a:s","event_id":"$edit","origin_server_ts":1,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"msgtype":"m.text","body":"final"}}}],"end":"c"}"#
            case "c":
                QueueProtocol.state = #"{"chunk":[{"type":"m.room.message","sender":"@a:s","event_id":"$root","origin_server_ts":0,"content":{"msgtype":"m.text","body":"draft"}}]}"#
            default: return 503
            }
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        try await store.loadEarlierRows(room,before:"$1",thread:nil)
        let loaded = try #require(store.matrix.rooms[room])
        #expect(cursors == ["a","b","c"])
        #expect(loaded.previousBatch == nil)
        #expect(loaded.conversation(agents:["@a:s"]).first?.message.body == "final")
    }

    @Test func onePullSkipsToolsAndKeepsTheWholePageContainingTheFifthAnswer() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "0"
        var count = 0
        QueueProtocol.handle = { request in
            count += 1
            let items = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems
            #expect(items?.first(where:{ $0.name == "limit" })?.value == (count == 1 ? "50" : "200"))
            guard count <= 10 else { return 503 }
            let rows: [String]
            if count <= 8 {
                rows = ["""
                {"type":"m.room.message","sender":"@a:s","event_id":"$tool\(count)","origin_server_ts":0,"content":{"msgtype":"m.notice","body":"tool","org.agentteams.progress_only":true}}
                """]
            } else {
                rows = (0..<(count == 9 ? 4 : 3)).map { index in
                    """
                    {"type":"m.room.message","sender":"@u:s","event_id":"$answer\(count)-\(index)","origin_server_ts":0,"content":{"msgtype":"m.text","body":"answer"}}
                    """
                }
            }
            QueueProtocol.state = """
            {"chunk":[\(rows.joined(separator:","))],"end":"\(count)"}
            """
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        try await store.loadEarlierRows(room,before:"$1",thread:nil)
        let loaded = try #require(store.matrix.rooms[room])
        #expect(count == 10)
        #expect(loaded.previousBatch == "10")
        #expect(loaded.messages.filter { $0.body == "answer" }.count == 7)
    }

    @Test func historyPullContinuesPastEightHiddenPagesAndRetriesFromTheFailedPage() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "0"
        var cursors = [String]()
        QueueProtocol.handle = { request in
            let items = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems
            cursors.append(items?.first { $0.name == "from" }?.value ?? "")
            let n = cursors.count
            if n == 10 { return 503 }
            QueueProtocol.state = """
            {"chunk":[{"type":"m.reaction","event_id":"$r\(n)","content":{}}],"end":"\(min(n,11))"}
            """
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        await #expect(throws:APIError.self) { try await store.loadEarlierRows(room,before:"$1",thread:nil) }
        #expect(cursors == (0..<10).map(String.init))
        #expect(store.matrix.rooms[room]?.previousBatch == "9")
        try await store.loadEarlierRows(room,before:"$1",thread:nil)
        #expect(Array(cursors.dropFirst(8).prefix(3)) == ["8","9","9"])
    }

    @Test func roomHistoryRetryKeepsVisibleRowsAndReusesTheFailedCursor() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "older"
        var cursors = [String]()
        QueueProtocol.handle = { request in
            let url = request.url!
            #expect(url.lastPathComponent == "messages")
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
            cursors.append(items?.first { $0.name == "from" }?.value ?? "")
            if cursors.count == 1 { return 503 }
            QueueProtocol.state = #"{"chunk":[{"event_id":"$old","type":"m.room.message","sender":"@a:s","content":{"body":"first"}}]}"#
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        await #expect(throws:APIError.self) { try await store.olderMessages(room) }
        #expect(store.matrix.rooms[room]?.previousBatch == "older")
        #expect(store.matrix.rooms[room]?.events["$1"] != nil)
        try await store.olderMessages(room)
        #expect(store.matrix.rooms[room]?.events["$old"] != nil)
        #expect(store.matrix.rooms[room]?.events["$1"] != nil)
        #expect(store.matrix.rooms[room]?.previousBatch == nil)
        try await store.olderMessages(room)
        #expect(cursors == ["older","older"])
    }

    @Test func partialSearchHistoryRetriesFromProgressAndStopsAtACycle() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "a"
        var calls = 0
        QueueProtocol.handle = { _ in
            calls += 1
            if calls == 2 { return 503 }
            let next = calls == 4 ? "b" : calls == 3 ? "c" : "b"
            QueueProtocol.state = """
            {"chunk":[{"event_id":"$old","type":"m.room.message","sender":"@a:s","content":{"body":"first"}}],"end":"\(next)"}
            """
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        await #expect(throws:APIError.self) { try await store.olderMessages(room,until:"$missing") }
        #expect(store.matrix.rooms[room]?.previousBatch == "b")
        #expect(store.matrix.rooms[room]?.events["$old"] != nil)
        try await store.olderMessages(room,until:"$missing")
        #expect(calls == 4 && store.matrix.rooms[room]?.previousBatch == nil)
    }

    @Test func newerHistoryCursorDiscardsInFlightSearchPages() async throws {
        let store = try setup()
        store.matrix.rooms[room]?.previousBatch = "before"
        QueueProtocol.handle = { _ in
            store.matrix.rooms[room]?.previousBatch = "after"
            QueueProtocol.state = #"{"chunk":[{"event_id":"$hit","type":"m.room.message","sender":"@a:s","content":{"body":"stale"}}],"end":"c"}"#
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        try await store.olderMessages(room,until:"$hit")
        #expect(store.matrix.rooms[room]?.previousBatch == "after")
        #expect(store.matrix.rooms[room]?.events["$hit"] == nil)
    }

    @Test func permissionChangeDuringRoomLoadWinsOverStaleState() async throws {
        let store = try setup()
        var calls = 0
        QueueProtocol.handle = { _ in
            calls += 1
            if calls == 1 {
                do { try setPower(store,#"{"events_default":50}"#) }
                catch { Issue.record(error) }
                QueueProtocol.state = #"[{"type":"m.room.power_levels","state_key":"","content":{}}]"#
            } else {
                QueueProtocol.state = #"[{"type":"m.room.power_levels","state_key":"","content":{"events_default":50}}]"#
            }
            return 200
        }
        defer { QueueProtocol.handle = nil; QueueProtocol.state = nil }
        try await store.loadRoom(room)
        #expect(!store.canPost(room))
        #expect(calls == 2)
    }

    @Test func lossOfMembershipDuringUploadPreventsPublishingTheFile() async throws {
        let store = try setup()
        let key = room + "|"
        let file = Attachment(name:"photo.png",mime:"image/png",data:Data([42]))
        store.drafts[key] = Draft(attachment:file,text:"caption")
        let tx = try #require(store.drafts[key]?.transaction)
        var paths = [String]()
        QueueProtocol.handle = { request in
            paths.append(request.url!.lastPathComponent)
            store.matrix.rooms[room]?.members["@u:s"] = nil
            return 200
        }
        defer { QueueProtocol.handle = nil }
        let uploaded = try await store.uploadAttachment(file,for:key,room:room,route:.message,queue:nil)
        let sent = await store.send(room:room,text:"caption",target:nil,transactionID:tx,extra:uploaded.content)
        #expect(!sent && paths == ["upload"])
        #expect(store.drafts[key]?.attachment?.id == file.id && store.drafts[key]?.text == "caption")
    }

    @Test func restrictedRoomKeepsDraftAndBlocksSendEditAndControl() async throws {
        let store = try setup()
        let run = try #require(store.active(room).first)
        let key = room + "|$thread"
        let file = Attachment(name:"draft.txt",mime:"text/plain",data:Data([42]))
        store.drafts[key] = Draft(attachment:file,text:"keep")
        let tx = try #require(store.drafts[key]?.transaction)
        var calls = 0
        QueueProtocol.handle = { _ in calls += 1; return 200 }
        defer { QueueProtocol.handle = nil }
        try setPower(store,#"{"events_default":"10"}"#)
        let sent = await store.send(room:room,text:"keep",target:nil,transactionID:tx)
        let edit = await store.send(room:room,text:"* edit",target:nil,transactionID:"edit",
                                    extra:ChatMessage.editContent(event:"$root",text:"edit"))
        let steer = await store.control(run,room:room,stop:false,text:"keep",transaction:"steer")
        let stop = await store.control(run,room:room,stop:true,text:"",transaction:"stop")
        #expect(!sent && !edit && !steer && !stop)
        await #expect(throws: CancellationError.self) {
            _ = try await store.uploadAttachment(file,for:key,room:room,route:.message,queue:nil)
        }
        #expect(calls == 0)
        #expect(store.drafts[key]?.transaction == tx && store.drafts[key]?.text == "keep")
        #expect(store.drafts[key]?.attachment?.mxc == nil)
        try setPower(store,#"{"users":{"@u:s":"10"},"events_default":10}"#)
        let retry = await store.send(room:room,text:"keep",target:nil,transactionID:tx)
        #expect(retry && calls == 1)
    }

    @Test func groupControlUsesItsOwnEventPowerAndNeverFallsBackToText() async throws {
        let store = try setup()
        let run = try #require(store.active(room).first)
        var paths = [String]()
        QueueProtocol.handle = { paths.append($0.url!.path); return 200 }
        defer { QueueProtocol.handle = nil }
        try setPower(store,#"{"events":{"com.agentteams.group_control":50}}"#)
        #expect(store.sendRoute(Draft(text:"keep"),room:room,selected:run) == .supplement(run))
        let steer = await store.control(run,room:room,stop:false,text:"keep",transaction:"steer")
        let stop = await store.control(run,room:room,stop:true,text:"",transaction:"stop")
        #expect(!steer && !stop && paths.isEmpty)
        let ordinary = await store.send(room:room,text:"ok",target:nil,transactionID:"message")
        #expect(ordinary && paths.count == 1)
        try setPower(store,#"{"events":{"m.room.message":50}}"#)
        let allowed = await store.control(run,room:room,stop:true,text:"",transaction:"permitted")
        #expect(allowed && paths.count == 2 && paths.last?.contains("com.agentteams.group_control") == true)
    }

    @Test func revokedPostingPermissionPreventsQueueDeliveryEvenAfterCompletion() async throws {
        let store = try setup()
        let first = try enqueue(store,"first")
        try ingest(store,"completed","first",2)
        let power = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.power_levels","state_key":"","content":{"events":{"m.room.message":50}}}
        """#.utf8))
        store.matrix.rooms[room]?.ingest([power])
        var calls = 0
        QueueProtocol.handle = { _ in calls += 1; return 200 }
        defer { QueueProtocol.handle = nil }
        await store.sendQueued(first,room:room,automatic:true)
        await store.sendQueued(first,room:room)
        #expect(calls == 0)
        #expect(store.queues[room]?.first?.deliveryError?.contains("权限") == true)
    }

    @Test(arguments: ["stopped", "failed", "unavailable"], [true, false])
    func interruptedQueueNeedsManualDelivery(_ status: String, direct: Bool) async throws {
        let store = try setup()
        func update(_ phase:String, _ id:String, _ time:Int) throws {
            if !direct { return try ingest(store,phase,id,time) }
            let event = try JSONDecoder().decode(MatrixEvent.self,from:Data("""
            {"type":"m.room.message","event_id":"$d\(time)","origin_server_ts":\(time),"sender":"@a:s",
            "content":{"com.agentteams.execution":{"run_id":"\(id)","status":"\(phase)","capabilities":["stop","steer"]}}}
            """.utf8))
            store.matrix.rooms[room]?.ingest([event])
        }
        if direct { try update("running","direct",2) }
        let first = try enqueue(store,"first")
        let second = try enqueue(store,"second")
        #expect(first.waitingFor.group == !direct)
        var requests = [String]()
        QueueProtocol.handle = { request in requests.append(request.url!.path); return 200 }
        defer { QueueProtocol.handle = nil }
        try update(status,direct ? "direct" : "first",3)
        await store.sendQueued(first,room:room,automatic:true)
        try update("running","unrelated",4)
        try update("completed","unrelated",5)
        await store.sendQueued(first,room:room,automatic:true)
        #expect(requests.isEmpty)
        await store.sendQueued(first,room:room)
        try update("running","new",6)
        try update("completed","new",7)
        await store.sendQueued(second,room:room,automatic:true)
        #expect(requests.map { String($0.suffix(36)) } == [first.id])
        #expect(store.queues[room]?.first?.id == second.id)
    }

    @Test func releaseRequiresVerifiedTwoMemberRoomAndDistinctCompletions() async throws {
        let store = try setup()
        let first = try enqueue(store,"first")
        let second = try enqueue(store,"second")
        var requests = [String]()
        QueueProtocol.handle = { request in requests.append(request.url!.path); return 200 }
        defer { QueueProtocol.handle = nil }
        try ingest(store,"completed","first",2)
        store.matrix.rooms[room]?.members["@other:s"] = "third"
        await store.sendQueued(first,room:room,automatic:true)
        #expect(requests.isEmpty)
        store.matrix.rooms[room]?.members["@other:s"] = nil
        await store.sendQueued(second,room:room,automatic:true)
        await store.sendQueued(first,room:room,automatic:true)
        await store.sendQueued(second,room:room,automatic:true)
        #expect(requests.map { String($0.suffix(36)) } == [first.id])
        #expect(requests.first?.contains("/send/m.room.message/") == true)
        try ingest(store,"running","second",3)
        try ingest(store,"completed","second",4)
        await store.sendQueued(second,room:room,automatic:true)
        #expect(requests.map { String($0.suffix(36)) } == [first.id,second.id])
        #expect(store.queues[room] == nil)
    }
}

private final class QueueProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var state: String?
    @MainActor static var handle: ((URLRequest) -> Int)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in respond() }
    }
    @MainActor private func respond() {
        let status = Self.handle?(request) ?? 500
        let response = HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        let payload = Self.state ?? (request.url?.lastPathComponent == "upload" ? #"{"content_uri":"mxc://s/photo"}"# : #"{"event_id":"$ok"}"#)
        client?.urlProtocol(self,didLoad:Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

// Read the real DM and replay the received status changes locally. No send/stop requests.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_EXECUTION_HISTORY"] == "1"))
@MainActor func localAssistantExecutionHistory() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let store = AppStore(session:s,api:api)
        store.profile = try await api.me(s)
        store.managers = try await api.managers(s).managers ?? []
        store.workers = try await api.workers(s).workers ?? []
        store.teams = try await api.teams(s).teams ?? []
        let snapshot = try await api.sync(s,since:nil)
        var pairs = 0, groupPairs = 0, directPairs = 0
        for (id,room) in snapshot.rooms?.join ?? [:] {
            store.matrix.rooms[id] = ChatRoom(id:id)
            guard let assistant = store.assistantRooms.first(where:{ $0.id == id })?.target else { continue }
            let members = try await api.roomState(s,room:id)
            store.matrix.rooms[id]?.ingest(members)
            guard let chat = store.matrix.rooms[id], !chat.encrypted,
                  Set(chat.members.keys) == [s.userID,assistant] else { continue }
            var release = QueueRelease()
            var history = room.timeline?.events ?? []
            var cursor = room.timeline?.prev_batch
            for _ in 0..<3 {
                guard let from = cursor else { break }
                let page = try await api.messages(s,room:id,from:from)
                guard let events = page.chunk, !events.isEmpty else { break }
                history.insert(contentsOf:events.reversed(),at:0)
                cursor = page.end == from ? nil : page.end
            }
            var seen = Set<String>()
            for event in history where event.sender == assistant && event.content["com.agentteams.execution"] != nil {
                guard let key = event.event_id, seen.insert(key).inserted else { continue }
                let current = try #require(store.matrix.rooms[id])
                let active = store.active(id)
                let target = current.controlTarget(active,mention:nil,directPeer:assistant)
                store.matrix.rooms[id]?.ingest([event])
                guard let target,
                      event.content["com.agentteams.execution"]?.object?["status"] == .string("completed"),
                      let updated = store.matrix.rooms[id],
                      let done = updated.latestExecutions(user:s.userID,agents:[assistant]).first,
                      done.run == target.run && done.status == "completed" else { continue }
                #expect(store.canQueue(target,room:id))
                #expect(store.active(id).isEmpty)
                let first = release.consume(done,waitingFor:target,room:updated,user:s.userID,assistant:assistant)
                let again = release.consume(done,waitingFor:target,room:updated,user:s.userID,assistant:assistant)
                #expect(first && !again)
                if target.group { groupPairs += 1 } else { directPairs += 1 }
                pairs += 1
            }
        }
        print("Observed \(pairs) running/completed pairs in assistant DMs, \(directPairs) direct and \(groupPairs) group-control")
        try #require(groupPairs > 0 && directPairs > 0)
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}
