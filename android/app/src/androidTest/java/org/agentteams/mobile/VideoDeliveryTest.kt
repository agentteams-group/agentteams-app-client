package org.agentteams.mobile

import android.view.View
import android.view.ViewGroup
import android.widget.VideoView
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import org.agentteams.mobile.core.FilePayload
import org.junit.Assume.assumeTrue
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.io.File

class VideoDeliveryTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun videoPreviewStartsWithoutAnotherTap() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val fixture = File(context.cacheDir, "video-delivery-fixture.mp4")
        assumeTrue("Requires the local video delivery fixture", fixture.isFile)
        val request = PreviewRequest("demo.MP4") { FilePayload(fixture.readBytes(), "application/octet-stream") }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.waitUntil(12000) {
            compose.onAllNodes(androidx.compose.ui.test.hasContentDescription("暂停视频")).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithContentDescription("播放进度").assertIsDisplayed()
        compose.onNodeWithContentDescription("暂停视频").performClick()
        compose.onNodeWithContentDescription("继续播放").assertIsDisplayed()
        compose.onNodeWithContentDescription("全屏播放").assertIsDisplayed()
    }

    @Test fun videoPlaysInTheChatCardBelowItsCaption() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val fixture = File(instrumentation.targetContext.cacheDir, "video-delivery-fixture.mp4")
        assumeTrue("Requires the local video delivery fixture", fixture.isFile)
        val caption = "两秒静夜里，一粒雨滴滑过暖光下的窗玻璃。"
        compose.setContent {
            AppTheme {
                Column {
                    Text(caption)
                    ChatVideoAttachment("night-drop.mp4", size = fixture.length(), actions = {
                        VideoFileMenu("night-drop.mp4", enabled = true, download = {},
                            personalLabel = "个人文件", savePersonal = {}, teams = emptyList(), share = {})
                    }) { FilePayload(fixture.readBytes(), "video/mp4") }
                }
            }
        }
        compose.onNodeWithText(caption).assertIsDisplayed()
        compose.waitUntil(12000) { compose.onAllNodes(hasTestTag("chat.video.poster"), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("chat.video.poster", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithContentDescription("播放视频").performClick()
        compose.onNodeWithContentDescription("播放 night-drop.mp4").assertIsDisplayed()
        compose.waitUntil(12000) {
            var playing = false
            instrumentation.runOnMainSync {
                playing = player(compose.activity.window.decorView)?.currentPosition?.let { it > 0 } == true
            }
            playing
        }
        compose.onNodeWithContentDescription("暂停视频").performClick()
        compose.onNodeWithContentDescription("全屏播放").performClick()
        compose.onNodeWithContentDescription("继续播放").assertIsDisplayed()
        compose.onNodeWithContentDescription("night-drop.mp4 文件操作").performClick()
        compose.onNodeWithText("保存").assertIsDisplayed()
        compose.onNodeWithText("分享").assertIsDisplayed()
        compose.onNodeWithText("下载").performClick()
        compose.onNodeWithContentDescription("退出全屏").performClick()
        compose.onNodeWithContentDescription("继续播放").assertIsDisplayed()
    }

    @Test fun videoMenuKeepsDestinationsUnderSave() {
        val selected = mutableListOf<String>()
        compose.setContent {
            AppTheme {
                VideoFileMenu("morning-window-light.mp4", enabled = true,
                    download = { selected.add("download") },
                    personalLabel = "个人文件", savePersonal = { selected.add("personal") },
                    teams = listOf("视频小队" to { selected.add("team"); Unit }),
                    share = { selected.add("share") })
            }
        }
        val trigger = compose.onNodeWithContentDescription("morning-window-light.mp4 文件操作")
        trigger.performClick()
        compose.onNodeWithText("下载").assertIsDisplayed()
        compose.onNodeWithText("分享").assertIsDisplayed()
        compose.onNodeWithText("个人文件").assertDoesNotExist()
        compose.onNodeWithText("保存").performClick()
        compose.onNodeWithText("下载").assertDoesNotExist()
        compose.onNodeWithText("个人文件").assertIsDisplayed()
        compose.onNodeWithText("视频小队").assertDoesNotExist()
        compose.onNodeWithText("团队文件区").performClick()
        compose.onNodeWithText("个人文件").assertDoesNotExist()
        compose.onNodeWithContentDescription("返回保存位置").performClick()
        compose.onNodeWithText("个人文件").assertIsDisplayed()
        compose.onNodeWithText("团队文件区").performClick()
        compose.onNodeWithText("视频小队").performClick()
        trigger.performClick()
        compose.onNodeWithText("下载").performClick()
        trigger.performClick()
        compose.onNodeWithText("分享").performClick()
        compose.runOnIdle { assertEquals(listOf("team", "download", "share"), selected) }
    }

    private fun player(view: View): VideoView? {
        if (view is VideoView) return view
        if (view is ViewGroup) for (index in 0 until view.childCount) {
            player(view.getChildAt(index))?.let { return it }
        }
        return null
    }
}
