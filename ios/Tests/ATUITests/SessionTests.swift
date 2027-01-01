import Foundation
import Testing
import SwiftUI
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

    private func setup(token: String = "expired") throws -> (AppStore,MemoryVault) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginProtocol.self]
        let server = try ServerAddress(address)
        let vault = MemoryVault()
        let session = AccountSession(matrix:server,controller:server,accessToken:token,userID:"@alice:s")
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

    @Test func homeDoesNotWaitForTheFirstRoomSync() throws {
        let (store,_) = try setup()
        store.selectedTab = 3
        #expect(!store.waitsForInitialConnection && store.homeSyncPending)
        store.profile = Profile(name:"alice",permissionLevel:1,accessibleTeams:nil)
        #expect(!store.waitsForInitialConnection && store.homeSyncPending)
        for tab in 0...2 {
            store.selectedTab = tab
            #expect(store.waitsForInitialConnection)
        }
        store.selectedTab = 3
        store.syncError = "offline"
        #expect(store.initialConnectionError == "offline")
    }

    @Test func homeSeparatesNewFromUnreadAndResumesLastOutgoingChat() throws {
        let (store,_) = try setup()
        store.profile = Profile(name:"alice",permissionLevel:1,accessibleTeams:nil)
        store.managers = try JSONDecoder().decode([Assistant].self,from:Data(#"""
        [{"name":"A","roomID":"a","matrixUserID":"@a:s"},{"name":"B","roomID":"b","matrixUserID":"@b:s"}]
        """#.utf8))
        func event(_ id:String,_ time:Double,_ sender:String,_ recipient:String? = nil) -> MatrixEvent {
            var content: [String:JSONValue] = ["msgtype":.string("m.text"),"body":.string(id)]
            if let recipient {
                content["org.agentteams.assistant_reminder"] = .object(["recipient":.string(recipient),"title":.string("提醒")])
            }
            return MatrixEvent(event_id:id,sender:sender,type:"m.room.message",origin_server_ts:time,
                               state_key:nil,redacts:nil,content:content)
        }
        let user = "@alice:s"
        var a = ChatRoom(id:"a")
        a.ingest([event("$ask",10,user),event("$first",11,"@a:s",user),event("$reply",14,"@a:s"),
                  event("$report",15,"@a:s",user),event("$other",16,"@a:s","@other:s")])
        a.unread = 4
        var b = ChatRoom(id:"b")
        b.ingest([event("$continue",12,user)])
        store.matrix.rooms = ["a":a,"b":b]
        let since = Date(timeIntervalSince1970:0.013)
        let digest = HomeDigest(store,since:since)
        #expect(digest.recent.first?.id == "b")
        #expect(digest.received == 1 && digest.unread == 2)
        #expect(digest.reminders.first?.message.id == "$report")
        store.matrix.rooms["a"]?.unread = 0
        #expect(HomeDigest(store,since:since).unread == 0)
        store.profile = Profile(name:"alice",permissionLevel:2,accessibleTeams:nil)
        #expect(HomeDigest(store,since:since).received == 0)
        #expect(HomeDigest(store,since:since).recent.isEmpty)
    }

    @Test func attachmentDismissalOnlyUncoversChatForCurrentPicker() throws {
        let (store,_) = try setup()
        var current: AttachButton.Picker?
        let button = AttachButton(store:store,picker:Binding(get:{ current },set:{ current = $0 }),
                                  target:leader.name,draftKey:leader.id + "|",references:.constant([]))
        let workspace = button.presented(.workspace)
        let file = button.presented(.file)
        let photo = button.presented(.photo)
        workspace.wrappedValue = true
        #expect(current == .workspace)
        file.wrappedValue = true
        workspace.wrappedValue = false
        #expect(current == .file && file.wrappedValue)
        photo.wrappedValue = true
        file.wrappedValue = false
        #expect(current == .photo && photo.wrappedValue)
        photo.wrappedValue = false
        #expect(current == nil)
    }

    @Test func searchCannotLeaveJoinedUnencryptedRoomScope() async throws {
        let (store,_) = try setup()
        let id = leader.id
        func denied() async {
            do {
                _ = try await store.searchMessages(id,term:"1853",next:nil,previous:[])
                Issue.record("Unexpected remote search")
            } catch APIError.http(403,_) {} catch { Issue.record("Search was not stopped locally") }
            do {
                _ = try await store.searchSupplements(id,from:"opaque")
                Issue.record("Unexpected history read")
            } catch APIError.http(403,_) {} catch { Issue.record("Supplement history was not stopped locally") }
        }
        store.matrix.rooms[id]?.encrypted = true
        await denied()
        store.matrix.rooms[id]?.encrypted = false
        store.readOnly.insert(id)
        await denied()
        store.readOnly.remove(id)
        store.managers = [try JSONDecoder().decode(Assistant.self,from:Data(#"{"name":"default","roomID":"!private:s"}"#.utf8))]
        await denied()
        store.managers = []
        store.matrix.rooms[id] = nil
        await denied()
        #expect(store.drafts[id + "|"]?.text == "private")
    }

    @Test func avatarAccountsRequireFullMatrixIDsAndPreferTheSignedInProfile() throws {
        let (store,_) = try setup()
        let decoder = JSONDecoder()
        store.profile = try decoder.decode(Profile.self,from:Data(#"{"name":"owner","permissionLevel":1}"#.utf8))
        store.teams = try decoder.decode([Team].self,from:Data(#"""
        [{"name":"dev","admin":{"name":"lead","matrixUserId":"@admin:s"},"humanMembers":[
            {"name":"designer","matrixUserId":"@d:s"},
            {"name":"external","matrixUserId":"@d:other"},
            {"name":"old","matrixUserId":"@alice:s"},
            {"name":"missing"},"legacy"
        ]}]
        """#.utf8))
        store.workers = try decoder.decode([Assistant].self,from:Data(#"[{"name":"tester","matrixUserID":"@bot:s"}]"#.utf8))
        #expect(store.avatarAccount(for:"@alice:s")?.name == "owner")
        #expect(store.avatarAccount(for:"@admin:s")?.name == "lead")
        #expect(store.avatarAccount(for:"@d:s")?.name == "designer")
        #expect(store.avatarAccount(for:"@d:s")?.agent == false)
        #expect(store.avatarAccount(for:"@d:other")?.name == "external")
        #expect(store.avatarAccount(for:"@bot:s")?.name == "tester")
        #expect(store.avatarAccount(for:"@bot:s")?.agent == true)
        for id in ["@d:missing","@admin:other","@missing:s","@legacy:s","@bot:other"] {
            #expect(store.avatarAccount(for:id) == nil)
        }
        store.teams = []
        #expect(store.avatarAccount(for:"@d:s") == nil)
    }

    @Test func unreadDividerLoadsEarlierPagesWithoutAdvancingMarker() async throws {
        let (store,_) = try setup()
        let id = leader.id
        store.matrix.rooms[id]?.fullyRead = "$edit"
        store.matrix.rooms[id]?.previousBatch = "recent+&"
        let position = try await store.readPosition(for:leader)
        #expect(position == .divider("$unread"))
        let room = try #require(store.matrix.rooms[id])
        #expect(room.previousBatch == "older")
        #expect(room.fullyRead == "$edit")
        #expect(room.unread == 0)
        #expect(room.timeline.map(\.body) == ["终稿","首条未读","后续"])
        #expect(try await store.readPosition(for:leader) == position)
    }

    @Test func unreadCountWithoutMarkerDoesNotInventDividerOrFetchHistory() async throws {
        let (store,_) = try setup()
        let event = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$only","sender":"@agent:s","content":{"body":"可见消息"}}
        """#.utf8))
        store.matrix.rooms[leader.id]?.previousBatch = "unexpected"
        store.matrix.rooms[leader.id]?.ingest([event])
        store.matrix.rooms[leader.id]?.unread = 12
        #expect(try await store.readPosition(for:leader) == .unmarked("$only"))
        store.matrix.rooms[leader.id]?.fullyRead = "$only"
        #expect(try await store.readPosition(for:leader) == .latest)
    }

    @Test func unreadEditInsideAnExistingBubbleUsesThatRowWithoutAdvancingReadMarker() async throws {
        let (store,_) = try setup()
        let events = try JSONDecoder().decode([MatrixEvent].self,from:Data(#"""
        [
          {"type":"m.room.message","event_id":"$root","origin_server_ts":1,"sender":"@agent:s","content":{"body":"处理中"}},
          {"type":"m.room.message","event_id":"$marker","origin_server_ts":2,"sender":"@agent:s","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"正在整理"}}},
          {"type":"m.room.message","event_id":"$final","origin_server_ts":3,"sender":"@agent:s","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"已完成"}}}
        ]
        """#.utf8))
        store.matrix.rooms[leader.id]?.ingest(events)
        store.matrix.rooms[leader.id]?.fullyRead = "$marker"
        store.matrix.rooms[leader.id]?.unread = 1
        #expect(try await store.readPosition(for:leader) == .unmarked("$root"))
        #expect(store.matrix.rooms[leader.id]?.fullyRead == "$marker")
        #expect(store.matrix.rooms[leader.id]?.unread == 1)
    }

    @Test func readMarkerOnAnEditBeforeTheRootWasLoaded() async throws {
        let (store,_) = try setup()
        let edit = try JSONDecoder().decode(MatrixEvent.self,from:Data(#"""
        {"type":"m.room.message","event_id":"$edit","origin_server_ts":2,"sender":"@agent:s","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"终稿"}}}
        """#.utf8))
        store.matrix.rooms[leader.id]?.ingest([edit])
        store.matrix.rooms[leader.id]?.fullyRead = "$edit"
        store.matrix.rooms[leader.id]?.previousBatch = "next"
        #expect(try await store.readPosition(for:leader) == .divider("$unread"))
    }

    @Test func missingMarkerDoesNotOverrideExplicitTargetOrCrossRoomScope() async throws {
        let (store,_) = try setup()
        let id = leader.id
        store.matrix.rooms[id]?.fullyRead = "$missing"
        store.matrix.rooms[id]?.previousBatch = "unexpected"
        var target = leader
        target.mention = true
        #expect(try await store.readPosition(for:target) == .latest)
        target.mention = false
        target.event = "$target"
        #expect(try await store.readPosition(for:target) == .latest)
        store.readOnly.insert(id)
        #expect(try await store.readPosition(for:leader) == .latest)
        store.readOnly.remove(id)
        store.matrix.rooms[id]?.encrypted = true
        #expect(try await store.readPosition(for:leader) == .latest)
        store.matrix.rooms[id]?.encrypted = false
        let records = try JSONDecoder().decode([TaskRecord].self,from:Data(#"[{"task_id":"t","room_id":"!private:s"}]"#.utf8))
        store.tasks = TaskRecord.merge(records,workflow:[])
        #expect(try await store.readPosition(for:leader) == .latest)
        #expect(store.matrix.rooms[id]?.previousBatch == "unexpected")
    }

    @Test func unreadPositionCanRetryAndStopsOnRepeatedCursor() async throws {
        let (store,_) = try setup()
        let id = leader.id
        store.matrix.rooms[id]?.fullyRead = "$missing"
        store.matrix.rooms[id]?.previousBatch = "offline"
        await #expect(throws:APIError.self) { try await store.readPosition(for:leader) }
        #expect(store.matrix.rooms[id]?.previousBatch == "offline")
        store.matrix.rooms[id]?.previousBatch = "loop"
        #expect(try await store.readPosition(for:leader) == .unavailable)
        #expect(store.matrix.rooms[id]?.fullyRead == "$missing")
        #expect(store.matrix.rooms[id]?.previousBatch == nil)
    }

    @Test func failedTaskRefreshDropsForbiddenCacheAndResetsOnLogout() async throws {
        for (deployment,keep) in [("slow",true),("lost",false)] {
            let url = try ServerAddress(address + "/" + deployment)
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [LoginProtocol.self]
            let session = AccountSession(matrix:url,controller:url,accessToken:"test",userID:"@alice:s")
            let store = AppStore(session:session,api:APIClient(transport:URLSession(configuration:config)),vault:MemoryVault())
            let rows = try JSONDecoder().decode([TaskRecord].self,from:Data(#"""
            [{"task_id":"same","team_id":"dev","task_kind":"main","main_task_id":"same","source_room_id":"!private:s","room_id":"!kept:s"}]
            """#.utf8))
            store.taskIndex = rows
            store.tasks = TaskRecord.merge(rows,workflow:[])
            store.conversationTasks.update(tasks:store.tasks,records:rows,workflows:[],archived:[],complete:true)
            #expect(store.conversationTasks.list(leader.id,in:store.tasks).map(\.id) == ["dev//same"])
            store.board.byProject = true
            store.board.selected = "dev/p"
            store.artifacts.team = "dev"
            store.artifacts.project = "dev/p"
            store.artifacts.task = "dev//same"
            await store.refresh()
            #expect(store.tasks.compactMap(\.roomID) == (keep ? ["!kept:s"] : []))
            #expect(store.conversationTasks.list(leader.id,in:store.tasks).map(\.id) == (keep ? ["dev//same"] : []))
            #expect(store.boardError == (keep ? "任务加载失败，请刷新重试" : "没有查看任务的权限"))
            await store.logout()
            #expect(store.conversationTasks.list(leader.id,in:TaskRecord.merge(rows,workflow:[])).isEmpty)
            #expect(store.board.selected == nil && store.projects.isEmpty && store.boardError == nil)
            #expect(store.artifacts.team.isEmpty && store.artifacts.project == nil && store.artifacts.task == nil)
        }
    }

    @Test func scannedFingerprintCannotBeIgnoredForAnUnrelatedLogin() async throws {
        let (store,vault) = try setup()
        await store.refresh()
        let ok = await store.login(matrix:address,controller:address,username:"must-not-send",password:"pass",
                                   expectedFingerprint:String(repeating:"A",count:64)) { _ in
            Issue.record("A mismatched fingerprint cannot be approved")
            return true
        }
        #expect(!ok && store.session == nil && vault.saved == nil)
        #expect(store.loginIssue?.message.contains("二维码") == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["AT_TEST_UNTRUSTED_LAN"] != nil))
    func decliningLocalTrustStopsLogin() async throws {
        let lan = try #require(ProcessInfo.processInfo.environment["AT_TEST_UNTRUSTED_LAN"])
        let (store,vault) = try setup()
        await store.refresh()
        for matrix in [lan,address] {
            var prompted = false
            let ok = await store.login(matrix:matrix,controller:lan,username:"must-not-send",password:"pass") { prompt in
                #expect(store.authenticating && !prompted)
                #expect(prompt.address == lan && prompt.fingerprint.count == 64)
                prompted = true
                let duplicate = await store.login(matrix:address,controller:address,username:"must-not-send",password:"pass")
                #expect(!duplicate)
                return false
            }
            #expect(prompted && !ok && !store.authenticating)
            #expect(store.session == nil && vault.saved == nil && store.loginIssue == nil)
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
        #expect(store.drafts.isEmpty && vault.saved == nil && store.selectedTab == 3)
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
            #expect(ok && store.selectedTab == 3 && store.drafts.isEmpty)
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

    @Test func expiredPlatformSessionCannotRestorePrivateDraftAfterDowngrade() async throws {
        let (store,_) = try setup()
        let id = "!manager:s"
        store.managers = [try JSONDecoder().decode(Assistant.self,from:Data(
            #"{"name":"default","roomID":"!manager:s","matrixUserID":"@manager:s"}"#.utf8))]
        store.drafts[id + "|"] = Draft(text:"private")
        await store.refresh()
        #expect(store.session == nil)
        _ = await store.login(matrix:address,controller:address,username:"alice",password:"pass")
        store.matrix.nextBatch = "sync"
        store.matrix.rooms[id] = ChatRoom(id:id)
        await store.refresh()
        #expect(store.drafts[id + "|"] == nil)
        #expect(store.rooms.allSatisfy { $0.id != id })
        await store.logout()
        _ = await store.login(matrix:address,controller:address + "/different",username:"alice",password:"pass")
        store.matrix.rooms[id] = ChatRoom(id:id)
        await store.refresh()
        #expect(store.rooms.contains { $0.id == id })
    }

    @Test func teamAdminSkipsPlatformDirectoryButKeepsLeaderAndGroup() async throws {
        let (store,_) = try setup(token:"team-admin")
        store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
        await store.refresh()
        #expect(store.resourceErrors.isEmpty)
        #expect(store.assistantRooms.map(\.id) == [leader.id])
        #expect(store.rooms.contains { $0.id == "!team:s" })
        #expect(store.workers.count == 1)
    }

    @Test func independentRoomLosesAccessWithParent() async throws {
        let (store,_) = try setup(token:"removed-team")
        store.profile = Profile(name:"alice",permissionLevel:2,accessibleTeams:["dev"])
        let topic = try JSONDecoder().decode(AssistantTopic.self,from:Data(
            #"{"id":"topic","roomId":"!topic:s","title":"Release","createdAt":1}"#.utf8))
        store.teams = [try JSONDecoder().decode(Team.self,from:Data(
            #"{"name":"dev","leaderDMRoomID":"!private:s","admin":{"name":"alice","matrixUserId":"@alice:s"}}"#.utf8))]
        store.topics[leader.id] = [topic]
        store.matrix.rooms[topic.roomId] = ChatRoom(id:topic.roomId)
        #expect(store.allowsRoom(topic.roomId))
        await store.refresh()
        #expect(!store.allowsRoom(topic.roomId))
        store.topics[leader.id] = []
        #expect(!store.allowsRoom(topic.roomId))
    }

    @Test func removedTeamCannotReopenLeaderAsOrdinaryRoom() async throws {
        for token in ["denied-team","removed-team"] {
            let (store,_) = try setup(token:token)
            store.teams = [try JSONDecoder().decode(Team.self,from:Data(
                #"{"name":"dev","leaderDMRoomID":"!private:s","admin":{"name":"alice","matrixUserId":"@alice:s"}}"#.utf8))]
            await store.refresh()
            #expect(store.resourceErrors.isEmpty == (token == "removed-team"))
            #expect(store.teams.isEmpty && store.assistantRooms.isEmpty)
            #expect(store.drafts.isEmpty && store.path == [.team("dev")])
            await store.refresh()
            #expect(store.matrix.rooms[leader.id] != nil)
            #expect(!store.canPost(leader.id))
            store.openRoom(leader.id)
            #expect(store.path == [.team("dev")])
        }
    }

    @Test func lostPlatformAccessCannotReopenManagerAsOrdinaryRoom() async throws {
        for token in ["member","denied-admin","offline-admin"] {
            let (store,_) = try setup(token:token)
            let room = RoomDestination(id:"!manager:s",name:"平台助手",target:"@manager:s")
            store.managers = [try JSONDecoder().decode(Assistant.self,from:Data(
                #"{"name":"default","roomID":"!manager:s","matrixUserID":"@manager:s"}"#.utf8))]
            store.matrix.rooms[room.id] = ChatRoom(id:room.id)
            store.matrix.rooms["!team:s"] = ChatRoom(id:"!team:s")
            store.path = [.room(room)]
            store.drafts[room.id + "|"] = Draft(text:"未发送")
            await store.refresh()
            #expect(store.resourceErrors.isEmpty == (token == "member"))
            if token == "offline-admin" {
                #expect(store.assistantRooms.contains { $0.id == room.id })
                #expect(store.drafts[room.id + "|"]?.text == "未发送")
                continue
            }
            #expect(store.managers.isEmpty)
            #expect(store.path.isEmpty && store.drafts[room.id + "|"] == nil)
            #expect(!store.canPost(room.id))
            store.openRoom(room.id)
            #expect(store.path.isEmpty)
            if token == "member" { #expect(store.assistantRooms.isEmpty) }
            store.openRoom("!team:s")
            #expect(store.path.count == 1)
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

    @Test func firstConnectionRetryRefreshesMissingProfileAndOnlyRestartsFailedSync() async throws {
        for matrixFailed in [true,false] {
            let (store,vault) = try setup(token:"fresh")
            let initial = store.syncRetry
            store.resourceErrors = ["账号暂不可用"]
            if matrixFailed { store.syncError = "暂时无法连接服务器" }
            else { store.matrix.nextBatch = "keep" }
            #expect(store.initialConnectionError == (matrixFailed ? store.syncError : store.resourceErrors.first))
            await store.retryConnection()
            #expect((initial != store.syncRetry) == matrixFailed)
            #expect(store.profile != nil)
            #expect(store.matrix.nextBatch == (matrixFailed ? nil : "keep"))
            #expect(store.session?.id == vault.saved?.id)
            #expect(store.drafts["!private:s|"]?.text == "private")
            store.matrix.nextBatch = "ready"
            #expect(store.initialConnectionError == nil)
        }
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
        let initial = store.syncRetry
        await store.retryConnection()
        #expect(store.syncRetry == initial)
        #expect(store.syncLimitedUntil == until)
        #expect(store.matrix.nextBatch == "keep")
        #expect(store.drafts["!private:s|"]?.text == "private")
        #expect(store.session?.id == session.id)
        await store.logout()
        #expect(store.syncLimitedUntil == nil)
    }

    @Test func serverUnavailableReconnectsWithoutAnOperationAlert() async throws {
        let (store,_) = try setup(token:"reconnecting")
        let session = try #require(store.session)
        store.matrix.nextBatch = "keep"
        let sync = Task { await store.syncContinuously(session) }
        defer { sync.cancel() }
        for _ in 0..<100 where !store.reconnecting { try await Task.sleep(for:.milliseconds(10)) }
        #expect(store.reconnecting && store.error == nil)
        #expect(store.matrix.nextBatch == "keep" && store.drafts["!private:s|"]?.text == "private")
        for _ in 0..<200 where store.reconnecting { try await Task.sleep(for:.milliseconds(10)) }
        #expect(!store.reconnecting && store.error == nil)
        #expect(store.matrix.nextBatch == "recovered" && store.drafts["!private:s|"]?.text == "private")
        #expect(store.session?.id == session.id)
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

    @Test func loginConnectionGuidanceUsesOnlyTheFailingEndpoint() async throws {
        let (store,vault) = try setup()
        await store.refresh()
        let local = "http://192.168.50.12:18080/private-prefix"
        for (matrix,controller,field) in [(local,address,LoginIssue.Field.matrix),(address,local,.controller)] {
            let ok = await store.login(matrix:matrix,controller:controller,username:"alice",password:"test")
            let issue = try #require(store.loginIssue)
            #expect(!ok && issue.field == field && vault.saved == nil)
            #expect(issue.message.contains("局域网") && issue.message.contains("端口"))
            #expect(!issue.message.contains("private-prefix"))
        }
        for host in ["localhost","127.0.0.1","[::1]"] {
            let issue = LoginIssue(URLError(.cannotConnectToHost),matrix:"http://\(host):18080",controller:local)
            #expect(issue.message.contains("本机") && issue.message.contains("端口"))
        }
        for host in ["10.1.2.3","172.16.0.1","172.31.255.254","[fd00::1]","mac.local"] {
            let issue = LoginIssue(URLError(.timedOut),matrix:"http://\(host)",controller:address)
            #expect(issue.message.contains("局域网连接超时"))
        }
        let remote = LoginIssue(URLError(.timedOut),matrix:"https://172.32.1.2",controller:local)
        #expect(remote.message == connectionMessage(URLError(.timedOut)))
        let denied = LoginIssue(APIError.http(403,"denied"),matrix:local,controller:local)
        #expect(denied.field == .credentials && !denied.message.contains("局域网"))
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
        if url.host == "192.168.50.12" {
            client?.urlProtocol(self,didFailWithError:URLError(.cannotConnectToHost))
            return
        }
        var status = 200, body = "{}"
        switch url.lastPathComponent {
        case "tasks" where url.path.contains("/slow/") || url.path.contains("/lost/"):
            status = url.path.contains("/lost/") ? 403 : 503
        case "attention": body = #"{"items":[]}"#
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
        case "messages":
            #expect(request.httpMethod == "GET")
            #expect(url.path == "/base/_matrix/client/v3/rooms/!private:s/messages")
            switch url.query {
            case "dir=b&from=recent%2B%26&limit=50":
                body = #"{"end":"next","chunk":[{"type":"m.room.message","event_id":"$last","origin_server_ts":4,"sender":"@agent:s","content":{"body":"后续"}}]}"#
            case "dir=b&from=next&limit=50":
                body = #"""
                {"end":"older","chunk":[
                  {"type":"m.room.message","event_id":"$unread","origin_server_ts":3,"sender":"@agent:s","content":{"body":"首条未读"}},
                  {"type":"m.room.message","event_id":"$edit","origin_server_ts":2,"sender":"@agent:s","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$root"},"m.new_content":{"body":"终稿"}}},
                  {"type":"m.room.message","event_id":"$root","origin_server_ts":1,"sender":"@agent:s","content":{"body":"首段"}}]}
                """#
            case "dir=b&from=offline&limit=50": status = 503
            case "dir=b&from=loop&limit=50":
                body = #"{"end":"loop","chunk":[{"type":"m.room.message","event_id":"$other","sender":"@agent:s","content":{"body":"历史"}}]}"#
            default: Issue.record("Unexpected history request")
            }
        case "read_markers": Issue.record("Opening history must not mark the room read")
        case "sync" where request.value(forHTTPHeaderField:"Authorization") == "Bearer reconnecting":
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            if query.contains(URLQueryItem(name:"since",value:"recovered")) { return }
            #expect(query.contains(URLQueryItem(name:"since",value:"keep")))
            if query.contains(URLQueryItem(name:"timeout",value:"30000")) { status = 503 }
            else { body = #"{"next_batch":"recovered"}"# }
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
            #expect(user != "must-not-send", "Login credentials sent before local trust was confirmed")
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
            else if ["Bearer denied-admin","Bearer offline-admin"].contains(request.value(forHTTPHeaderField:"Authorization")) {
                body = #"{"name":"alice","permissionLevel":1}"#
            }
            else { body = #"{"name":"alice","permissionLevel":2}"# }
        case "managers":
            switch request.value(forHTTPHeaderField:"Authorization") {
            case "Bearer team-admin","Bearer member":
                Issue.record("A non-platform account requested the Manager directory")
                status = 403
            case "Bearer denied-admin": status = 403
            case "Bearer offline-admin": status = 503
            default: break
            }
        case "teams" where request.value(forHTTPHeaderField:"Authorization") == "Bearer denied-team": status = 403
        case "teams" where request.value(forHTTPHeaderField:"Authorization") == "Bearer removed-team": body = #"{"teams":[]}"#
        case "teams" where request.value(forHTTPHeaderField:"Authorization") == "Bearer member":
            body = #"{"teams":[{"name":"dev","teamRoomID":"!team:s","leaderDMRoomID":"!private:s","admin":{"name":"other","matrixUserId":"@other:s"}}]}"#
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
