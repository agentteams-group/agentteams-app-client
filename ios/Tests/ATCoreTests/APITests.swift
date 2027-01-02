import Foundation
import Testing
@testable import ATCore

@Suite(.serialized)
struct APITests {
    @Test func correctionRequiresVerifiedTermsAndUnchangedSurroundingText() {
        #expect(!DictationTerms.accepts("前面的文自覆盖",for:"前面的文字覆盖"))
        #expect(!DictationTerms.accepts("请合并PR",for:"请不要合并皮阿"))
        #expect(!DictationTerms.accepts("只剩结尾",for:"原文只剩结尾"))
        #expect(DictationTerms.accepts("请架构师查看PR",for:"请价格师查看皮阿"))
        for pair in DictationTerms.aliases {
            #expect(DictationTerms.accepts(pair.1,for:pair.0))
        }
    }

    @Test func dictationUsesTheLastReplyOnlyInUnencryptedRooms() throws {
        var room = ChatRoom(id:"!chat",name:"演示")
        room.ingest([MatrixEvent(event_id:"$reply",sender:"@agent:example",type:"m.room.message",origin_server_ts:1,state_key:nil,redacts:nil,content:["body":.string("还是让 QA 做一次核验？"),"msgtype":.string("m.text")])])
        let brief = room.dictationContext(user:"@user:example",task:nil)
        #expect(brief?.object?["focus"]?.string?.contains("复验") == true)
        room.encrypted = true
        #expect(room.dictationContext(user:"@user:example",task:nil) == nil)
    }

    @Test func contextualDictationValidatesHomophones() async throws {
        let raw = "那你敷衍一下吧，没问题的话，那这个任务也可以完结掉了"
        let fixed = raw.replacingOccurrences(of:"敷衍",with:"复验")
        let focus = DictationTerms.focus("还是让 QA 做一次核验？")
        let context = JSONValue.object(["focus":.string(focus),"language":.string("zh")])
        let api = client { request in
            let body = try #require(JSONSerialization.jsonObject(with:request.bodyData) as? [String:Any])
            #expect((body["context"] as? [String:String])?["focus"] == focus)
            return (200,"{\"action\":\"draft\",\"correctedText\":\"" + fixed + "\"}")
        }
        let value = try await api.correctDictation(raw,context:context,session:session()) { _ in }
        #expect(value == fixed)
        #expect(!DictationTerms.accepts(fixed,for:raw,context:.object(["focus":.string("沟通态度")])))
        #expect(!DictationTerms.accepts("请直接合并",for:"请不要合并",context:context))
        #expect(!DictationTerms.accepts("复验3次",for:"敷衍2次",context:context))
        #expect(DictationTerms.accepts("调整时长",for:"调整时常",context:.object(["focus":.string("视频时长")])))
    }

    @Test func plainSpeechDoesNotWaitForNetwork() async throws {
        let api = client { _ in
            Issue.record("Unexpected correction request")
            throw URLError(.timedOut)
        }
        let text = String(repeating:"前面的文字不要覆盖。",count:80)
        let result = try await api.correctDictation(text,context:nil,session:session()) { _ in }
        #expect(result == text)
    }

    @Test func partialAliasStaysInNextWindow() {
        #expect(DictationTerms.readyPrefix("看杰特哈") == "看")
        #expect(DictationTerms.readyPrefix("看杰特哈布") == "看杰特哈布")
        #expect(DictationTerms.readyPrefix("查看MC") == "查看")
        #expect(DictationTerms.readyPrefix("查看MCB") == "查看MCB")
    }

    @MainActor @Test func dictationKeepsCorrectedPrefixWhenLastRequestFails() async throws {
        let first = "杰特哈布" + String(repeating:"测",count:235) + "。"
        let suffix = " 还有最后一段皮阿，保留原文。"
        let api = client { request in
            let body = try #require(JSONSerialization.jsonObject(with:request.bodyData) as? [String:Any])
            guard body["text"] as? String == first else { throw URLError(.timedOut) }
            return (200,"{\"action\":\"draft\",\"correctedText\":\"GitHub" + first.dropFirst(4) + "\"}")
        }
        var snapshot = ""
        let result = try? await api.correctDictation(first + suffix,context:nil,session:session()) { snapshot = $0 }
        #expect(result == nil)
        #expect(snapshot == "GitHub" + first.dropFirst(4) + suffix)
    }

