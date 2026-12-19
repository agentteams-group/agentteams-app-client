package org.agentteams.mobile

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.text.format.DateUtils
import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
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
internal fun ChatVideoAttachment(
    name: String,
    size: Long? = null,
    actions: @Composable () -> Unit = {},
    load: suspend () -> FilePayload,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val temporary = remember { File(context.cacheDir, "chat-video-${UUID.randomUUID()}.mp4") }
    var ready by remember { mutableStateOf(false) }
    var buffered by remember { mutableStateOf(false) }
    var requested by remember { mutableStateOf(false) }
    var poster by remember { mutableStateOf<Bitmap?>(null) }
    var duration by remember { mutableStateOf<Long?>(null) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    DisposableEffect(temporary) { onDispose { temporary.delete() } }

    suspend fun loadVideo() {
        loading = true
        error = null
        try {
            val video = load()
            val preview = withContext(Dispatchers.IO) {
                temporary.writeBytes(video.bytes)
                val reader = MediaMetadataRetriever()
                try {
                    reader.setDataSource(temporary.absolutePath)
                    val frame = if (Build.VERSION.SDK_INT >= 27)
                        reader.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 536, 302)
                    else reader.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    val seconds = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.div(1000)
                    frame to seconds
                } catch (_: RuntimeException) {
                    null to null // A device may still be able to play media it cannot thumbnail.
                } finally {
                    reader.release()
                }
            }
            poster = preview.first
            duration = preview.second
            buffered = true
            ready = requested
        } catch (failure: Exception) {
            temporary.delete()
            if (failure is CancellationException) throw failure
            if (requested) error = "无法加载视频，请重试"
        } finally {
            loading = false
        }
    }

    LaunchedEffect(temporary) {
        if (size != null && size in 1L..(16L * 1024 * 1024) && !buffered && !loading) loadVideo()
    }
    val card = Modifier.widthIn(max = 268.dp).aspectRatio(16f / 9).clip(RoundedCornerShape(10.dp))
    Box(card.background(Color.Black)) {
        if (ready) {
            AndroidView(
                modifier = Modifier.fillMaxSize().semantics { contentDescription = "播放 $name" },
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
        } else {
            Box(
                Modifier.fillMaxSize().clickable(onClickLabel = "播放视频") {
                    requested = true
                    error = null
                    if (buffered) ready = true
                    else if (!loading) {
                        loading = true
                        scope.launch { loadVideo() }
                    }
                }.semantics { contentDescription = "播放视频" },
                contentAlignment = Alignment.Center,
            ) {
                poster?.let {
                    Image(it.asImageBitmap(), null, Modifier.fillMaxSize().testTag("chat.video.poster"), contentScale = ContentScale.Fit)
                }
                if (requested && loading) CircularProgressIndicator(color = Color.White)
                else Icon(Icons.Filled.PlayArrow, null, Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(24.dp)).padding(9.dp), tint = Color.White)
                duration?.let {
                    Text(DateUtils.formatElapsedTime(it), Modifier.align(Alignment.BottomStart).padding(7.dp)
                        .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp), color = Color.White)
                }
            }
        }
        Box(Modifier.align(Alignment.TopEnd)) { actions() }
    }
    error?.let { ErrorBanner(it) }
}

private enum class VideoMenuPage { Actions, Destination }

@Composable
internal fun VideoFileMenu(
    name: String,
    enabled: Boolean,
    download: () -> Unit,
    personalLabel: String,
    savePersonal: () -> Unit,
    teams: List<Pair<String, () -> Unit>>,
    share: () -> Unit,
) {
    var page by remember { mutableStateOf<VideoMenuPage?>(null) }
    Box {
        IconButton(enabled = enabled, onClick = { page = VideoMenuPage.Actions }) {
            Icon(Icons.Outlined.MoreVert, "$name 文件操作", tint = Color.White,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.65f), CircleShape).padding(3.dp))
        }
        DropdownMenu(expanded = page != null, onDismissRequest = { page = null }) {
            when (page) {
                VideoMenuPage.Actions -> {
                    VideoPrimaryMenuItem("下载", Icons.Outlined.Download) { page = null; download() }
                    VideoPrimaryMenuItem("保存", Icons.Outlined.Folder) { page = VideoMenuPage.Destination }
                    VideoPrimaryMenuItem("分享", Icons.Outlined.Share) { page = null; share() }
                }
                VideoMenuPage.Destination -> {
                    DropdownMenuItem(text = { Text("保存到") }, leadingIcon = { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回文件操作") },
                        onClick = { page = VideoMenuPage.Actions })
                    HorizontalDivider()
                    DropdownMenuItem(text = { Text(personalLabel) }, onClick = { page = null; savePersonal() })
                    teams.forEach { (label, save) ->
                        DropdownMenuItem(text = { Text(label) }, onClick = { page = null; save() })
                    }
                }
                null -> Unit
            }
        }
    }
}

@Composable
private fun VideoPrimaryMenuItem(title: String, icon: ImageVector, onClick: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp).padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
        Text(title, color = MaterialTheme.colorScheme.onSurface)
    }
}
