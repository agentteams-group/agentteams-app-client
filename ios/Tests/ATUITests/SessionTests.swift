import Foundation
import Testing
@testable import ATCore
@testable import ATUI

private final class MemoryVault: SessionStorage {
    var saved: AccountSession?
    func save(_ session: AccountSession) { saved = session }
    func clear() { saved = nil }
}

@Suite(.serialized) @MainActor
struct SessionTests {
    let address = "https://test.invalid/base"
    let leader = RoomDestination(id:"!private:s",name:"研发助手",target:"@leader:s",team:"dev")

    private func setup() throws -> (AppStore,MemoryVault) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginProtocol.self]
        let server = try ServerAddress(address)
        let vault = MemoryVault()
        let session = AccountSession(matrix:server,controller:server,accessToken:"expired",userID:"@alice:s")
        vault.save(session)
        let api = APIClient(transport:URLSession(configuration:config))
        let store = AppStore(session:session,api:api,vault:vault)
        store.matrix.rooms[leader.id] = ChatRoom(id:leader.id)
        store.path = [.team("dev"),.room(leader)]
        store.drafts["!private:s|"] = Draft(text:"private")
        store.selectedTab = 1
        store.thumbnails.setObject(NSData(),forKey:"test")
        return (store,vault)
    }

    @Test func failedProjectRefreshUsesOnlyAuthorizedCachedScopeAndResetsOnLogout() async throws {
        for (deployment,keep) in [("slow",true),("lost",false)] {
            let url = try ServerAddress(address + "/" + deployment)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [LoginProtocol.self]
            let session = AccountSession(matrix:url,controller:url,accessToken:"test",userID:"@alice:s")
            let store = AppStore(session:session,api:APIClient(transport:URLSession(configuration:config)),vault:MemoryVault())
            let rows = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
            [{"task_id":"same","team_id":"dev","project_id":"p","room_id":"!kept:s"},
             {"task_id":"same","team_id":"else","project_id":"p","room_id":"!other:s"}]
            """#.utf8))
            store.tasks = TaskRecord.merge(rows,workflow:[])
            store.board.byProject = true
            store.board.selected = "dev/p"
            store.artifacts.team = "dev"
            store.artifacts.project = "dev/p"
            store.artifacts.task = "dev/p/same"
            await store.refresh()
            #expect(store.projects.map(\.id) == ["dev/p"])
            #expect(store.tasks.compactMap(\.roomID) == (keep ? ["!kept:s"] : []))
            #expect(store.boardError == (keep ? "任务加载失败，请刷新重试" : "没有查看任务的权限"))
            await store.logout()
            #expect(store.board.selected == nil && store.projects.isEmpty && store.boardError == nil)
            #expect(store.artifacts.team.isEmpty && store.artifacts.project == nil && store.artifacts.task == nil)
        }
    }

    @Test func sameAccountReopensOnlyCurrentAuthorizedDestinations() async throws {
        let (store,vault) = try setup()
        await store.refresh()
        #expect(store.session == nil && vault.saved == nil)
        #expect(store.matrix.rooms.isEmpty && store.path.isEmpty)
        #expect(store.thumbnails.object(forKey:"test") == nil)
        let ok = await store.login(matrix:address,controller:address,username:"alice",password:"pass")
        #expect(ok && vault.saved?.userID == "@alice:s")
        await store.refresh()
        #expect(store.path.isEmpty)
        store.matrix.nextBatch = "sync"
        store.matrix.rooms[leader.id] = ChatRoom(id:leader.id)
        store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
        await store.refresh()
        #expect(store.path == [.team("dev"),.room(leader)])
        #expect(store.memberRole("@alice:s",room:"!team:s") == "团队管理员")
        #expect(store.memberRole("@alice:other",room:"!team:s") == "成员")
        #expect(store.memberRole("@alice:s",room:"!unrelated:s") == "成员")
        #expect(store.memberRole("@alice:s",room:leader.id) == "团队管理员")
        #expect(store.memberRole("@leader:s",room:leader.id) == "团队负责人")
        #expect(store.drafts["!private:s|"]?.text == "private")
        await store.logout()
        #expect(store.drafts.isEmpty && vault.saved == nil && store.selectedTab == 0)
    }

    @Test func lostRoomDoesNotReopenOnLaterRefresh() async throws {
        let (store,_) = try setup()
        await store.refresh()
        _ = await store.login(matrix:address,controller:address,username:"alice",password:"pass")
        store.matrix.nextBatch = "sync"
        store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
        await store.refresh()
        #expect(store.path == [.team("dev")])
        store.matrix.rooms[leader.id] = ChatRoom(id:leader.id)
        await store.refresh()
        #expect(store.path == [.team("dev")])
        #expect(store.drafts.isEmpty)
    }

    @Test func differentIdentityOrDeploymentCannotInheritDrafts() async throws {
        for (login,controller) in [("other",address),("alice",address + "/different")] {
            let (store,_) = try setup()
            await store.refresh()
            let ok = await store.login(matrix:address,controller:controller,username:login,password:"pass")
            #expect(ok && store.selectedTab == 0 && store.drafts.isEmpty)
            store.matrix.nextBatch = "sync"
            store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
            store.matrix.rooms[leader.id] = ChatRoom(id:leader.id)
            await store.refresh()
            #expect(store.path.isEmpty)
            if login == "other" {
                #expect(store.assistantRooms.isEmpty)
                #expect(!store.rooms.contains { $0.id == leader.id })
                store.openRoom(leader.id,event:"$reminder")
                #expect(store.path.isEmpty)
                store.openRoom("!team:s")
                #expect(store.path.count == 1)
            }
        }
    }

    @Test func changedRoleClosesPrivateRouteAndBlocksPost() async throws {
        let (store,_) = try setup()
        await store.refresh()
        _ = await store.login(matrix:address,controller:address,username:"other",password:"pass")
        store.matrix.nextBatch = "sync"
        store.matrix.rooms[leader.id] = ChatRoom(id:leader.id)
        store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
        store.path = [.team("dev"),.room(leader)]
        store.drafts["!private:s|"] = Draft(text:"private")
        await store.refresh()
        #expect(store.path == [.team("dev")])
        #expect(store.drafts.isEmpty)
        let sent = await store.send(room:leader.id,text:"denied",target:nil,transactionID:"txn")
        #expect(!sent)
    }

    @Test func invitePreflightAndRetryKeepOnlyPendingRooms() async throws {
        let (store,_) = try setup()
        store.path = []
        let id = "!team:s"
        store.matrix.invites[id] = "Team"
        store.matrix.inviters[id] = "@leader:s"
        await store.respondToInvite(id,accept:false)
        #expect(store.matrix.invites.isEmpty && store.matrix.inviters.isEmpty)
        #expect(store.inviteErrors[id] == nil)
        #expect(store.path.isEmpty)
        store.matrix.invites["!decline:s"] = "Decline"
        store.matrix.inviters["!decline:s"] = "@leader:s"
        await store.respondToInvite("!decline:s",accept:false)
        #expect(store.matrix.invites.isEmpty && store.matrix.inviters.isEmpty)
        #expect(store.path.isEmpty && store.inviteErrors.isEmpty)
        let other = "!pending:s"
        store.matrix.invites[other] = "Pending"
        store.matrix.inviters[other] = "@leader:s"
        await store.respondToInvite(other,accept:false)
        #expect(store.matrix.invites[other] == "Pending")
        #expect(store.inviteErrors[other] != nil)
        await store.respondToInvite(other,accept:true)
        #expect(store.matrix.invites.isEmpty && store.matrix.inviters.isEmpty)
        #expect(store.inviteErrors.isEmpty)
        #expect(store.path == [.room(RoomDestination(id:other,name:"Pending",target:nil))])
        await store.respondToInvite(other,accept:false)
        #expect(store.inviteErrors.isEmpty)
    }

    @Test func syncThrottleKeepsCursorAndDraftWhenSuspended() async throws {
        let (store,_) = try setup()
        let session = try #require(store.session)
        store.matrix.nextBatch = "keep"
        let sync = Task { await store.syncContinuously(session) }
        defer { sync.cancel() }
        for _ in 0..<100 where store.syncLimitedUntil == nil { try await Task.sleep(for:.milliseconds(10)) }
        let until = try #require(store.syncLimitedUntil)
        #expect(until.timeIntervalSinceNow > 20)
        sync.cancel()
        await sync.value
        #expect(store.syncLimitedUntil == until)
        #expect(store.matrix.nextBatch == "keep")
        #expect(store.drafts["!private:s|"]?.text == "private")
        #expect(store.session?.id == session.id)
        await store.logout()
        #expect(store.syncLimitedUntil == nil)
    }

    @Test func reminderConflictRequiresFreshReadAndUsesSaveResponse() async throws {
        let (store,_) = try setup()
        let form = ReminderForm()
        func update(_ save: Bool) async {
            await form.update(store:store, destination:leader, save:save)
        }
        await update(false)
        #expect(form.ready && form.enabled && form.minutes == "180")
        form.minutes = "0.4"
        await update(true)
        #expect(form.ready && form.message?.contains("0.5") == true)
        form.minutes = "1.5"
        await update(true)
        #expect(form.ready && form.minutes == "1.5" && form.message != nil)
        form.minutes = "1"
        await update(true)
        #expect(!form.ready && form.message?.contains("重新读取") == true)
        form.minutes = "2"
        await update(true)
        #expect(!form.ready)
        await update(false)
        form.minutes = "2"
        await update(true)
        #expect(form.ready && form.message == "已保存" && form.minutes == "2")
        form.minutes = "0.5"
        await update(true)
        #expect(form.ready && form.minutes == "0.5")
        form.minutes = ""
        form.enabled = false
        await update(true)
        #expect(form.ready && !form.enabled && form.minutes == "0.5")
    }

    @Test func reminderRejectsChangedRoomRecipientOrPermission() async throws {
        let (store,_) = try setup()
        for team in ["moved","denied","recipient"] {
            let form = ReminderForm()
            var room = leader
            room.team = team
            await form.update(store:store,destination:room,save:false)
            #expect(!form.ready && form.message != nil)
        }
    }

    @Test func failuresPointAtTheRightInput() async throws {
        let (store,vault) = try setup()
        await store.refresh()
        for (user,controller,field) in [("rejected",address,LoginIssue.Field.credentials),
                                        ("alice",address + "/forbidden",.controller),
                                        ("alice",address + "/unknown",.controller)] {
            let ok = await store.login(matrix:address,controller:controller,username:user,password:"pass")
            #expect(!ok && store.loginIssue?.field == field && vault.saved == nil)
            #expect(store.loginIssue?.message.contains("expired") == false)
        }
    }
}

private final class LoginProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200, body = "{}"
        switch url.lastPathComponent {
        case "projects" where url.path.contains("/slow/") || url.path.contains("/lost/"):
            body = #"{"projects":[{"team_id":"dev","project_id":"p","title":"研发","status":"active"}]}"#
        case "workflow":
            #expect(url.query?.contains("team=dev") == true)
            status = url.path.contains("/lost/") ? 403 : 503
        case "context":
            #expect(url.path == "/base/api/v1/assistant/context")
            let room = url.query == "team=moved" ? "!other:s" : "!private:s"
            let user = url.query == "team=recipient" ? "@alice:other" : "@alice:s"
            var enabled = true, seconds = 10800, revision = "r1"
            if url.query == "team=denied" { status = 403 }
            if request.httpMethod == "PUT" {
                #expect(url.query == "team=dev")
                let stream = request.httpBodyStream ?? InputStream(data:request.httpBody ?? Data())
                stream.open()
                defer { stream.close() }
                let json = try? JSONSerialization.jsonObject(with:stream) as? [String:Any]
                seconds = json?["everySeconds"] as? Int ?? 0
                enabled = json?["enabled"] as? Bool ?? true
                #expect(json?.count == 4 && json?["owner"] as? String == "current")
                #expect(json?["revision"] as? String == (seconds == 30 ? "r2" : "r1"))
                switch seconds {
                case 60: status = 409
                case 90: status = 503
                case 120, 30: revision = "r2"
                default: Issue.record("Invalid reminder interval")
                }
            }
            body = #"{"roomId":"\#(room)","recipient":"\#(user)","revision":"\#(revision)","owner":"current","context":{"enabled":\#(enabled),"everySeconds":\#(seconds)}}"#
        case "sync":
            status = 429
            body = #"{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":30000}"#
        case "login":
            let stream = request.httpBodyStream ?? InputStream(data:request.httpBody ?? Data())
            stream.open()
            defer { stream.close() }
            guard let json = try? JSONSerialization.jsonObject(with:stream) as? [String:Any],
                  let user = (json["identifier"] as? [String:String])?["user"] else {
                client?.urlProtocol(self,didFailWithError:APIError.invalidResponse)
                return
            }
            if user == "rejected" { status = 403 }
            else {
                let identity = user == "other" ? "@alice:other" : "@alice:s"
                body = #"{"access_token":"fresh","user_id":"\#(identity)"}"#
            }
        case "joined_rooms":
            #expect(request.httpMethod == "GET")
            #expect(url.path == "/base/_matrix/client/v3/joined_rooms")
            body = #"{"joined_rooms":["!team:s"]}"#
        case "leave":
            #expect(request.httpMethod == "POST")
            if url.path.hasSuffix("/!pending:s/leave") { status = 503 }
            else { #expect(url.path == "/base/_matrix/client/v3/rooms/!decline:s/leave") }
        case "!pending:s":
            #expect(request.httpMethod == "POST")
            #expect(url.path == "/base/_matrix/client/v3/join/!pending:s")
            body = #"{"room_id":"!pending:s"}"#
        case "txn": body = #"{"event_id":"$unexpected"}"#
        case "me":
            if request.value(forHTTPHeaderField:"Authorization") == "Bearer expired" { status = 401 }
            else if url.path.contains("/forbidden/") { status = 403 }
            else if url.path.contains("/unknown/") { status = 404 }
            else { body = #"{"name":"alice","permissionLevel":2}"# }
        case "teams": body = #"{"teams":[{"name":"dev","teamName":"研发","teamRoomID":"!team:s","leaderName":"leader","leaderDMRoomID":"!private:s","admin":{"name":"alice","matrixUserId":"@alice:s"}}]}"#
        case "workers": body = #"{"workers":[{"name":"leader","team":"dev","matrixUserID":"@leader:s"}]}"#
        case "archived": body = #"{"rooms":[]}"#
        default: break
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
