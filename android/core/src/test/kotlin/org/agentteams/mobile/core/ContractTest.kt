package org.agentteams.mobile.core

import kotlinx.serialization.decodeFromString
import org.junit.Test
import kotlin.test.*

class ContractTest {

    @Test fun ownAvatarChangesOnStateAndTimelineOnlyForExactAccount() {
        for (section in listOf("state", "timeline")) {
            val response = json.decodeFromString<SyncResponse>("""{"next_batch":"b","rooms":{"join":{"!r:s":{"$section":{"events":[{"type":"m.room.member","state_key":"@me:s","content":{"membership":"join","avatar_url":"mxc://s/new"}}]}}}}}""")
            assertTrue(response.avatarChanged("@me:s", "mxc://s/old"))
            assertFalse(response.avatarChanged("@me:s", "mxc://s/new"))
            assertFalse(response.avatarChanged("@me:server", null))
            val room = MatrixState().apply(response).rooms.getValue("!r:s")
            assertEquals("mxc://s/new", room.memberAvatars["@me:s"])
            val cleared = room.ingest(listOf(json.decodeFromString<MatrixEvent>("""{"type":"m.room.member","state_key":"@me:s","content":{"membership":"join"}}""")))
            assertNull(cleared.memberAvatars["@me:s"])
        }
    }

    @Test fun teamProfileUsesConfiguredRolesAndOnlyThisTeam() {
        val team = json.decodeFromString<Team>("""{"name":"cup","teamName":"辩论队","description":" 辩论赛 ","admin":{"name":"alice","matrixUserId":"@a:s"},"humanMembers":[{"name":"alice"},{"name":"bob"}],"leaderName":"host","leaderResponsibilities":"组织比赛","workerMembers":[{"name":"con","role":"worker"},{"name":"host","role":"team_leader"}],"workerNames":["con"],"members":[{"name":"con","role":"worker","runtime":"codex","skills":["debate-squad-con"]}]}""")
        val workers = json.decodeFromString<List<Assistant>>("""[{"name":"host","runtime":"hermes"},{"name":"x","team":"other","matrixUserID":"@x:s"}]""")
        val profile = team.directory(mapOf("@a:s" to "小王", "@x:s" to "X"), workers)
        assertEquals("辩论赛", profile.summary)
        assertEquals(listOf("小王", "bob"), profile.people.map { it.name })
        assertEquals("团队管理员", profile.people.first().role)
        assertEquals(listOf("host", "con"), profile.agents.map { it.name })
        assertEquals(listOf("Hermes", "Codex"), profile.agents.map { it.runtime })
        assertEquals("组织比赛", profile.agents.first().intro)
        assertTrue(profile.agents.last().intro.contains("反方"))
    }

    @Test fun teamDirectoryDoesNotInferRolesFromNamesOrOtherTeams() {
        val team = Team("debate-cup", leaderName = "lead", workerNames = listOf("pro"))
        val directory = team.directory(emptyMap(), listOf(
            Assistant("lead", runtime = "custom", skills = listOf("translation")),
            Assistant("pro", team = "other", runtime = "codex", skills = listOf("debate-squad-pro"))))
        assertEquals("暂无团队描述", directory.summary)
        assertEquals("技能 · translation", directory.agents.first().intro)
        assertEquals(listOf("custom", "运行时未知"), directory.agents.map { it.runtime })
        assertFalse(directory.agents.last().intro.contains("正方"))
    }

    @Test fun scanOnlyFillsAnIPEntry() {
        listOf("https://192.168.1.20", "https://10.0.0.8:8443", "https://[fd00::10]:9443").forEach {
            assertEquals(it, scannedEntry(it))
        }
        listOf(
            "https://user:pass@192.168.1.1",
            "https://192.168.1.1?token=a",
            "https://192.168.1.1/#secret",
            "https://192.168.1.1/dashboard/",
            "https://192.168.1.1:0",
            "https://192.168.1.1:65536",
            "https://999.1.1.1",
            "https://example.org",
            "http://192.168.1.1",
            "file:///tmp",
            "javascript:alert(1)"
        ).forEach { assertNull(scannedEntry(it)) }
    }

    @Test fun shortAssigneeNamesMatchOnlyAnUnambiguousMemberOfTheTaskTeam() {
        val team = Team("dev", leaderName = "lead", admin = Team.Member("alice"),
            workerMembers = listOf(Team.Member("tester"), Team.Member("shared")),
            humanMembers = listOf(Team.Member("sam"), Team.Member("shared")))
        assertEquals(AvatarKey("agent", "tester"), team.memberAvatar("tester"))
        assertEquals(AvatarKey("agent", "lead"), team.memberAvatar("lead"))
        assertEquals(AvatarKey("human", "sam"), team.memberAvatar("sam"))
        assertEquals(AvatarKey("human", "alice"), team.memberAvatar("alice"))
        assertNull(team.memberAvatar("@tester:other.server"))
        assertNull(team.memberAvatar("shared"))
        assertNull(team.memberAvatar("other-tester"))
        assertNull(team.memberAvatar(""))
    }

