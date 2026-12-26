package org.agentteams.mobile

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import org.agentteams.mobile.core.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class InteractionCardTest {
    @get:Rule val compose = createComposeRule()

    @Test fun teamCopyRequiresConsentAndCancelKeepsAttachmentPrivate() {
        val model = offlineModel()
        val message = ChatMessage("file", "@me:s", 1, "report.pptx", buildJsonObject {
            put("msgtype", "m.file")
            put("url", "mxc://s/test")
        })
        val team = Team("test", "视频小队", admin = Team.Member("me"))
        val state = AppState(profile = Profile("me", 1), teams = listOf(team))
        compose.setContent { AppTheme { ChatAttachment(message, state, model, remember { ChatThumbnails() }) } }
        compose.onNodeWithContentDescription("report.pptx 文件操作").performClick()
        compose.onNodeWithText("保存到 视频小队").performClick()
        compose.onNodeWithText("保存到“视频小队”？").assertIsDisplayed()
        compose.onNodeWithText("保存后团队成员可查看“report.pptx”。").assertIsDisplayed()
        compose.onNodeWithText("取消").performClick()
        compose.onNodeWithText("保存到团队").assertDoesNotExist()
        compose.onNodeWithContentDescription("report.pptx 文件操作").performClick()
        compose.onNodeWithText("保存到 视频小队").assertIsDisplayed()
    }

    @Test fun chatCitationOpensInPlaceAndCloseReturnsToMessage() {
        compose.setContent {
            MarkdownText("[外语单词实验](https://doi.org/10.1126/science.1152408)", Modifier.testTag("citation"), onMessage = {})
        }
        compose.onNodeWithTag("citation").performTouchInput { click(androidx.compose.ui.geometry.Offset(20f, centerY)) }
        compose.waitUntil(5000) { compose.onAllNodesWithText("doi.org").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("打开原文").assertIsDisplayed()
        compose.onNodeWithContentDescription("关闭网页").performClick()
        compose.onNodeWithText("打开原文").assertDoesNotExist()
        compose.onNodeWithTag("citation").assertIsDisplayed()
    }

    @Test fun avatarUsesBundledPresetUntilCustomImageLoads() {
        val resources = InstrumentationRegistry.getInstrumentation().targetContext.resources
        val keys = listOf(AvatarKey("agent", "default")) + listOf("agent", "human").flatMap { kind ->
            (1..100).map { AvatarKey(kind, "助手$it") }
        }
        val presets = keys.distinctBy { it.preset() }
        assertEquals(23, presets.size)
        for (key in presets) {
            assertEquals("portrait_" + key.preset().replace('-', '_'), resources.getResourceEntryName(key.bundledPortrait()))
            assertNotNull(android.graphics.BitmapFactory.decodeResource(resources, key.bundledPortrait()))
        }
        val manager = Assistant("default", matrixUserID = "@bot:s", roomID = "room")
        val room = ChatRoom("room", memberAvatars = mapOf("@bot:s" to "mxc://s/custom"))
        okhttp3.mockwebserver.MockWebServer().use { server ->
            server.start()
            val base = server.url("/").toString()
            val session = AccountSession(base, base, "test", "@me:s")
            val state = AppState(session = session, profile = Profile("me", 1), managers = listOf(manager),
                matrix = MatrixState(rooms = mapOf(room.id to room)))
            val key = requireNotNull(state.assistantAvatar(state.assistantRooms.single()))
            assertEquals(AvatarKey("agent", "default", "mxc://s/custom"), key)
            val images = AccountImages(session, ApiClient()) {}
            var provider by mutableStateOf<AccountImages?>(null)
            compose.setContent {
                AppTheme {
                    CompositionLocalProvider(LocalImages provides provider) {
                        Box(Modifier.testTag("portrait")) { Avatar("AgentTeams助手", account = key) }
                    }
                }
            }
            fun bitmap() = compose.onNodeWithTag("portrait").captureToImage().asAndroidBitmap()
            val offline = bitmap()
            server.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(404))
            server.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(404))
            compose.runOnIdle { provider = images }
            compose.waitUntil(5000) { server.requestCount == 2 }
            assertNull(kotlinx.coroutines.runBlocking { images.get(key) })
            assertTrue(offline.sameAs(bitmap()))
            val bytes = resources.openRawResource(R.drawable.portrait_animal_1).use { it.readBytes() }
            server.enqueue(okhttp3.mockwebserver.MockResponse().setHeader("Content-Type", "image/png")
                .setBody(okio.Buffer().write(bytes)))
            compose.runOnIdle { images.invalidatePortraits() }
            compose.waitUntil(5000) { server.requestCount == 3 }
            assertNotNull(kotlinx.coroutines.runBlocking { images.get(key) })
            compose.waitUntil(5000) { !offline.sameAs(bitmap()) }
        }
    }

    @Test fun homeCardsAndNavigation() {
        val model = offlineModel()
        val me = "@me:s"
        fun message(id: String, time: Long, sender: String, recipient: String? = null) =
            MatrixEvent("m.room.message", buildJsonObject {
                put("msgtype", "m.text")
                put("body", id)
                if (recipient != null) putJsonObject("org.agentteams.assistant_reminder") {
                    put("recipient", recipient)
                    put("title", "提醒")
                }
            }, id, sender, time)
        val a = ChatRoom("a", unread = 4).ingest(listOf(message("我的提问", 10, me),
            message("第一次提醒", 11, "@a:s", me), message("普通回复", 14, "@a:s"),
            message("日报", 15, "@a:s", me), message("其他人", 16, "@a:s", "@other:s")))
        val b = ChatRoom("b").ingest(listOf(message("继续", 12, me)))
        val initial = AppState(session = AccountSession("matrix","controller","", me), profile = Profile("小林", 1),
            managers = listOf(Assistant("甲", matrixUserID = "@a:s", roomID = "a"),
                Assistant("乙", matrixUserID = "@b:s", roomID = "b")),
            previousLogin = 13, syncReady = true, matrix = MatrixState(rooms = mapOf("a" to a, "b" to b)),
            attention = listOf(WorkItem(Project("p", "发布", "active"),
                AttentionItem("t","文档","a","question","确认发布范围","日报",false))),
            tasks = listOf(BoardTask("id","t","p","dev","更新文档","发布","active","me","a",null)))
        val digest = HomeDigest(initial)
        assertEquals(1, digest.received)
        assertEquals(2, digest.unread)
        assertEquals("b", digest.recent.first().id)
        assertTrue(HomeDigest(initial.copy(profile = Profile("小林", 2))).reminders.isEmpty())
        var snapshot by mutableStateOf(initial)
        compose.setContent {
            val live by model.state.collectAsState()
            AppTheme { Dashboard(snapshot.copy(selectedTab = live.selectedTab), model) }
        }
        compose.onNodeWithText("需要你关注").assertIsDisplayed()
        compose.onNodeWithText("上次登录后收到 1 条，当前 2 条未读").assertIsDisplayed()
        compose.onNodeWithText("更新文档").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("id", model.state.value.selectedTask) }
        compose.onNodeWithText("日报").performClick()
        compose.runOnIdle { assertEquals("日报", model.state.value.selectedRoom?.eventId) }
        compose.onNodeWithText("继续对话").performClick()
        compose.runOnIdle { assertEquals("b", model.state.value.selectedRoom?.id) }
        listOf("助手","工作台","团队","首页").forEach { label ->
            compose.onNode(hasText(label) and hasClickAction()).performClick().assertIsSelected()
        }
        compose.runOnIdle {
            snapshot = initial.copy(attention = emptyList(), tasks = emptyList(),
                matrix = MatrixState(rooms = mapOf("a" to a.copy(unread = 0), "b" to b)))
        }
        compose.onNodeWithText("任务动态").assertDoesNotExist()
        compose.onNodeWithText("需要你关注").assertDoesNotExist()
        compose.onNodeWithText("助手主动消息").assertDoesNotExist()
        compose.onNodeWithText("暂时没有需要你处理的事情。").assertIsDisplayed()
    }

    private fun offlineModel(): AppViewModel {
        val context = object : android.content.ContextWrapper(InstrumentationRegistry.getInstrumentation().targetContext) {
            override fun getApplicationContext() = this
            override fun getNoBackupFilesDir() = cacheDir.resolve("empty-test-session")
        }
        return AppViewModel(SessionVault(context))
    }

    @Test fun thumbnailSurvivesRowDisposalButNotRoomOrMediaChanges() {
        var cache by mutableStateOf(ChatThumbnails())
        var url by mutableStateOf<String?>("mxc://s/one")
        var loads = 0
        compose.setContent {
            url?.let { media ->
                val image = cache.image(media) {
                    loads++
                    android.graphics.Bitmap.createBitmap(loads, 1, android.graphics.Bitmap.Config.ARGB_8888)
                }
                Text(image?.width?.toString() ?: "loading")
            }
        }
        compose.onNodeWithText("1").assertExists()
        compose.runOnIdle { url = null }
        compose.onNodeWithText("1").assertDoesNotExist()
        compose.runOnIdle { url = "mxc://s/one" }
        compose.onNodeWithText("1").assertExists()
        compose.runOnIdle { url = "mxc://s/two" }
        compose.onNodeWithText("2").assertExists()
        compose.runOnIdle { cache = ChatThumbnails() }
        compose.onNodeWithText("3").assertExists()
    }

    @Test fun longDraftKeepsSizeAndPreviewWithinReach() {
        val model = offlineModel()
        val room = RoomDestination("r", "会话")
        val draft = AttachmentDraft("报告".repeat(45) + ".txt", FilePayload("内容".encodeToByteArray(), "text/plain"))
        val state = AppState(selectedRoom = room, attachments = mapOf("r" to draft))
        compose.setContent { AppTheme { Box(Modifier.width(320.dp)) { ChatScreen(state, model, room) } } }
        compose.onNodeWithText("6 B", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("移除").assertIsDisplayed()
        compose.onNodeWithText(draft.name).assertHeightIsAtLeast(48.dp).performClick()
        compose.onNodeWithText("内容").assertIsDisplayed()
    }

    @Test fun chatWarningAllowsOnlyAgentAndMatchingTaskToOfferDownload() {
        val model = offlineModel()
        val bot = Assistant("bot", matrixUserID = "@bot:s")
        val task = BoardTask("team//exec", "exec", "", "team", "文档", "", "completed", "tester", "r", null, sourceRoomId = "r")
        val state = AppState(selectedRoom = RoomDestination("r", "会话"), workers = listOf(bot), tasks = listOf(task))
        val notice = ChatMessage("id", bot.matrixUserID, 1, "文件", buildJsonObject {
            putJsonObject("org.agentteams.task_artifact") {
                put("team", "team"); put("taskId", "exec"); put("name", "token.md")
                put("artifactId", "a".repeat(64)); put("version", "b".repeat(64)); put("sensitive", true)
            }
        })
        var sender by mutableStateOf("@user:s")
        compose.setContent { ChatAttachment(notice.copy(sender = sender), state, model, remember { ChatThumbnails() }) }
        compose.onNodeWithText("确认下载").assertDoesNotExist()
        compose.runOnIdle { sender = bot.matrixUserID }
        compose.onNodeWithText("确认下载").assertIsEnabled()
        compose.onNodeWithText("可能含有敏感信息，请确认后下载。").assertExists()
        compose.onNodeWithText("下载原文件").assertDoesNotExist()
    }

    @Test fun sensitivePreviewRequiresConfirmationForEachRequestEvenWithSameName() {
        var loads = 0
        fun request() = PreviewRequest("token.txt", needsConfirmation = { true }) {
            loads++
            FilePayload("four words".encodeToByteArray(), "text/plain")
        }
        var selected by mutableStateOf<PreviewRequest?>(request())
        compose.setContent { selected?.let { FilePreviewDialog(it) { selected = null } } }
        compose.onNodeWithText("取消").performClick()
        compose.runOnIdle { assertNull(selected); assertEquals(0, loads); selected = request() }
        compose.onNodeWithText("确认查看").performClick()
        compose.onNodeWithText("four words").assertExists()
        compose.runOnIdle { assertEquals(1, loads); selected = request() }
        compose.onNodeWithText("确认查看").assertExists()
        compose.onNodeWithText("four words").assertDoesNotExist()
        compose.runOnIdle { assertEquals(1, loads) }
    }

    @Test fun timelineGroupsByLocalOriginDayAndOnlyConfirmsAnAcceptedSingleTarget() {
        val model = offlineModel()
        val user = AccountSession("matrix", "controller", "", "@me:s")
        val destination = RoomDestination("r", "房间")
        val agent = Assistant("bot", matrixUserID = "@bot:s")
        val midnight = java.time.LocalDate.now().atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
        val previous = MatrixEvent("m.room.message", buildJsonObject {
            put("msgtype", "m.text"); put("body", "原文")
        }, "old", user.userId, midnight - 1)
        val edit = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", "old") }
            putJsonObject("m.new_content") { put("msgtype", "m.text"); put("body", "改后") }
        }, "edit", user.userId, midnight + 1)
        val target = buildJsonObject { put("agent_id", agent.matrixUserID); put("run_id", "turn") }
        val origin = ChatRoom("r", fullMembership = true, members = mapOf(user.userId to "我", agent.matrixUserID to "Agent"))
        val steer = MatrixEvent(GROUP_CONTROL_EVENT, origin.withAudience(buildJsonObject {
            put("version", 1); put("action", "steer"); put("body", "补充")
            put("targets", JsonArray(listOf(target)))
        }, setOf(agent.matrixUserID), setOf(user.userId)), "request", user.userId, midnight)
        val ack = MatrixEvent("com.agentteams.group_control_ack", buildJsonObject {
            put("version", 1); put("request_event_id", "request"); put("run_id", "turn"); put("status", "accepted")
        }, "ack", agent.matrixUserID, midnight + 2)
        var room by mutableStateOf(origin.ingest(listOf(previous, steer, edit)))
        compose.setContent {
            val state = AppState(session = user, selectedRoom = destination, workers = listOf(agent),
                matrix = MatrixState(rooms = mapOf("r" to room)))
            AppTheme { ChatScreen(state, model, destination) }
        }
        compose.onNodeWithText("改后").assertIsDisplayed()
        compose.onNodeWithText("昨天").assertIsDisplayed()
        compose.onNodeWithText("23:59", substring = true).assertIsDisplayed()
        val accepted = compose.onNodeWithText("已加入当前执行")
        accepted.assertDoesNotExist()
        compose.onNodeWithText("补充待确认").assertIsDisplayed()
        compose.runOnIdle { room = room.ingest(listOf(ack, previous.copy(event_id = "older", origin_server_ts = midnight - 1000))) }
        compose.onAllNodesWithText("昨天").assertCountEquals(1)
        compose.onAllNodesWithText("今天").assertCountEquals(1)
        accepted.assertIsDisplayed()
        val multi = steer.copy(content = JsonObject(steer.content + ("targets" to JsonArray(listOf(target, target)))))
        compose.runOnIdle { room = origin.ingest(listOf(multi, ack)) }
        accepted.assertDoesNotExist()
    }

    @Test fun teamReferencesFollowTheMessageRevisionAndRecheckScopeOnRestore() {
        val user = AccountSession("matrix", "controller", "", "@me:s")
        val room = RoomDestination("r", "蓝")
        val ref = FileReference("说明.md", "teams/蓝/shared/文档/说明.md", 33, FileReference.Scope("team", "blue"))
        val original = MatrixEvent("m.room.message", buildJsonObject {
            put("body", referenceBody("原文", listOf(ref))); put("msgtype", "m.text")
        }.withReferences(listOf(ref)), "root", user.userId, 1)
        val replacement = MatrixEvent("m.room.message", buildJsonObject {
            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", "root") }
            put("m.new_content", buildJsonObject { put("body", referenceBody("改后", listOf(ref))) }.withReferences(listOf(ref)))
        }, "next", user.userId, 2)
        val chat = ChatRoom(room.id).ingest(listOf(original, replacement))
        val team = Team("blue", "蓝", teamRoomID = room.id)
        val state = AppState(session = user, selectedRoom = room, matrix = MatrixState(rooms = mapOf(room.id to chat)))
        val model = offlineModel()
        var teams by mutableStateOf(listOf(team))
        val restore = StateRestorationTester(compose)
        restore.setContent { AppTheme { ChatScreen(state.copy(teams = teams), model, room) } }
        compose.onNodeWithText("文件键", substring = true).assertDoesNotExist()
        compose.onNodeWithText("查看路径").performClick()
        compose.onNodeWithText(ref.key).assertIsDisplayed()
        compose.onNodeWithText("预览").performClick()
        compose.onNodeWithText("Dashboard 密码").assertIsDisplayed()
        compose.onNodeWithText("返回会话").performClick()
        compose.onNodeWithText("改后").performClick()
        compose.onNodeWithText("编辑").performClick()
        restore.emulateSavedInstanceStateRestore()
        compose.onNodeWithContentDescription("消息输入框").assertTextContains("改后")
        compose.onNodeWithText("引用 · 说明.md").assertIsDisplayed()
        compose.runOnIdle { teams = listOf(team.copy(name = "other")) }
        compose.onNodeWithText("预览").assertDoesNotExist()
        compose.onNodeWithText("无法确认引用文件所属团队，请移除后重新选择").assertIsDisplayed()
        compose.onNodeWithText("发送").assertIsNotEnabled()
        compose.onNodeWithText("取消").performClick()
        compose.onNodeWithText("引用 · 说明.md").assertDoesNotExist()
    }

    @Test fun roomFilesRetainAttachmentOnce() {
        val model = offlineModel()
        val room = ChatRoom("r")
        val file = ChatMessage("a", "@qa:s", 1000, "proof.md", buildJsonObject {
            put("msgtype", "m.file")
            put("url", "mxc://local/proof")
        })
        compose.setContent {
            AppTheme { ConversationPanel("文件", room, listOf(file, file), AppState(), model, null, {}, {}) }
        }
        compose.onNodeWithText("proof.md").assertIsDisplayed()
    }

    @Test fun conversationReviewRequiresCompleteIndex() {
        val model = offlineModel()
        val room = RoomDestination("r", "AgentTeams助手", "@manager:s")
        val task = BoardTask("team//proof", "proof", "", "team", "Proof", "", "in_progress", "tester", "r", null, sourceRoomId = "r")
        val child = task.copy(id = "team//sample", taskId = "sample", title = "Sample", status = "completed", parentTaskId = "proof")
        val done = task.copy(id = "team//done", taskId = "done", title = "Delivered", status = "completed")
        val state = AppState(session = AccountSession("matrix", "controller", "", "@me:s"),
            managers = listOf(Assistant("default", phase = "Running", matrixUserID = "@manager:s", roomID = room.id)),
            tasks = listOf(task, child, done), profile = Profile("me", 1), selectedRoom = room,
            matrix = MatrixState(rooms = mapOf(room.id to ChatRoom(room.id))))
        var complete by mutableStateOf(false)
        compose.setContent { AppTheme { ChatScreen(state.copy(taskIndexComplete = complete), model, room) } }
        compose.onNodeWithContentDescription("会话任务").performClick()
        compose.onNodeWithText("进行中").performClick()
        compose.onNodeWithText("Proof").assertExists()
        compose.onNodeWithText("待验收").performClick()
        compose.onNodeWithText("Proof").assertDoesNotExist()
        compose.runOnIdle { complete = true }
        compose.onNodeWithText("Proof").assertExists()
        compose.onNodeWithText("tester · 待验收").assertExists()
        compose.onNodeWithText("已完成").performClick()
        compose.onNodeWithText("Delivered").assertExists()
        compose.onNodeWithText("Proof").assertDoesNotExist()
    }

    @Test fun assistantIdentityKeepsActionsWhileSleeping() {
        val model = offlineModel()
        val room = RoomDestination("r", "AgentTeams助手", "@manager:s")
        val manager = Assistant("default", phase = "Running", matrixUserID = "@manager:s", roomID = room.id, agentStatus = "running")
        // Only current-room activity animates the portrait. Global activity may belong to another chat.
        val activeRoom = ChatRoom(room.id, typingUntil = mapOf("@manager:s" to System.currentTimeMillis() + 60_000))
        val state = AppState(session = AccountSession("matrix", "controller", "", "@me:s"), syncReady = true,
            profile = Profile("me", 1), selectedRoom = room, matrix = MatrixState(rooms = mapOf(room.id to activeRoom)))
        var sleeping by mutableStateOf(false)
        // Start the infinite transition under manual time so Compose doesn't cancel it at idle.
        compose.mainClock.autoAdvance = false
        compose.setContent {
            val agent = manager.copy(state = if (sleeping) "Sleeping" else null)
            AppTheme { ChatScreen(state.copy(managers = listOf(agent)), model, room) }
        }
        compose.mainClock.advanceTimeBy(64)
        fun avatarChanges(): Boolean {
            val avatar = compose.onNodeWithText(room.name)
            compose.mainClock.autoAdvance = false
            try {
                compose.mainClock.advanceTimeBy(64)
                val before = avatar.captureToImage().asAndroidBitmap()
                compose.mainClock.advanceTimeBy(464)
                return !before.sameAs(avatar.captureToImage().asAndroidBitmap())
            } finally {
                compose.mainClock.autoAdvance = true
            }
        }
        compose.onNodeWithText("部署小队").assertDoesNotExist()
        compose.onNodeWithText("提醒设置").assertDoesNotExist()
        assertEquals(android.animation.ValueAnimator.areAnimatorsEnabled(), avatarChanges())
        compose.runOnIdle { sleeping = true }
        assertFalse(avatarChanges())
        compose.runOnIdle { sleeping = false }
        compose.onNodeWithText(room.name).performClick()
        compose.onNodeWithText("平台助手").assertIsDisplayed()
        compose.waitUntil(5000) { compose.onAllNodesWithText("部署小队").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("提醒设置").assertIsDisplayed()
        compose.runOnIdle { sleeping = true }
        compose.onNodeWithText("平台助手 · 助手休眠中").assertIsDisplayed()
        compose.onNodeWithText("部署小队").assertIsDisplayed()
        compose.onNodeWithText("提醒设置").assertIsDisplayed()
        compose.runOnIdle { sleeping = false }
        compose.onNodeWithText("平台助手").assertIsDisplayed()
        compose.onNodeWithText("助手不在线", substring = true).assertDoesNotExist()
        compose.onNodeWithText("助手休眠中", substring = true).assertDoesNotExist()
    }

    @Test fun typingKeepsLatestAssistantReplyVisible() {
        val model = offlineModel()
        val destination = RoomDestination("r", "AgentTeams助手", "@manager:s")
        val messages = (1..245).map { i ->
            MatrixEvent("m.room.message", buildJsonObject {
                put("msgtype", "m.text")
                put("body", if (i == 245) "最新回复" else "历史 $i " + "不同长度的消息".repeat(i % 12))
            }, "event$i", if (i % 2 == 0) "@me:s" else "@manager:s", i.toLong())
        }
        val room = ChatRoom("r", fullMembership = true, members = mapOf("@me:s" to "我", "@manager:s" to "助手")).ingest(messages)
        val state = AppState(profile = Profile("me", 1), session = AccountSession("matrix", "controller", "", "@me:s"),
            managers = listOf(Assistant("default", phase = "Running", matrixUserID = "@manager:s", roomID = room.id)),
            selectedRoom = destination, matrix = MatrixState(rooms = mapOf(room.id to room)))
        lateinit var focus: androidx.compose.ui.focus.FocusManager
        compose.setContent {
            focus = androidx.compose.ui.platform.LocalFocusManager.current
            AppTheme { ChatScreen(state, model, destination) }
        }
        val field = compose.onNodeWithContentDescription("消息输入框")
        fun checkReply() {
            val reply = compose.onNodeWithText("最新回复").assertIsDisplayed().fetchSemanticsNode()
            val composer = field.fetchSemanticsNode()
            // The keyboard moves both nodes. Compare their bounds in the same UI frame.
            compose.runOnUiThread {
                val bottom = reply.boundsInRoot.bottom
                val top = composer.boundsInRoot.top
                assertTrue("Reply bottom $bottom overlaps composer top $top", bottom <= top)
            }
        }
        checkReply()
        repeat(5) {
            field.performClick()
            checkReply()
            field.performTextInput("输入")
            checkReply()
            field.performTextInput("\n多行内容".repeat(5))
            checkReply()
            field.performTextClearance()
            compose.runOnIdle { focus.clearFocus() }
            checkReply()
        }
    }

    @Test fun focusedComposerExpandsThenKeepsDraftWhenCollapsed() {
        val model = offlineModel()
        val room = RoomDestination("r", "群聊")
        val state = AppState(session = AccountSession("matrix", "controller", "", "@me:s"),
            selectedRoom = room, matrix = MatrixState(rooms = mapOf(room.id to ChatRoom(room.id))))
        lateinit var focus: androidx.compose.ui.focus.FocusManager
        compose.setContent {
            focus = androidx.compose.ui.platform.LocalFocusManager.current
            AppTheme { ChatScreen(state, model, room) }
        }
        val field = compose.onNodeWithContentDescription("消息输入框")
        val add = compose.onNodeWithContentDescription("添加附件")
        val mention = compose.onNodeWithContentDescription("提及成员")
        val voice = compose.onNodeWithContentDescription("语音")
        val compact = field.fetchSemanticsNode().boundsInRoot
        assertEquals(add.fetchSemanticsNode().boundsInRoot.center.y, compact.center.y, 2f)
        field.performClick()
        field.performTextInput("第一行")
        val expanded = field.fetchSemanticsNode().boundsInRoot
        assertTrue(expanded.width > compact.width)
        assertTrue(expanded.bottom <= add.fetchSemanticsNode().boundsInRoot.top + 1f)
        assertEquals(mention.fetchSemanticsNode().boundsInRoot.center.y, voice.fetchSemanticsNode().boundsInRoot.center.y, 2f)
        field.performTextInput("\n下一行".repeat(6))
        val maxHeight = field.fetchSemanticsNode().boundsInRoot.height
        assertTrue(maxHeight > expanded.height)
        field.performTextInput("\n更多内容")
        assertEquals(maxHeight, field.fetchSemanticsNode().boundsInRoot.height, 1f)
        compose.runOnIdle { focus.clearFocus() }
        field.assertTextContains("更多内容", substring = true)
        assertEquals(compact.height, field.fetchSemanticsNode().boundsInRoot.height, 1f)
    }

    @Test fun durationFollowsPressAndScrollWithoutTogglingTheTool() {
        val tool = buildJsonObject {
            put("type", "tool_call"); put("tool_name", "bash"); put("status", "succeeded")
            put("started_at", 1700000000000L); put("finished_at", 1700000000218L)
            put("timing_estimated", true); put("arguments", "cmd")
        }
        val list = androidx.compose.foundation.lazy.LazyListState()
        compose.setContent {
            AppTheme {
                LazyColumn(Modifier.height(220.dp), state = list) {
                    item { RunSteps(listOf(tool), false) }
                    items(12) { Text("记录 $it", Modifier.height(50.dp)) }
                }
            }
        }
        compose.onNodeWithContentDescription("执行过程").performClick()
        val timing = compose.onNodeWithContentDescription("218 毫秒（估算）", substring = true)
        val tooltip = compose.onNodeWithText("218 毫秒", substring = true)
        timing.assertTextContains("≈0.2s").performTouchInput { down(center) }
        tooltip.assertIsDisplayed()
        compose.onNodeWithText("关闭").assertDoesNotExist()
        timing.performTouchInput { up() }
        tooltip.assertDoesNotExist()
        compose.onNodeWithText("参数").assertDoesNotExist()
        timing.performTouchInput { down(center) }
        tooltip.assertIsDisplayed()
        timing.performTouchInput { moveBy(androidx.compose.ui.geometry.Offset(0f, -height.toFloat())) }
        tooltip.assertDoesNotExist()
        timing.performTouchInput { up() }
        compose.runOnIdle { assertTrue(list.firstVisibleItemScrollOffset > 0 || list.firstVisibleItemIndex > 0) }
        compose.onNodeWithText("参数").assertDoesNotExist()
    }

    @Test fun editingAnEarlierMessageKeepsUnsentTextAndFiles() {
        val model = offlineModel()
        val user = AccountSession("matrix", "controller", "", "@me:s")
        val destination = RoomDestination("r", "房间")
        val message = MatrixEvent("m.room.message", buildJsonObject {
            put("msgtype", "m.text"); put("body", "旧消息")
        }, "old", user.userId, 12)
        val chat = ChatRoom("r").ingest(listOf(message))
        val state = AppState(session = user, selectedRoom = destination, matrix = MatrixState(rooms = mapOf("r" to chat)))
        val attachment = mutableStateOf<Map<String, AttachmentDraft>>(emptyMap())
        compose.setContent { AppTheme { ChatScreen(state.copy(attachments = attachment.value), model, destination) } }
        fun edit() {
            compose.onNodeWithText("旧消息").performClick()
            compose.onNodeWithText("编辑").performClick()
        }
        val field = compose.onNodeWithContentDescription("消息输入框")
        field.performTextInput("待发送")
        edit()
        field.assertTextContains("旧消息")
        compose.onNodeWithText("正在编辑").assertIsDisplayed()
        compose.onNodeWithText("取消").performClick()
        field.assertTextContains("待发送")
        compose.onNodeWithText("正在编辑").assertDoesNotExist()
        field.performTextClearance()
        compose.runOnIdle { attachment.value = mapOf("r" to AttachmentDraft("note.txt", FilePayload(byteArrayOf(1), "text/plain"))) }
        edit()
        compose.onNodeWithText("正在编辑").assertDoesNotExist()
        compose.onNodeWithText("移除").assertIsDisplayed()
        compose.runOnIdle { attachment.value = emptyMap() }
        edit()
        field.assertTextContains("旧消息")
        compose.onNodeWithText("正在编辑").assertIsDisplayed()
    }

    @Test fun toolStaysExpandedWhenAnotherAgentRepliesAndTextFollowsTheCall() {
        val model = AppViewModel(SessionVault(InstrumentationRegistry.getInstrumentation().targetContext))
        val call = buildJsonObject {
            put("type", "tool_call"); put("tool_name", "bash"); put("tool_call_id", "tool")
            put("status", "succeeded")
        }
        val answer = buildJsonObject { put("type", "text"); put("text", "终稿") }
        val finished = mutableStateOf(false)
        val other = mutableStateOf(false)
        compose.setContent {
            val message = ChatMessage("root", "@a:s", 10, "输出", buildJsonObject {
                putJsonObject("org.agentteams.run") {
                    putJsonArray("blocks") { add(call); if (finished.value) add(answer) }
                }
            })
            LazyColumn(reverseLayout = true) {
                if (other.value) item(key = "other") { Text("另一位助手") }
                item(key = message.id) {
                    RunContent(message, AppState(), model, null, false, null, null, {}) {}
                }
            }
        }
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.runOnIdle { other.value = true }
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed()
        compose.runOnIdle { finished.value = true }
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed()
    }

    @Test fun mentionJumpFadesAndDoesNotOfferToJumpPastTheLastMessage() {
        val model = offlineModel()
        val destination = RoomDestination("r", "会话", eventId = "ping", mention = true)
        val user = AccountSession("matrix", "controller", "", "@me:s")
        val ping = MatrixEvent("m.room.message", buildJsonObject {
            put("msgtype", "m.text")
            put("body", "请看这条消息")
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add(user.userId) } }
        }, "ping", "@peer:s", 100)
        val room = ChatRoom("r", fullMembership = true, highlights = 1, unread = 1).ingest(listOf(ping))
        val state = AppState(session = user, selectedRoom = destination, matrix = MatrixState(rooms = mapOf("r" to room)))
        compose.mainClock.autoAdvance = false
        compose.setContent { AppTheme { ChatScreen(state, model, destination) } }
        compose.mainClock.advanceTimeBy(600)
        compose.onNodeWithText("请看这条消息").assertIsDisplayed()
        compose.onNode(hasStateDescription("已定位到此消息"), useUnmergedTree = true).assertIsDisplayed()
        compose.mainClock.advanceTimeBy(1800)
        compose.onNode(hasStateDescription("已定位到此消息"), useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithText("请看这条消息").assertIsDisplayed()
        compose.onNodeWithText("回到最新").assertDoesNotExist()
        compose.onNodeWithText("新消息").assertDoesNotExist()
    }

    @Test fun historyStaysInPlaceWhenExecutionControlsDisappear() {
        val running = mutableStateOf(true)
        compose.setContent {
            val list = rememberLazyListState(initialFirstVisibleItemIndex = 8)
            val height = if (running.value) 200.dp else 248.dp
            LazyColumn(Modifier.height(height).historyAnchor(list, follow = false), state = list, reverseLayout = true) {
                items(20) { Text("消息 $it", Modifier.height(40.dp)) }
            }
        }
        fun position() = compose.onNodeWithText("消息 10").fetchSemanticsNode().boundsInRoot.top
        val initial = position()
        compose.runOnIdle { running.value = false }
        assertEquals(initial, position(), 1f)
        compose.runOnIdle { running.value = true }
        assertEquals(initial, position(), 1f)
    }

    @Test fun historyJumpTracksEditsWhenMatrixUnreadIsZero() {
        val message = ChatMessage("root", "@a:s", 10, "首段", buildJsonObject {})
        val later = message.copy(id = "other", sender = "@b:s", timestamp = 20, revisionId = "other")
        val rows = mutableStateOf(listOf(message, later))
        val away = mutableStateOf(true)
        val unread = mutableIntStateOf(0)
        compose.setContent {
            if (away.value) HistoryJump(rows.value, emptyMap(), unread.intValue) { away.value = false }
        }
        compose.onNodeWithText("回到最新").assertIsDisplayed()
        compose.runOnIdle { rows.value = listOf(message.copy(id = "old", revisionId = "old", timestamp = 5)) + rows.value }
        compose.onNodeWithText("回到最新").assertIsDisplayed()
        compose.runOnIdle {
            rows.value = listOf(message.copy(body = "终稿", revisionId = "edit", editedAt = 30), later)
        }
        compose.onNodeWithText("新消息").assertIsDisplayed().performClick()
        compose.onNodeWithText("新消息").assertDoesNotExist()
        compose.runOnIdle { away.value = true }
        compose.onNodeWithText("回到最新").assertIsDisplayed()
        compose.runOnIdle { unread.intValue = 1 }
        compose.onNodeWithText("新消息").assertIsDisplayed()
    }

    @Test fun queueShowsOriginalTargetAndContextWhenAnotherAgentIsSelected() {
        val run = ChatExecution("run", "@dev:s", "running", group = true)
        val item = QueuedMessage("核对文件", run.agentId, "one", run, null, messageRelations("reply", "thread"))
        val failed = item.copy(transaction = "two", text = "补充测试", failed = true, extra = messageRelations(null, null))
        val available = mutableStateOf(true)
        var sent: QueuedMessage? = null
        var removed: QueuedMessage? = null
        compose.setContent {
            AppTheme {
                QueuedMessages(listOf(item, failed), mapOf(run.agentId to "开发", "@qa:s" to "测试"),
                    canSend = { available.value }, sending = false, dispatch = { sent = it }, remove = { removed = it })
            }
        }
        compose.onNodeWithText("排队的消息 · 2 条").performClick()
        compose.onNodeWithText("1 · @开发 · 话题 · 引用").assertIsDisplayed()
        compose.onNodeWithText("2 · @开发 · 发送失败").assertIsDisplayed()
        compose.onNodeWithText("重试").performClick()
        compose.runOnIdle {
            assertEquals(failed, sent)
            available.value = false
        }
        compose.onNodeWithText("立即发送").assertIsNotEnabled()
        compose.onAllNodesWithText("移除").onFirst().performClick()
        compose.runOnIdle { assertEquals(item, removed) }
    }

    @Test fun reviewOnlyQuotesSelectedIssuesAndClearsSelectionOnEdit() {
        val data = Json.parseToJsonElement("""{"round":2,"verdict":"revision_needed","issues":[
            {"id":"a","severity":"blocker","anchor":"index.html","repro":"打开白屏"},
            {"id":"b","severity":"suggestion","owner_node":"qa"}
        ]}""").jsonObject
        val revision = mutableStateOf("original")
        val writable = mutableStateOf(true)
        var draft: String? = null
        compose.setContent {
            AppTheme { ReviewCard(data, "original", revision.value, writable.value) { draft = it } }
        }
        val heading = compose.onNodeWithText("第 2 轮 · 需修订 · 1 阻断 · 1 建议")
        val quote = compose.onNodeWithText("引用所选问题到输入框")
        quote.assertDoesNotExist()
        heading.performClick()
        quote.assertIsNotEnabled()
        compose.onNodeWithText("阻断 · index.html").performClick().assertIsOn()
        heading.performClick()
        heading.performClick()
        quote.performClick()
        compose.runOnIdle {
            assertEquals(data.reviewDraft("original", setOf("a")), draft)
            revision.value = "edited"
        }
        quote.assertIsNotEnabled()
        compose.runOnIdle { writable.value = false }
        quote.assertDoesNotExist()
        compose.onAllNodes(isToggleable()).assertCountEquals(0)
        compose.onNodeWithText("复现：打开白屏").assertIsDisplayed()
        compose.onNodeWithText("责任节点：qa").assertIsDisplayed()
    }

    @Test fun restoredReviewSelectionBelongsOnlyToTheRevisionThatWasRead() {
        val data = Json.parseToJsonElement("""{"round":1,"verdict":"revision_needed","issues":[
            {"id":"a","severity":"blocker","anchor":"index.html"}
        ]}""").jsonObject
        var revision = "original"
        val restore = StateRestorationTester(compose)
        restore.setContent { AppTheme { ReviewCard(data, "original", revision, true) {} } }
        compose.onNodeWithText("第 1 轮 · 需修订 · 1 阻断 · 0 建议").performClick()
        val issue = compose.onNodeWithText("阻断 · index.html")
        issue.performClick().assertIsOn()
        restore.emulateSavedInstanceStateRestore()
        issue.assertIsOn()
        revision = "edited"
        restore.emulateSavedInstanceStateRestore()
        issue.assertIsOff()
        compose.onNodeWithText("引用所选问题到输入框").assertIsNotEnabled()
    }

    @Test fun readDetailsSeparateIdenticalNamesAndKeepEvidenceWhenRefreshFails() {
        val members = listOf(ReadMember("@sam:b", "Sam", false), ReadMember("@sam:a", "Sam", true))
        assertEquals("已读 1 · 未读 1", members.readSummary())
        assertEquals("已读 1", members.readSummary(group = true))
        assertEquals("已读 0", members.take(1).readSummary(group = true))
        assertEquals("已读", members.takeLast(1).readSummary())
        assertEquals("未读", members.take(1).readSummary())
        var count = 0
        var closed = false
        compose.setContent {
            AppTheme {
                ReadingDetails(members, AppState(), {
                    if (count++ == 0) throw java.io.IOException()
                }) { closed = true }
            }
        }
        compose.onNodeWithText("未能刷新阅读状态").assertIsDisplayed()
        compose.onAllNodesWithText("Sam").assertCountEquals(2)
        assertTrue(compose.onNodeWithText("@sam:a", useUnmergedTree = true).getUnclippedBoundsInRoot().top <
            compose.onNodeWithText("@sam:b", useUnmergedTree = true).getUnclippedBoundsInRoot().top)
        compose.onNodeWithText("@sam:a").assertIsDisplayed()
        compose.onNodeWithText("@sam:b").assertIsDisplayed()
        compose.onNodeWithText("重试").performClick()
        compose.onNodeWithText("未能刷新阅读状态").assertDoesNotExist()
        compose.onNodeWithText("完成").performClick()
        compose.runOnIdle {
            assertEquals(2, count)
            assertTrue(closed)
        }
    }

    @Test fun changingTextKeepsOnlyTheLatestBodyAndAction() {
        var selected = ""
        val body = mutableStateOf("收到")
        compose.setContent {
            val snapshot = body.value
            AppTheme { MessageText(snapshot, mine = false) { selected = snapshot } }
        }
        compose.onNodeWithText("收到").assertIsDisplayed()
        compose.runOnIdle { body.value = "收到补充" }
        compose.onNodeWithText("收到").assertDoesNotExist()
        compose.onNodeWithText("收到补充").performClick()
        compose.runOnIdle {
            assertEquals("收到补充", selected)
            body.value = "已完成核对"
        }
        compose.onNodeWithText("收到补充").assertDoesNotExist()
        compose.onNodeWithText("已完成核对").performTouchInput { longClick() }
        compose.runOnIdle { assertEquals("已完成核对", selected) }
    }

    @Test fun longPressOnRenderedMarkdownOpensMessageActionsOnce() {
        var opened = 0
        compose.setContent {
            AppTheme { MarkdownText("**已受理**，正在执行", Modifier.testTag("run-text")) { opened++ } }
        }
        compose.onNodeWithTag("run-text").performTouchInput { longClick() }
        compose.runOnIdle { assertEquals(1, opened) }
    }

    @Test fun pendingDecisionExpiresWithoutFakingCompletionOrLosingStepExpansion() {
        val pending = mutableStateOf(listOf(PendingDecision("等待答复", null)))
        val call = buildJsonObject { put("type", "tool_call"); put("tool_name", "bash"); put("status", "succeeded") }
        compose.setContent {
            AppTheme { RunSteps(listOf(call), true, pendingLabel(pending.value) ?: "进行中") }
        }
        compose.onNodeWithText("等待答复").performClick()
        compose.onAllNodesWithText("运行命令").assertCountEquals(2)
        compose.runOnIdle { pending.value = listOf(PendingDecision("等待回执", System.currentTimeMillis() + 1200)) }
        compose.onNodeWithText("等待回执").assertExists()
        compose.waitUntil(4000) { compose.onAllNodesWithText("等待回执").fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("1 步 · 1 次工具").assertIsDisplayed()
        compose.onNodeWithText("运行命令").assertIsDisplayed()
        compose.onNodeWithText("进行中").assertExists()
        compose.onNodeWithContentDescription("已完成").assertExists()
        compose.onNodeWithText("已结束").assertDoesNotExist()
        compose.runOnIdle { pending.value = listOf(PendingDecision("等待执行更新", null)) }
        compose.onNodeWithText("等待执行更新").assertIsDisplayed()
        compose.onNodeWithText("进行中").assertDoesNotExist()
        compose.onNode(hasStateDescription("已展开")).assertExists()
        compose.runOnIdle { pending.value = emptyList() }
        compose.onNodeWithText("进行中").assertIsDisplayed()
    }

    @Test fun toolDetailsRetainExpansionWhenResultArrivesAndCopyUnabridgedOutput() {
        val output = "line\n".repeat(90) + "last"
        var running by mutableStateOf(true)
        var clipboard: android.content.ClipboardManager? = null
        var original: android.content.ClipData? = null
        compose.setContent {
            clipboard = androidx.compose.ui.platform.LocalContext.current.getSystemService(android.content.ClipboardManager::class.java)
            val step = buildJsonObject {
                put("tool_name", "bash"); put("tool_call_id", "cmd"); put("type", "tool_call")
                put("status", if (running) "running" else "succeeded")
                putJsonObject("arguments") { put("command", "echo") }
                if (!running) put("result", output)
            }
            AppTheme {
                RunSteps(listOf(step), running)
            }
        }
        compose.onNodeWithText("1 步 · 1 次工具").performClick()
        compose.onNodeWithText("echo").performClick()
        compose.onNodeWithText("复制参数").assertExists()
        compose.runOnIdle { running = false }
        compose.onNodeWithText("展开全文").performClick()
        compose.onNodeWithText("收起内容").performClick()
        compose.runOnIdle { original = clipboard?.primaryClip }
        try {
            compose.onNodeWithText("复制结果").performClick()
            compose.runOnIdle { assertEquals(output, clipboard?.primaryClip?.getItemAt(0)?.text?.toString()) }
        } finally {
            compose.runOnIdle {
                original?.let { clipboard?.setPrimaryClip(it) } ?: run {
                    if (android.os.Build.VERSION.SDK_INT >= 28) clipboard?.clearPrimaryClip()
                }
            }
        }
    }

    @Test fun fileScopeSearchAndActionsShareOneRow() {
        val model = offlineModel()
        compose.setContent { AppTheme { WorkspaceFilesScreen(model) } }
        val search = compose.onNode(hasSetTextAction()).assertHeightIsAtLeast(48.dp).getUnclippedBoundsInRoot()
        compose.onNodeWithText("根目录").assertDoesNotExist()
        val root = compose.onNodeWithText("个人文件").assertHeightIsAtLeast(48.dp).getUnclippedBoundsInRoot()
        val refresh = compose.onNodeWithContentDescription("文件操作").assertHeightIsAtLeast(48.dp).getUnclippedBoundsInRoot()
        assertEquals(root.top, search.top)
        assertEquals(search.top, refresh.top)
        assertTrue(root.right <= search.left && search.right <= refresh.left)
        compose.onNodeWithContentDescription("文件操作").performClick()
        compose.onNodeWithText("新建文件夹").assertExists()
        compose.onNodeWithText("上传文件").assertExists()
        compose.onNodeWithText("刷新").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("x")
        compose.onNodeWithContentDescription("清空搜索").performClick()
        compose.onNode(hasSetTextAction()).assertTextEquals("")
    }

    @Test fun taskSearchKeepsAFullTouchTargetWithoutAddingAnotherLine() {
        val model = offlineModel()
        compose.setContent { AppTheme { Dashboard(AppState(selectedTab = 2), model) } }
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithContentDescription("搜索任务").performClick()
        val search = compose.onNode(hasSetTextAction())
        search.assertHeightIsEqualTo(48.dp)
        search.performTextInput("team")
        search.assertTextContains("team")
        compose.onNodeWithText("无筛选结果").assertIsDisplayed()
    }

    @Test fun toolOutputCollapsesByRenderedLinesEvenWithoutNewlines() {
        val output = "需要检查的执行结果".repeat(39)
        val step = buildJsonObject {
            put("type", "tool_call"); put("tool_name", "bash"); put("status", "succeeded")
            put("result", output)
        }
        compose.setContent { AppTheme { Box(Modifier.width(300.dp)) { RunSteps(listOf(step), false) } } }
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNode(hasStateDescription("详情已收起")).performClick()
        val folded = compose.onNodeWithText(output).getUnclippedBoundsInRoot().let { it.bottom - it.top }
        compose.onNodeWithText("展开全文").assertIsDisplayed().performClick()
        assertTrue(compose.onNodeWithText(output).getUnclippedBoundsInRoot().let { it.bottom - it.top } > folded)
        compose.onNodeWithText("收起内容").performClick()
        compose.onNodeWithText(output).assertHeightIsEqualTo(folded)
    }

    @Test fun chatTextUsesSixteenSpOnBothSides() {
        compose.setContent { AppTheme {
            androidx.compose.foundation.layout.Column {
                MessageText("我的问题", true) {}
                MessageText("对方的回复", false) {}
            }
        } }
        for (text in listOf("我的问题", "对方的回复")) {
            val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            compose.onNodeWithText(text, useUnmergedTree = true)
                .performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(16f, layouts.single().layoutInput.style.fontSize.value)
        }
    }

    @Test fun renderedMentionUsesTheExactMatrixIDAndLeavesLinksAndCodeAlone() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val message = ChatMessage("event", "@agent:s", 0, "", buildJsonObject {
            putJsonObject("m.mentions") { putJsonArray("user_ids") { add(JsonPrimitive("@alex:one")) } }
        })
        val members = mapOf("@alex:one" to "甲同事", "@alex:two" to "乙同事")
        var selected: String? = null
        val mentions = MessageMentions(members, message) { selected = it }
        val markdown = markdownRenderer(context, false).toMarkdown(
            "请 @alex:two 和 @alex，保留 `@alex:two`、name@alex:two、[@alex:two](https://example.com)。"
        )
        val rendered = mentions.render(markdown, android.graphics.Color.BLUE)
        assertEquals("请 @乙同事 和 @甲同事，保留 @alex:two、name@alex:two、@alex:two。", rendered.toString().replace("\u00a0", ""))
        val span = rendered.getSpans(2, 6, android.text.style.ClickableSpan::class.java).first()
        InstrumentationRegistry.getInstrumentation().runOnMainSync { span.onClick(android.view.View(context)) }
        assertEquals("@alex:two", selected)
    }

    @Test fun draggingHandleDoesNotOpenOrClearTheTaskIndicator() {
        var panel by mutableStateOf("")
        compose.setContent { AppTheme { ConversationHandle(true) { panel = it } } }
        compose.onNodeWithContentDescription("收起右侧工具栏").performClick()
        compose.onNodeWithContentDescription("会话文件").assertDoesNotExist()
        compose.onNodeWithContentDescription("会话任务，有更新").assertDoesNotExist()
        val handle = compose.onNodeWithContentDescription("右侧工具栏，有任务更新")
        val y = handle.fetchSemanticsNode().boundsInRoot.top
        handle.performTouchInput { swipe(center, center.copy(y = center.y + 140f)) }
        assertTrue(handle.fetchSemanticsNode().boundsInRoot.top > y)
        handle.performClick()
        compose.onNodeWithContentDescription("会话文件").performClick()
        compose.runOnIdle { assertEquals("文件", panel) }
        compose.onNodeWithContentDescription("会话任务，有更新").performClick()
        compose.runOnIdle { assertEquals("任务", panel) }
    }

    @Test fun overviewLeavesCompositionAndKeepsItsOwnStateAcrossTabs() {
        var selected by mutableIntStateOf(0)
        compose.setContent {
            AppTheme {
                TaskPage(selected) { tab ->
                    if (tab == 0) {
                        var visible by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
                        androidx.compose.foundation.layout.Column {
                            Action("任务说明") { visible = true }
                            if (visible) { Text("概要内容"); MarkdownText("**任务描述**") }
                        }
                    } else Text(if (tab == 1) "节点列表" else "事件列表")
                }
            }
        }
        compose.onNodeWithText("任务说明").performClick()
        for (tab in listOf(1, 2, 1, 2)) {
            compose.runOnIdle { selected = tab }
            compose.onNodeWithText("概要内容").assertDoesNotExist()
            compose.onNodeWithText(if (tab == 1) "节点列表" else "事件列表").assertIsDisplayed()
        }
        compose.runOnIdle { selected = 0 }
        compose.onNodeWithText("概要内容").assertIsDisplayed()
    }

    @Test fun taskActionsWrapBelowTabsWhenWidthIsLimited() {
        var page by mutableIntStateOf(0)
        compose.setContent {
            AppTheme {
                Box(Modifier.width(270.dp)) {
                    TaskTabs(page, { page = it }) {
                        repeat(3) { Text("操作$it", Modifier.width(48.dp).height(48.dp)) }
                    }
                }
            }
        }
        compose.onNodeWithText("事件").performClick()
        compose.runOnIdle { assertEquals(2, page) }
        val first = compose.onNodeWithText("操作0").fetchSemanticsNode().boundsInRoot
        assertTrue(first.top >= compose.onNodeWithText("事件").fetchSemanticsNode().boundsInRoot.bottom)
        compose.onNodeWithText("操作2").assertIsDisplayed()
    }

    @Test fun stopDoesNotToggleTheSteps() {
        var stops = 0
        val call = buildJsonObject { put("type", "tool_call"); put("tool_name", "read_file") }
        compose.setContent { AppTheme { RunSteps(listOf(call), true, "执行中", stop = { stops++ }) } }
        compose.onNodeWithText("停止").performClick()
        compose.onNode(hasStateDescription("已收起")).assertExists()
        compose.onNodeWithText("执行中").performClick()
        compose.onNode(hasStateDescription("已展开")).assertExists()
        compose.runOnIdle { assertEquals(1, stops) }
    }

    @Test fun completedCallsUseOneLineAndOmitZeroFailures() {
        val calls = List(3) { buildJsonObject {
            put("type", "tool_call"); put("status", "succeeded"); put("tool_name", "read_file")
        } }
        compose.setContent { AppTheme { Box(Modifier.width(300.dp)) { RunSteps(calls, false) } } }
        compose.onNodeWithText("0 次失败", substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("执行过程").assertIsDisplayed()
        compose.onNodeWithText("3 步 · 3 次工具").assertIsDisplayed()
        compose.onNode(hasStateDescription("已收起")).assertHeightIsEqualTo(48.dp).performClick()
        compose.onAllNodes(hasStateDescription("详情已收起")).assertCountEquals(3)
    }

    @Test fun thoughtGapSharesTheToolTimeColumn() {
        val tool = buildJsonObject {
            put("type","tool_call"); put("tool_name","execute_command"); put("status","succeeded")
            put("started_at",1000); put("finished_at",1083)
        }
        val thought = buildJsonObject { put("type","thinking"); put("content","检查状态"); put("step_interval_ms",1692) }
        compose.setContent { AppTheme { RunSteps(listOf(tool, thought), false) } }
        compose.onNodeWithContentDescription("执行过程").performClick()
        compose.onNodeWithText("查看思考").assertDoesNotExist()
        fun left(text: String) = compose.onNodeWithText(text, useUnmergedTree = true).getUnclippedBoundsInRoot().left
        assertEquals(left("83ms"),left("1.7s"))
        compose.onNodeWithContentDescription("距上一步结束 1692 毫秒", useUnmergedTree = true).assertExists()
        val terminal = compose.onNodeWithContentDescription("终端", useUnmergedTree = true).assertIsDisplayed()
        val bulb = compose.onNodeWithContentDescription("思考", useUnmergedTree = true).assertIsDisplayed()
        assertEquals(bulb.getUnclippedBoundsInRoot().left, terminal.getUnclippedBoundsInRoot().left)
        assertTrue(left("检查状态") >= bulb.getUnclippedBoundsInRoot().right)
    }

    @Test fun liveThoughtAndCommandStaySeparateThroughCompletion() {
        val thought = buildJsonObject {
            put("type", "thinking")
            putJsonObject("payload") { put("text", "检查模型配置\n核对支持的参数") }
        }
        var active by mutableStateOf(true)
        compose.setContent {
            val command = buildJsonObject {
                put("type", "tool_call"); put("tool_name", "exec_command"); put("tool_call_id", "cmd")
                put("status", if (active) "running" else "succeeded")
                putJsonObject("arguments") { put("command", "agt gateway models list") }
                if (!active) { put("started_at", 1000); put("finished_at", 1083) }
            }
            AppTheme { RunSteps(listOf(thought, command), active) }
        }
        compose.onNodeWithText("2 步 · 1 次工具").performClick()
        val summary = compose.onNodeWithText("检查模型配置", useUnmergedTree = true)
        val command = compose.onNodeWithText("agt gateway models list", useUnmergedTree = true)
        val icon = compose.onNodeWithContentDescription("终端", useUnmergedTree = true)
        assertTrue(summary.assertIsDisplayed().getUnclippedBoundsInRoot().bottom <= command.assertIsDisplayed().getUnclippedBoundsInRoot().top)
        val bulb = compose.onNodeWithContentDescription("思考", useUnmergedTree = true)
        assertEquals(icon.getUnclippedBoundsInRoot().left, bulb.getUnclippedBoundsInRoot().left)
        assertEquals(command.getUnclippedBoundsInRoot().left, summary.getUnclippedBoundsInRoot().left)
        summary.performClick()
        compose.onNodeWithText("复制参数").assertDoesNotExist()
        compose.runOnIdle { active = false }
        val full = compose.onNodeWithText("检查模型配置\n核对支持的参数", useUnmergedTree = true).assertIsDisplayed()
        assertEquals(icon.getUnclippedBoundsInRoot().left, bulb.getUnclippedBoundsInRoot().left)
        assertEquals(command.getUnclippedBoundsInRoot().left, full.getUnclippedBoundsInRoot().left)
        command.performClick()
        compose.onNodeWithText("复制参数").assertIsDisplayed()
        full.assertIsDisplayed()
    }

    @Test fun historicalGroupTextExpandsAndCollapses() {
        compose.setContent { AppTheme { MessageText("分镜与制作要求\n".repeat(10), mine = false, historical = true) {} } }
        compose.onNodeWithText("展开全文").performClick()
        compose.onNodeWithText("收起").performClick()
        compose.onNodeWithText("展开全文").assertIsDisplayed()
    }

    @Test fun mixedStepsShowThinkingInOrder() {
        val thought = buildJsonObject { put("type", "thinking"); put("content", "检查上下文") }
        val tool = buildJsonObject {
            put("type", "tool_call"); put("status", "failed"); put("tool_name", "teamharness.task")
            putJsonObject("arguments") { put("action", "create") }
            put("error", "缺少任务标题")
        }
        compose.setContent { AppTheme { RunSteps(listOf(thought, tool), false) } }
        compose.onNodeWithContentDescription("1 次工具调用失败").assertDoesNotExist()
        compose.onNodeWithContentDescription("执行过程").performClick()
        compose.onNodeWithText("缺少任务标题").assertDoesNotExist()
        compose.onNodeWithContentDescription("1 次工具调用失败").assertExists()
        compose.onNodeWithText("查看思考").assertDoesNotExist()
        val thinking = compose.onNodeWithText("检查上下文").assertIsDisplayed().getUnclippedBoundsInRoot()
        val step = compose.onNodeWithText("创建任务")
        assertTrue(thinking.bottom <= step.getUnclippedBoundsInRoot().top)
        step.performClick()
        compose.onNodeWithText("创建任务 · teamharness.task").assertIsDisplayed()
        compose.onNodeWithText("检查上下文").assertIsDisplayed()
        compose.onNodeWithText("复制参数").assertIsDisplayed()
    }

    @Test fun shortToolFieldsShareTheCopyRowAndKeepFullTouchTargets() {
        val step = buildJsonObject {
            put("type", "tool_call"); put("tool_name", "bash"); put("status", "succeeded")
            putJsonObject("arguments") { put("command", "echo") }
            put("result", "ok")
        }
        compose.setContent { AppTheme { RunSteps(listOf(step), false) } }
        compose.onNode(hasStateDescription("已收起")).assertHeightIsEqualTo(48.dp).performClick()
        compose.onNodeWithText("echo").assertHeightIsEqualTo(26.dp).performClick()
        for ((label, value) in listOf("参数" to """{"command":"echo"}""", "结果" to "ok")) {
            val copy = compose.onNodeWithText("复制$label").assertHeightIsAtLeast(48.dp).assertWidthIsAtLeast(48.dp)
            val text = compose.onNodeWithText(value).getUnclippedBoundsInRoot()
            val bounds = copy.getUnclippedBoundsInRoot()
            assertTrue(text.bottom <= bounds.bottom && text.right <= bounds.left)
        }
    }

    @Test fun toolGroupAnnouncesExpansionAndKeepsTheCurrentOperationVisible() {
        val tools = listOf("bash", "github-dev-team.search_code").mapIndexed { i, name ->
            buildJsonObject {
                put("type", "tool_call"); put("tool_name", name)
                put("status", if (i == 0) "failed" else "running")
                if (i == 1) putJsonObject("arguments") { put("query", "public API") }
            }
        }
        compose.setContent { AppTheme { RunSteps(tools, true) } }
        compose.onNodeWithText("GitHub · 搜索代码 public API").assertExists()
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNodeWithContentDescription("1 次工具调用失败").assertExists()
        compose.onNodeWithText("GitHub · 搜索代码 public API").assertIsDisplayed()
        compose.onNodeWithContentDescription("失败").assertExists()
        compose.onNodeWithContentDescription("进行中").assertExists()
        compose.onNode(hasStateDescription("已展开")).performClick()
        compose.onNodeWithText("运行命令").assertDoesNotExist()
    }

    @Test fun expandedFailureNearTheBottomShowsItsReasonBeforeTheArguments() {
        val steps = List(10) { index -> buildJsonObject {
            put("type", "tool_call"); put("tool_call_id", "reused"); put("tool_name", "step$index")
            put("status", if (index == 4) "failed" else "succeeded")
            putJsonObject("arguments") { put("path", "file$index") }
            if (index == 4) putJsonObject("result") { put("message", "找不到文件") }
        } }
        compose.setContent { AppTheme { RunSteps(steps, false) } }
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNodeWithText("工具调用 · file4").performClick()
        val summary = compose.onNodeWithText("找不到文件").assertIsDisplayed().getUnclippedBoundsInRoot()
        val args = compose.onNodeWithText("复制参数").assertIsDisplayed().getUnclippedBoundsInRoot()
        assertTrue(summary.bottom <= args.top)
        compose.onNodeWithText("复制结果").assertIsDisplayed()
    }

    @Test fun deploymentSummaryKeepsTheFullRequestAvailable() {
        val prompt = "            请部署小队 debate-cup，持久记录请求 00000000-0000-4000-8000-000000000001。" +
            "按官网清单 https://agentteams.cloud/skills/debate-squad/manifest.json 版本 1.0.1 的以下快照执行。\n\n- debate-cup-leader"
        compose.setContent { AppTheme { MessageText(prompt, true, manager = true) {} } }
        compose.onNodeWithText("debate-cup-leader", substring = true).assertDoesNotExist()
        compose.onNodeWithText("部署小队 · debate-cup").performClick()
        compose.onNodeWithText("debate-cup-leader", substring = true).assertIsDisplayed()
        compose.onNodeWithText("关闭").performClick()
        compose.onNodeWithText("部署小队 · debate-cup").assertIsDisplayed()
    }

    @Test fun myTeamsShowsOnlyGroupConversationEvenWithTaskAndSourceRooms() {
        val team = Team("red", "红队", teamRoomID = "!group:s")
        val task = BoardTask("red//t", "t", "", "red", "报告", "独立任务", "completed", "qa", "!task:s", null,
            executionRoomId = "!task:s", sourceRoomId = "!source:s")
        val rooms = listOf(ChatRoom("!group:s", "红队群"), ChatRoom("!task:s", "协作群"), ChatRoom("!source:s", "来源群"))
        val state = AppState(teams = listOf(team), tasks = listOf(task), matrix = MatrixState(rooms = rooms.associateBy { it.id }))
        val model = offlineModel()
        compose.setContent { AppTheme { Dashboard(state.copy(selectedTab = 1), model) } }
        compose.onNodeWithText("红队").performClick()
        compose.onNodeWithText("团队群聊").assertIsDisplayed()
        compose.onAllNodesWithText("红队").assertCountEquals(1)
        compose.onNodeWithText("搜索团队或房间").assertDoesNotExist()
        compose.onNodeWithText("成员与角色").assertDoesNotExist()
        compose.onNodeWithText("工作台").assertDoesNotExist()
        compose.onNodeWithText("任务协作房间").assertDoesNotExist()
        compose.onNodeWithText("来源群").assertDoesNotExist()
        compose.onNodeWithText("报告").assertDoesNotExist()
        assertTrue(state.canAccessRoom("!task:s"))
        compose.onNodeWithContentDescription("返回").performClick()
        compose.onNodeWithText("工作台").assertIsDisplayed()
        compose.onNodeWithText("团队群聊").assertDoesNotExist()
    }

    @Test fun teamPageShowsJoinedMembersAndRolesBelowGroupConversation() {
        val team = Team("red", "红队", admin = Team.Member("admin", matrixUserId = "@me:s"),
            teamRoomID = "!group:s", leaderName = "lead", description = "负责交付")
        val room = ChatRoom("!group:s", "红队群", members = mapOf("@me:s" to "小王", "@lead:s" to "Lead", "@dev:s" to "Dev"))
        val state = AppState(session = AccountSession("matrix", "controller", "", "@me:s"), selectedTab = 1,
            teams = listOf(team), matrix = MatrixState(rooms = mapOf(room.id to room)), workers = listOf(
                Assistant("lead", matrixUserID = "@lead:s"), Assistant("dev", matrixUserID = "@dev:s", runtime = "codex", skills = listOf("dev-squad-developer"))))
        val model = offlineModel()
        compose.setContent { AppTheme { Dashboard(state, model) } }
        compose.onNodeWithText("红队").performClick()
        compose.onNodeWithText("暂无消息").assertIsDisplayed()
        assertEquals(listOf("dev", "lead", "me"), state.groupAvatars(team).map { it.name })
        compose.onNode(hasText("小王") and hasText("团队管理员")).assertIsDisplayed()
        compose.onNode(hasText("lead") and hasText("Leader")).assertIsDisplayed()
        compose.onNodeWithText("负责交付").assertIsDisplayed()
        compose.onNodeWithText("人类成员").assertIsDisplayed()
        compose.onNode(hasText("dev") and hasText("Worker") and hasText("Codex") and hasText("负责功能开发和问题修复。")).assertIsDisplayed()
        compose.onNode(hasText("团队群聊") and hasClickAction()).performClick()
        compose.runOnIdle { assertEquals("!group:s", model.state.value.selectedRoom?.id) }
    }

    @Test fun parallelChildrenFollowFourRowsAndKeepDetailsAcrossSharedWait() {
        val names = listOf("Avicenna", "Raman", "Herschel", "Helmholtz", "Halley")
        var done by mutableStateOf(false)
        compose.setContent {
            val calls = names.mapIndexed { index, name -> buildJsonObject {
                put("type", "tool_call"); put("tool_call_id", "spawn$index"); put("tool_name", "spawn_agent"); put("status", "succeeded")
                putJsonArray("subagents") { addJsonObject {
                    put("id", "id$index"); put("name", name); put("status", "running")
                    put("task", "核对第${index + 1}份场地报价中的设备费和服务费")
                } }
            } }.toMutableList()
            if (done) calls.add(buildJsonObject {
                put("type", "tool_call"); put("tool_call_id", "wait"); put("tool_name", "wait_agent"); put("status", "succeeded")
                putJsonArray("subagents") { names.indices.forEach { index ->
                    addJsonObject { put("id", "id$index"); put("status", "completed") }
                } }
            })
            AppTheme { Box(Modifier.width(288.dp)) { RunSteps(calls, !done, stop = {}) } }
        }
        compose.onNodeWithText(names.first()).assertIsNotDisplayed()
        names.drop(1).forEach { compose.onNodeWithText(it).assertIsDisplayed().assertHeightIsEqualTo(26.dp) }
        val header = compose.onNodeWithText("5 步 · 5 次工具 · 5 个子智能体工作中", useUnmergedTree = true)
        val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
        header.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertFalse(layouts.single().isLineEllipsized(0))
        compose.onNodeWithText("Raman").performClick()
        compose.runOnIdle { done = true }
        compose.onNodeWithText("6 步 · 6 次工具 · 5 个子智能体").assertIsDisplayed()
        compose.onNode(hasText("Raman") and hasText("已完成") and hasStateDescription("已展开")).assertIsDisplayed()
        compose.onNodeWithText("Raman").assertHeightIsEqualTo(22.dp)
        for (title in listOf("创建子智能体", "等待子智能体")) {
            val result = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            compose.onNodeWithText(title, useUnmergedTree = true)
                .performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(result) }
            assertTrue(result.single().layoutInput.style.fontSize.value <= layouts.single().layoutInput.style.fontSize.value)
        }
        compose.onAllNodes(hasStateDescription("详情已收起")).assertCountEquals(2)
    }

    @Test fun childProgressStaysInOneOpenRowThroughCompletion() {
        var done by mutableStateOf(false)
        compose.setContent {
            val calls = List(if (done) 2 else 1) { i -> buildJsonObject {
                put("type", "tool_call"); put("tool_call_id", "child$i")
                put("tool_name", if (i == 0) "spawn_agent" else "wait_agent")
                putJsonArray("subagents") { addJsonObject {
                    put("id", "one"); put("name", "Raman")
                    if (i == 0) put("task", "核对报价")
                    put("status", if (i == 0) "running" else "completed")
                } }
            } }
            AppTheme { RunSteps(calls, !done) }
        }
        compose.onNodeWithText("1 步 · 1 次工具 · 1 个子智能体工作中").assertIsDisplayed()
        compose.onNodeWithText("Raman").performClick()
        compose.runOnIdle { done = true }
        compose.onNodeWithText("2 步 · 2 次工具 · 1 个子智能体").assertIsDisplayed()
        compose.onNode(hasText("Raman") and hasText("核对报价") and hasText("已完成") and
            hasStateDescription("已展开")).assertIsDisplayed()
        compose.onAllNodes(hasStateDescription("详情已收起")).assertCountEquals(2)
    }

    @Test fun liveToolWindowFollowsFourRowsAndPreservesExplicitExpansion() {
        val model = offlineModel()
        var size by mutableStateOf(5)
        var active by mutableStateOf(true)
        compose.setContent {
            val calls = List(size) { i -> buildJsonObject {
                put("type", "tool_call"); put("tool_call_id", "t$i"); put("tool_name", "tool$i")
                put("status", if (active && i == size - 1) "running" else "succeeded")
                put("result", "返回值$i")
            } }
            val process = ChatMessage("step", "@bot:test", 1, "", buildJsonObject {
                putJsonObject("org.agentteams.run") { put("blocks", JsonArray(calls)) }
            })
            val message = if (active) process else ChatMessage("answer", "@bot:test", 2, "已交付", buildJsonObject {},
                runProcess = process, previewId = "preview", completed = true)
            AppTheme {
                LazyColumn {
                    item(key = message.timelineKey) {
                        RunContent(message, AppState(), model, null, false, if (active) "执行中" else null, null, {}) {}
                    }
                }
            }
        }
        compose.onNodeWithText("工具调用 · tool0").assertIsNotDisplayed()
        for (i in 1..4) compose.onNodeWithText("工具调用 · tool$i").assertIsDisplayed()
        compose.runOnIdle { size = 6 }
        compose.onNodeWithText("工具调用 · tool1").assertIsNotDisplayed()
        compose.onNodeWithText("工具调用 · tool5").assertIsDisplayed()
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNodeWithText("工具调用 · tool5").performClick()
        compose.onNode(hasStateDescription("详情已展开")).assertIsDisplayed()
        compose.runOnIdle { size = 7 }
        compose.onNode(hasStateDescription("详情已展开")).assertIsDisplayed()
        compose.onNodeWithText("返回值5").assertExists()
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed()
        compose.onNodeWithText("返回值5").assertIsDisplayed()
        compose.runOnIdle { active = false }
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed()
        compose.onNodeWithText("返回值5").assertIsDisplayed()
    }

    @Test fun longToolListKeepsTheReplyVisibleAndCanReachEveryCall() {
        val steps = List(92) { index -> buildJsonObject {
            put("type", "tool_call"); put("tool_call_id", "t$index"); put("tool_name", "tool$index")
            put("status", if (index == 91) "running" else "succeeded")
            put("result", "结果$index")
        } }
        var focus by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                LazyColumn(Modifier.height(440.dp), reverseLayout = true) {
                    item { Text("后续回复") }
                    item { RunSteps(steps, true, focusedCall = focus) }
                }
            }
        }
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNode(hasText("工具调用 · tool91") and hasStateDescription("详情已收起")).assertIsDisplayed()
        compose.onNodeWithText("后续回复").assertIsDisplayed()
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed()
        assertTrue(compose.onAllNodes(hasStateDescription("详情已收起")).fetchSemanticsNodes().size < 12)
        val calls = compose.onNode(hasScrollToIndexAction() and hasAnyAncestor(hasScrollToIndexAction()))
        calls.performScrollToIndex(41)
        compose.onNodeWithText("工具调用 · tool41").assertIsDisplayed().performClick()
        compose.onNodeWithText("结果41").assertIsDisplayed()
        calls.performScrollToIndex(0)
        compose.onNodeWithText("工具调用 · tool0").assertIsDisplayed()
        compose.runOnIdle { focus = "t41" }
        compose.onNodeWithText("结果41").assertIsDisplayed()
        compose.runOnIdle { focus = null }
        compose.onNodeWithText("结果41").assertIsDisplayed()
        compose.onNode(hasStateDescription("已展开")).performClick()
        compose.onNodeWithText("后续回复").assertIsDisplayed()
        compose.onNodeWithText("结果41").assertDoesNotExist()
    }

    @Test fun locatedCallIsVisibleInALongReversedTimelineAndRemainsExpanded() {
        val steps = List(24) { index -> buildJsonObject {
            put("type", "tool_call"); put("tool_call_id", "t$index"); put("tool_name", "tool$index")
            put("status", "succeeded")
        } }
        var selected by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.lazy.LazyColumn(reverseLayout = true) {
                    item { RunSteps(steps, false, focusedCall = selected) }
                }
            }
        }
        compose.onNode(hasStateDescription("已收起")).performClick()
        compose.onNode(hasStateDescription("已展开")).assertIsDisplayed().performClick()
        compose.runOnIdle { selected = "t6" }
        compose.onNodeWithText("工具调用 · tool6").assertIsDisplayed()
        compose.runOnIdle { selected = null }
        compose.onNodeWithText("工具调用 · tool6").assertIsDisplayed()
    }

    @Test fun settledQuestionShowsTheQuestionAndRevealsTheReceiptOnSearch() {
        val question = QuestionRequest("q", "room", "event", "@bot:s",
            listOf(HumanQuestion("format", "交付格式", emptyList(), false)), null)
        val (body, extra) = question.response(emptyMap(), mapOf("format" to "PDF"), "@me:s")!!
        val response = ChatMessage("response", "@me:s", 1, body, extra)
        val receipt = ChatMessage("end", question.sender, 2, "Question answered", json.parseToJsonElement(
            """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","status":"answered"}]}}"""
        ).jsonObject)
        var focus by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme { RoomQuestion(question, "@me:s", listOf(response, receipt), false, false, true,
                listOf(receipt), focus) { _, _, _ -> error("already answered") } }
        }
        compose.onNodeWithText("交付格式").assertIsDisplayed()
        compose.onNodeWithText("已答复").assertHeightIsEqualTo(48.dp)
        compose.onNodeWithText("PDF").assertDoesNotExist()
        val ack = compose.onNodeWithText("Question answered", substring = true)
        ack.assertDoesNotExist()
        compose.runOnIdle { focus = receipt.id }
        ack.assertIsDisplayed()
        compose.onNodeWithText("PDF").assertIsDisplayed()
        compose.onNodeWithText("提交答复").assertDoesNotExist()
        compose.onNodeWithText("已答复").performClick()
        ack.assertDoesNotExist()
    }

    @Test fun conflictingDeviceSubmissionsNeverIdentifyAnUnconfirmedWinner() {
        val ask = QuestionRequest("q", "room", "event", "@bot:s", listOf(
            HumanQuestion("scope", "开放范围", emptyList(), false)
        ), null)
        fun reply(id: String, text: String): ChatMessage {
            val (body, extra) = ask.response(emptyMap(), mapOf("scope" to text), "@me:s")!!
            return ChatMessage(id, "@me:s", 10, body, extra)
        }
        val receipt = ChatMessage("end", ask.sender, 30, "", json.parseToJsonElement(
            """{"org.agentteams.run":{"version":"1","blocks":[{"type":"confirmation","confirmation_id":"q","status":"answered"}]}}"""
        ).jsonObject)
        var messages by mutableStateOf(listOf(reply("1", "本团队"), reply("retry", "本团队")))
        compose.setContent {
            AppTheme { RoomQuestion(ask, "@me:s", messages, false, false, true) { _, _, _ -> error("duplicate") } }
        }
        compose.onNodeWithText("本团队").assertIsDisplayed()
        compose.runOnIdle { messages = messages + reply("2", "所有人") }
        compose.onNodeWithText("已提交不同答复").assertIsDisplayed()
        compose.onNodeWithText("已提交，等待运行时确认").assertIsDisplayed()
        compose.runOnIdle { messages = messages + receipt }
        compose.onNodeWithText("已提交不同答复，回执未指明采用哪一份").assertIsDisplayed()
        compose.onNodeWithText("已答复").assertIsDisplayed()
        compose.onNodeWithText("本团队").assertDoesNotExist()
        compose.onNodeWithText("所有人").assertDoesNotExist()
        compose.onNodeWithText("提交答复").assertDoesNotExist()
    }

    @Test fun revisedQuestionDoesNotCarryOverAnAnswerOrSelectionForTheSameOptionId() {
        val original = QuestionRequest("q", "room", "event", "@bot:s", listOf(
            HumanQuestion("scope", "开放范围", listOf(QuestionOption("a", "本团队")), false)
        ), null)
        var request by mutableStateOf(original)
        compose.setContent {
            AppTheme { QuestionCard(request, "@me:s", false, null) { _, _, _ -> true } }
        }
        compose.onNodeWithText("本团队").performClick()
        compose.onNodeWithText("提交答复").assertIsEnabled()
        compose.runOnIdle {
            request = original.copy(questions = listOf(
                HumanQuestion("scope", "新的范围", listOf(QuestionOption("a", "所有人")), false)))
        }
        compose.onNodeWithText("所有人").assertIsNotSelected()
        compose.onNodeWithText("提交答复").assertIsNotEnabled()
        compose.onNodeWithText("所有人").performClick()
        compose.onNodeWithText("提交答复").performClick()
        compose.onNodeWithText("已提交，等待运行时确认").assertExists()
        compose.runOnIdle { request = original }
        compose.onNodeWithText("本团队").assertIsNotSelected()
        compose.onNodeWithText("所有人").assertDoesNotExist()
    }

    @Test fun questionRetryKeepsTheTransactionAndOnlySendsCompleteResponses() {
        val request = QuestionRequest("question", "room", "event", "@bot:s", listOf(
            HumanQuestion("framework", "选择平台", listOf(QuestionOption("a", "Android"), QuestionOption("b", "iOS")), true),
            HumanQuestion("note", "填写说明", emptyList(), false)
        ), null)
        val attempts = mutableListOf<String>()
        var result by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                QuestionCard(request, "@me:s", false, result) { selected, text, txn ->
                    assertEquals(setOf("a", "b"), selected["framework"])
                    assertEquals("QA", text["note"])
                    attempts.add(txn)
                    if (attempts.size > 1) result = "已提交，等待运行时确认"
                    attempts.size > 1
                }
            }
        }
        compose.onNodeWithText("Android").performClick()
        compose.onNodeWithText("iOS").performClick()
        compose.onNodeWithText("提交答复").assertIsNotEnabled()
        compose.onNodeWithText("输入回答").performTextInput("QA")
        compose.onNodeWithText("提交答复").performClick()
        compose.onNodeWithText("重试答复").performClick()
        compose.onNodeWithText("已提交，等待运行时确认").assertExists()
        compose.onNodeWithText("Android；iOS\nQA").assertExists()
        compose.onNodeWithText("提交答复").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(2, attempts.size)
            assertEquals(attempts[0], attempts[1])
        }
    }

    @Test fun questionRestoresTheOtherDevicesAnswerInsteadOfAnUnsentLocalChoice() {
        val request = QuestionRequest("q", "room", "event", "@bot:s", listOf(
            HumanQuestion("scope", "确认范围", listOf(QuestionOption("team", "本团队", "限成员", true),
                QuestionOption("all", "所有人")), false)
        ), null)
        var remote by mutableStateOf<String?>(null)
        var status by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                QuestionCard(request, "@me:s", false, status, remote) { _, _, _ -> error("unintended submit") }
            }
        }
        compose.onNodeWithText("本团队").assertIsSelected()
        compose.onNodeWithText("限成员").assertIsDisplayed()
        compose.onNodeWithText("所有人").performClick().assertIsSelected()
        compose.onNodeWithText("本团队").assertIsNotSelected()
        compose.onNodeWithText("自填").performClick()
        compose.onNodeWithText("提交答复").assertIsNotEnabled()
        compose.onNodeWithText("自行回答").performTextInput("草稿")
        compose.onNodeWithText("所有人").assertIsNotSelected()
        compose.runOnIdle {
            remote = "【干预答复】\n仅开发和测试"
            status = "已提交，等待运行时确认"
        }
        compose.onNodeWithText("仅开发和测试").assertIsDisplayed()
        compose.onNodeWithText("草稿").assertDoesNotExist()
        compose.onNodeWithText("提交答复").assertDoesNotExist()
        compose.runOnIdle { status = "已答复" }
        compose.onNodeWithText("已答复").assertIsDisplayed()
        compose.onNodeWithText("仅开发和测试").assertIsDisplayed()
    }

    @Test fun revisedToolParametersRequireFreshConfirmation() {
        var request by mutableStateOf(Approval("room", "event", "@bot:s", "qwenpaw", "r", "context", "read", "a.md", null, true, severity = "INFO", riskDetails = "只读访问"))
        var writable by mutableStateOf(true)
        compose.setContent {
            AppTheme {
                ApprovalCard(request, false, if (writable) null else "只读") { _, _ -> error("Stale decision") }
            }
        }
        compose.onNodeWithText("INFO").assertIsDisplayed()
        compose.onNodeWithText("只读访问").assertIsDisplayed()
        compose.onNodeWithText("允许本次").performClick()
        compose.onNodeWithText("批准本次").assertIsDisplayed()
        compose.runOnIdle { request = request.copy(parameters = "b.md") }
        compose.onNodeWithText("批准本次").assertDoesNotExist()
        compose.onNodeWithText("拒绝").performClick()
        compose.runOnIdle { writable = false }
        compose.onNodeWithText("只读").assertIsDisplayed()
        compose.runOnIdle { writable = true }
        compose.onNodeWithText("拒绝本次").assertDoesNotExist()
    }

    @Test fun approvalExpiresEvenWithTheDialogOpenAndReceiptTakesPrecedence() {
        val approval = Approval("room", "event", "@bot:s", "codex", "r", "context", "read", "file.md",
            System.currentTimeMillis() + 30_000, true)
        var receipt by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                ApprovalCard(approval, false, requestStatus(receipt, approval.expiresAt, false, true)) { _, _ ->
                    error("An expired request must not be submitted")
                }
            }
        }
        compose.onNodeWithText("查看工具参数").performClick()
        compose.onNodeWithText("file.md").assertExists()
        compose.onNodeWithText("允许本次").performClick()
        compose.onNodeWithText("批准本次").assertExists()
        compose.mainClock.advanceTimeBy(31_000, ignoreFrameDuration = true)
        compose.onNodeWithText("批准本次").assertDoesNotExist()
        compose.onNodeWithText("已超时").assertExists()
        compose.runOnIdle { receipt = "cancelled" }
        compose.onNodeWithText("已取消").assertExists()
    }

    @Test fun inlineReplySkipsOnlyTheSameAgentsProcessAndKeepsOtherQuotes() {
        val user = ChatMessage("u", "@me:s", 1, "问题", buildJsonObject {})
        val tool = ChatMessage("t", "@agent:s", 2, "", buildJsonObject {
            putJsonObject("org.agentteams.run") {
                putJsonArray("blocks") { addJsonObject { put("type", "tool_call") } }
            }
        })
        val reply = ChatMessage("r", tool.sender, 3, "答复", buildJsonObject {
            putJsonObject("m.relates_to") { putJsonObject("m.in_reply_to") { put("event_id", user.id) } }
        })
        val agents = setOf(tool.sender)
        assertEquals("u", listOf(user, tool, reply).inlineReplyAt(2, agents))
        assertEquals("u", listOf(user, reply, reply.copy(id = "next")).inlineReplyAt(2, agents))
        assertNull(listOf(user, tool.copy(sender = "@other:s"), reply).inlineReplyAt(2, agents))
        assertNull(listOf(user, tool.copy(stopped = true), reply).inlineReplyAt(2, agents))
        assertNull(listOf(user, tool, reply).inlineReplyAt(2, emptySet()))
        assertNull(listOf(reply).inlineReplyAt(0, agents))
    }

    @Test fun settledApprovalKeepsItsCommandsInsideTheExpandableRecord() {
        val approval = Approval("room", "ask", "@bot:s", "codex", "0", "ctx", "mcp",
            """{"serverName":"github"}""", null, true)
        val events = listOf(
            ChatMessage("answer", "@me:s", 1, "@bot 批准请求 0", approval.answerContent(true, "@me:s")),
            ChatMessage("ack", "@bot:s", 2, "Codex approval 0: accept.", buildJsonObject {})
        )
        var focus by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme { ApprovalCard(approval, false, "已允许", events, focus) { _, _ -> error("already settled") } }
        }
        val answer = compose.onNodeWithText("@bot 批准请求 0", substring = true)
        val ack = compose.onNodeWithText("Codex approval 0: accept.", substring = true)
        answer.assertDoesNotExist()
        ack.assertDoesNotExist()
        compose.onNodeWithText("工具审批 · github").performClick()
        answer.assertIsDisplayed()
        ack.assertIsDisplayed()
        compose.onNodeWithText("允许本次").assertDoesNotExist()
        compose.onNodeWithText("已允许").performClick()
        ack.assertDoesNotExist()
        compose.runOnIdle { focus = "ack" }
        ack.assertIsDisplayed()
        compose.runOnIdle { focus = null }
        ack.assertIsDisplayed()
    }

    @Test fun approvedToolShowsPromptAndScopeWithoutReopeningTheDecision() {
        val request = Approval("room", "event", "@bot:s", "codex", "0", "context", "mcp",
            """{"serverName":"github"}""", 1, true, "Allow this tool?")
        compose.setContent {
            AppTheme {
                ApprovalCard(request, false, requestStatus("approved", 1, true, true)) { _, _ -> error("settled") }
            }
        }
        compose.onNodeWithText("Allow this tool?").assertDoesNotExist()
        compose.onNodeWithText("已允许").assertHeightIsEqualTo(48.dp).performClick()
        compose.onNodeWithText("Allow this tool?").assertExists()
        compose.onNodeWithText("github").assertExists()
        compose.onNodeWithText("已允许").assertExists()
        compose.onNodeWithText("允许本次").assertDoesNotExist()
        compose.onNodeWithText("拒绝").assertDoesNotExist()
        compose.onNodeWithText("查看工具参数").performClick()
        compose.onNodeWithText(request.parameters).assertExists()
        compose.onNodeWithText("收起参数").performClick()
        compose.onNodeWithText(request.parameters).assertDoesNotExist()
    }

    @Test fun rejectionWaitsForRuntimeReceipt() {
        val approval = Approval("room", "event", "@bot:s", "codex", "r", "context", "read", "", null, true)
        var sent by mutableStateOf(false)
        var receipt by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                ApprovalCard(approval, false, requestStatus(receipt, null, sent, true)) { approved, _ ->
                    assertFalse(approved)
                    sent = true
                    true
                }
            }
        }
        compose.onNodeWithText("拒绝").performClick()
        compose.onNodeWithText("拒绝本次").performClick()
        compose.onNodeWithText("已提交，等待运行时确认").assertExists()
        compose.onNodeWithText("已拒绝").assertDoesNotExist()
        compose.runOnIdle { receipt = "rejected" }
        compose.onNodeWithText("已拒绝").assertExists()
        compose.onNodeWithText("允许本次").assertDoesNotExist()
    }
}
