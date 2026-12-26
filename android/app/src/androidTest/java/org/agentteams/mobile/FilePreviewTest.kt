package org.agentteams.mobile

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.*
import org.junit.Rule
import org.junit.Test

class FilePreviewTest {
    @get:Rule val compose = createComposeRule()

    @Test fun audioPreviewWaitsForPlayAndSupportsPauseAndSeek() {
        // Four seconds of silent mono PCM, 8 kHz.
        val samples = 64000
        val wav = java.nio.ByteBuffer.allocate(44 + samples).order(java.nio.ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()).putInt(36 + samples).put("WAVEfmt ".toByteArray())
            putInt(16).putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
            put("data".toByteArray()).putInt(samples)
        }.array()
        val request = PreviewRequest("mix.WAV") { FilePayload(wav, "application/octet-stream") }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.waitUntil(8000) { compose.onAllNodesWithText("播放").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("播放").performClick()
        compose.onNodeWithText("暂停").performClick()
        compose.onNodeWithText("播放").assertIsDisplayed()
        compose.onNode(SemanticsMatcher.keyIsDefined(androidx.compose.ui.semantics.SemanticsActions.SetProgress)).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(2000f) }
        compose.onNodeWithText("00:02 / 00:04", substring = true).assertIsDisplayed()
    }

    @Test fun brokenAudioStillOffersExternalPreview() {
        val request = PreviewRequest("broken.mp3") { FilePayload(byteArrayOf(1, 2, 3), "audio/mpeg") }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.waitUntil(8000) { compose.onAllNodesWithText("用系统应用预览").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("下载原文件").assertIsDisplayed()
    }

    @Test fun imageZoomAndExportKeepTheOriginalAvailable() {
        val bitmap = android.graphics.Bitmap.createBitmap(128, 80, android.graphics.Bitmap.Config.ARGB_8888)
        val image = java.io.ByteArrayOutputStream().use { bytes ->
            bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, bytes)
            bytes.toByteArray()
        }
        val request = PreviewRequest("sample.png", origin = "会话附件") { FilePayload(image, "image/png") }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.waitUntil(8000) { compose.onAllNodesWithText("放大").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("适配").assertIsNotEnabled()
        compose.onNodeWithText("放大").performClick()
        compose.onNodeWithText("适配").assertIsEnabled().performClick()
        compose.onNodeWithText("缩小").assertIsNotEnabled()
        compose.onNodeWithText("下载原文件").assertIsEnabled()
        compose.onNodeWithText("分享原文件").assertIsEnabled()
    }

    @Test fun powerPointPageSelectionAndTextUseTheOriginalSlide() {
        val arguments = androidx.test.platform.app.InstrumentationRegistry.getArguments()
        val fixture = arguments.getString("atSlides")
        org.junit.Assume.assumeTrue("Requires a local multi-page PowerPoint fixture", fixture != null)
        val original = java.io.File(requireNotNull(fixture)).readBytes()
        val request = PreviewRequest("演示文稿.pptx", origin = "会话附件") {
            FilePayload(original, "application/vnd.openxmlformats-officedocument.presentationml.presentation")
        }
        val count = arguments.getString("atSlideCount", "21")
        val first = "第 1 / $count 页"
        val second = "第 2 / $count 页"
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.waitUntil(25000) { compose.onAllNodesWithText(first).fetchSemanticsNodes().isNotEmpty() }
        if (arguments.getString("atWideSlides") == "1") {
            val pages = compose.onNodeWithContentDescription("幻灯片页码")
            pages.performScrollToNode(hasContentDescription("第 $count 页"))
            compose.onNodeWithContentDescription("第 $count 页").performClick().assertIsSelected()
            compose.onNodeWithText("第 $count / $count 页").assertExists()
            pages.performScrollToNode(hasContentDescription("第 2 页"))
            compose.onNodeWithContentDescription("第 2 页").performClick().assertIsSelected()
        } else {
            compose.onNodeWithText(first).performClick()
            compose.onNode(hasText("下一页") and hasAnyAncestor(isPopup())).performClick()
        }
        compose.onNodeWithText(second).performClick()
        compose.onNodeWithText("查看本页文字").performClick()
        compose.waitUntil(8000) { compose.onAllNodesWithText("第 2 页文字").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("本页没有可读取的文字").assertDoesNotExist()
        compose.onNodeWithText("完成").performClick()
        compose.onNodeWithContentDescription("文件操作").performClick()
        compose.onNodeWithText("会话附件").assertExists()
        compose.onNodeWithText("下载原文件").assertIsEnabled()
        compose.onNodeWithText("分享原文件").assertIsEnabled()
        check(original.contentEquals(java.io.File(fixture).readBytes()))
    }

    @Test fun longTitleUsesOneLineAndCanBeCopiedWithoutEllipsis() {
        val name = "meeting-".repeat(21) + ".md"
        val request = PreviewRequest("reports/$name") { FilePayload("预览正文".encodeToByteArray(), "text/markdown") }
        var clipboard: android.content.ClipboardManager? = null
        compose.setContent {
            clipboard = androidx.compose.ui.platform.LocalContext.current.getSystemService(android.content.ClipboardManager::class.java)
            AppTheme { FilePreviewDialog(request) {} }
        }
        val results = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
        compose.onNodeWithText(name).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(results) }
        check(results.single().lineCount == 1 && results.single().isLineEllipsized(0))
        compose.onNodeWithText("下载原文件").assertIsDisplayed()
        compose.onNodeWithText("源码").assertIsDisplayed()
        val original = compose.runOnIdle { clipboard?.primaryClip }
        try {
            compose.onNodeWithText("复制文件名").performClick()
            compose.runOnIdle { check(clipboard?.primaryClip?.getItemAt(0)?.text?.toString() == name) }
        } finally {
            compose.runOnIdle {
                if (original != null) clipboard?.setPrimaryClip(original)
                else if (android.os.Build.VERSION.SDK_INT >= 28) clipboard?.clearPrimaryClip()
            }
        }
    }

    @Test fun loadKeepsTheSameWindowAndBackTarget() {
        val payload = kotlinx.coroutines.CompletableDeferred<FilePayload>()
        val request = PreviewRequest("probe.py") { payload.await() }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.onNodeWithText("正在加载文件…").assertExists()
        compose.onNodeWithText("probe.py").assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        val dialog = compose.onNode(isDialog()).fetchSemanticsNode().id
        payload.complete(FilePayload("pass".toByteArray(), "application/octet-stream"))
        compose.waitUntil(3000) { compose.onAllNodesWithText("pass").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("返回").assertIsEnabled()
        check(compose.onNode(isDialog()).fetchSemanticsNode().id == dialog)
    }

    @Test fun saveActionOnlyReceivesLoadedOriginal() {
        val load = kotlinx.coroutines.CompletableDeferred<FilePayload>()
        val request = PreviewRequest("notes.txt") { load.await() }
        var saved: FilePayload? = null
        compose.setContent {
            AppTheme {
                FilePreviewDialog(request, actions = { payload, busy ->
                    Action("保存到我的文件", !busy) { saved = payload }
                }) {}
            }
        }
        compose.onNodeWithText("保存到我的文件").assertDoesNotExist()
        val original = FilePayload("原件".toByteArray(), "text/plain")
        load.complete(original)
        compose.waitUntil(3000) { compose.onAllNodesWithText("原件").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("下载原文件").assertIsEnabled()
        compose.onNodeWithText("保存到我的文件").performClick()
        compose.runOnIdle { check(saved === original) }
    }

    @Test fun retryLoadsSameFileAndKeepsUnsupportedOriginalDownloadable() {
        var attempts = 0
        val request = PreviewRequest("data.bin") {
            if (++attempts == 1) throw java.net.ConnectException("offline")
            FilePayload(byteArrayOf(0, 1), "application/octet-stream")
        }
        compose.setContent { AppTheme { FilePreviewDialog(request) {} } }
        compose.onNodeWithText("重试").performClick()
        compose.onNodeWithText("当前格式不支持直接预览，可用其他应用打开或下载原文件。").assertExists()
        compose.onNodeWithText("下载原文件").assertIsEnabled()
        check(attempts == 2)
    }

    @Test fun forbiddenFilesOfferReturnWithoutPretendingToDownload() {
        var returned = false
        val request = PreviewRequest("report.md") { throw ApiException(403, "denied") }
        compose.setContent { AppTheme { FilePreviewDialog(request, actions = { _, _ -> error("无权限时禁止保存") }) { returned = true } } }
        compose.onNodeWithText("没有权限访问此文件").assertExists()
        compose.onNodeWithText("下载原文件").assertDoesNotExist()
        compose.onNodeWithText("重试").assertDoesNotExist()
        compose.onNodeWithText("返回").performClick()
        check(returned)
    }
}