    @Test fun legacyTeamRolesResolveAvatarsWithoutGuessingSharedNames() {
        val team = Team("dev", members = listOf(Team.Member("sam", "human"), Team.Member("qa", "worker"),
            Team.Member("sam2", "human"), Team.Member("sam2", "worker"), Team.Member("unknown")))
        assertEquals(AvatarKey("human", "sam"), team.memberAvatar("sam"))
        assertEquals(AvatarKey("agent", "qa"), team.memberAvatar("qa"))
        assertNull(team.memberAvatar("sam2"))
        assertNull(team.memberAvatar("unknown"))
    }

    @Test fun taskActivityUsesExecutionRoomsAndKeepsUnknownTimesLast() {
        val first = BoardTask("a", "a", "", "dev", "A", "", "completed", "leader", "!dm:s", null, sourceRoomId = "!dm:s")
        val second = first.copy(id = "b", taskId = "b", executionRoomId = "!room:s")
        val third = first.copy(id = "c", taskId = "c", created = "2026-12-12T05:32:16Z")
        val times = mapOf("!dm:s" to 2200000000000L, "!room:s" to 1900000000000L)
        assertEquals(0L, first.activityTime(times))
        assertEquals(1900000000000L, second.activityTime(times))
        assertTrue(third.activityTime(times) in 1L..1899999999999L)
        assertTrue(first.copy(projectId = "project-20261212").activityTime(times) > 0)
    }

    @Test fun taskReceiptMustMatchBothRoomAndTaskScope() {
        val task = BoardTask("dev//qa", "qa", "", "dev", "QA", "", "assigned", "dev-leader", "!exec:s", null,
            executionRoomId = "!exec:s", sourceRoomId = "!source:s")
        val other = task.copy(teamId = "other", executionRoomId = "!other:s")
        val body = "已受理。[查看任务](#workbench/tasks/qa/collaboration?room=%21exec%3As)"
        val link = assertNotNull(taskLink(body))
        val receipt = ChatMessage("receipt", "@lead:s", 123, body, kotlinx.serialization.json.buildJsonObject {})
        assertEquals("已受理。", receipt.quotedBody)
        assertEquals("查看任务", receipt.copy(body = link.markdown).quotedBody)
        assertEquals("保持原文", receipt.copy(body = "保持原文").quotedBody)
        assertEquals(task, link.resolve("!source:s", listOf(task, other)))
        assertNull(link.resolve("!wrong:s", listOf(task, other)))
        assertNull(link.resolve("!source:s", listOf(other)))
        assertNull(taskLink(body.replace("%21", "%X")))
    }

    @Test fun onlyANewAgentDispatchTriggersTaskRefresh() {
        fun dispatch(sender: String, body: String) = SyncResponse("next", SyncResponse.Rooms(join = mapOf(
            "!source:s" to SyncResponse.JoinedRoom(timeline = SyncResponse.Timeline(listOf(
                MatrixEvent("m.room.message", kotlinx.serialization.json.buildJsonObject {
                    put("body", kotlinx.serialization.json.JsonPrimitive(body))
                }, "event", sender)
            )))
        )))
        val agents = setOf("@lead:s")
        val body = "[查看任务](#workbench/tasks/qa/collaboration?room=%21exec%3As)"
        assertTrue(dispatch("@lead:s", body).hasTaskDispatch(agents))
        assertFalse(dispatch("@me:s", body).hasTaskDispatch(agents))
        assertFalse(dispatch("@lead:s", "普通消息").hasTaskDispatch(agents))
        assertFalse(dispatch("@lead:s", body.replace("%21", "%X")).hasTaskDispatch(agents))
    }

    @Test fun knownAgentTaskEventsRefreshTheBoardWithoutMarkdownLinks() {
        fun event(kind: String, id: String = "task") = json.decodeFromString<SyncResponse>("""{
          "next_batch":"next","rooms":{"join":{"!r:s":{"timeline":{"events":[{
            "type":"m.room.message","sender":"@worker:s","content":{"org.agentteams.coordination":{
              "channel_meta":{"teamharness_coordination":{"kind":"$kind","task_id":"$id"}}}}
          }]}}}}}""")
        val agents = setOf("@worker:s")
        assertTrue(event("task_submitted").hasTaskDispatch(agents))
        assertTrue(event("task_assigned").hasTaskDispatch(agents))
        assertFalse(event("task_submitted").hasTaskDispatch(setOf("@worker:other")))
        assertFalse(event("task_submitted", "").hasTaskDispatch(agents))
        assertFalse(event("unknown").hasTaskDispatch(agents))
    }

