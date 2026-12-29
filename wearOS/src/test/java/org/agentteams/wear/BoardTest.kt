package org.agentteams.wear

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.agentteams.mobile.core.*
import kotlin.test.*

class BoardTest {
    private val user = "@alice:example"
    private val manager = Assistant("Manager", matrixUserID = "@manager:example", roomID = "!room")
    private val state = MatrixState().apply(json.decodeFromString<SyncResponse>("""
        {"next_batch":"t","rooms":{"join":{"!room":{
          "state":{"events":[
            {"type":"m.room.member","state_key":"@alice:example","content":{"membership":"join"}},
            {"type":"m.room.member","state_key":"@manager:example","content":{"membership":"join"}}]},
          "timeline":{"events":[{"type":"m.room.message","event_id":"event1","sender":"@manager:example",
            "origin_server_ts":123,"content":{"body":"查看结果","msgtype":"m.text",
              "org.agentteams.approval":{"version":1,"runtime":"openclaw","request_id":"r","status":"pending",
              "tool_name":"read_file","parameters":"test.md","severity":"low"}}}]}
        }}}}
    """))
    private fun load(matrix: MatrixState = state, admin: Int = 1, archived: Set<String> = emptySet()) =
        assemble(matrix, user, Profile("Alice", admin), listOf(manager), emptyList(), emptyList(), archived, emptyList())

    @Test fun accountShowsOnlyTheDisplayNameOrLocalPart() {
        val id = "@admin:matrix.example:18080"
        assertEquals("Admin", watchDisplayName(id, " Admin "))
        for (label in listOf(null, " ", id, "@other:example")) {
            assertEquals("admin", watchDisplayName(id, label))
        }
    }

    @Test fun watchShowsPersistOnlyForTheMainTaskAndRestrictsChanges() {
        val task = TaskList.Record("main", "Build", "in_progress", team_id = "dev", task_kind = "main",
            persist = PersistWatch("follow_up", "tracking", "g", details = PersistWatch.Details(1, 2)))
        fun card(level: Int) = assemble(MatrixState(), user, Profile("Alice", level), emptyList(), emptyList(),
            emptyList(), emptySet(), listOf(task, task.copy(task_kind = "execution"))).recent.single()
        assertEquals("步骤 1/2", card(1).task?.persist?.label)
        assertTrue(card(1).mayManage)
        assertFalse(card(3).mayManage)
    }

    @Test fun pausedTaskResumesWithOriginalGoalAndGeneration() = runBlocking {
        val watch = PersistWatch("follow_up", "budget_reached", "old", "Ship",
            tokensUsed = 3000000001, maxTokens = 3000000000)
        val task = TaskList.Record("build", "Build", "paused", team_id = "dev", task_kind = "main", persist = watch)
        val board = assemble(MatrixState(), user, Profile("Alice", 1), emptyList(), emptyList(), emptyList(),
            emptySet(), listOf(task, task.copy(task_id = "time", status = "in_progress",
                persist = watch.copy(state = "tracking", deadline = "2000-01-01T00:00:00Z")),
                task.copy(task_id = "usage", status = "in_progress",
                persist = watch.copy(state = "usage_unavailable", tokensUsed = null))))
        val paused = board.recent.first()
        assertTrue(paused.alert && paused.mayManage && paused.task!!.persist!!.canResume)
        assertEquals("已暂停", board.recent[1].label)
        assertEquals("已到截止时间", board.recent[1].task?.persist?.reason)
        assertFalse(board.recent.last().task!!.persist!!.canResume)
        MockWebServer().use { server ->
            server.start()
            val url = server.url("/").toString()
            val account = AccountSession(url, url, "fixture", user)
            val client = ApiClient()
            server.enqueue(MockResponse().setBody("""{"task":{"id":"build","team":"dev","status":"in_progress",
                "persist":{"mode":"follow_up","state":"pending","generation":"next","goal":"Ship","maxTokens":5000000000}}}"""))
            client.perform(account, board, Action.Persist(paused, "follow_up", watch.goal, maxTokens = 5000000000), "tx")
            val payload = json.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
            assertEquals(JsonPrimitive("old"), payload["generation"])
            assertEquals(JsonPrimitive("Ship"), payload["goal"])
            assertEquals(JsonPrimitive(5000000000), payload["maxTokens"])
            assertFailsWith<IllegalStateException> {
                client.perform(account, Board(), Action.Persist(paused, "off"), "stale")
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun roomAndRoleBoundaries() {
        val room = state.rooms.getValue("!room")
        val board = load()
        assertEquals("Manager", board.routes.single().name)
        assertTrue(board.pending.single().approval!!.allowed())
        assertTrue(load(admin = 2).items.isEmpty())
        assertTrue(load(archived = setOf("!room")).routes.isEmpty())
        assertTrue(load(state.copy(rooms = mapOf(room.id to room.copy(encrypted = true)))).items.isEmpty())
        assertTrue(load(state.copy(rooms = mapOf(room.id to room.copy(members = emptyMap())))).items.isEmpty())
    }

    @Test fun unknownRiskAndExpiredRequestsAreReadOnly() {
        val a = load().pending.single().approval!!
        assertFalse(a.copy(expiresAt = 1).allowed())
        assertFalse(a.copy(severity = null).allowed())
        assertFalse(a.copy(severity = "HIGH").allowed())
        assertFalse(a.copy(tool = "shell").allowed())
        assertFalse(a.copy(riskDetails = "review").allowed())
        assertTrue(a.copy(taskId = "task", riskDetails = "确认交付").allowed())
    }

    @Test fun onlyActionableAlerts() {
        val board = sample()
        assertEquals(3, board.alertKeys().size)
        assertFalse(board.active.first().key in board.alertKeys())
        assertTrue(board.recent.first().copy(label = "受阻").alert)
        assertFalse(board.recent.first().copy(label = "消息").alert)
    }

    @Test fun actionsUseOriginalRoomAndRecheckState() = runBlocking {
        MockWebServer().use { server ->
            server.start()
            val url = server.url("/").toString()
            val account = AccountSession(url, url, "fixture", user)
            val client = ApiClient()
            val b = sample()
            val approval = b.pending.first()
            val run = b.active.first()
            val msg = b.recent.first()
            val actions = listOf(
                Action.Decision(approval, true) to "allow-once",
                Action.Decision(approval, false) to "deny",
                Action.Message(b.routes.first(), "进度") to "@manager 进度",
                Action.Message(msg.route, "收到", msg) to "m.in_reply_to",
                Action.Answer(b.pending.last(), mapOf("platform" to setOf("Web", "iOS")), emptyMap()) to "ask_user",
                Action.Control(run, null) to "stop",
                Action.Control(run, "继续") to "steer"
            )
            for ((action, expected) in actions) {
                assertFailsWith<IllegalStateException> { client.perform(account, Board(), action, "stale") }
                server.enqueue(MockResponse().setBody("""{"event_id":"ok"}"""))
                client.perform(account, b, action, "tx")
                val request = server.takeRequest()
                assertEquals("Bearer fixture", request.getHeader("Authorization"))
                assertTrue(request.path!!.endsWith("/send/m.room.message/tx"))
                assertTrue(expected in request.body.readUtf8())
            }
            assertEquals(actions.size, server.requestCount)
        }
    }
}
