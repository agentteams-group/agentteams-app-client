package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.agentteams.mobile.core.*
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