    @Test func roomUsageSupportsDatesBeyondSigned32BitSeconds() throws {
        let data = Data(#"{"input":1,"output":2,"cached":0,"turns":1,"updated":2147483648}"#.utf8)
        let usage = try JSONDecoder().decode(RoomTokenUsage.self, from: data)
        let seconds: Int64 = usage.updated
        #expect(seconds == 2_147_483_648)
    }

    @Test func workerSharesUseRoomTotalAndCachedInputUsesInputOnly() throws {
        let usage = try JSONDecoder().decode(RoomTokenUsage.self,from:Data(#"{"input":80,"output":20,"cached":60,"turns":3,"updated":1,"workers":{"leader":50,"writer":30}}"#.utf8))
        #expect(usage.hitRate == 0.75)
        #expect(usage.shares.map(\.fraction) == [0.5,0.3,0.2])
        #expect(usage.shares.last?.id == "未归属")
        let old = try JSONDecoder().decode(RoomTokenUsage.self,from:Data(#"{"input":0,"output":0,"cached":0,"turns":1,"updated":1}"#.utf8))
        #expect(old.hitRate == nil && old.shares.isEmpty)
        let invalid = RoomTokenUsage(input:1,output:1,cached:0,turns:1,updated:1,workers:["worker":3])
        #expect(invalid.shares.isEmpty)
    }

    @Test func healthEventsAreScopedDatedAndUnique() throws {
        let data = Data("""
        {"name":"lead","modelHealthReminders":[
          {"id":"b","at":"2026-12-23T01:00:01Z","recipient":"other","reason":"timeout"},
          {"id":"a","at":"invalid","recipient":"admin","reason":"timeout"},
          {"id":"a","at":"2026-12-23T09:00:00+08:00","recipient":"admin","reason":"network"},
          {"id":"b","at":"2026-12-23T01:00:00.123Z","recipient":"admin","reason":"timeout"}
        ]}
        """.utf8)
        let manager = try JSONDecoder().decode(Assistant.self, from: data)
        let notices = ModelHealthNotice.collect([manager, manager], user: "admin")
        #expect(notices.map(\.id) == ["b", "a"])
        #expect(ModelHealthNotice.collect([manager], user: "").isEmpty)
        #expect(ModelHealthNotice.collect([manager], user: "guest").isEmpty)
        #expect(ModelHealthNotice.collect([], user: "admin").isEmpty)
    }

    @Test func usageBacksOffAndPausesUntilReset() {
        #expect([0,1,2,3,4,0].map { RoomTokenUsage.refreshDelay(failures: $0) } == [10,30,30,nil,nil,10])
    }

    @Test func persistUsesMainTaskAndChecksSavedMode() async throws {
        let task = BoardTask(id:"blue//main",taskID:"main",projectID:"",teamID:"blue",title:"Test",
                             projectTitle:"",status:"in_progress",assignee:"lead",roomID:nil,summary:nil)
        let api = client { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/prefix/api/v1/tasks/main/persist")
            #expect(request.url?.query == "team=blue")
            let body = try JSONDecoder().decode([String:String].self,from:request.bodyData)
            if body["mode"] == "off" { return (200,#"{"task":{"id":"main","team":"blue"}}"#) }
            if body["goal"] == "其他目标" { return (200,#"{"task":{"id":"main","team":"blue","persist":{"mode":"follow_up","state":"tracking","generation":"g","goal":"不匹配"}}}"#) }
            if body["goal"] != "" { #expect(body["goal"] == "等待测试完成") }
            return (200,#"{"task":{"id":"main","team":"blue","persist":{"mode":"follow_up","state":"tracking","details":{"done":2,"total":3},"generation":"g","goal":"等待测试完成"}}}"#)
        }
        let saved = try await api.setPersist(session(),task:task,mode:"follow_up",goal:"等待测试完成")
        #expect(saved.persist?.progress == "步骤 2/3")
        let stopped = try await api.setPersist(session(),task:task,mode:"off",goal:"")
        #expect(stopped.persist == nil)
        await #expect(throws:APIError.self) {
            _ = try await api.setPersist(session(),task:task,mode:"follow_up",goal:"其他目标")
        }
    }

    @Test func artifactLocationsUseContentAndReportIncompleteAreas() async throws {
        let s = try session()
        let teams = try JSONDecoder().decode([Team].self,from:Data(#"[{"name":"dev"},{"name":"blocked"}]"#.utf8))
        let version = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let file = WorkspaceFile(name:"result.md",source:.artifact(task:"t",team:"dev",
            id:String(repeating:"1",count:64),version:version),size:3)
        let api = client { request in
            let url = try #require(request.url)
            let query = url.query ?? ""
            if query.contains("team=blocked") { return (403,"{}") }
            if query.contains("key=docs/new.md") { return (200,"abc") }
            if query.contains("prefix=docs") {
                return (200,#"{"root":"teams/dev/shared/","objects":[{"key":"docs/new.md","isPrefix":false,"size":3}]}"#)
            }
            if query.contains("team=dev") {
                return (200,#"{"root":"teams/dev/shared/","objects":[{"key":"docs/","isPrefix":true}]}"#)
            }
            if query.contains("cursor=next") {
                return (200,#"{"entries":[{"path":"files/old/renamed.md","size":3}]}"#)
            }
            if query.contains("recursive=1") {
                return (200,#"{"entries":[{"path":"files/result.md","size":3},{"path":"files/large","size":90000}],"nextKey":"next"}"#)
            }
            if url.path.hasSuffix("/old/renamed.md") { return (200,"abc") }
            if url.path.hasSuffix("/files/result.md") { return (200,"xyz") }
            Issue.record("Unexpected download \(url)")
            return (404,"{}")
        }
        let other = WorkspaceFile(name:"other.md",source:.artifact(task:"t",team:"dev",
            id:String(repeating:"2",count:64),version:String(repeating:"0",count:64)),size:3)
        let batch = try await api.artifactLocations(s,files:[file,other],owner:"alice",teams:teams)
        #expect(batch[other]?.count == 0)
        let result = try #require(batch[file])
        #expect(result.personal.map(\.name) == ["renamed.md"])
        #expect(result.shared.map(\.key) == ["docs/new.md"])
        #expect(result.incomplete == ["blocked"])
    }

    @Test func artifactLocationsReadLegacyVersionAndExcludeOriginal() async throws {
        let s = try session()
        let file = WorkspaceFile(name:"old.txt",source:.artifact(task:"t",team:"dev",id:nil,version:"etag"))
        let api = client { request in
            if request.url?.path.contains("/tasks/t/") == true { return (200,"legacy") }
            if request.url?.path.hasSuffix("/files/copy") == true { return (200,"legacy") }
            return (200,#"{"entries":[{"path":"files/copy","size":6}]}"#)
        }
        let result = try await api.artifactLocations(s,file:file,owner:"alice",teams:[])
        #expect(result.count == 1 && result.incomplete.isEmpty)
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"dev"}"#.utf8))
        #expect(file.isSourcePath(["tasks","t","workspace","old.txt"],in:team))
    }
    @Test func privateArtifactFoldersAndUploadReceipt() async throws {
        let s = try session()
        let scope = ArtifactLibrary.digest(["team","project","task"])
        #expect(scope == "74cfef7d96bef4c033558de8dcffc34ca8cd9fa6dcf73f1dee3190a512023295")
        let api = client { request in
            let path = try #require(request.url?.path)
            if path.contains("/humans/alice/files/任务文件/") {
                #expect(request.httpMethod == "PUT")
                #expect(request.bodyData == Data([1,2]))
                let file = path.split(separator:"/").last!
                return (200,"{\"path\":\"files/任务文件/\(file)\",\"size\":2}")
            }
            #expect(path.hasSuffix("/user/@alice:example.com/account_data/org.agentteams.artifacts.v1." + scope))
            if request.httpMethod == "GET" {
                return (200,#"{"folders":["A","A/B","C"],"locations":{"x":"A/B"},"uploads":[]}"#)
            }
            let saved = try JSONDecoder().decode(ArtifactLibrary.self,from:request.bodyData)
            #expect(saved.locations["x"] == "C/A/B")
            return (200,"{}")
        }
        let library = try await api.artifactLibrary(s,scope:scope)
        #expect(library.adding(" A ",in:"") == nil)
        #expect(library.adding("../file",in:"A") == nil)
        #expect(library.moving("folder:A",to:"A/B") == nil)
        #expect(library.moving("folder:A",to:"A") == nil)
        let next = try #require(library.moving("folder:A",to:"C"))
        #expect(next.moving("x",to:"")?.locations.isEmpty == true)
        _ = try await api.artifactLibrary(s,scope:scope,save:next)
        _ = try await api.saveToPersonal(s,human:"alice",directory:.task,name:"报告.pdf",data:Data([1,2]),
                                         mime:"application/pdf",verifyReceipt:true)
    }
    // Swift Testing creates a fresh suite instance per test. Online and offline
    // clients in the same test share originals without racing UI cache clears.
    private let mediaCache = ChatMediaCache(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    private func client(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> APIClient {
        StubProtocol.handler = handler
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return APIClient(transport: URLSession(configuration: config), mediaCache: mediaCache)
    }
    private func session() throws -> AccountSession {
        AccountSession(matrix: try ServerAddress("https://matrix.example.com"),
                       controller: try ServerAddress("https://controller.example.com/prefix"),
                       accessToken: "test-token", userID: "@alice:example.com")
    }

    @Test func antigravityAccountOperationsRequireExplicitResults() async throws {
        let s = try session()
        let (_,key) = try SecureInputProtocolTests.fixtureKeyPair()
        let fixture = AntigravityLoginTests()
        let t = try fixture.ticket("antigravity-manager",["recipient":s.userID,"publicKey":key])
        let api = client { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
            let path = "/prefix/api/v1/secure-inputs/\(fixture.id)/"
            if request.url?.path == path + "status" { return (200,#"{"authenticated":true}"#) }
            #expect(request.url?.path == path + "logout")
            return (200,#"{"authenticated":false}"#)
        }
        let active = try await api.antigravitySignedIn(s,ticket:t)
        #expect(active)
        try await api.logoutAntigravity(s,ticket:t)
        let stillActive = client { _ in (200,#"{"authenticated":true}"#) }
        await #expect(throws: APIError.self) { try await stillActive.logoutAntigravity(s,ticket:t) }
        let invalid = client { _ in (200,#"{"authenticated":"false"}"#) }
        await #expect(throws: (any Error).self) { try await invalid.antigravitySignedIn(s,ticket:t) }
    }

    @Test func antigravityStartsOnlyForAnActiveMemberTicket() async throws {
        let s = try session()
        let (_,key) = try SecureInputProtocolTests.fixtureKeyPair()
        let fixture = AntigravityLoginTests()
        let link = "https://accounts.google.com/o/oauth2/auth?client_id=test"
        let api = client { request in
            #expect(request.url?.absoluteString == "https://controller.example.com/prefix/api/v1/secure-inputs/\(fixture.id)/start")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
            return (200,"{\"url\":\"\(link)\"}")
        }
        let t = try fixture.ticket("antigravity-worker",["recipient":s.userID,"publicKey":key])
        let url = try await api.startAntigravity(s,ticket:t)
        #expect(url.absoluteString == link)
        let stale = try fixture.ticket("antigravity-worker",["recipient":s.userID,"publicKey":key,"expiresAt":"2000-01-01T00:00:00Z"])
        await #expect(throws: APIError.self) { try await api.startAntigravity(s,ticket:stale) }
        let untrusted = client { _ in (200,#"{"url":"https://example.org/o/oauth2/auth"}"#) }
        await #expect(throws: APIError.self) { try await untrusted.startAntigravity(s,ticket:t) }
    }

    @Test func speechClassificationSeparatesComposerFromNavigation() async throws {
        #expect(VoiceDraftCommand.content("把输入框的边框改成圆角") == nil)
        #expect(VoiceDraftCommand.content("在输入框写上明天再说") == "明天再说")
        let session = try session()
        var room = ChatRoom(id:"!chat",name:"演示")
        let brief = room.chineseSpeechContext(user:session.userID,task:"演示",focus:"第3页")
        room.encrypted = true
        #expect(room.chineseSpeechContext(user:session.userID,task:"演示") == nil)
        for conversation in [nil, "task", "assistant"] {
            let composer = conversation != nil
            let api = client { request in
                #expect(request.url?.path == "/prefix/api/v1/navigation/resolve")
                let body = try #require(JSONSerialization.jsonObject(with:request.bodyData) as? [String:Any])
                #expect(body["conversation"] as? String == conversation)
                #expect(body["mode"] as? String == (composer ? "composer" : "continuous"))
                #expect(body["running"] as? Bool == true)
                #expect(body["text"] as? String == "第三夜标题居中")
                let context = body["context"] as? [String:Any]
                #expect((context?["focus"] as? String) == (composer ? "第3页" : nil))
                return (200,#"{"action":"supplement","correctedText":"第三页标题居中"}"#)
            }
            let result = try await api.classifySpeech("第三夜标题居中",running:true,fromComposer:composer,
                assistantChat:conversation == "assistant",context:brief,session:session)
            #expect(result.correctedText == "第三页标题居中")
            #expect(result.action == "supplement")
        }
    }

    @Test func reportingTimezoneReadsSetsAndClearsOnlyOwnPreference() async throws {
        let account = try session()
        for update: String? in [nil, "Asia/Tokyo", ""] {
            let api = client { request in
                #expect(request.url?.path == "/prefix/api/v1/chat/timezone")
                #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
                #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
                #expect(request.httpMethod == (update == nil ? "GET" : "PUT"))
                if let update {
                    let body = try JSONDecoder().decode([String:String].self, from:request.bodyData)
                    #expect(body == ["timezone":update])
                }
                return (200, #"{"timezone":"","defaultTimezone":"UTC","effectiveTimezone":"UTC"}"#)
            }
            let result = try await api.reportingTimezone(account, update: update)
            #expect(result.effectiveTimezone == "UTC")
        }
    }

    @Test func contextUsageIsScopedAndDoesNotGuessUnknownWindows() async throws {
        let session = try session()
        let ids = ["room_id":"!r+s:s", "agent_id":"@agent:s"]
        let api = client { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
            if request.httpMethod == "GET" {
                #expect(url.path == "/prefix/api/v1/chat/context")
                #expect(url.query == "agent_id=@agent:s&room_id=!r%2Bs:s")
                return (200,#"{"status":"ready","used_tokens":65,"window_tokens":100,"read_only":true}"#)
            }
            #expect(request.httpMethod == "POST" && url.query == nil)
            #expect(try JSONDecoder().decode([String:String].self, from:request.bodyData) == ids)
            if url.path == "/prefix/api/v1/chat/context/compact" { return (200,#"{"status":"queued"}"#) }
            #expect(url.path == "/prefix/api/v1/chat/context/cancel")
            return (200,#"{"status":"ready","window_tokens":0}"#)
        }
        let usage = try await api.chatContext(session,room:"!r+s:s",agent:"@agent:s")
        #expect(usage.fraction == 0.65 && usage.band == .orange && !usage.canOptimize)
        let queued = try await api.chatContext(session,room:"!r+s:s",agent:"@agent:s",action:.compact)
        #expect(queued.pending && !queued.canOptimize && queued.fraction == nil)
        let cancelled = try await api.chatContext(session,room:"!r+s:s",agent:"@agent:s",action:.cancel)
        #expect(!cancelled.pending && cancelled.fraction == nil)
        #expect([0,49,50,64,65,79,80,120].map {
            ChatContextUsage(status:"ready",used_tokens:$0,window_tokens:100).band
        } == [.green,.green,.yellow,.yellow,.orange,.orange,.red,.red])
    }

    @Test func contextUsageShowsCompactCountsAndDistinguishesZeroFromMissing() {
        #expect(ChatContextUsage(status:"ready",used_tokens:21_147,window_tokens:1_048_576,read_only:true)
            .summary == "21.1K / 1.05M · 2%")
        #expect(ChatContextUsage(status:"unavailable",used_tokens:0,window_tokens:258_400).summary == "0 / 258.4K · 0%")
        #expect(ChatContextUsage(status:"unavailable").summary == nil)
        #expect(ChatContextUsage(status:"unavailable").band == nil)
        let bands: [ContextBand] = [.green, .green, .yellow, .orange, .red]
        #expect([0,49,50,65,80].compactMap { ChatContextUsage(status:"ready",used_tokens:$0,window_tokens:100).band } == bands)
        #expect(ChatContextUsage(status:"ready",used_tokens:1,window_tokens:1_000_000).summary == "1 / 1M · <0.1%")
        #expect(ChatContextUsage(status:"ready",used_tokens:120,window_tokens:100).summary == "120 / 100 · 120%")
    }

    @Test func nodeOutputCatalogRespectsExecutionOwnerVersionAndPendingState() async throws {
        let task = BoardTask(id:"dev//root",taskID:"root",projectID:"",teamID:"dev",title:"Task",
                             projectTitle:"",status:"running",assignee:"",roomID:nil,summary:nil)
        let s = try session()
        let api = client { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET" && url.query == "team=dev")
            switch url.path {
            case "/prefix/api/v1/tasks/exec/files":
                return (200,#"""
                {"taskId":"exec","files":[{"name":"brief.md","kind":"input"},
                   {"artifactId":"first","kind":"output","name":"report.md","version":"1"},
                   {"artifactId":"second","kind":"intermediate","name":"report.md","version":"2"}]}
                """#)
            case "/prefix/api/v1/tasks/old/files":
                return (200,#"{"files":[{"name":"legacy.md"}]}"#)
            case "/prefix/api/v1/tasks/wrong/files":
                return (200,#"{"taskId":"other","files":[{"name":"wrong.md"}]}"#)
            case "/prefix/api/v1/tasks/mixed/files":
                return (200,#"{"taskId":"mixed","files":[{"taskId":"other","name":"mixed.md"}]}"#)
            case "/prefix/api/v1/tasks/locked/files": return (403,"{}")
            default: return (404,"{}")
            }
        }
        let files = try await api.nodeOutputs(s,task:task,id:"exec",pending:false)
        #expect(files.map(\.name) == ["report.md","report.md"])
        #expect(files.map(\.source) == [.artifact(task:"exec",team:"dev",id:"first",version:"1"),
                                        .artifact(task:"exec",team:"dev",id:"second",version:"2")])
        let legacy = try await api.nodeOutputs(s,task:task,id:"old",pending:false)
        #expect(legacy.first?.source == .artifact(task:"old",team:"dev",id:nil,version:nil))
        let absent = try await api.nodeOutputs(s,task:task,id:"not-started",pending:true)
        #expect(absent.isEmpty)
        for id in ["wrong","mixed","missing","locked"] {
            await #expect(throws:APIError.self) {
                _ = try await api.nodeOutputs(s,task:task,id:id,pending:id == "locked")
            }
        }
    }

    @Test func rateLimitPreservesPublicErrorAndExposesSyncDelayOnlyToApp() async throws {
        var requests = 0
        let api = client { request in
            requests += 1
            if request.url?.lastPathComponent == "sync" {
                #expect(request.url?.query?.contains("since=keep") == true)
                return (429,#"{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":"2201"}"#)
            }
            #expect(request.url?.lastPathComponent == "txn")
            return (429,#"{"retry_after_ms":1500}"#)
        }
        let s = try session()
        do {
            _ = try await api.sync(s,since:"keep")
            Issue.record("Missing rate limit")
        } catch APIError.http(429,let message) { #expect(message.contains("3 秒")) }
        do {
            _ = try await api.syncUpdates(s,since:"keep",wait:true)
            Issue.record("Missing sync delay")
        } catch let limit as APIClient.RateLimit { #expect(limit.seconds == 3) }
        do {
            _ = try await api.send(s,room:"!r:s",body:"retry",transactionID:"txn")
            Issue.record("Missing send failure")
        } catch APIError.http(429,let message) { #expect(message.contains("2 秒")) }
        #expect(requests == 3)
    }

    @Test func rateLimitFallbackUsesBoundedServerDelay() {
        #expect(APIClient.RateLimit(milliseconds:nil,header:"9").seconds == 9)
        #expect(APIClient.RateLimit(milliseconds:.string("bad"),header:nil).seconds == 30)
        #expect(APIClient.RateLimit(milliseconds:.number(-100),header:nil).seconds == 30)
        #expect(APIClient.RateLimit(milliseconds:.number(900000),header:nil).seconds == 300)
    }

    @Test func matrixUploadValidatesResponseAndPreservesBytes() async throws {
        let server = try ServerAddress("https://matrix.example.com/chat")
        let account = AccountSession(matrix:server, controller:server, accessToken:"test", userID:"@u:s")
        let data = Data([0,255,100,20])
        let name = "图片 & 2.png"
        var calls = 0
        let api = client { request in
            let url = try #require(request.url)
            #expect(url.path == "/chat/_matrix/media/v3/upload")
            #expect(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems == [URLQueryItem(name:"filename",value:name)])
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField:"Content-Type") == "image/png")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test")
            #expect(request.bodyData == data)
            calls += 1
            switch calls {
            case 1: return (413,"{}")
            case 2: return (200,#"{"content_uri":"mxc://host/.."}"#)
            case 3: return (200,#"{"content_uri":"mxc://host/a/b"}"#)
            default: return (200,#"{"content_uri":"mxc://host/a"}"#)
            }
        }
        do {
            _ = try await api.upload(account,name:name,data:data,mime:"image/png")
            Issue.record("Expected upload size error")
        } catch APIError.http(413, _) {}
        for _ in 0..<2 {
            await #expect(throws:APIError.self) { try await api.upload(account,name:name,data:data,mime:"image/png") }
        }
        let uri = try await api.upload(account,name:name,data:data,mime:"image/png")
        #expect(uri == "mxc://host/a")
    }

    @Test func traceRoutesUseTaskScope() async throws {
        let task = BoardTask(id:"blue/p/build",taskID:"build",projectID:"p",teamID:"blue",title:"Build",
                             projectTitle:"P",status:"completed",assignee:"",roomID:nil,summary:nil)
        let api = client { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.query == "team=blue")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.timeoutInterval > 90)
            #expect(request.url?.path == "/prefix/api/v1/tasks/build/traces")
            return (200,#"{"route":"main"}"#)
        }
        let main = try await api.taskTraces(session(),task:task,main:true)
        let project = try await api.taskTraces(session(),task:task,main:false)
        #expect(main.object?["route"] == .string("main"))
        #expect(project.object?["route"] == .string("main"))
    }

    @Test func nodeHistoryExcludesMissingAndMismatchedResponsesAndKeepsLaterNodes() async throws {
        let task = BoardTask(id:"blue/p/root",taskID:"root",projectID:"p",teamID:"blue",title:"Test",
                             projectTitle:"P",status:"completed",assignee:"",roomID:nil,summary:nil)
        let api = client { request in
            #expect(request.url?.query == "team=blue")
            let id = try #require(request.url?.deletingLastPathComponent().lastPathComponent)
            switch id {
            case "missing": return (404,"{}")
            case "other": return (200,#"{"main_task_id":"unrelated"}"#)
            case "team": return (200,#"{"team_id":"green"}"#)
            case "project": return (200,#"{"project_id":"p2"}"#)
            case "wrong": return (200,#"{"task_id":"different"}"#)
            case "late": return (200,#"{"task_id":"late","team_id":"blue","project_id":"p","main_task_id":"root"}"#)
            default: return (200,#"{"history":[]}"#)
            }
        }
        let ids = ["missing","other","team","legacy","project","wrong","late","late"]
        let result = try await api.nodeHistory(session(),task:task,ids:ids)
        #expect(Set(result.keys) == ["legacy","late"])
    }

    @Test func mismatchedArchivedReviewLeavesCurrentHistoryReadable() async throws {
        let task = BoardTask(id:"blue//main",taskID:"main",projectID:"",teamID:"blue",title:"Test",
                             projectTitle:"",status:"completed",assignee:"",roomID:nil,summary:nil)
        let root: [String:JSONValue] = [
            "tasks":.array([.object(["task_id":.string("current"),"revision_of":.string("old")])]),
            "task_attempts":.object(["old":.object(["task_id":.string("old"),"task_kind":.string("execution"),
                "assigned_to":.string("agent"),"submission_id":.string("answer"),"review_id":.string("r1"),"status":.string("revision")])])
        ]
        let attempts = TaskAttempt.history(root:root,current:["current"])
        try #require(attempts.count == 1)
        let api = client { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.query == "team=blue")
            if request.url?.path == "/prefix/api/v1/tasks/old/meta" {
                return (200,#"{"task_id":"old","task_kind":"execution","team_id":"blue","main_task_id":"main","status":"revision","assigned_to":"agent","submission_id":"answer","review":{"review_id":"r2","submission_id":"answer","verdict":"fail"}}"#)
            }
            #expect(request.url?.path == "/prefix/api/v1/tasks/current/meta")
            return (200,#"{"task_id":"current","team_id":"blue","main_task_id":"main"}"#)
        }
        let result = try await api.nodeHistory(session(),task:task,ids:["old","current"],attempts:attempts)
        #expect(Set(result.keys) == ["current"])
    }

    @Test func traceRespectsControllerPrefixTeamAndServiceFailure() async throws {
        let task = BoardTask(id:"blue//main",taskID:"main",projectID:"",teamID:"blue",title:"Test",
                             projectTitle:"",status:"completed",assignee:"",roomID:nil,summary:nil)
        let api = client { request in
            #expect(request.url?.path == "/prefix/api/v1/tasks/main/traces")
            #expect(request.url?.query == "team=blue")
            #expect(request.httpMethod == "GET")
            return (503,#"{"message":"configure observability using the Controller API"}"#)
        }
        do {
            _ = try await api.taskTraces(session(),task:task,main:true)
            Issue.record("Failed Trace query was treated as an empty result")
        } catch APIError.http(503,let detail) {
            #expect(detail == "configure observability using the Controller API")
        }
    }

    @Test func threadReceiptAndPrivateReadMarkerUseSeparateTargets() async throws {
        var calls = 0
        let api = client { request in
            calls += 1
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/_matrix/client/v3/rooms/!r:s/read_markers")
            let body = try JSONDecoder().decode([String:JSONValue].self,from:request.bodyData)
            #expect(body["m.fully_read"] == .string("$reply"))
            #expect(body["m.read"] == .string(calls == 1 ? "$edit" : "$reply"))
            return (200,"{}")
        }
        try await api.markRead(session(),room:"!r:s",event:"$reply",receipt:"$edit")
        try await api.markRead(session(),room:"!r:s",event:"$reply")
        #expect(calls == 2)
    }

    @Test func searchUsesRoomFilterAndOpaqueCursorAndDropsUnscopedHits() async throws {
        let api = client { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "POST")
            #expect(url.path == "/_matrix/client/v3/search")
            #expect(url.host == "matrix.example.com")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(url.query == "next_batch=a%2Bb%26c")
            let body = try JSONDecoder().decode([String:JSONValue].self,from:request.bodyData)
            let search = try #require(body["search_categories"]?.object?["room_events"]?.object)
            #expect(search["search_term"] == .string("中文 + query"))
            #expect(search["order_by"] == .string("recent"))
            #expect(search["filter"]?.object?["rooms"]?.strings == ["!r:s"])
            #expect(search["filter"]?.object?["types"]?.strings == ["m.room.message"])
            #expect(search["filter"]?.object?["limit"] == .number(50))
            return (200,#"""
            {"search_categories":{"room_events":{"next_batch":"next","results":[
                {"result":{"room_id":"!r:s","event_id":"$ok","sender":"@a:s","type":"m.room.message","content":{"body":"中文 + query"}}},
                {"result":{"room_id":"!other:s","event_id":"$x","sender":"@a:s","type":"m.room.message","content":{"body":"other"}}},
                {"result":{"event_id":"$missing","sender":"@a:s","type":"m.room.message","content":{"body":"missing"}}},
                {"result":{"room_id":"!r:s","event_id":"$state","sender":"@a:s","type":"m.room.member","content":{"body":"member"}}},
                {"result":null}
            ]}}}
            """#)
        }
        let page = try await api.searchMessages(session(),room:"!r:s",term:"中文 + query",next:"a+b&c")
        #expect(page.events.compactMap(\.event_id) == ["$ok"])
        #expect(page.next == "next")
    }

    @Test func searchSupplementPageOnlyIncludesGroupSteeringInTheSameRoom() async throws {
        let api = client { request in
            #expect(request.httpMethod == "GET")
            let url = try #require(request.url)
            #expect(url.path == "/_matrix/client/v3/rooms/!r:s/messages")
            let params = try #require(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
            #expect(params.first { $0.name == "filter" }?.value == #"{"types":["com.agentteams.group_control"]}"#)
            #expect(params.first { $0.name == "from" }?.value == "older+token")
            #expect(params.first { $0.name == "dir" }?.value == "b")
            return (200,#"""
            {"end":"older+token","chunk":[
              {"room_id":"!r:s","event_id":"$ok","sender":"@a:s","type":"com.agentteams.group_control","content":{"action":"steer","body":"continue"}},
              {"room_id":"!r:s","event_id":"$stop","sender":"@a:s","type":"com.agentteams.group_control","content":{"action":"stop","body":"stop"}},
              {"room_id":"!x:s","event_id":"$wrong","sender":"@a:s","type":"com.agentteams.group_control","content":{"action":"steer","body":"wrong"}},
              {"room_id":"!r:s","event_id":"$other","sender":"@a:s","type":"m.room.message","content":{"body":"other"}}
            ]}
            """#)
        }
        let page = try await api.searchSupplements(session(),room:"!r:s",from:"older+token")
        #expect(page.events.compactMap(\.event_id) == ["$ok"])
        #expect(page.next == nil)
    }

    @Test func emptySearchAndRepeatedCursorStopWithoutTreatingErrorsAsEmpty() async throws {
        let s = try session()
        for body in [#"{"search_categories":{}}"#,#"{"search_categories":{"room_events":{"count":0,"next_batch":"same"}}}"#] {
            let api = client { _ in (200,body) }
            let page = try await api.searchMessages(s,room:"!r:s",term:"test",next:"same")
            #expect(page.events.isEmpty && page.next == nil)
        }
        for status in [401,403,404,405,503] {
            let api = client { _ in (status,"{}") }
            do {
                _ = try await api.searchMessages(s,room:"!r:s",term:"test")
                Issue.record("HTTP error lost")
            } catch APIError.http(let code,_) { #expect(status == code) }
        }
    }

    @Test func matrixOriginalMustMatchRoomAndRequestedEvent() async throws {
        let api = client { request in
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            let url = try #require(request.url)
            #expect(url.host == "matrix.example.com")
            #expect(url.path.hasPrefix("/_matrix/client/v3/rooms/!r:s/event/"))
            if url.lastPathComponent == "$wrongRoom" {
                return (200,#"{"room_id":"!other:s","event_id":"$wrongRoom","type":"m.room.message","sender":"@w:s","content":{"body":"other"}}"#)
            }
            return (200,#"{"room_id":"!r:s","event_id":"$root","type":"m.room.message","sender":"@w:s","content":{"body":"original"}}"#)
        }
        let s = try session()
        let root = try await api.originalMessage(s,room:"!r:s",event:"$root")
        #expect(root.content["body"] == .string("original"))
        for bad in ["$wrongRoom","$wrongID",".."] {
            await #expect(throws:APIError.self) { try await api.originalMessage(s,room:"!r:s",event:bad) }
        }
    }

    @Test func publishedAudioReplayChecksCatalogWithoutDownloadingAudioAgain() async throws {
        let account = try session()
        let id = String(repeating:"a",count:64)
        let original = try FileDownload(previewing:Data("audio".utf8), name:"track.mp3")
        let digest = try await original.contentDigest()
        let file = WorkspaceFile(name:"track.mp3",source:.artifact(task:"T1",team:"music",id:id,version:digest),size:5)
        let catalog = """
        {"taskId":"T1","files":[{"kind":"output","artifactId":"\(id)","name":"track.mp3","size":5,"version":"\(digest)"}]}
        """
        let api = client { request in
            #expect(request.url?.path == "/prefix/api/v1/tasks/T1/files")
            #expect(request.url?.query == "team=music")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
            return (200,catalog)
        }
        let request = try api.fileRequest(account,path:file.path,query:file.query,matrix:false)
        func seed(_ bytes: String) async throws {
            _ = try await mediaCache.validated(account,request:request,name:file.name) { req in
                let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try Data(bytes.utf8).write(to:url)
                return (url,HTTPURLResponse(url:req.url!,statusCode:200,httpVersion:nil,
                    headerFields:["ETag":"\"\(digest)\"","Content-Length":"5"])!)
            }
        }
        try await seed("audio")
        let copy = try await api.localFile(account,file:file)
        #expect(try Data(contentsOf:copy.url) == Data("audio".utf8))
        // Even same-length corruption must force an unconditional download.
        try await seed("wrong")
        let repair = client { request in
            if request.url?.query == "team=music" { return (200,catalog) }
            #expect(request.url?.query?.contains("artifactId=" + id) == true)
            #expect(request.value(forHTTPHeaderField:"If-None-Match") == nil)
            return (200,"audio")
        }
        let fixed = try await repair.localFile(account,file:file)
        #expect(try Data(contentsOf:fixed.url) == Data("audio".utf8))
        try await seed("audio")
        let denied = client { request in
            #expect(request.url?.query == "team=music")
            return (403,"{}")
        }
        await #expect(throws:APIError.self) { try await denied.localFile(account,file:file) }
        let afterRevocation = client { request in
            #expect(request.url?.query?.contains("artifactId=" + id) == true)
            #expect(request.value(forHTTPHeaderField:"If-None-Match") == nil)
            return (403,"{}")
        }
        await #expect(throws:APIError.self) { try await afterRevocation.localFile(account,file:file) }
    }

    @Test func diskDownloadsKeepCredentialsAndArtifactVersionScoped() async throws {
        let api = client { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            if url.path == "/prefix/api/v1/collaboration-files" {
                #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
                #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
                #expect(url.query == "key=folder/item.pdf&team=dev")
            } else {
                #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
                #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
                if url.host == "matrix.example.com" {
                    if url.path.contains("/client/v1/") { return (404,"{}") }
                    #expect(url.path == "/_matrix/media/v3/download/host/blob")
                } else if url.path.contains("/humans/") {
                    #expect(url.path == "/prefix/api/v1/humans/me/files/项目 1/资料/item.pdf")
                    #expect(url.query == nil)
                } else {
                    #expect(url.path == "/prefix/api/v1/tasks/exec/files")
                    #expect(url.query == "artifactId=a&team=dev&version=v")
                }
            }
            return (200,"payload")
        }
        let s = try session()
        let artifact = WorkspaceFile(name:"folder/item.pdf",source:.artifact(task:"exec",team:"dev",id:"a",version:"v"))
        let personal = WorkspaceFile(name:"item.pdf",source:.personal(owner:"me",folder:["项目 1","资料"]))
        let chat = WorkspaceFile(name:"item.pdf",source:.matrix("mxc://host/blob"))
        let team = TeamFile(team:"dev",root:"teams/dev/shared/",components:["folder","item.pdf"],directory:false,size:nil)
        var paths = [URL]()
        for file in [try await api.localFile(s,file:artifact),try await api.localFile(s,file:chat),
                     try await api.localFile(s,file:team),try await api.localFile(s,file:personal)] {
            #expect(file.url.lastPathComponent == "item.pdf")
            #expect(try Data(contentsOf:file.url) == Data("payload".utf8))
            #expect(file.size == 7)
            #expect(file.url.deletingLastPathComponent().deletingLastPathComponent() == FileDownload.previewDirectory)
            paths.append(file.url)
        }
        let offline = client { _ in Issue.record("Unexpected second download"); return (503,"offline") }
        let reopened = try await offline.localFile(s,file:chat)
        #expect(try Data(contentsOf:reopened.url) == Data("payload".utf8))
        try await mediaCache.clearAll()
        #expect(Set(paths).count == 4)
        #expect(paths.allSatisfy { !FileManager.default.fileExists(atPath:$0.path) })
    }

    @Test func chatOriginalRecoversLostConnectionAndRejectsShortBody() async throws {
        let s = try session()
        var attempts = 0
        let api = client { request in
            attempts += 1
            if attempts == 1 { throw URLError(.networkConnectionLost) }
            return (200, attempts == 2 ? "short" : "complete")
        }
        let file = WorkspaceFile(name:"image.png",source:.matrix("mxc://host/photo"),size:8)
        do {
            _ = try await api.localFile(s,file:file)
            Issue.record("Short original was cached")
        } catch let error as URLError { #expect(error.code == .badServerResponse) }
        let original = try await api.localFile(s,file:file)
        #expect(original.size == 8)
        #expect(attempts == 3)
        try await mediaCache.clearAll()
    }

    @Test func fullFileDownloadRejectsPartialAndEmptyHTTPResponsesBeforeRetry() async throws {
        let file = WorkspaceFile(name:"image.png",source:.personal(owner:"me",folder:[]))
        let s = try session()
        var statuses = [206,204,200]
        let api = client { request in
            #expect(request.url?.path == "/prefix/api/v1/humans/me/files/image.png")
            #expect(request.value(forHTTPHeaderField:"Range") == nil)
            let code = statuses.removeFirst()
            return (code,code == 206 ? "part" : code == 204 ? "" : "complete")
        }
        for status in [206,204] {
            do {
                _ = try await api.localFile(s,file:file)
                Issue.record("HTTP \(status) was offered as the original file")
            } catch APIError.http(let code,_) { #expect(code == status) }
        }
        let complete = try await api.localFile(s,file:file)
        #expect(try Data(contentsOf:complete.url) == Data("complete".utf8))
    }

    @Test func downloadKeepsTransportFailuresDistinctFromAnEmptyFile() async throws {
        let file = WorkspaceFile(name:"empty.txt",source:.personal(owner:"me",folder:[]))
        let s = try session()
        let disconnected = client { _ in throw URLError(.networkConnectionLost) }
        do {
            _ = try await disconnected.localFile(s,file:file)
            Issue.record("Interrupted download returned a file")
        } catch let error as URLError { #expect(error.code == .networkConnectionLost) }
        let empty = try await client { _ in (200,"") }.localFile(s,file:file)
        #expect(empty.size == 0)
        #expect(try Data(contentsOf:empty.url).isEmpty)
    }

    @Test func diskDownloadPreservesPermissionFailureAndRejectsUnsafeNames() async throws {
        let api = client { request in
            #expect(request.url?.path.contains("/client/v1/") == true)
            return (403,"denied")
        }
        do {
            _ = try await api.localFile(session(),file:WorkspaceFile(name:"file",source:.matrix("mxc://host/blob")))
            Issue.record("HTTP error treated as file")
        } catch APIError.http(let code,_) { #expect(code == 403) }
        for name in ["../bad.pdf","/unsafe",".."] {
            do {
                _ = try await api.localFile(session(),file:WorkspaceFile(name:name,source:.matrix("mxc://host/blob")))
                Issue.record("Unsafe file path accepted")
            } catch APIError.invalidAddress {}
        }
    }

    @Test func assistantPosesRejectMissingMotionHeader() async throws {
        let s = try session()
        let api = client { req in
            #expect(req.url?.path == "/prefix/api/v1/avatars/agent/lead")
            #expect(req.url?.query == "motion=poses-v2")
            #expect(req.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(req.value(forHTTPHeaderField:"Cookie") == nil)
            return (200,"ordinary image")
        }
        await #expect(throws:APIError.self) { try await api.assistantPoses(s,name:"lead") }
    }

    @Test func gatewayAvatarAndTeamFilesUseCurrentSession() async throws {
        let address = try ServerAddress("https://gateway.example.com")
        let s = AccountSession(matrix:address,controller:address,accessToken:"test-token",userID:"@alice:test")
        let api = client { req in
            #expect(req.value(forHTTPHeaderField:"Cookie") == nil)
            #expect(req.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            switch req.url?.path {
            case "/api/v1/avatars/presets":
                return (200,#"{"series":[{"id":"qa","label":"QA"}],"presets":[{"id":"qa","label":"QA","series":"qa"}]}"#)
            case "/api/v1/avatars/human/alice":
                #expect(req.httpMethod == "PUT")
                return (200,#"{"matrixSynced":true}"#)
            case "/api/v1/collaboration-files":
                return (200,#"{"root":"teams/blue/shared/","objects":[]}"#)
            default: Issue.record("unexpected gateway request"); return (404,"")
            }
        }
        let library = AvatarLibrary(api:api,session:s)
        _ = try await library.refresh()
        let saved = try await library.save(.preset("qa"),name:"alice")
        #expect(saved)
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"blue"}"#.utf8))
        _ = try await api.teamFiles(s,team:team,folder:[])
    }

    @Test func avatarLibraryUsesCoreAndReportsPartialSync() async throws {
        let s = try session()
        let api = client { req in
            let url = try #require(req.url)
            #expect(req.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            if url.path.hasSuffix("/presets/local-qa.png") {
                #expect(req.value(forHTTPHeaderField:"Cookie") == nil)
                return (404,"")
            }
            #expect(req.value(forHTTPHeaderField:"Cookie") == nil)
            if req.httpMethod == "GET" {
                #expect(url.path == "/prefix/api/v1/avatars/presets")
                #expect(url.query == "kind=human")
                return (200,#"{"series":[{"id":"qa","label":"QA"}],"presets":[{"id":"local-qa","label":"QA","series":"qa"}]}"#)
            }
            #expect(req.httpMethod == "PUT")
            #expect(url.path == "/prefix/api/v1/avatars/human/alice")
            if req.value(forHTTPHeaderField:"Content-Type") == "image/png" {
                #expect(req.bodyData == Data([1,2]))
                return (204,"")
            }
            #expect(try JSONDecoder().decode([String:String].self,from:req.bodyData) == ["preset":"local-qa"])
            return (200,#"{"matrixSynced":false}"#)
        }
        let library = AvatarLibrary(api:api,session:s)
        let catalog = try await library.refresh()
        #expect(catalog.presets.first?.id == "local-qa")
        await #expect(throws:APIError.self) { try await library.image("local-qa") }
        await #expect(throws:APIError.self) { try await library.save(.preset("../other"),name:"alice") }
        let synced = try await library.save(.preset("local-qa"),name:"alice")
        #expect(!synced)
        let uploaded = try await library.save(.image(Data([1,2]),"image/png"),name:"alice")
        #expect(uploaded)
        _ = try await AvatarLibrary(api:api,session:s).refresh()
    }

    @Test func ownAvatarUsesMatrixWithoutDashboard() async throws {
        let s = try session()
        let api = client { request in
            #expect(request.url?.host == "matrix.example.com")
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
            if request.url?.path == "/_matrix/client/v3/profile/@alice:example.com/avatar_url" {
                return (200, #"{"avatar_url":"mxc://example.com/portrait"}"#)
            }
            #expect(request.url?.path == "/_matrix/client/v1/media/download/example.com/portrait")
            return (200, "image")
        }
        let mxc = try #require(try await api.profileAvatar(s))
        #expect(try await api.download(s,mxc:mxc) == Data("image".utf8))
    }

    @Test func splitServersUseCoreWithRestoredMatrixIdentity() async throws {
        let api = client { request in
            let path = request.url?.path ?? ""
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
            if path.hasPrefix("/prefix/api/v1/") {
                #expect(request.url?.host == "controller.example.com")
                if path.contains("/avatars/agent/default") { return (200, "image") }
                if path.contains("/collaboration-files") {
                    #expect(request.url?.query?.contains("team=blue") == true)
                    return (200, #"{"root":"teams/blue/shared/","objects":[{"key":".keep","size":0,"isPrefix":false},{"key":"docs/","isPrefix":true,"size":0},{"key":"../x","isPrefix":false,"size":1},{"key":"other/z","isPrefix":false,"size":1}]}"#)
                }
                Issue.record("Unexpected Core request")
                return (200,"{}")
            }
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            if path.hasSuffix("/me") { return (200, #"{"name":"alice","permissionLevel":2}"#) }
            #expect(path.hasSuffix("/logout"))
            return (200,"{}")
        }
        let original = try session()
        let linked = original
        #expect(linked.id == original.id)
        #expect(linked.accessToken == original.accessToken)
        let restored = try JSONDecoder().decode(AccountSession.self, from: JSONEncoder().encode(linked))
        let avatar = try await api.accountAvatar(restored, name:"default", agent:true)
        #expect(avatar == Data("image".utf8))
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"blue","humanMembers":["alice",{"name":"bob"}]}"#.utf8))
        #expect(team.includes(human:"alice") && team.includes(human:"bob") && !team.includes(human:"other"))
        let entries = try await api.teamFiles(restored, team:team, folder:[])
        #expect(entries.map(\.name) == ["docs"])
        #expect(entries.first?.directory == true)
        try await api.logout(restored)
    }

    @Test func authenticatedImageThumbnailAndCaptionKeepOneMessage() async throws {
        let api = client { request in
            let url = try #require(request.url)
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(url.host == "matrix.example.com")
            #expect(query.contains(.init(name:"method",value:"scale")))
            #expect(query.contains(.init(name:"width",value:"400")))
            #expect(query.contains(.init(name:"height",value:"320")))
            if url.path == "/_matrix/client/v1/media/thumbnail/chat:8448/media-id" { return (404,"{}") }
            #expect(url.path == "/_matrix/media/v3/thumbnail/chat:8448/media-id")
            return (200,"png")
        }
        var room = ChatRoom(id:"!test:chat")
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"event_id":"$image","sender":"@alice:chat","type":"com.agentteams.group_control","origin_server_ts":10,
           "content":{"action":"steer","msgtype":"m.image","filename":"头像.png","body":"请查看图片","url":"mxc://chat:8448/media-id","info":{"size":29553,"mimetype":"image/png"}}},
          {"event_id":"$file","sender":"@alice:chat","type":"m.room.message","origin_server_ts":11,
           "content":{"msgtype":"m.file","filename":"结果.md","body":"结果.md","url":"mxc://chat:8448/document"}},
          {"event_id":"$legacy","sender":"@alice:chat","type":"m.room.message","origin_server_ts":12,
           "content":{"msgtype":"m.image","body":"照片.png","url":"mxc://chat:8448/photo"}}
        ]
        """#.utf8))
        room.ingest(events)
        let message = try #require(room.timeline.first)
        #expect(message.attachment?.name == "头像.png")
        #expect(message.attachment?.size == 29553)
        #expect(room.timeline.map(\.captionOrText) == ["请查看图片","",""])
        #expect(room.timeline.compactMap(\.imageURI) == ["mxc://chat:8448/media-id","mxc://chat:8448/photo"])
        let uri = try #require(message.imageURI)
        let account = try session()
        let image = try await api.thumbnail(account,mxc:uri)
        #expect(image == Data("png".utf8))
        for path in ["https://chat:8448/image","mxc://chat/../x","mxc://chat/..","mxc://chat/path/file"] {
            await #expect(throws:APIError.self) { try await api.thumbnail(account,mxc:path) }
        }
    }

    @Test func saveFileUsesMembershipAndServerAssignedName() async throws {
        let api = client { request in
            if request.httpMethod == "PUT" {
                #expect(request.url?.path.contains("/api/v1/humans/alice/files/聊天附件/") == true)
                #expect(request.value(forHTTPHeaderField:"If-None-Match") == "*")
                #expect(request.bodyData == Data("text".utf8))
                return (201,"{}")
            }
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            let url = try #require(request.url)
            #expect(url.path.hasSuffix("/api/v1/collaboration-files"))
            #expect(URLComponents(url:url, resolvingAgainstBaseURL:false)?.queryItems?.contains(.init(name:"prefix",value:"任务文件/")) == true)
            let boundary = try #require(request.value(forHTTPHeaderField:"Content-Type")?.components(separatedBy:"boundary=").last)
            let body = String(decoding:request.bodyData,as:UTF8.self)
            #expect(body == "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"报告.txt\"\r\nContent-Type: text/plain\r\n\r\ntext\r\n--\(boundary)--\r\n")
            return (200,#"{"key":"任务文件/abc-报告.txt"}"#)
        }
        let linked = try session()
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue","humanMembers":["alice"]}"#.utf8))
        let data = Data("text".utf8)
        let saved = try await api.saveToTeam(linked, team:team, human:"alice", directory:.task, name:"报告.txt", data:data, mime:"text/plain")
        #expect(saved.id == "teams/blue/shared/任务文件/abc-报告.txt")
        #expect(saved.displayName == "abc-报告.txt")
        let filename = "\(UUID().uuidString)-hello.png"
        let image = TeamFile(team:"t",root:saved.root,components:["聊天附件",filename],directory:false,size:13)
        #expect(image.displayName == "hello.png")
        #expect(image.id.hasSuffix(filename))
        #expect(TeamFile(team:"t",root:saved.root,components:["docs",filename],directory:false,size:13).displayName == filename)
        let personal = try await api.saveToPersonal(linked, human:"alice", directory:.chat, name:"报告.txt", data:data, mime:"text/plain")
        #expect(personal.name.hasSuffix("-报告.txt"))
        #expect(UUID(uuidString:String(personal.name.prefix(36))) != nil)
        for name in ["../other", "a\nb", "a\"b"] {
            await #expect(throws: APIError.self) {
                try await api.saveToTeam(linked, team:team, human:"alice", directory:.task, name:name, data:data, mime:"text/plain")
            }
        }
        await #expect(throws: APIError.self) {
            try await api.saveToTeam(linked, team:team, human:"eve", directory:.task, name:"other", data:data, mime:"text/plain")
        }
    }

    @Test func historicalTeamReferencesRequireExactFallbackAndVisibleWorkspace() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"dev","teamName":"blue"}"#.utf8))
        let file = TeamFile(team:"dev",root:"teams/blue/shared/",components:["文档","a\"；文件键：.txt"],directory:false,size:nil)
        let second = TeamFile(team:"dev",root:file.root,components:["b.pdf"],directory:false,size:nil)
        func parsed(_ text: String, _ value: JSONValue? = nil, teams: [Team] = []) -> [TeamFile] {
            let message = ChatMessage(id:"$1",sender:"@a:s",timestamp:1,body:text,
                                      content:value.map { [TeamFile.contentKey:$0] } ?? [:])
            return TeamFile.references(in:message,teams:teams)
        }
        let body = TeamFile.body("检查",references:[file,second])
        #expect(parsed(body,teams:[team]) == [file,second])
        #expect(parsed(body).isEmpty)
        #expect(parsed(body,TeamFile.payload([second]),teams:[team]) == [second])
        #expect(parsed(body,.object(["refs":.array([.null])]),teams:[team]).isEmpty)
        let invalid = [body + "\n",body + "!",body.replacingOccurrences(of:"blue/",with:"red/"),
                       body.replacingOccurrences(of:"文档/",with:"../"),body.replacingOccurrences(of:"团队工作空间",with:"Worker工作空间"),
                       body.replacingOccurrences(of:"b.pdf",with:"b\\u002epdf"),body + String(repeating:"\n" + String(body.split(separator:"\n").last!),count:19)]
        for text in invalid { #expect(parsed(text,teams:[team]).isEmpty) }
    }

    @Test func teamReferencesBindToReadableRootAndOnlyStripExactSuffix() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"t","teamName":"blue"}"#.utf8))
        let ref = TeamFile(team:"t",root:"teams/blue/shared/",components:["docs","a\".txt"],directory:false,size:7)
        let refs = [ref]
        let body = TeamFile.body("请检查", references:refs)
        #expect(body == "请检查\n\n引用的工作空间文件（请读取这些指定文件，不要重新选择文件）：\n- 文件名：\"a\\\".txt\"；团队工作空间 \"t\"；文件键：\"teams/blue/shared/docs/a\\\".txt\"")
        #expect(TeamFile.displayBody(body, references:refs) == "请检查")
        #expect(TeamFile.displayBody(body + "!", references:refs) == body + "!")
        #expect(TeamFile.displayBody(TeamFile.body("", references:refs),references:refs) == "")
        let envelope = TeamFile.payload(refs)
        #expect(TeamFile.references(envelope, teams:[team]) == refs)
        #expect(TeamFile.references(envelope, teams:[]).isEmpty)
        let item = try #require(ref.reference.object)
        for key in ["teams/blue/shared/../a\".txt","teams/t/shared/a\".txt","teams/blue/shared/other"] {
            var invalid = item
            invalid["key"] = .string(key)
            #expect(TeamFile.references(.array([.object(invalid)]),teams:[team]).isEmpty)
        }
        #expect(TeamFile.references(.array(Array(repeating:ref.reference,count:25)),teams:[team]).count == 20)
    }

    @Test func expiredCoreSessionNeverFallsBackToWeb() async throws {
        let api = client { request in
            #expect(request.url?.path == "/prefix/api/v1/avatars/agent/default")
            #expect(request.value(forHTTPHeaderField:"Cookie") == nil)
            return (401,"{}")
        }
        await #expect(throws: APIError.self) { try await api.accountAvatar(session(),name:"default",agent:true) }
    }

    @Test func terminalAndRevisionTasksCannotSendCancellation() async throws {
        let api = client { _ in
            Issue.record("无效状态不得提交取消")
            return (409,"{}")
        }
        let actor = try JSONDecoder().decode(Profile.self,from:Data(#"{"name":"alice","permissionLevel":2,"accessibleTeams":["eng"]}"#.utf8))
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"eng","teamName":"blue"}"#.utf8))
        func task(_ status: String) -> BoardTask {
            BoardTask(id:"blue//main",taskID:"main",projectID:"",teamID:"blue",title:"Test",projectTitle:"",
                      status:status,assignee:"a",roomID:"!test:server",summary:nil)
        }
        for state in ["unknown","completed","done","success","cancelled","canceled","blocked","failed","error","revision"] {
            let t = task(state)
            #expect(!t.mayCancel(profile:actor, userID:"@alice:s", teams:[team],main:true))
            await #expect(throws:APIError.self) { try await api.cancel(session(),task:t,main:true,reason:"reason") }
        }
        let records = try JSONDecoder().decode([TaskRecord].self, from: Data(#"""
        [
          {"task_id":"a","main_task_id":"main","task_kind":"execution","team_id":"blue","status":"revision"},
          {"task_id":"b","main_task_id":"main","task_kind":"execution","team_id":"blue","status":"completed"},
          {"task_id":"c","main_task_id":"main","task_kind":"execution","team_id":"red","status":"in_progress"},
          {"task_id":"d","main_task_id":"main","task_kind":"execution","team_id":"blue","status":"assigned"},
          {"task_id":"e","main_task_id":"main","task_kind":"execution","team_id":"blue","status":"unknown"}
        ]
        """#.utf8))
        #expect(task("cancelled").unsettledExecutions(in:records).map(\.task_id) == ["d","e"])
        func blocked(_ state:String, _ index:[TaskRecord] = []) -> Bool {
            RoomArchiveStatus.hasUnfinishedTasks(room:"!test:server",tasks:[task(state)],index:index)
        }
        #expect(blocked("in_progress"))
        #expect(blocked("submitted"))
        #expect(blocked("cancelled",records))
        #expect(!blocked("completed",Array(records.prefix(3))))
        #expect(!blocked("blocked"))
        #expect(!blocked("revision"))
        let t = task("submitted")
        #expect(t.mayCancel(profile:actor,userID:"@alice:s",teams:[team],main:true))
        #expect(!t.mayCancel(profile:actor,userID:"@alice:s",teams:[],main:true))
        #expect(!t.mayCancel(profile:actor,userID:"@alice:s",teams:[team],main:false))
        await #expect(throws:APIError.self) { try await api.cancel(session(),task:t,main:true,reason:"  ") }
    }

    @Test func roomChangesRecheckServerPermissionsAndRejectActiveRoomDeletion() async throws {
        let api = client { request in
            let path = request.url?.path ?? ""
            if request.httpMethod == "GET" {
                #expect(path.hasSuffix("/archive"))
                if path.contains("locked") { return (200,#"{"is_task_room":true,"archived":true,"can_archive":false,"can_delete":false}"#) }
                if path.contains("active") { return (200,#"{"is_task_room":true,"archived":false,"can_archive":true,"can_delete":true}"#) }
                return (200,#"{"is_task_room":true,"archived":true,"can_archive":true,"can_delete":true}"#)
            }
            #expect(request.httpMethod == "POST")
            #expect(path.hasSuffix("/archived/unarchive") || path.hasSuffix("/archived/delete"))
            return (200,"{}")
        }
        let original = try session()
        for action in [RoomAction.archive, .unarchive, .delete] {
            await #expect(throws:APIError.self) { try await api.changeArchive(original,room:"locked",action:action) }
        }
        await #expect(throws:APIError.self) { try await api.changeArchive(original,room:"active",action:.delete) }
        try await api.changeArchive(original,room:"archived",action:.unarchive)
        try await api.changeArchive(original,room:"archived",action:.delete)
    }

    @Test func deleteFailurePropagatesEvenAfterSuccessfulPermissionCheck() async throws {
        for status in [409, 502, 503] {
            let api = client { request in
                if request.httpMethod == "GET" {
                    return (200,#"{"is_task_room":true,"archived":true,"can_archive":true,"can_delete":true}"#)
                }
                #expect(request.url?.path.hasSuffix("/target/delete") == true)
                return (status,#"{"error":"未完成清理"}"#)
            }
            do {
                try await api.changeArchive(session(),room:"target",action:.delete)
                Issue.record("未完成的删除不能显示为成功")
            } catch APIError.http(let code,let message) {
                #expect(code == status)
                #expect(message == "未完成清理")
            }
        }
    }

    @Test func lifecycleChecksRightsAndKeepsReasonAndTeam() async throws {
        let api = client { request in
            if request.httpMethod == "GET" {
                return (200, #"{"is_task_room":true,"archived":false,"can_archive":true,"can_delete":false}"#)
            }
            #expect(request.url?.path == "/prefix/api/v1/tasks/main/cancel")
            #expect(request.url?.query == "team=blue")
            let body = try JSONDecoder().decode([String:String].self, from: request.bodyData)
            #expect(body == ["reason":"停止测试"])
            return (200, #"{"projection":"pending","task":{"status":"cancelled"}}"#)
        }
        let status = try await api.archiveStatus(session(), room: "!r:s")
        #expect(status.permits(.archive))
        #expect(!status.permits(.unarchive))
        #expect(!status.permits(.delete))
        let task = BoardTask(id:"blue//main", taskID:"main", projectID:"", teamID:"blue", title:"T",
                             projectTitle:"", status:"assigned", assignee:"w", roomID:"!r:s", summary:nil)
        let reply = try await api.cancel(session(), task: task, main: true, reason: "  停止测试 ")
        #expect(reply["projection"]?.string == "pending")
    }

    @Test func groupTransactionBelongsInURLNotEventContent() async throws {
        let api = client { request in
            #expect(request.url?.path.hasSuffix("/send/com.agentteams.group_control/agentteams_group_aabb") == true)
            let body = try JSONDecoder().decode([String:JSONValue].self, from: request.bodyData)
            #expect(body["transaction_id"] == nil)
            #expect(body["msgtype"] == .string("m.text"))
            #expect(body["action"] == .string("steer"))
            return (200, #"{"event_id":"$g"}"#)
        }
        try await api.groupControl(session(), room:"!r:s", transactionID:"AA-BB",
                                   content:["transaction_id":.string("aabb"),"action":.string("steer"),"body":.string("继续")])
    }

    @Test func imageWithCaptionAndProtectedDownload() async throws {
        let api = client { request in
            if request.httpMethod == "GET" {
                #expect(request.url?.host == "matrix.example.com")
                #expect(request.url?.path.hasSuffix("/media/download/other.example/id") == true)
                return (200,"image")
            }
            let content = try JSONDecoder().decode([String:JSONValue].self, from: request.bodyData)
            #expect(content["msgtype"] == .string("m.image"))
            #expect(content["body"] == .string("配文"))
            #expect(content["filename"] == .string("图.png"))
            return (200, #"{"event_id":"$ok"}"#)
        }
        _ = try await api.send(session(), room: "!r:s", body: "配文", transactionID: "t",
            extra: ["msgtype":.string("m.image"),"filename":.string("图.png"),"url":.string("mxc://other.example/id")])
        let data = try await api.download(session(), mxc: "mxc://other.example/id")
        #expect(data == Data("image".utf8))
        await #expect(throws: APIError.self) { try await api.download(session(), mxc: "https://other.example/id") }
    }

    @Test func joinMustConfirmRequestedRoom() async throws {
        let api = client { request in
            #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token")
            #expect(request.url?.path == "/_matrix/client/v3/join/!team:s")
            return (200, #"{"room_id":"!other:s"}"#)
        }
        let s = try session()
        await #expect(throws:APIError.self) { try await api.join(s,room:"!team:s") }
    }

    @Test func loginUsesMatrixIdentityForControllerAndDoesNotPersistPassword() async throws {
        var paths: [String] = []
        let api = client { request in
            paths.append(request.url!.path)
            if request.url!.path.hasSuffix("login") {
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                let body = try JSONDecoder().decode([String: JSONValue].self, from: request.bodyData)
                #expect(body["identifier"]?.object?["user"]?.string == "alice")
                #expect(body["password"]?.string == " secret ")
                return (200, #"{"access_token":"test-token","user_id":"@alice:example.com"}"#)
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            return (200, #"{"name":"alice","permissionLevel":2}"#)
        }
        let s = try session()
        let loggedIn = try await api.login(matrix: s.matrix, controller: s.controller, username: "alice", password: " secret ")
        #expect(paths == ["/_matrix/client/v3/login", "/prefix/api/v1/me"])
        #expect(loggedIn.userID == "@alice:example.com")
        #expect(!String(decoding: try JSONEncoder().encode(loggedIn), as: UTF8.self).contains("secret"))
    }

    @Test func failedControllerAuthorizationRevokesNewMatrixToken() async throws {
        var revoked = false
        let api = client { request in
            switch request.url!.lastPathComponent {
            case "login": return (200, #"{"access_token":"test-token","user_id":"@alice:example.com"}"#)
            case "logout": revoked = true; return (200, "{}")
            default: return (403, #"{"error":"not a registered Human"}"#)
            }
        }
        let s = try session()
        do {
            _ = try await api.login(matrix: s.matrix, controller: s.controller, username: "alice", password: "password")
            Issue.record("Expected Controller permission rejection")
        } catch let error as APIError {
            if case .http(let status, _) = error { #expect(status == 403) } else { Issue.record("Wrong error") }
        }
        #expect(revoked)
    }

    @Test func sendPreservesTransactionIDAndStructuredMention() async throws {
        let api = client { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url!.lastPathComponent == "retry-same-id")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            let body = try JSONDecoder().decode([String: JSONValue].self, from: request.bodyData)
            #expect(body["m.mentions"]?.object?["user_ids"]?.strings == ["@worker:example.com"])
            #expect(body["body"]?.string == "@worker 继续")
            return (200, #"{"event_id":"$message"}"#)
        }
        let result = try await api.send(session(), room: "!room/a:example.com", body: "@worker 继续",
                                        transactionID: "retry-same-id", mention: "@worker:example.com")
        #expect(result == "$message")
    }

    @Test func syncEncodesCursorAndDoesNotLeakBearerInURL() async throws {
        let api = client { request in
            #expect(!request.url!.absoluteString.contains("test-token"))
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(query.contains(URLQueryItem(name: "since", value: "cursor+&/")))
            #expect(query.contains(URLQueryItem(name: "timeout", value: "30000")))
            return (200, #"{"next_batch":"next"}"#)
        }
        #expect(try await api.sync(session(), since: "cursor+&/").next_batch == "next")
    }

    @Test func reconnectUsesLastSuccessfulCursorAndAppliesReplacementWithoutClearingChat() async throws {
        let account = try session()
        var state = MatrixState()
        let json = #"{"next_batch":"saved+&","rooms":{"join":{"!a:s":{"timeline":{"events":[{"type":"m.room.message","event_id":"$root","sender":"@a:s","origin_server_ts":1,"content":{"msgtype":"m.text","body":"开始"}}]}}}}}"#
        state.apply(try JSONDecoder().decode(SyncResponse.self,from:Data(json.utf8)))
        let offline = client { _ in throw URLError(.networkConnectionLost) }
        await #expect(throws:URLError.self) { try await offline.sync(account,since:state.nextBatch) }
        #expect(state.rooms["!a:s"]?.timeline.map(\.body) == ["开始"])
        let recovery = client { request in
            let query = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)!.queryItems!
            #expect(query.contains(URLQueryItem(name:"since",value:"saved+&")))
            #expect(query.contains(URLQueryItem(name:"timeout",value:"0")))
            return (200,#"{"next_batch":"next","rooms":{"join":{"!a:s":{"timeline":{"events":[{"type":"m.room.message","event_id":"$edit","sender":"@a:s","origin_server_ts":2,"content":{"msgtype":"m.text","body":"* 完成","m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"msgtype":"m.text","body":"完成"}}}]}}}}}"#)
        }
        state.apply(try await recovery.sync(account,since:state.nextBatch,wait:false))
        #expect(state.nextBatch == "next")
        #expect(state.rooms["!a:s"]?.timeline.map(\.id) == ["$root"])
        #expect(state.rooms["!a:s"]?.timeline.map(\.body) == ["完成"])
    }

    @Test func historyPagesExcludeOrdinaryArchivesAndUseOnlyReads() async throws {
        let api = client { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path == "/prefix/api/v1/tasks")
            let query = request.url?.query ?? ""
            #expect(query.contains("scope=archived"))
            if query.contains("from=0") {
                return (200,#"{"tasks":[{"task_id":"old","main_task_id":"old","task_kind":"main"}],"has_more":true,"next_from":1}"#)
            }
            #expect(query.contains("from=1"))
            return (200,#"{"tasks":[{"task_id":"legacy-a","main_task_id":"legacy-a","task_kind":"history","legacy_status":"active"}],"has_more":false,"next_from":null}"#)
        }
        let rows = try await api.taskHistory(session())
        #expect(rows.map(\.task_id) == ["legacy-a"])
        #expect(rows.first?.legacy_status == "active")
    }

    @Test func serverFailureIsNotReportedAsEmptyTasks() async throws {
        let api = client { _ in (503, #"{"error":"storage unavailable"}"#) }
        do { _ = try await api.tasks(session()); Issue.record("Expected error") }
        catch let error as APIError {
            if case .http(let status, let detail) = error { #expect(status == 503); #expect(detail == "storage unavailable") }
            else { Issue.record("Wrong error") }
        }
    }

    @Test func taskCardDecisionsGoToController() async throws {
        let event = try JSONDecoder().decode(MatrixEvent.self, from: Data("""
        {"event_id":"$card","sender":"@leader:s","type":"m.room.message","content":{"body":"Review","org.agentteams.approval":{"version":1,"runtime":"task","reply_format":"task_review","task_id":"exec-1","status":"pending","request_id":"task-review-v1:abc","context_id":"sub-1","tool_name":"Review"}}}
        """.utf8))
        var room = ChatRoom(id: "!r:s")
        room.ingest([event])
        let card = try #require(Approval(message: room.messages[0], roomID: room.id))
        for allow in [true, false] {
            let api = client { request in
                #expect(request.url?.path == "/prefix/api/v1/tasks/exec-1/review-decision")
                #expect(request.httpMethod == "POST")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
                let body = try JSONDecoder().decode([String:String].self, from: request.bodyData)
                #expect(body == ["requestId":"task-review-v1:abc","eventId":"$card","submissionId":"sub-1","decision":allow ? "approved" : "rejected"])
                return (202, #"{"status":"submitted"}"#)
            }
            try await api.decideTask(session(), approval: card, allow: allow)
        }
    }

    @Test func approvalCommandsTargetEachRuntimeAndRejectInvalidIDs() throws {
        for runtime in ["openclaw", "qwenpaw", "hermes", "deepseek-harness", "openhuman", "codex"] {
            let event = try JSONDecoder().decode(MatrixEvent.self, from: Data("""
            {"event_id":"$approval","sender":"@bot:s","type":"m.room.message","content":{"body":"approve?","org.agentteams.approval":{"version":1,"runtime":"\(runtime)","status":"pending","request_id":"req-1","context_id":"ctx-1","tool_name":"shell"}}}
            """.utf8))
            var room = ChatRoom(id: "!r:s"); room.ingest([event])
            let approval = try #require(Approval(message: room.messages[0], roomID: room.id))
            #expect(approval.command(approve: true).contains("req-1"))
            #expect(approval.command(approve: false).contains("req-1"))
            #expect(approval.answerContent(approve: true, actor: "@alice:s")["m.relates_to"]?.object?["m.in_reply_to"]?.object?["event_id"]?.string == "$approval")
        }
        let event = try JSONDecoder().decode(MatrixEvent.self, from: Data(#"{"event_id":"$bad","type":"m.room.message","content":{"org.agentteams.approval":{"version":1,"runtime":"qwenpaw","status":"pending","request_id":"one\n/approve two","tool_name":"shell"}}}"#.utf8))
        var room = ChatRoom(id: "!r:s"); room.ingest([event])
        #expect(Approval(message: room.messages[0], roomID: room.id) == nil)
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, body) = try Self.handler!(request)
            let headers = ["Content-Type":"application/json"]
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private extension URLRequest {
    var bodyData: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

@Test func longDictationChunkBoundariesKeepEveryCharacter() {
    let input = String(repeating:"第一行，校对 PR #1820。\n 第二行👩🏽‍💻，请别合并！",count:90) + String(repeating:"测",count:600)
    let pieces = SpeechChunks.split(input)
    #expect(pieces.count > 10)
    #expect(pieces.allSatisfy { !$0.isEmpty && $0.unicodeScalars.count <= 240 })
    #expect(pieces.joined() == input)
}
