package org.agentteams.mobile

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.LoginFailure
import org.agentteams.mobile.core.LoginField
import org.junit.Rule
import org.junit.Test
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull

class LoginScreenTest {
    @get:Rule val compose = createComposeRule()

    @Test fun resourceRefreshExplainsNetworkFailuresWithoutHidingPermissionErrors() {
        assertEquals("账号：连接已中断，请检查网络后刷新",
            refreshError("账号", java.net.SocketException("Software caused connection abort")))
        assertEquals("任务看板：连接超时，请稍后刷新",
            refreshError("任务看板", java.net.SocketTimeoutException("timeout")))
        assertEquals("我的团队：无法连接服务，请检查网络和服务地址",
            refreshError("我的团队", java.net.UnknownHostException("example.invalid")))
        val denied = org.agentteams.mobile.core.ApiException(403, "cannot list manager")
        assertEquals("Manager：${denied.localizedMessage}", refreshError("Manager", denied))
    }

    @Test fun conversationAnnouncesNameAndUnreadCountWithoutAvatarInitial() {
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    SectionTitle("团队助手")
                    SummaryRow("测试员", "检查完成", unread = 3) {}
                    ErrorBanner("连接已中断")
                }
            }
        }
        compose.onNodeWithText("团队助手").assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        compose.onNodeWithText("测试员").assertTextEquals("测试员", "检查完成")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "3 条未读消息"))
        compose.onNodeWithText("连接已中断")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
    }

    @Test fun compactActionsKeepTouchBoundsAndExposeTabSelection() {
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    Action("发送", primary = true) {}
                    Tabs(listOf("任务看板", "产物"), 0) {}
                }
            }
        }
        compose.onNodeWithText("发送").assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithText("任务看板").assertIsSelected()
        compose.onNodeWithText("产物").assertIsNotSelected()
    }

    @Test fun expiredDashboardCanReconnectIndependentlyAndClearsPassword() {
        var value: String? = null
        compose.setContent {
            AppTheme {
                androidx.compose.foundation.layout.Column {
                    StorageConnection(AppState(storageExpired = true)) { value = it }
                }
            }
        }
        compose.onNodeWithText("重新连接").assertIsNotEnabled()
        compose.onNodeWithText("Dashboard 密码").performTextInput(" test ")
        compose.onNodeWithText("重新连接").assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(" test ", value) }
        compose.onNodeWithText("重新连接").assertIsNotEnabled()
    }

    @Test fun missingFieldsCannotSubmit() {
        compose.setContent { MaterialTheme { LoginScreen(false) { _, _, _, _, _ -> error("Must not submit empty login") } } }
        compose.onNodeWithText("登录").performScrollTo().assertIsNotEnabled()
    }

    @Test fun malformedAddressBlocksLoginUntilCorrected() {
        compose.setContent { AppTheme { LoginScreen(false) { _, _, _, _, _ -> error("Invalid form") } } }
        compose.onNodeWithText("Matrix 地址").performTextInput("https://bad.example?token=x")
        compose.onNodeWithText("请填写有效的 Matrix 服务地址").assertExists()
        compose.onNodeWithText("Controller 地址").performTextInput("https://at.example/v2")
        compose.onNodeWithText("用户名或 Matrix ID").performTextInput("alice")
        compose.onNodeWithText("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("登录").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Matrix 地址").performScrollTo().performTextReplacement("https:matrix.example")
        compose.onNodeWithText("请填写有效的 Matrix 服务地址").assertExists()
        compose.onNodeWithText("Matrix 地址").performScrollTo().performTextReplacement("https://matrix.example/prefix")
        compose.onNodeWithText("请填写有效的 Matrix 服务地址").assertDoesNotExist()
        compose.onNodeWithText("登录").performScrollTo().assertIsEnabled()
    }

    @Test fun throttledLoginKeepsFieldsValidAndRequiresManualRetry() {
        var attempts = 0
        val hint = "Matrix 请求过于频繁，请在 5 秒后重试"
        compose.setContent {
            AppTheme {
                LoginScreen(false) { _, _, _, _, done ->
                    attempts++
                    done(LoginFailure(LoginField.RATE_LIMIT, hint, java.io.IOException()))
                }
            }
        }
        compose.onNodeWithText("Matrix 地址").performTextInput("https://matrix.example.com")
        compose.onNodeWithText("Controller 地址").performTextInput("https://at.example.com")
        compose.onNodeWithText("用户名或 Matrix ID").performTextInput("alice")
        compose.onNodeWithText("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("登录").performScrollTo().performClick()
        compose.onNodeWithText(hint).performScrollTo().assertIsDisplayed()
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.Error)).assertCountEquals(0)
        compose.mainClock.advanceTimeBy(6000)
        compose.runOnIdle { assertEquals(1, attempts) }
        compose.onNodeWithText("登录").performScrollTo().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(2, attempts) }
    }

    @Test fun completeFormPassesPasswordUnmodified() {
        var result: List<String>? = null
        compose.setContent { MaterialTheme { LoginScreen(false) { matrix, controller, user, password, _ -> result = listOf(matrix, controller, user, password) } } }
        compose.onNodeWithText("Matrix 地址").performTextInput("https://matrix.example.com")
        compose.onNodeWithText("Controller 地址").performTextInput("https://at.example.com")
        compose.onNodeWithText("用户名或 Matrix ID").performTextInput("alice")
        compose.onNodeWithText("密码").performScrollTo().performTextInput(" secret ")
        assertNull(result)
        compose.onNodeWithText("登录").performScrollTo().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(listOf("https://matrix.example.com", "https://at.example.com", "alice", " secret "), result) }
    }

    @Test fun httpAddressesShowOneWarningAndStillAllowLogin() {
        var submittedAddresses: Pair<String, String>? = null
        val warning = "HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。"
        val httpAddress = "http://192.168.1.2:18080"
        val httpsAddress = "https://at.example.com"
        compose.setContent {
            AppTheme {
                LoginScreen(false) { matrix, controller, _, _, _ -> submittedAddresses = matrix to controller }
            }
        }
        val matrix = compose.onNodeWithText("Matrix 地址")
        val controller = compose.onNodeWithText("Controller 地址")
        matrix.performTextInput(httpsAddress)
        controller.performTextInput(httpsAddress)
        compose.onNodeWithText(warning).assertDoesNotExist()

        matrix.performTextReplacement(httpAddress)
        compose.onNodeWithText(warning).assertExists()
        controller.performTextReplacement(httpAddress)
        compose.onAllNodesWithText(warning).assertCountEquals(1)
        matrix.performTextReplacement(httpsAddress)
        compose.onNodeWithText(warning).assertExists()

        compose.onNodeWithText("用户名或 Matrix ID").performScrollTo().performTextInput("alice")
        compose.onNodeWithText("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("登录").performScrollTo().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(httpsAddress to httpAddress, submittedAddresses) }
    }
}
