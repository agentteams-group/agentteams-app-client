package org.agentteams.mobile

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicBoolean

class DeviceLoginCardTest {
    @get:Rule val compose = createComposeRule()

    @Test fun deviceChallengeClearsOnSuccessAndLogoutNeedsConfirmation() {
        val ticket = SecureInputTicket("a".repeat(32), "@admin:s", "chatgpt-worker", "dev",
            "dev", "native://chatgpt-worker/dev", "2099-01-01T00:00:00Z", "pending")
        val signedIn = AtomicBoolean()
        val cancelled = AtomicBoolean()
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    DeviceLoginCard(ticket, true, cancel = { cancelled.set(true) }) { action ->
                        when (action) {
                            DeviceLoginAction.START -> DeviceLoginState.Challenge("ABCD-1234")
                            DeviceLoginAction.STATUS -> if (signedIn.get()) DeviceLoginState.Connected else DeviceLoginState.Waiting
                            DeviceLoginAction.LOGOUT -> {
                                signedIn.set(false)
                                DeviceLoginState.SignedOut
                            }
                        }
                    }
                }
            }
        }
        compose.onNodeWithText("获取设备码").performClick()
        compose.onNodeWithText("ABCD-1234").assertIsDisplayed()
        compose.onNodeWithText("前往 OpenAI 授权").assertIsDisplayed()
        compose.onNodeWithText("复制设备码").assertIsDisplayed()
        signedIn.set(true)
        compose.onNodeWithText("检查状态").performClick()
        compose.onNodeWithText("ChatGPT 已登录").assertIsDisplayed()
        compose.onNodeWithText("ABCD-1234").assertDoesNotExist()
        compose.onNodeWithText("取消请求").assertDoesNotExist()
        compose.onNodeWithText("退出登录").performClick()
        compose.onNodeWithText("取消").performClick()
        check(signedIn.get())
        compose.onNodeWithText("退出登录").performClick()
        compose.onNodeWithText("确认退出").performClick()
        compose.onNodeWithText("未登录或已退出").assertIsDisplayed()
        check(!signedIn.get())
        compose.onNodeWithText("取消请求").performClick()
        check(cancelled.get())
    }
}
