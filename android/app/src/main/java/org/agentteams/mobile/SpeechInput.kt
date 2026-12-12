package org.agentteams.mobile

import android.Manifest
import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.MicNone
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import kotlinx.coroutines.*

@SuppressLint("MissingPermission") // Only called after the RECORD_AUDIO permission result.
private suspend fun recordAudio(finished: () -> Boolean) = withContext(Dispatchers.IO) {
    val size = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    check(size > 0) { "设备无法使用麦克风" }
    val recorder = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, 16000,
        AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(size, 6400))
    try {
        recorder.startRecording()
        check(recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "无法启动录音" }
        val samples = ShortArray(16000 * 60)
        var count = 0
        while (!finished() && count < samples.size) {
            ensureActive()
            val read = recorder.read(samples, count, minOf(1600, samples.size - count))
            check(read > 0) { "录音中断，请重试" }
            count += read
        }
        samples.copyOf(count)
    } finally {
        if (recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) recorder.stop()
        recorder.release()
    }
}

@Composable internal fun SpeechInput(enabled: Boolean, model: AppViewModel, append: (String) -> Unit, error: (String?) -> Unit) {
    val context = LocalContext.current
    val onResult by rememberUpdatedState(append)
    var active by remember { mutableStateOf<SpeechRecognizer?>(null) }
    val scope = rememberCoroutineScope()
    var recording by remember { mutableStateOf<Job?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    val busy = active != null || recording != null
    var seconds by remember { mutableIntStateOf(0) }
    fun close() {
        val recognizer = active
        active = null
        recognizer?.destroy()
        recording?.cancel()
        recording = null
        status = null
    }
    fun finish() {
        status = "正在转写…"
        active?.stopListening()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { close() }
    DisposableEffect(Unit) { onDispose { close() } }
    LaunchedEffect(busy, status == null) {
        if (!busy || status != null) return@LaunchedEffect
        seconds = 0
        while (seconds < 60) { delay(1000); seconds++ }
        finish()
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (!allowed) { error("请授权麦克风后重试，或继续输入文字"); return@rememberLauncherForActivityResult }
        val local = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        if (!local) {
            recording = scope.launch {
                val current = coroutineContext.job
                try {
                    val audio = recordAudio { status != null }
                    if (audio.none { it > 128 || it < -128 }) {
                        error("未听到语音，请检查麦克风后重试")
                        return@launch
                    }
                    val dir = context.cacheDir.resolve("whisper-ff41770")
                    status = "正在准备本地转写…"
                    model.prepareSpeech(dir) { index ->
                        if (current.isActive) status = "正在下载本地模型（$index/4）"
                    }
                    status = "正在本地转写…"
                    val text = transcribe(dir, audio)
                    if (text.isBlank()) error("未识别到文字，请重试") else onResult(text)
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    error(when {
                        status == null -> "录音失败，请检查麦克风后重试"
                        failure is java.io.IOException -> "无法加载本地模型，请检查 Dashboard 连接后重试"
                        else -> "本地转写失败，请重新录音"
                    })
                } finally {
                    if (recording === current) { recording = null; status = null }
                }
            }
            return@rememberLauncherForActivityResult
        }
        try {
            if (Build.VERSION.SDK_INT < 31) return@rememberLauncherForActivityResult
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            active = recognizer
            status = null
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() { if (active === recognizer) status = "正在转写…" }
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onError(code: Int) {
                    if (active !== recognizer) return
                    close()
                    error("语音识别失败（$code），可重新录音")
                }
                override fun onResults(results: Bundle?) {
                    if (active !== recognizer) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    close()
                    if (text.isNullOrBlank()) error("未识别到文字，请重试") else onResult(text)
                }
            })
            recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true))
        } catch (_: RuntimeException) {
            close()
            error("无法启动录音，请检查系统语音服务")
        }
    }
    IconButton(enabled = enabled, onClick = { error(null); permission.launch(Manifest.permission.RECORD_AUDIO) }) {
        Icon(Icons.Outlined.MicNone, "语音", Modifier.size(19.dp))
    }
    if (busy) AlertDialog(onDismissRequest = ::close, title = { Text(status ?: "录音中 · $seconds 秒") },
        text = { Text("音频仅在设备上处理，转写后可编辑。") },
        confirmButton = { Action("完成", status == null, primary = true, click = ::finish) },
        dismissButton = { Action("取消") { close() } })
}
