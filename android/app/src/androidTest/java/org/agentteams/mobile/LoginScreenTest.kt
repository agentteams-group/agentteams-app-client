package org.agentteams.mobile

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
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
        compose.setContent { MaterialTheme { LoginScreen(false) { _, _, _, _ -> error("Must not submit empty login") } } }
        compose.onNodeWithText("进入工作区").performScrollTo().assertIsNotEnabled()
    }

    @Test fun addressHelpOpensOnDemand() {
        compose.setContent { LoginScreen(false) { _, _, _, _ -> error("Address help must not submit") } }
        compose.onNodeWithText("地址说明").assertDoesNotExist()
        compose.onNodeWithContentDescription("地址说明").performClick()
        compose.onNodeWithText("地址说明").assertExists()
        compose.onNodeWithText("知道了").performClick()
        compose.onNodeWithText("地址说明").assertDoesNotExist()
    }

    @Test fun malformedAddressBlocksLoginUntilCorrected() {
        compose.setContent { AppTheme { LoginScreen(false) { _, _, _, _ -> error("Invalid form") } } }
        compose.onNodeWithContentDescription("地址").performTextInput("https://bad.example?token=x")
        compose.onNodeWithText("请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。").assertExists()
        compose.onNodeWithContentDescription("用户名或完整 Matrix ID").performTextInput("alice")
        compose.onNodeWithContentDescription("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("进入工作区").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithContentDescription("地址").performScrollTo().performTextReplacement("https:at.example")
        compose.onNodeWithText("请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。").assertExists()
        compose.onNodeWithContentDescription("地址").performScrollTo().performTextReplacement("https://at.example/prefix")
        compose.onNodeWithText("请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。").assertDoesNotExist()
        compose.onNodeWithText("进入工作区").performScrollTo().assertIsEnabled()
    }

    @Test fun throttledLoginKeepsFieldsValidAndRequiresManualRetry() {
        var attempts = 0
        val hint = "Matrix 请求过于频繁，请在 5 秒后重试"
        compose.setContent {
            AppTheme {
                LoginScreen(false) { _, _, _, done ->
                    attempts++
                    done(LoginFailure(LoginField.RATE_LIMIT, hint, java.io.IOException()))
                }
            }
        }
        compose.onNodeWithContentDescription("地址").performTextInput("https://at.example.com")
        compose.onNodeWithContentDescription("用户名或完整 Matrix ID").performTextInput("alice")
        compose.onNodeWithContentDescription("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("进入工作区").performScrollTo().performClick()
        compose.onNodeWithText(hint).performScrollTo().assertIsDisplayed()
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.Error)).assertCountEquals(0)
        compose.mainClock.advanceTimeBy(6000)
        compose.runOnIdle { assertEquals(1, attempts) }
        compose.onNodeWithText("进入工作区").performScrollTo().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(2, attempts) }
    }

    @Test fun completeFormUsesOneAddressAndPassesPasswordUnmodified() {
        var result: List<String>? = null
        compose.setContent { MaterialTheme { LoginScreen(false) { entry, user, password, _ -> result = listOf(entry.address, user, password) } } }
        compose.onNodeWithText("Matrix 地址").assertDoesNotExist()
        compose.onNodeWithText("Controller 地址").assertDoesNotExist()
        compose.onNodeWithText("单独配置 Matrix").assertDoesNotExist()
        compose.onNodeWithContentDescription("地址").performTextInput("https://at.example.com")
        compose.onNodeWithContentDescription("用户名或完整 Matrix ID").performTextInput("alice")
        compose.onNodeWithContentDescription("密码").performScrollTo().performTextInput(" secret ")
        compose.onNodeWithText("密码").performScrollTo().assertIsDisplayed()
        assertNull(result)
        val action = compose.onNodeWithText("进入工作区").performScrollTo().assertIsEnabled()
        val pixels = action.captureToImage().toPixelMap()
        assertEquals(0xff1bc67b.toInt(), pixels[pixels.width / 6, pixels.height / 4].toArgb())
        action.performClick()
        compose.runOnIdle { assertEquals(listOf("https://at.example.com", "alice", " secret "), result) }
    }

    @Test fun httpWorkspaceShowsOneWarningAndStillAllowsLogin() {
        var submittedAddress: String? = null
        val warning = "HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。"
        val httpAddress = "http://192.168.1.2:18080"
        val httpsAddress = "https://at.example.com"
        compose.setContent {
            AppTheme {
                LoginScreen(false) { entry, _, _, _ -> submittedAddress = entry.address }
            }
        }
        val workspace = compose.onNodeWithContentDescription("地址")
        workspace.performTextInput(httpsAddress)
        compose.onNodeWithText(warning).assertDoesNotExist()

        workspace.performTextReplacement(httpAddress)
        compose.onAllNodesWithText(warning).assertCountEquals(1)

        compose.onNodeWithContentDescription("用户名或完整 Matrix ID").performScrollTo().performTextInput("alice")
        compose.onNodeWithContentDescription("密码").performScrollTo().performTextInput("pass")
        compose.onNodeWithText("进入工作区").performScrollTo().assertIsEnabled().performClick()
        compose.runOnIdle { assertEquals(httpAddress, submittedAddress) }
    }
}