    @Test fun onlyControllerLevelOneCanManagePlatform() {
        assertTrue(Profile("admin", 1).isPlatformAdmin)
        assertFalse(Profile("team-member", 2).isPlatformAdmin)
        assertFalse(Profile("worker-viewer", 3).isPlatformAdmin)
    }

    @Test fun taskTopologyPreservesParentDependenciesAndExecutionRoom() {
        val workflow = json.decodeFromString<Workflow>("""{"project_id":"p","title":"项目","status":"active","team_id":"blue","nodes":[{"id":"child","name":"报告","status":"pending","parent_task_id":"main"}],"edges":[{"source":"review","target":"child"}],"tasks_detail":[{"task_id":"child","room_id":"room:!child:s","source_room_id":"!origin:s"}]}""")
        val task = workflow.boardTasks.single()
        assertEquals("main", task.parentTaskId)
        assertEquals(listOf("review"), task.dependencies)
        assertEquals("!child:s", task.executionRoomId)
        assertEquals("!child:s", task.roomId)
    }

    @Test fun stoppingKeepsOriginalExecutionStartForProgressAttribution() {
        val room = sync("""{"next_batch":"one","rooms":{"join":{"!r:s":{"state":{"events":[
            {"type":"m.room.member","state_key":"@me:s","content":{"membership":"join"}},
            {"type":"m.room.member","state_key":"@bot:s","content":{"membership":"join"}}]},"timeline":{"events":[
            {"event_id":"start","sender":"@bot:s","type":"m.room.message","origin_server_ts":1,
                "content":{"com.agentteams.execution":{"run_id":"turn","status":"running","capabilities":["stop","steer"]}}},
            {"event_id":"end","sender":"@bot:s","type":"m.room.message","origin_server_ts":3,
                "content":{"com.agentteams.execution":{"run_id":"turn","status":"stopping","capabilities":["stop","steer"]}}}
        ]}}}}}""").rooms.getValue("!r:s")
        val execution = assertNotNull(room.execution("@me:s", setOf("@bot:s")))
        assertEquals("stopping", execution.status)
        assertEquals(1L, execution.startedAt)
        assertTrue(execution.appliesTo(ChatMessage("step", "@bot:s", 2, "", kotlinx.serialization.json.buildJsonObject {})))
    }

    @Test fun executionIgnoresOtherSendersAndOlderTerminalRuns() {
        val room = sync("""{"next_batch":"1","rooms":{"join":{"!r:s":{"state":{"events":[{"type":"m.room.member","state_key":"@me:s","content":{"membership":"join"}},{"type":"m.room.member","state_key":"@bot:s","content":{"membership":"join"}}]},"timeline":{"events":[{"event_id":"a","sender":"@bot:s","type":"m.room.message","origin_server_ts":2,"content":{"com.agentteams.execution":{"run_id":"new","status":"running","capabilities":["stop","steer"]}}},{"event_id":"b","sender":"@bot:s","type":"m.room.message","origin_server_ts":3,"content":{"com.agentteams.execution":{"run_id":"old","status":"stopped","capabilities":["stop","steer"]}}},{"event_id":"c","sender":"@me:s","type":"m.room.message","origin_server_ts":4,"content":{"com.agentteams.execution":{"run_id":"new","status":"stopped","capabilities":["stop","steer"]}}}]}}}}}""").rooms.getValue("!r:s")
        val execution = room.execution("@me:s", setOf("@bot:s"))
        assertEquals("running", execution?.status)
        assertEquals("new", execution?.control("steer")?.obj("com.agentteams.control")?.text("run_id"))
    }

    @Test fun serverAddressRequiresAnExplicitAuthorityAndPreservesDeploymentPrefix() {
        for (value in listOf("https:example.com", "https:example.com/path://value", "http:/host", "https:///example.com", "https://example.\ncom", "http://host\\folder")) {
            assertFailsWith<IllegalArgumentException>(value) { ServerAddress(value) }
        }
        assertEquals("/tenant/at/api/v1/me", ServerAddress("HTTPS://[::1]:8443/tenant/at/")
            .url(listOf("api", "v1", "me")).encodedPath)
    }

