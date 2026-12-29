package org.agentteams.mobile

import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.text.format.DateUtils
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException

@Composable
internal fun ChatAudio(load: suspend () -> ByteArray, openOriginal: () -> Unit) {
    var requested by remember { mutableStateOf(false) }
    var data by remember { mutableStateOf<ByteArray?>(null) }
    var failed by remember { mutableStateOf(false) }
    val bytes = data
    if (bytes != null) AudioPreview(bytes, openOriginal)
    else if (!requested) {
        androidx.compose.material3.TextButton(onClick = { requested = true }) {
            Text(if (failed) "重试加载音频" else "加载音频")
        }
    } else {
        Text("正在读取音频…")
        LaunchedEffect(Unit) {
            try { data = load() }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { failed = true; requested = false }
        }
    }
}

// Reuse the bounded preview payload without persisting another copy of the delivery.
private class AudioBytes(private val bytes: ByteArray) : MediaDataSource() {
    override fun getSize() = bytes.size.toLong()
    override fun close() = Unit
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position < 0 || position >= bytes.size) return -1
        val start = position.toInt()
        val count = minOf(size, bytes.size - start)
        bytes.copyInto(buffer, offset, start, start + count)
        return count
    }
}

@Composable
internal fun AudioPreview(bytes: ByteArray, openExternal: () -> Unit) = key(bytes) {
    val manager = LocalContext.current.getSystemService(AudioManager::class.java)
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var duration by remember { mutableIntStateOf(0) }
    var position by remember { mutableIntStateOf(0) }
    var seek by remember { mutableStateOf<Float?>(null) }
    var playing by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var focusDenied by remember { mutableStateOf(false) }
    val attributes = remember {
        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
    }
    val focus = remember(manager) {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes)
            .setOnAudioFocusChangeListener { change ->
                if (change < 0 && playing) {
                    player?.pause()
                    playing = false
                }
            }.build()
    }
    fun pause() {
        if (playing) player?.pause()
        playing = false
        manager.abandonAudioFocusRequest(focus)
    }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { pause() }
    DisposableEffect(bytes, manager) {
        val media = MediaPlayer()
        media.setOnPreparedListener {
            duration = it.duration
            if (duration > 0) player = it else failed = true
        }
        media.setOnCompletionListener {
            playing = false
            position = 0
            manager.abandonAudioFocusRequest(focus)
        }
        media.setOnErrorListener { _, _, _ ->
            player = null
            playing = false
            failed = true
            manager.abandonAudioFocusRequest(focus)
            true
        }
        try {
            media.setAudioAttributes(attributes)
            media.setDataSource(AudioBytes(bytes))
            media.prepareAsync()
        } catch (_: Exception) {
            failed = true
        }
        onDispose {
            playing = false
            player = null
            manager.abandonAudioFocusRequest(focus)
            media.release()
        }
    }
    LaunchedEffect(playing) {
        while (playing) {
            position = player?.currentPosition ?: 0
            delay(200)
        }
    }
    val media = player
    if (failed) {
        Text("无法播放此音频，可用其他应用打开或下载原文件。")
        Action("用系统应用预览", click = openExternal)
    } else if (media == null) Text("正在读取音频…")
    else {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Action(if (playing) "暂停" else "播放") {
                if (playing) pause()
                else if (manager.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                    focusDenied = false
                    media.start()
                    playing = true
                } else focusDenied = true
            }
            val current = (seek?.toInt() ?: position).toLong() / 1000
            Text("  " + DateUtils.formatElapsedTime(current) + " / " + DateUtils.formatElapsedTime(duration / 1000L))
        }
        if (focusDenied) Text("暂时无法播放，请稍后再试。")
        Slider(value = seek ?: position.toFloat(), valueRange = 0f..duration.toFloat(),
            onValueChange = { seek = it },
            onValueChangeFinished = {
                seek?.let {
                    position = it.toInt()
                    media.seekTo(position)
                }
                seek = null
            })
    }
}
