package org.agentteams.mobile.core

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Test
import java.util.concurrent.TimeUnit
import kotlin.test.*

class ApiTest {
    @Test fun reportingTimezoneReadsSetsAndClearsOnlyOwnPreference() = runBlocking {
        for (update in listOf(null, "Asia/Tokyo", "")) {
            server.enqueue(MockResponse().setBody("""{"timezone":"","defaultTimezone":"UTC","effectiveTimezone":"UTC"}"""))
            assertEquals("UTC", api.reportingTimezone(session(), update).effectiveTimezone)
            val req = server.takeRequest()
            assertEquals("/controller/api/v1/chat/timezone", req.path)
            assertEquals("Bearer test-token", req.getHeader("Authorization"))
            assertEquals(if (update == null) "GET" else "PUT", req.method)
            if (update != null) assertEquals(buildJsonObject { put("timezone", update) },
                Json.parseToJsonElement(req.body.readUtf8()))
        }
    }
    @Test fun roomSharesUseTotalAndHitRateUsesInput() {
        val usage = RoomUsage(80,20,60,3,1,mapOf("lead" to 50L,"writer" to 30L))
        assertEquals(0.75, usage.hitRate)
        assertEquals(listOf(0.5,0.3,0.2), usage.shares.map { it.fraction })
        assertEquals("未归属", usage.shares.last().name)
        assertTrue(usage.copy(workers=mapOf("lead" to 101L)).shares.isEmpty())
        assertNull(RoomUsage(0,0,0,1,1).hitRate)
    }
    @Test fun historySkipsProcessFallbackTextButCountsAnswersAndCards() {
        fun row(json: String) = ChatMessage("e", "a", 0, "fallback", Json.parseToJsonElement(json).jsonObject)
        assertEquals(5, HISTORY_PAGE_TARGET)
        assertFalse(row("""{"org.agentteams.progress_only":true}""").readableHistoryItem())
        assertFalse(row("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"tool_call"},{"type":"thinking"}]}}""").readableHistoryItem())
        assertTrue(row("""{"org.agentteams.run":{"version":"1","blocks":[{"type":"tool_call"},{"type":"text","text":"ok"}]}}""").readableHistoryItem())
        assertTrue(row("""{"org.agentteams.approval":{"id":"a"}}""").readableHistoryItem())
    }

    @Test fun pauseIsDerivedFromLimitsWithoutLosingTheExecutionPhase() {
        val watch = PersistWatch("follow_up", "pending", "v1", deadline = "2020-01-01T00:00:00Z")
        val record = TaskList.Record("id", "title", "paused", task_kind = "main", persist = watch)
        val task = record.boardTask(null, null)
        assertEquals(TaskStage.PAUSED, task.stage)
        assertTrue(task.canCancel)
        assertEquals("已到截止时间", task.persist?.reason)
        val detail = TaskMetadata(status = "submitted", persist = watch)
        assertEquals(TaskStage.PAUSED, task.withMetadata(detail).stage)
        assertEquals(TaskStage.REVIEW, task.withMetadata(detail.copy(persist = null)).stage)
        assertEquals(TaskStage.BLOCKED, task.withMetadata(detail.copy(status = "blocked")).stage)
        assertEquals(TaskStage.COMPLETED, task.withMetadata(detail.copy(status = "completed")).stage)
        assertEquals(TaskStage.REVIEW, task.copy(kind = "sub").withMetadata(detail).stage)
        val stale = watch.copy(state = "usage_unavailable", deadline = null, maxTokens = 10)
        assertFalse(stale.paused)
        assertFalse(stale.canResume)
        assertTrue(stale.limitSummary.contains("未知"))
        assertNotNull(PersistLimits.validate(watch, null, 500))
        assertNotNull(PersistLimits.validate(stale, "invalid", 500))
        assertNotNull(PersistLimits.validate(stale, null, 9_007_199_254_740_992L))
        assertNotNull(PersistLimits.validate(stale, null, 0))
    }

    @Test fun resumeKeepsGoalAndGenerationAndRaisesTotalAboveUsage() = runBlocking {
        val task = BoardTask("blue//same", "same", "", "blue", "任务", "", "paused", "leader", null, null, kind = "main")
        val watch = PersistWatch("follow_up", "budget_reached", "v1", "目标", maxTokens = 100, tokensUsed = 125)
        assertTrue(watch.canResume)
        assertFalse(watch.copy(generation = "").canResume)
        assertNotNull(PersistLimits.validate(watch, null, null))
        assertNotNull(PersistLimits.validate(watch, null, 125))
        val deadline = "2099-01-01T00:00:00Z"
        assertNull(PersistLimits.validate(watch, deadline, 126))
        enqueue("""{"task":{"id":"same","team":"blue","persist":{"mode":"follow_up","state":"pending","generation":"v2","goal":"目标","deadline":"$deadline","maxTokens":126,"tokensUsed":125}}}""")
        val paused = task.copy(persist = watch)
        assertFailsWith<IllegalStateException> {
            api.setPersist(session(), paused, "follow_up", watch.goal, watch.generation, deadline, 125)
        }
        assertFailsWith<IllegalArgumentException> {
            api.setPersist(session(), paused, "follow_up", watch.goal, "stale", deadline, 126)
        }
        val saved = api.setPersist(session(), paused, "follow_up", watch.goal, watch.generation, deadline, 126)
        assertEquals("v2", saved?.generation)
        assertEquals(125L, saved?.tokensUsed)
        assertEquals(buildJsonObject {
            put("mode", "follow_up"); put("goal", watch.goal); put("generation", "v1")
            put("deadline", deadline); put("maxTokens", 126)
        }, json.parseToJsonElement(server.takeRequest().body.readUtf8()))
        enqueue("""{"task":{"id":"same","team":"blue","persist":null}}""")
        assertNull(api.setPersist(session(), task, "off", generation = "v2"))
        assertEquals(buildJsonObject { put("mode", "off"); put("generation", "v2") },
            json.parseToJsonElement(server.takeRequest().body.readUtf8()))
    }

    @Test fun healthEventsAreScopedDatedAndUnique() {
        val manager = Assistant("lead", modelHealthReminders = listOf(
            ModelHealthReminder("b", "timeout", "2026-12-23T01:00:01Z", "other"),
            ModelHealthReminder("a", "timeout", "invalid", "admin"),
            ModelHealthReminder("a", "network", "2026-12-23T09:00:00+08:00", "admin"),
            ModelHealthReminder("b", "timeout", "2026-12-23T01:00:00.123Z", "admin")
        ))
        val managers = listOf(manager, manager)
        assertEquals(listOf("b", "a"), managers.healthNotices("admin").map { it.id })
        assertTrue(managers.healthNotices("").isEmpty())
        assertTrue(managers.healthNotices("guest").isEmpty())
        assertTrue(emptyList<Assistant>().healthNotices("admin").isEmpty())
    }

    @Test fun usageBacksOffAndPausesUntilReset() {
        assertEquals(listOf(10000L,30000L,30000L,null,null,10000L),
            listOf(0,1,2,3,4,0).map { RoomUsage.refreshDelayMillis(it) })
    }

    @Test fun originalRecoveryOnlyRetriesTransientReads() = runBlocking {
        var calls = 0
        val result = readOriginal(false) {
            if (++calls == 1) throw java.net.SocketTimeoutException()
            FilePayload(byteArrayOf(1), "image/png")
        }
        assertEquals(1, result.bytes.size)
        assertEquals(2, calls)
        assertFailsWith<java.io.IOException> { readOriginal(false) { calls++; throw java.io.IOException() } }
        assertEquals(3, calls)
    }

    @Test fun incompleteOriginalDoesNotPoisonCache() = runBlocking {
        val root = kotlin.io.path.createTempDirectory().toFile()
        try {
            val cache = ChatMediaCache(root)
            enqueue("a")
            enqueue("abc")
            assertFailsWith<java.io.IOException> { cache.attachment(api, session(), "mxc://s/file", expectedSize = 3) }
            assertEquals("abc", cache.attachment(api, session(), "mxc://s/file", expectedSize = 3).bytes.decodeToString())
            assertEquals(2, server.requestCount)
        } finally { root.deleteRecursively() }
    }

    @Test fun moveVerifiesDestinationBeforeConditionalDelete() = runBlocking {
        val editor = FileEditor(api,session(),"alice",null,null)
        enqueue("""{"entries":[]}""")
        enqueue("abc")
        enqueue("{}")
        enqueue("abc")
        enqueue("{}")
        editor.transfer(listOf("file"),false,listOf("dir"),false)
        val calls = List(5) { server.takeRequest() }
        assertEquals(listOf("GET","GET","PUT","GET","DELETE"), calls.map { it.method })
        assertEquals("*",calls[2].getHeader("If-None-Match"))
        assertEquals(calls[2].path,calls[3].path)
        assertEquals(calls[1].path,calls[4].path)
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",calls[4].getHeader("X-File-SHA256"))
    }

    @Test fun noDeleteAfterCollisionOrBadReadback() = runBlocking {
        val editor = FileEditor(api,session(),"alice",null,null)
        enqueue("""{"entries":[{"name":"file"}]}""")
        assertFailsWith<IllegalArgumentException> { editor.transfer(listOf("file"),false,listOf("dir"),false) }
        assertFailsWith<IllegalArgumentException> { editor.transfer(listOf(".agent-exports","private"),false,null,false) }
        assertEquals(1,server.requestCount)
        enqueue("""{"entries":[]}""")
        enqueue("abc")
        enqueue("{}")
        enqueue("def")
        assertFailsWith<IllegalStateException> { editor.transfer(listOf("file"),false,listOf("dir"),false) }
        assertEquals(5,server.requestCount)
    }


    @Test fun artifactLocationsUseContentAndReportIncompleteAreas() = runBlocking {
        val base = session()
        val s = base.copy(dashboard = DashboardSession(base.userId, base.controller, "at_dash_sess=test", "token"))
        val task = BoardTask("dev//t", "t", "", "dev", "任务", "", "completed", "qa", null, null)
        val version = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        val file = TaskFile("result.md", "1".repeat(64), version, 3)
        enqueue("""{"entries":[{"path":"files/result.md","size":3},{"path":"files/large","size":90000}],"nextKey":"next"}""")
        enqueue("xyz")
        enqueue("""{"entries":[{"path":"files/old/renamed.md","size":3}]}""")
        enqueue("abc")
        enqueue("""{"root":"teams/dev/shared/","objects":[{"key":"docs/","isPrefix":true}]}""")
        enqueue("""{"root":"teams/dev/shared/","objects":[{"key":"docs/new.md","isPrefix":false,"size":3}]}""")
        enqueue("abc")
        server.enqueue(MockResponse().setResponseCode(403))
        val other = file.copy(name = "other.md", version = "0".repeat(64))
        val batch = api.artifactLocations(s, "alice", listOf(Team("dev"),Team("blocked")), task, listOf(file, other))
        assertTrue(batch.getValue(other).matches.isEmpty())
        val result = batch.getValue(file)
        assertEquals(listOf("old/renamed.md", "docs/new.md"), result.matches.map { it.path.joinToString("/") })
        assertEquals(listOf("个人文件", "dev"), result.matches.map { it.space })
        assertEquals(listOf("blocked"), result.incomplete)
        assertEquals(8, server.requestCount)
    }

