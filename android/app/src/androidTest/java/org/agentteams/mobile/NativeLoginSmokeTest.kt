package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test
import org.junit.Assume.assumeTrue

// Opt in on an isolated emulator with adb reverse to the disposable local test stack.
// The test stops at the browser handoff. Never put Google credentials in the fixture.
class NativeLoginSmokeTest {
    @get:Rule val compose = createComposeRule()
    @Test fun launchFromManagerChat() {
        val context = object : android.content.ContextWrapper(InstrumentationRegistry.getInstrumentation().targetContext) {
            override fun getApplicationContext() = this
            override fun getNoBackupFilesDir() = cacheDir.resolve("native-login-smoke")
        }
        val file = context.cacheDir.resolve("native-login-smoke-pass")
        assumeTrue(file.isFile)
        val password = file.readText().trim()
        check(file.delete())
        val model = AppViewModel(SessionVault(context))
        compose.setContent {
            val state by model.state.collectAsState()
            LaunchedEffect(Unit) { model.runForeground(false) }
            AppTheme { state.selectedRoom?.let { ChatScreen(state,model,it) } }
        }
        compose.waitUntil(5000) { !model.state.value.loadingSession }
        compose.runOnIdle { model.login(LoginEntry("http://127.0.0.1:28631"),"admin",password) { } }
        compose.waitUntil(20000) { model.state.value.session != null }
        compose.waitUntil(25000) { model.state.value.let { it.syncReady && it.managers.isNotEmpty() } }
        val room = requireNotNull(model.state.value.managers.first().roomID)
        compose.runOnIdle { model.openRoom(room) }
        compose.waitUntil(15000) { model.state.value.managerInput(room) != null }
        fun messages() = model.state.value.matrix.rooms[room]?.messages.orEmpty()
        val existing = messages().map { it.id }.toSet()
        compose.onNodeWithContentDescription("消息输入框").performTextInput("请给 reviewer 发起 Google 授权 AGY-AUTH")
        compose.onNodeWithText("发送").performClick()
        compose.waitUntil(30000) { messages().any { it.id !in existing && it.body == "antigravity_member · pending" } }
        compose.waitUntil(30000) { compose.onAllNodesWithText("允许本次").fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodesWithText("允许本次").onFirst().performClick()
        compose.onNodeWithText("批准本次").performClick()
        compose.waitUntil(30000) { messages().any { it.id !in existing && "[secure_input:" in it.body } }
        compose.waitUntil(60000) { compose.onAllNodesWithText("前往 Google 授权").fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodesWithText("前往 Google 授权").onFirst().performClick()
        compose.waitUntil(15000) {
            val roots = InstrumentationRegistry.getInstrumentation().uiAutomation.rootInActiveWindow
            roots?.packageName?.toString() in setOf("org.chromium.webview_shell","com.android.chrome")
        }
    }
}