    @Test fun addressValidationAndEncoding() {
        listOf("file:///tmp/server", "https://user:secret@example.com", "https://example.com?token=secret", "https://example.com/#secret").forEach {
            assertFailsWith<IllegalArgumentException> { ServerAddress(it) }
        }
        val url = ServerAddress(" https://example.com/prefix/ ").url(listOf("rooms", "!r/a:#?:server", "messages"), mapOf("from" to "a+b&c"))
        assertTrue(url.encodedPath.contains("!r%2Fa:%23%3F:server"))
        assertEquals("a+b&c", url.queryParameter("from"))
        assertEquals("/prefix/rooms/!r/a:#?:server/messages", url.pathSegments.joinToString("/", prefix = "/"))
    }

    @Test fun rawSubmittedStatusAndTeamIdentity() {
        val workflow = json.decodeFromString<Workflow>("""{"project_id":"p","title":"项目","status":"active","team_id":"blue","nodes":[{"id":"t","name":"写报告","status":"completed"}],"tasks_detail":[{"task_id":"t","status":"submitted","room_id":"!task:s","summary":"请验收"}],"source_room_id":"!project:s"}""")
        val task = workflow.boardTasks.single()
        assertEquals(TaskStage.REVIEW, task.stage)
        assertEquals("blue/p/t", task.id)
        assertEquals("!task:s", task.roomId)
        assertEquals("请验收", task.summary)
    }

    @Test fun nullableCollectionsAreEmptyNotCrashes() {
        val workflow = json.decodeFromString<Workflow>("""{"project_id":"p","title":"项目","status":"active","nodes":null,"tasks_detail":null}""")
        assertTrue(workflow.boardTasks.isEmpty())
    }

    @Test fun syncMergesEditsAndRedactionsThenRemovesLeftRoom() {
        var state = sync("""{"next_batch":"1","rooms":{"join":{"!r:s":{"state":{"events":[{"type":"m.room.name","content":{"name":"协作"}}]},"timeline":{"events":[{"event_id":"one","sender":"@bot:s","type":"m.room.message","origin_server_ts":1,"content":{"body":"初稿"}}],"prev_batch":"old"}}}}}""")
        state = sync("""{"next_batch":"2","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"edit","sender":"@bot:s","type":"m.room.message","origin_server_ts":2,"content":{"m.relates_to":{"rel_type":"m.replace","event_id":"one"},"m.new_content":{"body":"新稿"}}}]}}}}}""", state)
        assertEquals("协作", state.rooms["!r:s"]?.name)
        assertEquals(listOf("新稿"), state.rooms["!r:s"]?.messages?.map { it.body })
        assertEquals("old", state.rooms["!r:s"]?.previousBatch)
        state = sync("""{"next_batch":"3","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"redact","type":"m.room.redaction","redacts":"one","content":{}}]}}}}}""", state)
        assertTrue(state.rooms.getValue("!r:s").messages.isEmpty())
        assertTrue(sync("""{"next_batch":"4","rooms":{"leave":{"!r:s":{}}}}""", state).rooms.isEmpty())
    }

    @Test fun foreignSenderCannotEditMessageAndLimitedSyncResetsGap() {
        var state = sync("""{"next_batch":"1","rooms":{"join":{"!r:s":{"timeline":{"events":[{"event_id":"one","sender":"@human:s","type":"m.room.message","content":{"body":"original"}},{"event_id":"fake","sender":"@bot:s","type":"m.room.message","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"one"},"m.new_content":{"body":"forged"}}}]}}}}}""")
        assertEquals("original", state.rooms.getValue("!r:s").messages.single().body)
        state = sync("""{"next_batch":"2","rooms":{"join":{"!r:s":{"state":{"events":[{"type":"m.room.encryption","content":{}}]},"timeline":{"limited":true,"prev_batch":"gap","events":[{"event_id":"new","type":"m.room.message","content":{"body":"new"}}]}}}}}""", state)
        assertEquals(listOf("new"), state.rooms.getValue("!r:s").messages.map { it.body })
        assertEquals("gap", state.rooms.getValue("!r:s").previousBatch)
        assertTrue(state.rooms.getValue("!r:s").encrypted)
    }

    @Test fun invitesDirectRoomsAndUnreadCounts() {
        val state = sync("""{"next_batch":"1","account_data":{"events":[{"type":"m.direct","content":{"@manager:s":["!dm:s"]}}]},"rooms":{"invite":{"!invite:s":{"invite_state":{"events":[{"type":"m.room.name","content":{"name":"协作邀请"}}]}}},"join":{"!dm:s":{"unread_notifications":{"notification_count":3,"highlight_count":1},"timeline":{"events":[]}}}}}""")
        assertEquals(listOf("!dm:s"), state.directRooms["@manager:s"])
        assertEquals("协作邀请", state.invites["!invite:s"])
        assertEquals(1, state.rooms["!dm:s"]?.highlights)
    }

    private fun sync(raw: String, state: MatrixState = MatrixState()) = state.apply(json.decodeFromString<SyncResponse>(raw))
}