    @Test fun artifactLocationsReadLegacyContentAndExcludeSource() = runBlocking {
        val base = session()
        val s = base.copy(dashboard = DashboardSession(base.userId, base.controller, "at_dash_sess=test", "token"))
        val task = BoardTask("dev//t", "t", "", "dev", "任务", "", "completed", "qa", null, null)
        enqueue("""{"entries":[{"path":"files/renamed","size":6}]}""")
        enqueue("legacy")
        enqueue("legacy")
        enqueue("""{"objects":[{"key":"tasks/","isPrefix":true}]}""")
        enqueue("""{"objects":[{"key":"tasks/t/","isPrefix":true}]}""")
        enqueue("""{"objects":[{"key":"tasks/t/artifacts/","isPrefix":true},{"key":"tasks/t/old.txt","size":6}]}""")
        val result = api.artifactLocations(s, "alice", listOf(Team("dev")), task, TaskFile("old.txt",version="etag"))
        assertEquals(listOf(FileLocation(null,listOf("renamed"))), result.matches)
        assertTrue(result.incomplete.isEmpty())
        assertEquals(6, server.requestCount)
    }
    @Test fun removingPersonalFolderRetainsOtherArtifacts() {
        val lib = ArtifactLibrary(listOf("A","A/B","AA"), mapOf("task:x" to "A/B", "upload:file" to "A", "task:y" to "AA"), listOf("file"), setOf("old"))
        val after = lib.deleting("folder:A")
        assertEquals(ArtifactLibrary(listOf("AA"), mapOf("task:y" to "AA"), emptyList(), setOf("old","task:x")), after)
        assertEquals(after, after.deleting("folder:A"))
        assertEquals(listOf("file"), lib.uploads)
    }
    @Test fun privateArtifactFoldersAndUploadReceipt() = runBlocking {
        val s = session()
        val scope = ArtifactLibrary.digest("team", "project", "task")
        assertEquals("74cfef7d96bef4c033558de8dcffc34ca8cd9fa6dcf73f1dee3190a512023295", scope)
        server.enqueue(MockResponse().setBody("""{"folders":["A","A/B","C"],"locations":{"x":"A/B"},"uploads":[]}"""))
        val library = api.artifactLibrary(s, scope)
        assertTrue(server.takeRequest().requestUrl!!.pathSegments.takeLast(4) ==
            listOf("user", s.userId, "account_data", "org.agentteams.artifacts.v1.$scope"))
        assertNull(library.adding(" A ", ""))
        assertNull(library.adding("../file", "A"))
        assertNull(library.moving("folder:A", "A/B"))
        assertNull(library.moving("folder:A", "A"))
        val next = assertNotNull(library.moving("folder:A", "C"))
        assertTrue(next.moving("x", "")!!.locations.isEmpty())
        server.enqueue(MockResponse().setBody("{}"))
        api.artifactLibrary(s, scope, next)
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("C/A/B", json.decodeFromString<ArtifactLibrary>(request.body.readUtf8()).locations["x"])
        server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): MockResponse {
                val stored = request.requestUrl!!.pathSegments.last()
                return MockResponse().setBody("""{"path":"files/任务文件/$stored","size":2}""")
            }
        }
        val file = FilePayload(byteArrayOf(1,2), "application/pdf")
        val stored = api.uploadArtifact(s, "alice", "报告.pdf", file)
        val put = server.takeRequest()
        assertEquals(listOf("humans","alice","files","任务文件",stored), put.requestUrl!!.pathSegments.takeLast(5))
        assertContentEquals(file.bytes, put.body.readByteArray())
        assertFailsWith<IllegalStateException> { api.uploadArtifact(s, "alice", "报告.pdf", file.copy(bytes = byteArrayOf(1))) }
        Unit
    }
    @Test fun typingStopsAsSoonAsTheSyncListClears() {
        var state = MatrixState()
        for (users in listOf("""["@lead:s"]""", "[]")) {
            state = state.apply(json.decodeFromString<SyncResponse>(
                """{"next_batch":"n","rooms":{"join":{"!r:s":{"ephemeral":{"events":[{"type":"m.typing","content":{"user_ids":$users}}]}}}}}"""))
            assertEquals(users != "[]", "@lead:s" in state.rooms.getValue("!r:s").typingUntil)
        }
    }

    @Test fun assistantUsesOnlyRoomActivity() {
        val agent = Assistant("lead").copy(agentStatus="running", runningTaskCount=1)
        assertEquals(AssistantMotion.IDLE, AssistantMotion.resolve(true, agent, false, false))
        assertEquals(AssistantMotion.WORKING, AssistantMotion.resolve(true, agent.copy(agentStatus="waiting_user"), true, false))
        assertEquals(AssistantMotion.STILL, AssistantMotion.resolve(true, agent, true, true))
        assertEquals(AssistantMotion.STILL, AssistantMotion.resolve(true, agent.copy(agentStatus="disabled"), true, false))
    }

    @Test fun assistantMotionSeparatesWorkingFromContinuousIdle() {
        val agent = Assistant("lead")
        val idle = AssistantMotion.resolve(true, agent, false, false)
        assertEquals(45000L, (0 until 84).sumOf { idle.step(it).second })
        val sequence = (0 until 84).map { idle.step(it).first }
        assertTrue(15 in sequence && 19 in sequence)
        assertTrue(sequence.all { it < 3 || it in 12..19 })
        assertEquals(5, idle.step(88).first)
        val work = AssistantMotion.resolve(true, agent, true, false)
        assertTrue((0 until 200).all { work.step(it).first in 6..11 })
        assertEquals(6, work.step(0).first)
        assertEquals(0, idle.step(0).first)
        assertEquals(idle, AssistantMotion.resolve(true, agent.copy(agentStatus="running"), false, false))
        assertEquals(idle, AssistantMotion.resolve(true, agent.copy(runningTaskCount=1), false, false))
        assertEquals(work, AssistantMotion.resolve(true, agent.copy(agentStatus="waiting_user"), true, false))
        assertEquals(AssistantMotion.STILL, AssistantMotion.resolve(false, agent, true, false))
        assertEquals(AssistantMotion.STILL, AssistantMotion.resolve(true, agent, true, true))
    }

    @Test fun assistantPosesRequireOptInAndLinkedIdentity() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=qa", "device")
        val linked = s.copy(dashboard = view)
        assertNull(api.assistantPoses(s, "lead"))
        enqueue("old")
        assertNull(api.assistantPoses(linked, "lead"))
        server.takeRequest().apply {
            assertEquals("/controller/dashboard/api/agentteams/avatars/agent/lead/?motion=poses-v2", path)
            assertEquals(view.cookie, getHeader("Cookie"))
            assertNull(getHeader("Authorization"))
        }
        server.enqueue(MockResponse().addHeader("x-agentteams-avatar-motion", "poses-v2").setBody("sheet"))
        assertEquals("sheet", api.assistantPoses(linked, "lead")?.decodeToString())
    }

    @Test fun unifiedAvatarGatewayDoesNotRequireDashboard() = runBlocking {
        val original = session()
        val s = original.copy(matrix = original.controller, dashboard = null)
        val library = AvatarLibrary(api, s)
        enqueue("""{"series":[{"id":"qa","label":"QA"}],"presets":[{"id":"local-qa","label":"QA","series":"qa"}]}""")
        library.refresh()
        enqueue("picture")
        library.image("local-qa")
        enqueue("", 204)
        library.save("alice", AvatarSelection.Preset("local-qa"))
        enqueue("agent")
        api.avatar(s, AvatarKey("agent", "lead"))
        enqueue("poses")
        api.assistantPoses(s, "lead")
        for (tail in listOf("presets?kind=human","presets/local-qa.png","human/alice","agent/lead","agent/lead?motion=poses-v2")) {
            server.takeRequest().apply {
                assertEquals("/controller/api/v1/avatars/$tail", path)
                assertEquals("Bearer test-token", getHeader("Authorization"))
                assertNull(getHeader("Cookie"))
            }
        }
    }

    @Test fun avatarLibraryFollowsDashboardCatalogAndSyncResult() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=qa", "device")
        val library = AvatarLibrary(api, s.copy(dashboard = view))
        enqueue("""{"series":[{"id":"qa","label":"QA"}],"presets":[{"id":"local-qa","label":"QA","series":"qa"}]}""")
        assertEquals("local-qa", library.refresh().presets.single().id)
        server.takeRequest().apply {
            assertEquals("/controller/dashboard/api/agentteams/avatars/presets/?kind=human", path)
            assertEquals(view.cookie, getHeader("Cookie"))
        }
        enqueue("picture")
        assertEquals("picture", library.image("local-qa").decodeToString())
        server.takeRequest().apply {
            assertEquals("/controller/dashboard/avatars/local/local-qa.png", path)
            assertNull(getHeader("Cookie"))
        }
        assertFailsWith<IllegalArgumentException> { library.image("../other") }
        enqueue("""{"matrixSynced":false}""")
        assertFalse(library.save("alice", AvatarSelection.Preset("local-qa")))
        server.takeRequest().apply {
            assertEquals("PUT", method)
            assertEquals("/controller/dashboard/api/agentteams/avatars/human/alice/", path)
            assertEquals(view.cookie, getHeader("Cookie"))
            assertNull(getHeader("Authorization"))
            assertEquals("""{"preset":"local-qa"}""", body.readUtf8())
        }
        enqueue("", 204)
        val linked = AvatarLibrary(api, s.copy(matrix = s.controller, dashboard = view))
        assertTrue(linked.save("alice", AvatarSelection.Photo(byteArrayOf(1,2), "image/png")))
        server.takeRequest().apply {
            assertEquals("image/png",getHeader("Content-Type"))
            assertEquals("Bearer test-token",getHeader("Authorization"))
            assertContentEquals(byteArrayOf(1,2),body.readByteArray())
        }
        assertFailsWith<IllegalArgumentException> { linked.save("alice", AvatarSelection.Photo(ByteArray(2097153), "image/png")) }
        assertEquals(4, server.requestCount)
    }

    @Test fun taskReviewUsesController() = runBlocking {
        val content = Json.parseToJsonElement("""{"org.agentteams.approval":{
            "version":1,"runtime":"task","reply_format":"task_review","status":"pending","task_id":"exec-1",
            "request_id":"task-review-v1:abc","context_id":"sub-1","tool_name":"Review"}}""").jsonObject
        val card = assertNotNull(Approval.parse(ChatMessage("\$card", "@leader:s", 1, "Review", content), "!r:s"))
        for (allow in listOf(true, false)) {
            enqueue("""{"status":"submitted"}""", 202)
            api.decideTask(session(), card, allow)
            val req = server.takeRequest()
            assertEquals("/controller/api/v1/tasks/exec-1/review-decision", req.path)
            assertEquals("POST", req.method)
            assertEquals("Bearer test-token", req.getHeader("Authorization"))
            val body = Json.parseToJsonElement(req.body.readUtf8()).jsonObject
            assertEquals(card.eventId, body.text("eventId"))
            assertEquals(card.requestId, body.text("requestId"))
            assertEquals(card.contextId, body.text("submissionId"))
            assertEquals(if (allow) "approved" else "rejected", body.text("decision"))
        }
    }

    @Test fun replayOriginalWithoutNetwork() = runBlocking {
        val folder = kotlin.io.path.createTempDirectory().toFile()
        try {
            val account = session()
            val url = "mxc://test/video"
            server.enqueue(MockResponse().setBody("media").addHeader("Content-Type", "video/mp4"))
            val first = ChatMediaCache(folder).attachment(api, account, url)
            val cache = ChatMediaCache(folder)
            val replay = withTimeout(3000) { cache.attachment(api, account, url) }
            assertContentEquals(first.bytes, replay.bytes)
            assertEquals("video/mp4", replay.mime)
            assertEquals(1, server.requestCount)
            enqueue("other")
            assertEquals("other", cache.attachment(api, session(), url).bytes.decodeToString())
            assertTrue(cache.clear(account.id))
            enqueue("partial", 206)
            assertFailsWith<java.io.IOException> { cache.attachment(api, account, url) }
            enqueue("new")
            assertEquals("new", cache.attachment(api, account, url).bytes.decodeToString())
        } finally { folder.deleteRecursively() }
    }

    private val server = MockWebServer().apply { start() }
    private val api = ApiClient()
    private fun session() = AccountSession(server.url("/matrix/").toString(), server.url("/controller/").toString(), "test-token", "@alice:s")
    private fun enqueue(body: String, code: Int = 200) { server.enqueue(MockResponse().setResponseCode(code).setBody(body).addHeader("Content-Type", "application/json")) }
    @Test fun speechClassificationSeparatesComposerFromNavigation() = runBlocking {
        val room = ChatRoom("!task", "演示")
        val brief = room.chineseSpeechContext(session().userId, "演示")
        assertEquals(null, room.copy(encrypted = true).chineseSpeechContext(session().userId, "演示"))
        for (conversation in listOf(null, "task", "assistant")) {
            val composer = conversation != null
            enqueue("""{"action":"supplement","correctedText":"第三页标题居中"}""")
            val result = api.resolveNavigation(session(), "第三夜标题居中", "chat", false, true, fromComposer = composer,
                context = brief, assistantChat = conversation == "assistant")
            assertEquals("第三页标题居中", result.correctedText)
            assertEquals("supplement", result.action)
            val post = server.takeRequest()
            assertEquals("/controller/api/v1/navigation/resolve", post.path)
            val body = Json.parseToJsonElement(post.body.readUtf8()).jsonObject
            assertEquals(if (composer) "composer" else "continuous", body["mode"]?.jsonPrimitive?.content)
            assertEquals(true, body["running"]?.jsonPrimitive?.boolean)
            assertEquals("第三夜标题居中", body["text"]?.jsonPrimitive?.content)
            assertEquals(if (composer) brief else null, body["context"])
            assertEquals(conversation, body["conversation"]?.jsonPrimitive?.content)
        }
    }

    @Test fun chatContextIsScopedAndHonorsReadOnly() = runBlocking {
        val ids = mapOf("room_id" to "!r+s:s", "agent_id" to "@agent:s")
        enqueue("""{"status":"ready","used_tokens":65,"window_tokens":100,"read_only":true}""")
        val usage = api.chatContext(session(), "!r+s:s", "@agent:s")
        assertEquals(ContextBand.Orange, usage.band)
        assertFalse(usage.canOptimize)
        val get = server.takeRequest()
        assertEquals("Bearer test-token", get.getHeader("Authorization"))
        assertTrue("no-store" in get.getHeader("Cache-Control").orEmpty())
        assertEquals("/controller/api/v1/chat/context", get.requestUrl!!.encodedPath)
        ids.forEach { (key, value) -> assertEquals(value, get.requestUrl!!.queryParameter(key)) }
        for (action in ContextAction.entries) {
            enqueue("""{"status":"queued"}""")
            val queued = api.chatContext(session(), "!r+s:s", "@agent:s", action)
            assertTrue(queued.pending && !queued.canOptimize && queued.fraction == null)
            val post = server.takeRequest()
            assertEquals("POST", post.method)
            assertEquals("/controller/api/v1/chat/context/" + action.path, post.path)
            assertEquals(ids, json.decodeFromString<Map<String, String>>(post.body.readUtf8()))
        }
        assertEquals(listOf("Green","Green","Yellow","Yellow","Orange","Orange","Red","Red"),
            listOf(0,49,50,64,65,79,80,120).map { ChatContextUsage("ready", it.toLong(), 100).band?.name })
        assertNull(ChatContextUsage("ready", 20, 0).fraction)
        assertEquals("优化上下文", ToolStep(buildJsonObject { put("tool_name", "context_compaction") }).action)
    }

    @Test fun chatContextShowsCompactCountsAndDistinguishesZeroFromMissing() {
        assertEquals("21.1K / 1.05M · 2%", ChatContextUsage("ready", 21_147, 1_048_576, true).summary)
        assertEquals("0 / 258.4K · 0%", ChatContextUsage("unavailable", 0, 258_400).summary)
        assertNull(ChatContextUsage("unavailable").summary)
        assertNull(ChatContextUsage("unavailable").band)
        assertEquals(listOf(ContextBand.Green, ContextBand.Green, ContextBand.Yellow, ContextBand.Orange, ContextBand.Red),
            listOf(0L, 49L, 50L, 65L, 80L).map { ChatContextUsage("ready", it, 100).band })
        assertEquals("1 / 1M · <0.1%", ChatContextUsage("ready", 1, 1_000_000).summary)
        assertEquals("120 / 100 · 120%", ChatContextUsage("ready", 120, 100).summary)
    }

    @Test fun sessionReceiptsUseMatrixV1AndStopIfThePageCursorRepeats() = runBlocking {
        enqueue("""{"chunk":[{"event_id":"r1","type":"com.agentteams.session_receipt","content":{"version":1,"status":"read",
            "m.relates_to":{"rel_type":"com.agentteams.session_receipt","event_id":"edit"}}}],"next_batch":"a+b"}""")
        enqueue("""{"chunk":[{"event_id":"other","type":"m.room.message"}],"next_batch":"a+b"}""")
        assertEquals(listOf("r1"), api.sessionReceipts(session(), "!r:s", "edit").map { it.event_id })
        val path = server.takeRequest().requestUrl!!
        assertEquals(listOf("matrix","_matrix","client","v1","rooms","!r:s","relations","edit","com.agentteams.session_receipt"), path.pathSegments)
        assertEquals("b", path.queryParameter("dir"))
        assertEquals("100", path.queryParameter("limit"))
        assertEquals("a+b", server.takeRequest().requestUrl!!.queryParameter("from"))
    }

    @Test fun groupControlUsesDedicatedEventTypeAndFlatMatrixPayload() = runBlocking {
        val run = ChatExecution("turn", "@agent:s", "running", group = true, media = true)
        val txn = "abbadabb-0000-4000-8000-000000000001"
        for (action in listOf("steer", "stop")) {
            enqueue("""{"event_id":"sent"}""")
            api.send(session(), "!r:s", "text", txn, "@agent:s", run.control(action, txn))
            val request = server.takeRequest()
            assertEquals(listOf("send", "com.agentteams.group_control", "agentteams_group_abbadabb000040008000000000000001"),
                request.requestUrl?.pathSegments?.takeLast(3))
            val body = json.parseToJsonElement(request.body.readUtf8()).jsonObject
            assertEquals(action, body.text("action"))
            assertEquals(1, body.getValue("version").jsonPrimitive.int)
            assertEquals("turn", body.getValue("targets").jsonArray.single().jsonObject.text("run_id"))
            assertEquals("@agent:s", body.getValue("targets").jsonArray.single().jsonObject.text("agent_id"))
            assertNull(body["com.agentteams.group_control"])
            assertNull(body["transaction_id"])
        }
        enqueue("""{"content_uri":"mxc://s/file"}""")
        enqueue("""{"event_id":"sent"}""")
        api.sendFile(session(), "!r:s", AttachmentDraft("file.png", FilePayload(byteArrayOf(1), "image/png")), txn, "@agent:s", "note", run.control("steer", txn))
        server.takeRequest()
        val media = server.takeRequest()
        assertEquals("com.agentteams.group_control", media.requestUrl?.pathSegments?.dropLast(1)?.last())
        val body = json.parseToJsonElement(media.body.readUtf8()).jsonObject
        assertEquals("note", body.text("body"))
        assertEquals("mxc://s/file", body.text("url"))
        assertEquals("m.image", body.text("msgtype"))
    }

    @Test fun textEditNeverUploadsAnUnrelatedAttachment() = runBlocking {
        val draft = AttachmentDraft("draft.txt", FilePayload(byteArrayOf(1), "text/plain"))
        val edit = buildJsonObject {
            putJsonObject("m.new_content") { put("msgtype", "m.text"); put("body", "edited") }
            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", "old") }
        }
        enqueue("""{"content_uri":"mxc://s/file"}""")
        enqueue("""{"event_id":"sent"}""")
        assertFailsWith<IllegalArgumentException> { api.sendFile(session(), "!r:s", draft, "edit", null, "* edited", edit) }
        assertEquals(0, server.requestCount)
    }

    @Test fun finishedRunDuringUploadDoesNotReceiveStaleControlOrImplicitNewMessage() = runBlocking {
        val s = session()
        val old = ChatExecution("turn", "@agent:s", "running", group = true, media = true)
        var current = old
        val txn = "abbadabb-0000-4000-8000-000000000001"
        val draft = AttachmentDraft("photo.png", FilePayload(byteArrayOf(1), "image/png"))
        enqueue("""{"content_uri":"mxc://s/photo"}""")
        enqueue("""{"event_id":"new"}""")
        assertFalse(api.sendFile(s, "!room:s", draft, txn, old.agentId, "note", old.control("steer", txn),
            canSend = { current == old }, onProgress = { if (it == 100) current = old.copy(status = "completed") }))
        assertEquals(1, server.requestCount)
        assertEquals("upload", server.takeRequest().requestUrl!!.pathSegments.last())
        assertTrue(api.sendFile(s, "!room:s", draft, "plain", old.agentId, "note"))
        val request = server.takeRequest()
        assertEquals("m.room.message", request.requestUrl!!.pathSegments.dropLast(1).last())
        val content = json.parseToJsonElement(request.body.readUtf8()).jsonObject
        assertEquals("mxc://s/photo", content.text("url"))
        assertNull(content["targets"])
        assertEquals(2, server.requestCount)
    }

    @Test fun reminderBindsRoomAndRevisionAndDoesNotOverwriteSummaryOnConflict() = runBlocking {
        val scope = mapOf("team" to "dev-team")
        val body = """{"owner":"leader","revision":"r1","roomId":"!r:s",
            "context":{"enabled":true,"everySeconds":10800,"summary":"keep","lastMessageId":"digest"}}"""
        enqueue(body)
        val view = api.reminder(session(), scope, "!r:s")
        assertEquals("digest", view.context.lastMessageId)
        assertEquals("/controller/api/v1/assistant/context?team=dev-team", server.takeRequest().path)
        enqueue("{}", 409)
        assertEquals(409, assertFailsWith<ApiException> { api.saveReminder(session(), scope, view, false, 30) }.status)
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("/controller/api/v1/assistant/context?team=dev-team", request.path)
        assertEquals(json.parseToJsonElement("""{"owner":"leader","revision":"r1","enabled":false,"everySeconds":30}"""),
            json.parseToJsonElement(request.body.readUtf8()))
        enqueue(body)
        assertFailsWith<IllegalArgumentException> { api.reminder(session(), scope, "!other:s") }
        assertFailsWith<IllegalArgumentException> { api.saveReminder(session(), scope, view, true, 29) }
        assertEquals(3, server.requestCount)
    }

    @Test fun roomSearchScopesAndPaginatesWithoutIncludingForeignOrRedactedResults() = runBlocking {
        enqueue("""{"search_categories":{"room_events":{"next_batch":"c+/&","results":[
            {"result":{"event_id":"one","sender":"@a:s","type":"m.room.message","room_id":"!r:s","content":{"body":"report"}}},
            {"result":{"event_id":"two","sender":"@a:s","type":"m.room.message","room_id":"!x:s","content":{"body":"other"}}},
            {"result":{"event_id":"red","sender":"@a:s","type":"m.room.message","room_id":"!r:s","unsigned":{"redacted_because":{}}}}
        ]}}}""")
        val page = assertNotNull(api.searchRoom(session(), "!r:s", "report", "a+/&"))
        assertEquals("c+/&", page.nextBatch)
        assertEquals("one", page.events.single().event_id)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/matrix/_matrix/client/v3/search", request.requestUrl?.encodedPath)
        assertEquals("a+/&", request.requestUrl?.queryParameter("next_batch"))
        val query = json.parseToJsonElement(request.body.readUtf8()).jsonObject["search_categories"]!!.jsonObject["room_events"]!!.jsonObject
        assertEquals("report", query.text("search_term"))
        assertEquals("!r:s", query["filter"]!!.jsonObject["rooms"]!!.jsonArray.single().jsonPrimitive.content)
        enqueue("""{"errcode":"M_SEARCH_DISABLED"}""", 400)
        assertNull(api.searchRoom(session(), "!r:s", "report"))
        enqueue("""{"errcode":"M_FORBIDDEN"}""", 403)
        assertEquals(403, assertFailsWith<ApiException> { api.searchRoom(session(), "!r:s", "report") }.status)
    }

    @Test fun roomEventRequiresExactIdAndScope() = runBlocking {
        enqueue("""{"type":"m.room.message","room_id":"!r:a","sender":"@a:a","event_id":"e+1"}""")
        assertEquals("e+1", api.roomEvent(session(), "!r:a", "e+1")?.event_id)
        val request = server.takeRequest()
        assertEquals(listOf("matrix", "_matrix", "client", "v3", "rooms", "!r:a", "event", "e+1"), request.requestUrl?.pathSegments)
        assertEquals("Bearer test-token", request.getHeader("Authorization"))
        enqueue("""{"type":"m.room.message","room_id":"!r:a","event_id":"other"}""")
        assertNull(api.roomEvent(session(), "!r:a", "e+1"))
        enqueue("""{"type":"m.room.message","room_id":"!other:a","event_id":"e+1"}""")
        assertNull(api.roomEvent(session(), "!r:a", "e+1"))
    }

    @Test fun workspacePreviewLimitDoesNotChangeOriginalAttachmentBytes() = runBlocking {
        val bytes = "A".repeat(1024 * 1024 + 1)
        val path = listOf("工作目录", "log.txt")
        val account = session()
        enqueue(bytes)
        val limit = assertFailsWith<PreviewLimit> { api.workspaceFile(account, "alice", path, preview = true) }
        val preview = server.takeRequest()
        assertEquals(bytes.length.toLong(), limit.size)
        enqueue(bytes)
        val out = java.io.ByteArrayOutputStream()
        limit.download(out)
        assertEquals(preview.requestUrl, server.takeRequest().requestUrl)
        assertEquals(bytes, out.toString("UTF-8"))
        enqueue(bytes)
        assertEquals(bytes, api.workspaceFile(account, "alice", path).bytes.decodeToString())
    }

    @Test fun distinguishTypeScriptFromTransportStreams() {
        val script = FilePayload("export const title = '你好';".encodeToByteArray(), "video/mp2t")
        assertFalse(script.previewAsVideo("src/index.TS"))
        assertTrue(script.copy(bytes = byteArrayOf(0x47, 0, 0x11)).previewAsVideo("clip.ts"))
        assertTrue(script.previewAsVideo("movie.mpeg"))
        assertTrue(script.copy(mime = "application/octet-stream").previewAsVideo("movie.mp4"))
    }

    @Test fun previewBudgetMatchesDashboardDocumentAndArtifactRules() {
        assertEquals(50L shl 20, previewBytes("report.PDF"))
        assertEquals(50L shl 20, previewBytes("report.pptx", workspace = true))
        assertEquals(64L shl 20, previewBytes("demo.MP4", workspace = true))
        assertTrue(isVideoFile("演示.mov"))
        assertFalse(isVideoFile("演示.mp4.txt"))
        for (ext in listOf("MP3", "wav", "flac", "m4a", "ogg", "aac")) {
            assertTrue(isAudioFile("mix.$ext"))
            assertEquals(64L shl 20, previewBytes("mix.$ext"))
            assertEquals(64L shl 20, previewBytes("mix.$ext", workspace = true))
        }
        assertFalse(isAudioFile("mix.mp3.txt"))
        assertEquals(1L shl 20, previewBytes("附件/a.md", workspace = true))
        assertEquals(5L shl 20, previewBytes("附件/a.HTML", workspace = true))
        assertEquals(5L shl 20, previewBytes("report.md"))
        assertEquals(64L shl 20, previewBytes("picture.png"))
    }

    @Test fun brokenExportIsNotAppendedToOrReportedAsComplete() = runBlocking {
        val payload = "bytes".repeat(8192)
        enqueue(payload)
        val limit = assertFailsWith<PreviewLimit> {
            api.transfer(ServerAddress(session().controller), listOf("file"), "token", file = true, maxBytes = 1024)
        }
        server.enqueue(MockResponse().setBody(payload).setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
        val out = java.io.ByteArrayOutputStream()
        assertFailsWith<java.io.IOException> { limit.download(out) }
        assertTrue(out.size() < payload.length)
        assertEquals(2, server.requestCount)
        enqueue(payload)
        out.reset()
        limit.download(out)
        assertEquals(payload, out.toString("UTF-8"))
    }

    @Test fun oversizedPreviewStreamsOriginalFromSameAuthenticatedUrl() = runBlocking {
        val body = "测试文件".repeat(6000)
        val address = ServerAddress(session().controller)
        server.enqueue(MockResponse().setChunkedBody(body, 1024))
        val limit = assertFailsWith<PreviewLimit> {
            api.transfer(address, listOf("files"), "token", file = true, maxBytes = 4096)
        }
        val first = server.takeRequest()
        enqueue(body)
        val output = java.io.ByteArrayOutputStream()
        limit.download(output)
        val second = server.takeRequest()
        assertEquals(first.requestUrl, second.requestUrl)
        assertEquals("Bearer token", second.getHeader("Authorization"))
        assertEquals(body, output.toString("UTF-8"))
        enqueue("forbidden", 403)
        output.reset()
        assertEquals(403, assertFailsWith<ApiException> { limit.download(output) }.status)
        assertEquals(0, output.size())
    }

    @Test fun teamReferenceUsesListingRootAndSteersWithoutReuploadingBytes() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=sample", "device")
        enqueue("""{"root":"teams/蓝/shared/","objects":[{"key":"docs/readme.md","size":9}]}""")
        val file = api.teamFiles(s, view, "blue", listOf("docs")).single()
        server.takeRequest()
        val ref = assertNotNull(file.reference)
        assertEquals("teams/蓝/shared/docs/readme.md", ref.key)
        assertEquals("blue", ref.workspace?.ownerName)
        val txn = "abbadabb-0000-4000-8000-000000000001"
        val run = ChatExecution("turn", "@agent:s", "running", group = true, media = false)
        enqueue("""{"event_id":"sent"}""")
        val fields = run.control("steer", txn).withReferences(listOf(ref))
        api.send(s, "!r:s", referenceBody("查阅", listOf(ref)), txn, run.agentId, fields)
        val request = server.takeRequest()
        assertEquals("com.agentteams.group_control", request.requestUrl!!.pathSegments.dropLast(1).last())
        val content = json.parseToJsonElement(request.body.readUtf8()).jsonObject
        assertEquals("m.text", content.text("msgtype"))
        assertEquals("steer", content.text("action"))
        assertEquals(ref, content.fileReferences().single())
        assertContains(content.text("body")!!, ref.key)
        assertNull(content["url"])
    }

    @Test fun dashboardCookieOnlyForMatchingAccountAndScopedFiles() = runBlocking {
        server.enqueue(MockResponse().addHeader("Set-Cookie", "at_dash_sess=sample; HttpOnly; Path=/")
            .setBody("""{"success":true,"matrix":{"userId":"@alice:s","accessToken":"dashboard-device"}}"""))
        val view = api.dashboardLogin(session(), "secret")
        assertEquals("/controller/dashboard/api/auth/login/", server.takeRequest().path)
        enqueue("""{"objects":[{"key":"docs/readme.md","size":9},{"key":"other/test"}]}""")
        assertEquals("readme.md", api.teamFiles(session(), view, "blue", listOf("docs")).single().name)
        val request = server.takeRequest()
        assertEquals("at_dash_sess=sample", request.getHeader("Cookie"))
        assertNull(request.getHeader("Authorization"))
        assertEquals("docs/", request.requestUrl?.queryParameter("prefix"))
        assertEquals("blue", request.requestUrl?.queryParameter("team"))
        assertFailsWith<IllegalArgumentException> { api.teamFiles(session(), view, "blue", listOf("..")) }
        Unit
    }

    @Test fun teamRefreshKeepsDisplayOrderAndMatchingLeaderForDuplicateTitles() = runBlocking {
        val teams = listOf(
            """{"name":"alpha","teamName":"Studio","leaderName":"panda"}""",
            """{"name":"bravo","teamName":"Studio","leaderName":"otter"}""",
            """{"name":"charlie","teamName":"Design","leaderName":"fox"}""",
        )
        for (rows in listOf(teams, teams.reversed())) {
            enqueue("""{"teams":[${rows.joinToString(",")}]}""")
            assertEquals(listOf("charlie/fox", "alpha/panda", "bravo/otter"),
                api.teams(session()).map { "${it.name}/${it.leaderName}" })
        }
    }

    @Test fun teamListingOmitsOnlyEmptyStorageMarkers() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=sample", "device")
        enqueue("""{"objects":[{"key":".agentteams-keep","size":0},{"key":".keep","size":0},
            {"key":"empty.txt","size":0},{"key":".keep/","isPrefix":true,"size":0},
            {"key":".agentteams-keep","size":8},{"key":".keep"}]}""")
        assertEquals(listOf(WorkspaceFile("empty.txt", size = 0), WorkspaceFile(".keep", "directory", 0),
            WorkspaceFile(".agentteams-keep", size = 8), WorkspaceFile(".keep")),
            api.teamFiles(s, view, "blue", emptyList()))
    }

    @Test fun onlyTeamCookieExpiryRequiresStorageReauthentication() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=expired", "old-device")
        enqueue("{}", 401)
        assertFailsWith<StorageLoginRequired> { api.teamFiles(s, view, "blue", emptyList()) }
        enqueue("{}", 401)
        assertFailsWith<StorageLoginRequired> { api.teamFile(s, view, "blue", listOf("qa.md")) }
        enqueue("{}", 403)
        assertEquals(403, assertFailsWith<ApiException> { api.teamFiles(s, view, "blue", emptyList()) }.status)
        enqueue("{}", 401)
        assertEquals(401, assertFailsWith<ApiException> { api.workspaceFiles(s, "alice", emptyList()) }.status)
    }

    @Test fun ownAvatarUsesMatrixWithoutDashboard() = runBlocking {
        val s = session()
        enqueue("""{"avatar_url":"mxc://s/portrait"}""")
        val key = AvatarKey("human", "alice", api.profileAvatar(s))
        val profile = server.takeRequest()
        assertEquals(listOf("profile", s.userId, "avatar_url"), profile.requestUrl!!.pathSegments.takeLast(3))
        assertEquals("Bearer test-token", profile.getHeader("Authorization"))
        enqueue("image")
        assertEquals("image", api.avatar(s, key).decodeToString())
        val image = server.takeRequest()
        assertEquals("/matrix/_matrix/client/v1/media/download/s/portrait", image.path)
        assertNull(image.getHeader("Cookie"))
        assertEquals("Bearer test-token", image.getHeader("Authorization"))
    }

    @Test fun avatarUsesDashboardIdentityAndPublicPresetFallback() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=test", "device")
        enqueue("image")
        api.avatar(s.copy(dashboard = view), AvatarKey("human", "alice"))
        val request = server.takeRequest()
        assertEquals("/controller/dashboard/api/agentteams/avatars/human/alice/", request.path)
        assertEquals("at_dash_sess=test", request.getHeader("Cookie"))
        enqueue("icon")
        api.avatar(s, AvatarKey("agent", "default"))
        val fallback = server.takeRequest()
        assertEquals("/controller/dashboard/avatars/agentteams.png", fallback.path)
        assertNull(fallback.getHeader("Cookie"))
        assertNull(fallback.getHeader("Authorization"))
    }

    @Test fun privateAvatarExpiryOffersReconnectWithoutSendingCookieToPresets() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=expired", "device")
        val key = AvatarKey("human", "alice")
        for (status in listOf(401, 403, 503)) {
            enqueue("{}", status)
            enqueue("public")
            var expired = false
            val image = api.avatar(s.copy(dashboard = view), key) { expired = true }
            assertEquals("public", image.decodeToString())
            assertEquals(status == 401, expired)
            assertEquals(view.cookie, server.takeRequest().getHeader("Cookie"))
            val preset = server.takeRequest()
            assertEquals("/controller/dashboard/avatars/${key.preset()}.png", preset.path)
            assertNull(preset.getHeader("Cookie"))
            assertNull(preset.getHeader("Authorization"))
        }
    }

    @Test fun roomDeletionRequiresAnExplicitReceiptAndReportsMembersLeftBehind() = runBlocking {
        val eligible = """{"is_task_room":true,"archived":true,"can_delete":true}"""
        for (response in listOf("{}", """{"deleted":false}""", """{"deleted":"true"}""")) {
            enqueue(eligible)
            enqueue(response)
            assertFailsWith<IllegalStateException> { api.deleteArchived(session(), "!room:s") }
        }
        enqueue(eligible)
        enqueue("""{"deleted":true,"failed_to_kick_users":["@elena:s","@li:s"]}""")
        assertEquals(2, api.deleteArchived(session(), "!room:s"))
        enqueue(eligible)
        enqueue("""{"deleted":true,"failed_to_kick_users":[]}""")
        assertEquals(0, api.deleteArchived(session(), "!room:s"))
    }

    @Test fun archiveListAndRoomPermissionsFollowAnotherDevicesChanges() = runBlocking {
        val room = "!room:s"
        for (archived in listOf(false, true, false)) {
            val rows = if (archived) """{"room_id":"!room:s","can_archive":true}""" else ""
            enqueue("""{"rooms":[$rows]}""")
            enqueue("""{"is_task_room":true,"archived":$archived,"can_archive":true}""")
            assertEquals(archived, api.archivedRooms(session()).any { it.room_id == room })
            assertEquals(ArchiveStatus(archived, is_task_room = true, can_archive = true), api.archiveStatus(session(), room))
            assertEquals("/controller/api/v1/task-rooms/archived", server.takeRequest().path)
            assertEquals("/controller/api/v1/task-rooms/!room:s/archive", server.takeRequest().path)
        }
    }

    @Test fun restoringARoomRequiresFreshConfirmationFromTheController() = runBlocking {
        enqueue("{}")
        enqueue("""{"is_task_room":true,"archived":true}""")
        assertFailsWith<IllegalStateException> { api.setArchived(session(), "!room:s", false) }
        assertEquals("/controller/api/v1/task-rooms/!room:s/unarchive", server.takeRequest().path)
        assertEquals("GET", server.takeRequest().method)
        enqueue("{}")
        enqueue("""{"is_task_room":true}""")
        assertFailsWith<IllegalStateException> { api.setArchived(session(), "!room:s", false) }
        enqueue("{}")
        enqueue("""{"is_task_room":true,"archived":false}""")
        api.setArchived(session(), "!room:s", false)
        assertEquals(6, server.requestCount)
    }

    @Test fun deletionRequiresFreshRoomRightsAndArchivedState() = runBlocking {
        val s = session()
        for (state in listOf("""{"is_task_room":true,"archived":true}""",
            """{"is_task_room":true,"can_delete":true}""", """{"archived":true,"can_delete":true}""")) {
            enqueue(state)
            assertFailsWith<IllegalStateException> { api.deleteArchived(s, "!room:s") }
            assertEquals("GET", server.takeRequest().method)
        }
        enqueue("""{"is_task_room":true,"archived":true,"can_delete":true}""")
        enqueue("{}", 409)
        assertEquals(409, assertFailsWith<ApiException> { api.deleteArchived(s, "!room:s") }.status)
        assertEquals("/controller/api/v1/task-rooms/!room:s/archive", server.takeRequest().path)
        val deletion = server.takeRequest()
        assertEquals("POST", deletion.method)
        assertEquals("/controller/api/v1/task-rooms/!room:s/delete", deletion.path)
        assertEquals("{}", deletion.body.readUtf8())
    }

    @Test fun archivedHistoryStartsWithoutCursorAndContinuesBackward() = runBlocking {
        enqueue("""{"chunk":[],"end":"cursor"}""")
        val result = api.messages(session(), "!room:s", null)
        assertEquals("cursor", result.end)
        val url = server.takeRequest().requestUrl!!
        assertNull(url.queryParameter("from"))
        assertEquals("b", url.queryParameter("dir"))
        assertEquals("50", url.queryParameter("limit"))
        enqueue("""{"chunk":[]}""")
        api.messages(session(), "!room:s", result.end, limit = 100)
        val next = server.takeRequest().requestUrl!!
        assertEquals("100", next.queryParameter("limit"))
        assertEquals("cursor", next.queryParameter("from"))
    }

    @After fun close() { server.shutdown() }

    @Test fun loginCarriesHumanTokenToControllerAndDoesNotStorePassword() = runBlocking {
        enqueue("""{"access_token":"test-token","user_id":"@alice:s"}""")
        enqueue("""{"name":"alice","permissionLevel":2}""")
        val s = session()
        val loggedIn = api.login(s.matrix, s.controller, " alice ", " secret ")
        val login = server.takeRequest()
        assertEquals("/matrix/_matrix/client/v3/login", login.path)
        assertNull(login.getHeader("Authorization"))
        val content = json.parseToJsonElement(login.body.readUtf8()) as JsonObject
        assertEquals(" secret ", content.text("password"))
        assertEquals("alice", content.obj("identifier")?.text("user"))
        val me = server.takeRequest()
        assertEquals("/controller/api/v1/me", me.path)
        assertEquals("Bearer test-token", me.getHeader("Authorization"))
        assertFalse(json.encodeToString(loggedIn).contains("secret"))
    }

    @Test fun throttledLoginDoesNotBlameTheAddressOrResubmitCredentials() = runBlocking {
        enqueue("""{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":4100,"error":"private detail"}""", 429)
        val s = session()
        val error = assertFailsWith<LoginFailure> { api.login(s.matrix, s.controller, "alice", "secret") }
        assertEquals(LoginField.RATE_LIMIT, error.field)
        assertEquals(4100L, assertIs<ApiException>(error.cause).retryAfterMs)
        assertEquals("Matrix 请求过于频繁，请在 5 秒后重试", error.message)
        assertEquals(1, server.requestCount)
    }

    @Test fun syncUnderstandsMatrixAndHttpThrottleDelays() = runBlocking {
        fun reply(status: Int, body: String, header: String) {
            server.enqueue(MockResponse().setResponseCode(status).setBody(body).addHeader("Retry-After", header))
        }
        reply(400, """{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":"8000"}""", "4")
        reply(429, "{}", "7")
        reply(429, """{"retry_after_ms":600000}""", "1")
        reply(429, """{"retry_after_ms":-1}""", "invalid")
        for (seconds in listOf(8, 7, 300, 30)) {
            val failure = assertFailsWith<ApiException> { api.sync(session(), "since") }
            assertEquals(seconds * 1000L, failure.retryAfterMs)
            assertEquals("请求过于频繁，请在 ${seconds} 秒后重试", failure.message)
        }
        assertEquals(4, server.requestCount)
    }

    @Test fun signInLocatesBadCredentialsAndInvalidServiceResponse() = runBlocking {
        val s = session()
        enqueue("""{"errcode":"M_FORBIDDEN","error":"invalid credentials"}""", 403)
        val denied = assertFailsWith<LoginFailure> { api.login(s.matrix, s.controller, "alice", "secret") }
        assertEquals(LoginField.CREDENTIALS, denied.field)
        assertFalse(denied.message.orEmpty().contains("secret"))
        enqueue("<html></html>")
        val bad = assertFailsWith<LoginFailure> { api.login(s.matrix, s.controller, "alice", "secret") }
        assertEquals(LoginField.MATRIX, bad.field)
        assertEquals(2, server.requestCount)
    }

    @Test fun failedControllerAuthorizationRevokesNewToken() = runBlocking {
        enqueue("""{"access_token":"test-token","user_id":"@alice:s"}""")
        enqueue("""{"error":"Human not registered"}""", 403)
        enqueue("{}")
        val s = session()
        val error = assertFailsWith<LoginFailure> { api.login(s.matrix, s.controller, "alice", "password") }
        assertEquals(LoginField.CONTROLLER, error.field)
        assertEquals(403, assertIs<ApiException>(error.cause).status)
        server.takeRequest(); server.takeRequest()
        assertEquals("/matrix/_matrix/client/v3/logout", server.takeRequest().path)
    }

    @Test fun messageRetryKeepsTransactionAndMention() = runBlocking {
        enqueue("""{"event_id":"message"}""")
        assertEquals("message", api.send(session(), "!r/a:s", "@worker 继续", "same-transaction", "@worker:s"))
        val request = server.takeRequest()
        assertEquals("PUT", request.method)
        assertEquals("/matrix/_matrix/client/v3/rooms/!r%2Fa:s/send/m.room.message/same-transaction", request.path)
        assertEquals("Bearer test-token", request.getHeader("Authorization"))
        val content = json.parseToJsonElement(request.body.readUtf8()) as JsonObject
        assertEquals("@worker 继续", content.text("body"))
        assertEquals("@worker:s", content.obj("m.mentions")?.get("user_ids")?.jsonArray?.single()?.jsonPrimitive?.content)
    }

    @Test fun queuedReplyAndThreadKeepOriginalMatrixTargetsWithoutSteering() = runBlocking {
        for ((reply, thread) in listOf("quote" to null, null to "parent", "child" to "parent")) {
            enqueue("""{"event_id":"posted"}""")
            val fields = messageRelations(reply, thread)
            api.send(session(), "!r:s", "@bot next", "txn", "@bot:s", fields)
            val request = server.takeRequest()
            assertTrue(request.path!!.endsWith("/send/m.room.message/txn"))
            val body = json.parseToJsonElement(request.body.readUtf8()).jsonObject
            val relation = requireNotNull(body.obj("m.relates_to"))
            assertEquals(reply ?: thread, relation.obj("m.in_reply_to")?.text("event_id"))
            assertEquals(thread, relation.text("event_id"))
            assertEquals(thread?.let { "m.thread" }, relation.text("rel_type"))
            assertEquals("@bot:s", body.obj("m.mentions")?.get("user_ids")?.jsonArray?.single()?.jsonPrimitive?.content)
            assertFalse("com.agentteams.control" in body || GROUP_CONTROL_EVENT in body)
        }
        assertTrue(messageRelations(null, null).isEmpty())
    }

    @Test fun workflowNeverMergesSameIdsFromDifferentTeams() = runBlocking {
        val red = Project("same", "项目", "active", "red")
        val blue = red.copy(team_id = "blue")
        fun response(room: String, team: String = "", project: String = "same") =
            """{"project_id":"$project","title":"项目","status":"active","team_id":"$team",
                "nodes":[{"id":"t","name":"报告","status":"pending"}],
                "tasks_detail":[{"task_id":"t","room_id":"!$room:s","status":"assigned"}]}"""
        enqueue(response("a"))
        enqueue(response("b", "blue"))
        val rows = listOf(red, blue).flatMap { api.workflow(session(), it).boardTasks }
        assertEquals(mapOf("red/same/t" to "!a:s", "blue/same/t" to "!b:s"), rows.associate { it.id to it.executionRoomId })
        assertEquals(listOf(TaskStage.ASSIGNED, TaskStage.ASSIGNED), rows.map { it.stage })
        for (team in listOf("red", "blue")) {
            assertEquals(team, server.takeRequest().requestUrl!!.queryParameter("team"))
        }
        for (bad in listOf(response("a", "red"), response("b", "blue", "other"))) {
            enqueue(bad)
            assertFailsWith<java.io.IOException> { api.workflow(session(), blue) }
        }
    }

    @Test fun workflowCarriesTeamAndRawTaskDetails() = runBlocking {
        enqueue("""{"project_id":"same","title":"项目","status":"active","nodes":[],"tasks_detail":[]}""")
        api.workflow(session(), Project("same", "项目", "active", "team/a"))
        val url = server.takeRequest().requestUrl!!
        assertEquals("team/a", url.queryParameter("team"))
        assertEquals("true", url.queryParameter("includeTasks"))
    }

    @Test fun networkSwitchDiscardsOldConnectionAndPreservesCursor() = runBlocking {
        enqueue("""{"next_batch":"cursor"}""")
        val cursor = api.sync(session(), null).next_batch
        assertEquals(0, server.takeRequest().sequenceNumber)
        api.networkChanged()
        enqueue("""{"next_batch":"recovered"}""")
        assertEquals("recovered", api.sync(session(), cursor, catchUp = true).next_batch)
        val request = server.takeRequest()
        assertEquals(0, request.sequenceNumber)
        assertEquals("cursor", request.requestUrl?.queryParameter("since"))
        assertEquals("0", request.requestUrl?.queryParameter("timeout"))
    }

    @Test fun reconnectUsesCursorWithoutWaitingForNewMessages() = runBlocking {
        enqueue("""{"next_batch":"newer"}""")
        assertEquals("newer", api.sync(session(), "previous", catchUp = true).next_batch)
        val url = server.takeRequest().requestUrl!!
        assertEquals("previous", url.queryParameter("since"))
        assertEquals("0", url.queryParameter("timeout"))
    }

    @Test fun syncEncodesCursorWithoutLeakingToken() = runBlocking {
        enqueue("""{"next_batch":"next"}""")
        assertEquals("next", api.sync(session(), "a+b&/").next_batch)
        val request = server.takeRequest()
        assertFalse(request.path!!.contains("test-token"))
        assertEquals("a+b&/", request.requestUrl?.queryParameter("since"))
        assertEquals("30000", request.requestUrl?.queryParameter("timeout"))
    }

    @Test fun taskDeliveriesExcludeInputEvenWhenItSharesTheOutputName() = runBlocking {
        enqueue("""{"files":[{"name":"sample.wav","artifactId":"source","kind":"input"},
            {"name":"sample.wav","artifactId":"mix","kind":"output","version":"v2"},
            {"name":"legacy.wav","artifactId":"legacy"}]}""")
        val task = BoardTask("blue//qa", "qa", "", "blue", "验证", "", "completed", "qa", null, null)
        val entries = api.taskFiles(session(), task)
        assertEquals(listOf("mix", "legacy"), entries.map { it.artifactId })
        assertEquals("v2", entries.first().version)
        assertTrue(entries.all(TaskWorkbench.MUSIC::accepts))
    }

    @Test fun taskFileUsesOriginalNestedPathAndVersionEvenWhenNamesMatch() = runBlocking {
        enqueue("""{"files":[{"name":"evidence/A/result.md","artifactId":"first","version":"v1","size":180},
            {"name":"evidence/B/result.md","artifactId":"second","version":"v2","size":0}]}""")
        server.enqueue(MockResponse().setBody("").addHeader("Content-Type", "text/markdown"))
        val task = BoardTask("blue//qa", "qa", "", "blue", "验证", "", "completed", "qa", null, null)
        val entries = api.taskFiles(session(), task)
        assertEquals(listOf("result.md", "result.md"), entries.map { it.displayName })
        assertEquals("evidence/B", entries.last().directory)
        assertEquals(0, api.taskFile(session(), task, entries.last()).bytes.size)
        assertEquals("/controller/api/v1/tasks/qa/files?team=blue", server.takeRequest().path)
        val request = server.takeRequest().requestUrl!!
        assertEquals("evidence/B/result.md", request.queryParameter("name"))
        assertEquals("second", request.queryParameter("artifactId"))
        assertEquals("v2", request.queryParameter("version"))
        assertEquals("blue", request.queryParameter("team"))
    }

    @Test fun legacyTextUsesServerSensitivityBeforeFullDownloadAndRespectsConflicts() = runBlocking {
        val task = BoardTask("blue//qa", "qa", "", "blue", "验证", "", "completed", "qa", null, null)
        val file = TaskFile("result.md", version = "v1")
        assertTrue(api.taskFileSensitive(session(), task, file.copy(sensitive = true)))
        assertFalse(api.taskFileSensitive(session(), task, file.copy(name = "image.png")))
        assertEquals(0, server.requestCount)
        enqueue("""{"name":"result.md","version":"v1","text":"example","sensitive":true}""")
        assertTrue(api.taskFileSensitive(session(), task, file))
        val url = server.takeRequest().requestUrl!!
        assertEquals("text", url.queryParameter("view"))
        assertEquals("blue", url.queryParameter("team"))
        assertEquals("result.md", url.queryParameter("name"))
        assertEquals("v1", url.queryParameter("version"))
        enqueue("""{"text":"sample"}""")
        assertFalse(api.taskFileSensitive(session(), task, file))
        enqueue("{}", 409)
        assertEquals(409, assertFailsWith<ApiException> { api.taskFileSensitive(session(), task, file) }.status)
        assertEquals(3, server.requestCount)
    }

    @Test fun taskDownloadHonorsDeclaredSizeWhenStreaming() = runBlocking {
        val task = BoardTask("blue//qa", "qa", "", "blue", "验证", "", "completed", "qa", null, null)
        val file = TaskFile("big.bin", size = 2)
        enqueue("abc")
        val output = java.io.ByteArrayOutputStream()
        assertFailsWith<java.io.IOException> { api.taskFile(session(), task, file, output) }
        assertEquals(0, output.size())
        enqueue("abc")
        api.taskFile(session(), task, file.copy(size = 3), output)
        assertEquals("abc", output.toString())
    }

    @Test fun confirmedDownloadKeepsScopeAndNeverFallsBackToAnotherVersion() = runBlocking {
        enqueue("""{"files":[{"name":"dir/token.md","artifactId":"abc","version":"v1","sensitive":true}]}""")
        val task = BoardTask("blue//qa", "qa", "", "blue", "验证", "", "completed", "qa", null, null)
        val file = api.taskFiles(session(), task).single()
        assertTrue(file.sensitive)
        server.takeRequest()
        val output = java.io.ByteArrayOutputStream()
        enqueue("sample")
        api.taskFile(session(), task, file, output)
        assertEquals("sample", output.toString())
        val url = server.takeRequest().requestUrl!!
        assertEquals("blue", url.queryParameter("team"))
        assertEquals("dir/token.md", url.queryParameter("name"))
        assertEquals("abc", url.queryParameter("artifactId"))
        assertEquals("v1", url.queryParameter("version"))
        server.enqueue(MockResponse().setResponseCode(409))
        output.reset()
        assertEquals(409, assertFailsWith<ApiException> { api.taskFile(session(), task, file, output) }.status)
        assertEquals(0, output.size())
        assertEquals(3, server.requestCount)
    }

    @Test fun projectTraceIncludesRelatedTasksButExecutionUsesMainTrace() = runBlocking {
        val task = BoardTask("blue/p/step", "step", "p", "blue", "验证", "项目", "completed", "a", null, null)
        enqueue("""{"traces":[],"gaps":["no_trace_for_task:step"],"retrieval_complete":true}""")
        assertEquals("no_trace_for_task:step", api.taskTraces(session(), task).gaps.single())
        assertEquals("/controller/api/v1/projects/p/tasks/step/traces?team=blue&includeRelated=true", server.takeRequest().path)
        enqueue("""{"traces":[],"retrieval_complete":true}""")
        api.taskTraces(session(), task.copy(kind = "execution", mainTaskId = "root"))
        assertEquals("/controller/api/v1/tasks/root/traces?team=blue", server.takeRequest().path)
    }

    @Test fun taskActionsAndTraceUseTheSameTeamScope() = runBlocking {
        enqueue("""{"projection":"applied"}""")
        enqueue("""{"traces":[{"trace":{"id":"trace"},"observations":[]}],"retrieval_complete":true}""")
        val task = BoardTask("blue//same", "same", "", "blue", "独立任务", "独立任务", "in_progress", "leader", null, null, kind = "main")
        assertEquals("applied", api.cancelTask(session(), task, "不再执行"))
        assertEquals("trace", api.taskTraces(session(), task).traces.single().trace.text("id"))
        val action = server.takeRequest()
        assertEquals("/controller/api/v1/tasks/same/cancel?team=blue", action.path)
        assertEquals("POST", action.method)
        assertEquals("Bearer test-token", action.getHeader("Authorization"))
        assertEquals("不再执行", (json.parseToJsonElement(action.body.readUtf8()) as JsonObject).text("reason"))
        assertEquals("/controller/api/v1/tasks/same/traces?team=blue", server.takeRequest().path)
    }

    @Test fun persistValidatesScopeAndStopsWithoutCancellation() = runBlocking {
        val task = BoardTask("blue//same", "same", "", "blue", "任务", "", "in_progress", "leader", null, null, kind = "main")
        enqueue("""{"task":{"id":"same","team":"blue","persist":{"mode":"follow_up","state":"pending","generation":"g"}}}""")
        assertEquals("g", api.setPersist(session(), task, "follow_up")?.generation)
        val action = server.takeRequest()
        assertEquals("/controller/api/v1/tasks/same/persist?team=blue", action.path)
        assertEquals("POST", action.method)
        enqueue("""{"task":{"id":"same","team":"other"}}""")
        assertFailsWith<IllegalStateException> { api.setPersist(session(), task, "off") }
        enqueue("""{"task":{"id":"same","team":"blue"}}""")
        assertNull(api.setPersist(session(), task, "off"))
    }

    @Test fun savingPreviewUploadsOriginalWithoutSecondMediaRequest() = runBlocking {
        val file = FilePayload(byteArrayOf(0, 10, -1), "image/png")
        val message = ChatMessage("event", "@worker:s", 0, "配文", buildJsonObject {
            put("msgtype", "m.image"); put("url", "mxc://example.com/media-id"); put("filename", "头像.png")
        })
        enqueue("""{"path":"files/聊天附件/b8e1f80bd70ae078-头像.png","size":3}""")
        val path = api.saveAttachment(session(), "alice", message, file)
        val save = server.takeRequest()
        assertEquals("PUT", save.method)
        assertTrue(path.last().endsWith("-头像.png"))
        assertEquals("image/png", save.getHeader("Content-Type"))
        assertContentEquals(file.bytes, save.body.readByteArray())
        assertEquals(1, server.requestCount)
    }

    @Test fun personalCopyRequiresMatchingPathAndByteCount() = runBlocking {
        val file = FilePayload("hi".encodeToByteArray(), "text/plain")
        val message = ChatMessage("event", "@worker:s", 0, "a.txt", buildJsonObject {
            put("msgtype", "m.file"); put("url", "mxc://example.com/media-id")
        })
        for (receipt in listOf("{}", """{"path":"files/other/a.txt","size":2}""",
            """{"path":"files/聊天附件/b8e1f80bd70ae078-a.txt","size":1}""")) {
            enqueue(receipt)
            assertFailsWith<java.io.IOException> { api.saveAttachment(session(), "alice", message, file) }
        }
    }

    @Test fun inlineImageLimitStillAllowsOpeningTheOriginal() = runBlocking {
        val url = "mxc://example.com/picture"
        val bytes = ByteArray(4 * 1024 * 1024 + 1) { 42 }
        repeat(2) { server.enqueue(MockResponse().setBody(okio.Buffer().write(bytes)).setHeader("Content-Type", "image/png")) }
        assertFailsWith<PreviewLimit> { api.attachment(session(), url, thumbnail = true) }
        assertContentEquals(bytes, api.attachment(session(), url).bytes)
        repeat(2) {
            val request = server.takeRequest()
            assertEquals("/matrix/_matrix/client/v1/media/download/example.com/picture", request.path)
            assertEquals("Bearer test-token", request.getHeader("Authorization"))
        }
    }

    @Test fun attachmentCanRoundTripThroughPersonalWorkspace() = runBlocking {
        val file = "报告".encodeToByteArray()
        server.enqueue(MockResponse().setBody("报告").addHeader("Content-Type", "text/plain"))
        enqueue("""{"path":"files/聊天附件/b8e1f80bd70ae078-报告.txt","size":6}""")
        val message = ChatMessage("event", "@worker:s", 0, "报告.txt", buildJsonObject {
            put("msgtype", "m.file"); put("url", "mxc://example.com/media-id")
        })
        val savedPath = api.saveAttachment(session(), "alice", message)
        val media = server.takeRequest()
        assertEquals("/matrix/_matrix/client/v1/media/download/example.com/media-id", media.path)
        assertEquals("Bearer test-token", media.getHeader("Authorization"))
        val save = server.takeRequest()
        assertEquals("PUT", save.method)
        assertTrue(save.requestUrl!!.pathSegments.last().endsWith("-报告.txt"))
        assertEquals(save.requestUrl!!.pathSegments.takeLast(2), savedPath)
        assertEquals(listOf("alice", "files", "聊天附件"), save.requestUrl!!.pathSegments.dropLast(1).takeLast(3))
        assertContentEquals(file, save.body.readByteArray())

        enqueue("""{"content_uri":"mxc://example.com/uploaded"}""")
        enqueue("""{"event_id":"sent"}""")
        api.sendFile(session(), "!r:s", AttachmentDraft("报告.txt", FilePayload(file, "text/plain")), "send-report", null)
        val upload = server.takeRequest()
        assertEquals("/matrix/_matrix/media/v3/upload", upload.requestUrl!!.encodedPath)
        assertEquals("报告.txt", upload.requestUrl!!.queryParameter("filename"))
        assertContentEquals(file, upload.body.readByteArray())
        val send = server.takeRequest()
        assertTrue(send.path!!.endsWith("/send/m.room.message/send-report"))
        val content = json.parseToJsonElement(send.body.readUtf8()) as JsonObject
        assertEquals("m.file", content.text("msgtype"))
        assertEquals("mxc://example.com/uploaded", content.text("url"))
    }

    @Test fun teamSaveReopensOnlyTheReturnedAttachmentKey() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=test", "device")
        val file = AttachmentDraftFile("pic.png", FilePayload(byteArrayOf(1, 2), "image/png"))
        enqueue("""{"key":"聊天附件/uuid-pic.png"}""")
        val path = api.saveTeamFile(s, view, "team", file)
        assertEquals(listOf("聊天附件", "uuid-pic.png"), path)
        assertEquals("聊天附件/", server.takeRequest().requestUrl?.queryParameter("prefix"))
        enqueue("ok")
        api.teamFile(s, view, "team", path)
        assertEquals("聊天附件/uuid-pic.png", server.takeRequest().requestUrl?.queryParameter("key"))
        for (invalid in listOf("聊天附件/../other", "elsewhere/pic.png", "聊天附件/")) {
            enqueue("""{"key":"$invalid"}""")
            assertFailsWith<java.io.IOException> { api.saveTeamFile(s, view, "team", file) }
        }
    }

    @Test fun failedMessageReusesUploadAndTransactionOnlyInItsRoomAndAccount() = runBlocking {
        val draft = AttachmentDraft("a.png", FilePayload(byteArrayOf(4, 7), "image/png"))
        val s = session()
        enqueue("""{"content_uri":"mxc://s/once"}""")
        enqueue("{}", 503)
        assertEquals(503, assertFailsWith<ApiException> { api.sendFile(s, "!a:s", draft, "same", null, "note") }.status)
        enqueue("""{"event_id":"ok"}""")
        api.sendFile(s, "!a:s", draft, "same", null, "note")
        assertEquals("POST", server.takeRequest().method)
        val failed = server.takeRequest()
        val retried = server.takeRequest()
        assertEquals("PUT", retried.method)
        assertEquals(failed.path, retried.path)
        assertEquals(failed.body.readUtf8(), retried.body.readUtf8())
        for (current in listOf(s, session())) {
            enqueue("""{"content_uri":"mxc://s/other"}""")
            enqueue("""{"event_id":"sent"}""")
            api.sendFile(current, "!b:s", draft, "next", null)
            assertEquals("POST", server.takeRequest().method)
            assertEquals("PUT", server.takeRequest().method)
        }
    }

    @Test fun failedUploadDoesNotLoseDraftOrSendAnEmptyMessage() = runBlocking {
        val draft = AttachmentDraft("a.png", FilePayload(byteArrayOf(4, 7), "image/png"))
        val s = session()
        enqueue("{}", 503)
        assertFailsWith<ApiException> { api.sendFile(s, "!a:s", draft, "once", null, "note") }
        enqueue("""{"content_uri":"mxc://s/saved"}""")
        enqueue("""{"event_id":"ok"}""")
        api.sendFile(s, "!a:s", draft, "once", null, "note")
        val first = server.takeRequest()
        val second = server.takeRequest()
        assertEquals("POST", first.method)
        assertEquals("POST", second.method)
        assertContentEquals(first.body.readByteArray(), second.body.readByteArray())
        assertEquals("PUT", server.takeRequest().method)
        assertEquals(3, server.requestCount)
    }

    @Test fun photoCaptionProgressAndMentionUseSingleEvent() = runBlocking {
        enqueue("""{"content_uri":"mxc://s/img"}""")
        enqueue("""{"event_id":"event"}""")
        val progress = mutableListOf<Int>()
        val bytes = ByteArray(180_000)
        api.sendFile(session(), "!r:s", AttachmentDraft("pic.png", FilePayload(bytes, "image/png")), "once",
            "@bot:s", "图片测试", onProgress = { progress.add(it) })
        assertEquals(100, progress.last())
        assertTrue(progress.size > 1 && progress.zipWithNext().all { it.first < it.second })
        assertEquals(bytes.size.toLong(), server.takeRequest().bodySize)
        val content = json.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        assertEquals("图片测试", content.text("body"))
        assertEquals("pic.png", content.text("filename"))
        assertEquals("m.image", content.text("msgtype"))
        assertEquals("@bot:s", content.obj("m.mentions")?.get("user_ids")?.jsonArray?.single()?.jsonPrimitive?.content)
        assertEquals(2, server.requestCount)
    }

    @Test fun restrictedManagerListDoesNotHideAuthFailures() = runBlocking {
        enqueue("{}", 403)
        assertTrue(api.managers(session()).isEmpty())
        enqueue("{}", 401)
        assertEquals(401, assertFailsWith<ApiException> { api.managers(session()) }.status)
    }

    @Test fun recursiveFileListingFollowsOpaqueCursorsAndKeepsFullPaths() = runBlocking {
        enqueue("""{"entries":[{"path":"files/one/doc.md","size":7}],"nextKey":"me/files/a+b"}""")
        enqueue("""{"entries":[{"path":"files/two/doc.md","size":8},{"path":"files/../private"},{"path":"elsewhere"}],"nextKey":null}""")
        val first = api.personalIndex(session(), "alice")
        assertTrue(first.hasMore)
        assertEquals(1, server.requestCount)
        assertEquals("one", first.matches("one").first().second.name)
        assertTrue(first.matches("one").first().second.isDirectory)
        val files = api.personalIndex(session(), "alice", first)
        assertFalse(files.hasMore)
        assertEquals(listOf("one/doc.md", "two/doc.md"), files.matches("DOC").map { it.first.joinToString("/") })
        assertEquals(8L, files.matches("two/doc").single().second.size)
        assertEquals("1", server.takeRequest().requestUrl?.queryParameter("recursive"))
        assertEquals("me/files/a+b", server.takeRequest().requestUrl?.queryParameter("cursor"))
    }

    @Test fun teamSearchPaginatesDirectoriesAndSkipsInvalidPrefixes() = runBlocking {
        val s = session()
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=test", "device")
        val roots = (1..9).joinToString(",") { """{"key":"docs$it/","isPrefix":true}""" }
        enqueue("""{"objects":[$roots,{"key":"docs1/","isPrefix":true},{"key":"../","isPrefix":true}]}""")
        for (i in 1..9) enqueue("""{"objects":[{"key":"docs$i/page.md","size":$i},{"key":"other/root"}]}""")
        val first = api.teamIndex(s, view, "blue")
        assertTrue(first.hasMore)
        assertEquals(8, server.requestCount)
        assertEquals(7, first.matches("page").size)
        val all = api.teamIndex(s, view, "blue", first)
        assertFalse(all.hasMore)
        assertEquals(9L, all.matches("docs9/page").single().second.size)
        assertTrue(all.matches("docs1").first().second.isDirectory)
        assertTrue(all.matches("other").isEmpty())
        assertEquals(10, server.requestCount)
        for (i in 0..9) {
            val request = server.takeRequest()
            assertEquals("blue", request.requestUrl?.queryParameter("team"))
            assertEquals(if (i == 0) "" else "docs$i/", request.requestUrl?.queryParameter("prefix"))
            assertEquals("at_dash_sess=test", request.getHeader("Cookie"))
            assertNull(request.getHeader("Authorization"))
        }
    }

    @Test fun searchStopsOnUnchangedCursorAndPropagatesAccessDenials() = runBlocking {
        val s = session()
        repeat(2) { enqueue("""{"entries":[],"nextKey":"repeat"}""") }
        val first = api.personalIndex(s, "alice")
        assertFailsWith<IllegalStateException> { api.personalIndex(s, "alice", first) }
        val view = DashboardSession(s.userId, s.controller, "at_dash_sess=test", "device")
        enqueue("{}", 403)
        assertEquals(403, assertFailsWith<ApiException> { api.teamIndex(s, view, "blue") }.status)
    }

    @Test fun profileRefreshCanReconnectWhenAReusedConnectionBreaksBeforeHeaders() = runBlocking {
        val profile = """{"name":"alice","permissionLevel":2}"""
        enqueue(profile)
        api.me(session())
        server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST))
        enqueue(profile)
        assertEquals("alice", api.me(session()).name)
        assertEquals(3, server.requestCount)
        val requests = List(3) { server.takeRequest() }
        assertEquals(listOf(0, 1, 0), requests.map { it.sequenceNumber })
        assertTrue(requests.all { it.method == "GET" && it.path == "/controller/api/v1/me" })
    }

    @Test fun aWriteWithNoResponseIsNotReplayedOnAnotherConnection() = runBlocking {
        enqueue("""{"name":"alice","permissionLevel":2}""")
        api.me(session())
        server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST))
        enqueue("{}")
        assertFailsWith<java.io.IOException> { api.logout(session()) }
        assertEquals(2, server.requestCount)
        server.takeRequest()
        assertEquals("POST", server.takeRequest().method)
    }

    @Test fun serverFailuresDoNotTurnIntoEmptyTaskLists() = runBlocking {
        enqueue("""{"error":"storage unavailable"}""", 503)
        val error = assertFailsWith<ApiException> { api.projects(session()) }
        assertEquals(503, error.status)
        assertTrue(error.message.orEmpty().contains("storage unavailable"))
    }

    @Test fun redirectsDoNotForwardCredentials() = runBlocking {
        MockWebServer().use { destination ->
            destination.start()
            server.enqueue(MockResponse().setResponseCode(307).addHeader("Location", destination.url("/steal")))
            assertFailsWith<ApiException> { api.me(session()) }
            assertNull(destination.takeRequest(100, TimeUnit.MILLISECONDS))
        }
    }

    @Test fun cancelSyncCancelsNetworkRequest() = runBlocking {
        server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
        assertFailsWith<TimeoutCancellationException> { withTimeout(300) { api.sync(session(), "cursor") } }
        Unit
    }

    @Test fun approvalCommandsTargetSixRuntimesAndRejectMalformedIds() {
        val commands = mapOf(
            "openclaw" to "/approve req-1 allow-once",
            "qwenpaw" to "/approval approve req-1",
            "hermes" to "/agentteams-approval approve req-1 ctx-1",
            "deepseek-harness" to "/agentteams-approval approve req-1 ctx-1",
            "openhuman" to "/agentteams-approval approve req-1 ctx-1",
            "codex" to "/approve req-1 ctx-1",
        )
        commands.forEach { (runtime, command) ->
            val content = buildJsonObject { putJsonObject("org.agentteams.approval") {
                put("version", 1); put("runtime", runtime); put("status", "pending")
                put("request_id", "req-1"); put("context_id", "ctx-1"); put("tool_name", "shell")
            } }
            val approval = assertNotNull(Approval.parse(ChatMessage("event", "@bot:s", 0, "approve?", content), "!r:s"))
            assertEquals(command, approval.command(true))
            assertEquals("event", approval.answerContent(true, "@alice:s").obj("m.relates_to")?.obj("m.in_reply_to")?.text("event_id"))
        }
        val bad = buildJsonObject { putJsonObject("org.agentteams.approval") {
            put("version", 1); put("runtime", "qwenpaw"); put("status", "pending")
            put("request_id", "one\n/approve two"); put("tool_name", "shell")
        } }
        assertNull(Approval.parse(ChatMessage("bad", "@bot:s", 0, "", bad), "!r:s"))
        val numericId = buildJsonObject { putJsonObject("org.agentteams.approval") {
            put("version", 1); put("runtime", "qwenpaw"); put("status", "pending")
            put("request_id", 1); put("tool_name", "shell")
        } }
        assertNull(Approval.parse(ChatMessage("numeric", "@bot:s", 0, "", numericId), "!r:s"))
    }

    @Test fun answeredApprovalDoesNotHideAnotherRequest() {
        fun event(id: String, request: String, status: String) = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("org.agentteams.approval") {
                put("version", 1); put("runtime", "qwenpaw"); put("status", status); put("request_id", request); put("tool_name", "shell")
            }
        }, id, "@bot:s")
        val room = ChatRoom("!r:s").ingest(listOf(event("one", "one", "pending"), event("two", "two", "pending"), event("done", "one", "approved")))
        val state = MatrixState(rooms = mapOf(room.id to room))
        assertEquals(listOf("two"), pendingApprovals(state, listOf(Assistant("bot", matrixUserID = "@bot:s")), "@alice:s", emptySet()).map { it.requestId })
        assertTrue(pendingApprovals(state, emptyList(), "@alice:s", emptySet()).isEmpty())
    }
}
