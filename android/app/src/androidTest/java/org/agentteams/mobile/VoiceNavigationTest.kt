package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.agentteams.mobile.core.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class VoiceNavigationTest {
    @get:Rule val compose = createComposeRule()
    private val task = BoardTask("red//a", "a", "", "red", "上线验收", "", "blocked", "Alice", "!a:s", null,
        executionRoomId = "!a:s", sourceRoomId = "!source:s")
    private val done = task.copy(id = "red//b", taskId = "b", title = "编写周报", status = "completed")
    private val rooms = listOf(ChatRoom("!a:s", "发布群"), ChatRoom("!b:s", "发布群二"), ChatRoom("!source:s", "来源"))
    private val initial = AppState(tasks = listOf(task, done), taskIndexComplete = true, selectedTab = 2,
        teams = listOf(Team("red", "设计", teamRoomID = "!a:s")), matrix = MatrixState(rooms.associateBy { it.id }))

    private fun model() = AppViewModel(SessionVault(InstrumentationRegistry.getInstrumentation().targetContext))

    @Test fun spokenFiltersAndViews() {
        fun route(text: String) = initial.voiceChoices(requireNotNull(initial.quickVoice(text))).single().target
        assertEquals("red//b", route("帮我看看已完成的任务吧").id)
        assertEquals("by_project", route("按项目展示").scope)
    }

    @Test fun homeAndAssistantShortcutsUseVisibleRooms() {
        val state = initial.copy(profile = Profile("me", 1),
            managers = listOf(Assistant("bot", matrixUserID = "@bot:s", roomID = "!a:s")),
            selectedRoom = RoomDestination("!a:s", "助手"))
        fun route(text: String) = state.voiceChoices(requireNotNull(state.quickVoice(text))).single().target
        assertEquals("home", route("前往首页").page)
        assertEquals("board", route("跳到任务首页").page)
        assertEquals("archived_chats", route("打开已归档会话").page)
        assertEquals("archived_tasks", route("打开已归档任务").page)
        assertEquals("!a:s", route("继续对话").id)
        assertEquals("chat_topics", route("切换会话").scope)
        assertEquals("chat_context", route("打开提醒设置").scope)
        assertTrue(state.copy(profile = null).voiceChoices(requireNotNull(localNavigation("继续对话"))).isEmpty())
    }

    @Test fun continuousFillStopsBeforeClassificationOrDelivery() {
        val speech = NavigationSpeech().apply { start() }
        val model = model()
        var draft = "原文"
        speech.insertDraft = { room, content ->
            assertEquals("!a:s", room)
            draft += content
            true
        }
        val state = initial.copy(session = AccountSession("matrix","controller","","@me:s"),
            selectedRoom = RoomDestination("!a:s","助手"))
        compose.setContent {
            Box { NavigationSpeechHost(state,model,speech,"room:!a:s") { receive, _, _ ->
                LaunchedEffect(Unit) { receive("填入：停止当前执行") }
            } }
        }
        compose.runOnIdle {
            assertFalse(speech.enabled)
            assertEquals("原文停止当前执行", draft)
        }
    }

    @Test fun captionStaysAtTheTopWhenDockMoves() {
        for (y in listOf(0, 800, 1600)) {
            assertEquals(IntOffset(220, 0), VoiceCaptionPosition.calculatePosition(
                IntRect(980, y, 1080, y + 100), IntSize(1080, 1920), LayoutDirection.Ltr, IntSize(640, 250)))
        }
    }

    @Test fun titleCanBeSpokenAndAmbiguousNamesNeedAChoice() {
        val lake = task.copy(title = "南湖市井")
        val state = initial.copy(tasks = listOf(lake, done.copy(title = lake.title)))
        val matches = state.voiceChoices(requireNotNull(state.quickVoice("打开南湖市井的任务")))
        assertEquals(2, matches.size)
        assertEquals(done.id, matches[requireNotNull(spokenChoice("第二个", matches.map { it.title }))].target.id)
        assertNull(state.quickVoice("帮我删除南湖市井的任务"))
        if (android.os.Build.VERSION.SDK_INT >= 29) {
            assertEquals(lake.id, state.copy(tasks = listOf(lake)).voiceChoices(
                requireNotNull(state.quickVoice("打开南湖市景的任务"))).single().target.id)
        }
    }

    @Test fun resumedSpeechDiscardsEarlyTranscription() = kotlinx.coroutines.runBlocking {
        val started = kotlinx.coroutines.CompletableDeferred<Unit>()
        val window = LocalSpeechWindow(this,true) { samples ->
            if (samples.size == 8000) started.complete(Unit)
            samples.size.toString()
        }
        val audio = ShortArray(25600)
        window.append(audio,1600,1600,1f)
        window.append(audio,8000,6400,0f)
        kotlinx.coroutines.withTimeout(3000) { started.await() }
        assertFalse(window.finished)
        window.append(audio,9600,1600,1f)
        window.append(audio,25599,15999,0f)
        assertFalse(window.finished)
        window.append(audio,25600,1,0f)
        assertTrue(window.finished)
        assertEquals("25599",window.transcript(audio))
    }

    @Test fun stopConfirmationExpiresWhenExecutionChanges() {
        val model = model()
        val me = AccountSession("matrix", "controller", "", "@me:s")
        val bot = Assistant("bot", matrixUserID = "@bot:s", roomID = "r")
        fun snapshot(id: String): AppState {
            val event = MatrixEvent("m.room.message", buildJsonObject {
                putJsonObject("com.agentteams.execution") {
                    put("run_id",id); put("status","running")
                    putJsonArray("capabilities") { add("stop"); add("steer") }
                }
            }, "start-$id", bot.matrixUserID, 10)
            val room = ChatRoom("r", fullMembership = true, members = listOf(me.userId,bot.matrixUserID).associateWith { it })
                .ingest(listOf(event))
            return AppState(session = me, profile = Profile("me", 1), managers = listOf(bot), syncReady = true,
                selectedRoom = RoomDestination("r","助手"),matrix = MatrixState(rooms = mapOf("r" to room)))
        }
        var state by mutableStateOf(snapshot("one"))
        val speech = NavigationSpeech().apply { start() }
        compose.setContent {
            AppTheme {
                Box(Modifier.fillMaxSize()) {
                    NavigationSpeechHost(state,model,speech,"r") { receive, _, _ ->
                        LaunchedEffect(Unit) { receive("停止当前执行。") }
                    }
                }
            }
        }
        compose.onNodeWithText("确认停止").assertIsDisplayed()
        compose.onNodeWithText("确认发送").assertDoesNotExist()
        compose.runOnIdle { state = snapshot("two") }
        compose.onNodeWithText("确认停止").assertDoesNotExist()
        compose.onNodeWithText("执行已变化，请重新说出指令").assertIsDisplayed()
        compose.onNodeWithText("结束持续语音").performClick()
        compose.runOnIdle { assertFalse(speech.enabled) }
    }

    @Test fun longPressShowsOnlyPermittedCardActions() {
        val running = task.copy(status = "running", kind = "main", executionRoomId = null)
        val state = initial.copy(tasks = listOf(running), profile = Profile("qa", 1))
        val model = model()
        var opened = false
        compose.setContent {
            AppTheme { TaskBoardScreen(state, actionModel = model) { opened = true } }
        }
        compose.onNodeWithText(running.title).performTouchInput { longClick() }
        compose.onNodeWithText("取消").assertIsDisplayed().performClick()
        compose.onNodeWithText("确认取消").assertIsNotEnabled()
        compose.onNodeWithText("删除").assertDoesNotExist()
        compose.onNodeWithText("归档").assertDoesNotExist()
        compose.runOnIdle { assertFalse(opened) }
    }

    @Test fun composerListeningCannotFollowAnotherRoom() {
        var listening = 0
        var stale: ((String) -> Unit)? = null
        var filled = 0
        val model = model()
        var state by mutableStateOf(initial.copy(session = AccountSession("matrix","controller","","@me:s"),
            selectedRoom = RoomDestination("!a:s","任务")))
        val speech = NavigationSpeech().apply { start("!a:s") }
        compose.setContent {
            AppTheme {
                Box(Modifier.fillMaxSize()) {
                    NavigationSpeechHost(state,model,speech,state.selectedRoom!!.id) { reply, _, _ ->
                        DisposableEffect(Unit) {
                            listening++
                            stale = reply
                            onDispose { listening-- }
                        }
                    }
                }
            }
        }
        compose.runOnIdle {
            assertTrue(speech.enabled)
            assertEquals(1,listening)
            speech.insertDraft = { _, _ -> filled++; true }
            state = state.copy(selectedRoom = RoomDestination("!b:s","另一个任务"))
        }
        compose.runOnIdle {
            assertFalse(speech.activeIn("!b:s"))
            assertEquals(0,listening)
            stale!!("填入：不该出现")
            state = state.copy(selectedRoom = RoomDestination("!a:s","任务"))
        }
        compose.runOnIdle {
            assertEquals(1,listening)
            assertEquals(0,filled)
            speech.enabled = false
        }
        compose.runOnIdle { assertEquals(0,listening) }
    }

    @Test fun pausedNavigationRemainsAccessibleAfterRouteChange() {
        val model = model()
        val state = initial.copy(session = AccountSession("matrix","controller","","@me:s"))
        var route by mutableStateOf("room:example")
        val speech = NavigationSpeech().apply { start(); paused = true }
        compose.setContent {
            AppTheme {
                CompositionLocalProvider(LocalNavigationSpeech provides speech) {
                    Box(Modifier.fillMaxSize()) {
                        key(route) { VoiceDock(state,model,route) }
                        NavigationSpeechHost(state,model,speech,route)
                    }
                }
            }
        }
        compose.onNodeWithText("继续监听").assertIsDisplayed()
        compose.onNodeWithContentDescription("收起右侧工具栏").performClick()
        compose.onNodeWithText("继续监听").assertDoesNotExist()
        compose.runOnIdle { check(speech.enabled); route = "task:example" }
        compose.onNodeWithContentDescription("展开右侧工具栏，持续语音已暂停").performClick()
        compose.onNodeWithContentDescription("持续语音").assertIsDisplayed()
        compose.onNodeWithText("结束持续语音").performClick()
        compose.onNodeWithContentDescription("语音导航").assertIsDisplayed()
        compose.runOnIdle { assertFalse(speech.enabled) }
    }

    @Test fun boardAppliesAndClearsVoiceFilter() {
        val action = requireNotNull(localNavigation("哪些任务卡住了？"))
        val target = initial.voiceChoices(action).single().target
        val model = model()
        compose.setContent { AppTheme { Dashboard(initial.copy(voice = target), model) } }
        compose.onNodeWithContentDescription("语音导航").assertIsDisplayed()
        compose.onNodeWithText("受阻 · 清除筛选").assertIsDisplayed()
        compose.onNodeWithText("上线验收", substring = true).assertExists()
        compose.onNodeWithText("编写周报", substring = true).assertDoesNotExist()
        compose.onNodeWithText("受阻 · 清除筛选").performClick()
        compose.onNodeWithText("编写周报", substring = true).assertExists()
    }

    @Test fun roomSearchPrefillsOnlyTheNamedConversation() {
        val target = initial.voiceChoices(NavigationAction("search_room", "上线计划", "发布群")).single().target
        assertEquals("!a:s", target.id)
        val room = RoomDestination(target.id, "发布群")
        val model = model()
        compose.setContent { AppTheme { ChatScreen(initial.copy(voice = target, selectedRoom = room), model, room) } }
        compose.onNodeWithText("上线计划").assertIsDisplayed()
    }

    @Test fun scopesAndAmbiguityArePreserved() {
        assertEquals(2, initial.voiceChoices(NavigationAction("open_room", "发布")).size)
        val hidden = initial.copy(knownPrivateRooms = setOf("!b:s"))
        assertTrue(hidden.voiceChoices(NavigationAction("open_room", "发布群二")).isEmpty())
        assertEquals(VoiceTarget("files", "red", "周报", "preview"),
            initial.voiceChoices(NavigationAction("preview_file", "周报", "设计")).single().target)
        assertEquals(VoiceTarget("open_task_source", task.id),
            initial.voiceChoices(NavigationAction("open_task_source", "上线验收")).single().target)
        assertEquals(VoiceTarget("task", task.id, scope = "topology"),
            initial.voiceChoices(NavigationAction("open_subtask", "回归", "上线验收")).single().target)
        assertEquals(VoiceTarget("artifacts", task.id), initial.copy(selectedTask = task.id)
            .voiceChoices(NavigationAction("open_task_artifacts", scope = "current_task")).single().target)
        assertEquals("当前版本暂不支持该项能力",
            runCatching { initial.voiceChoices(NavigationAction("future")) }.exceptionOrNull()?.message)
    }

    @Test fun unreadListOnlyShowsVisibleRooms() {
        val unread = rooms.map { it.copy(unread = 2) }
        val state = initial.copy(voice = VoiceTarget("unread"), selectedTab = 0,
            matrix = MatrixState(unread.associateBy { it.id }), knownPrivateRooms = setOf("!b:s"))
        val model = model()
        compose.setContent { AppTheme { Dashboard(state, model) } }
        compose.onNodeWithContentDescription("语音导航").assertIsDisplayed()
        compose.onNodeWithText("未读会话").assertIsDisplayed()
        compose.onNodeWithText("发布群 · 2").assertIsDisplayed()
        compose.onNodeWithText("发布群二 · 2").assertDoesNotExist()
    }
}
