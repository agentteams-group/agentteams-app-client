package org.agentteams.mobile

import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.FilePayload
import java.io.File
import java.util.UUID

@Composable
internal fun ChatVideoAttachment(name: String, load: suspend () -> FilePayload) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val temporary = remember { File(context.cacheDir, "chat-video-${UUID.randomUUID()}.mp4") }
    var ready by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    DisposableEffect(temporary) { onDispose { temporary.delete() } }

    if (ready) {
        AndroidView(
            modifier = Modifier.widthIn(max = 360.dp).aspectRatio(16f / 9)
                .semantics { contentDescription = "播放 $name" },
            factory = { ctx ->
                VideoView(ctx).apply {
                    val controls = MediaController(ctx)
                    controls.setAnchorView(this)
                    setMediaController(controls)
                    setOnPreparedListener { start() }
                    setOnErrorListener { _, _, _ ->
                        error = "无法播放此视频，可尝试重新加载"
                        ready = false
                        true
                    }
                    setVideoPath(temporary.absolutePath)
                }
            },
            onRelease = { it.stopPlayback() },
            update = {},
        )
    } else if (loading) {
        CircularProgressIndicator()
    } else {
        Action("播放视频", true) {
            loading = true
            error = null
            scope.launch {
                try {
                    val video = load()
                    withContext(Dispatchers.IO) { temporary.writeBytes(video.bytes) }
                    ready = true
                } catch (failure: Exception) {
                    temporary.delete()
                    if (failure is CancellationException) throw failure
                    error = "无法加载视频，请重试"
                } finally {
                    loading = false
                }
            }
        }
        error?.let { ErrorBanner(it) }
    }
}
