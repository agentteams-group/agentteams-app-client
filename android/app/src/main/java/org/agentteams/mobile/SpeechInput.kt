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
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Stop
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.combinedClickable
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.style.TextOverflow
import androidx.activity.compose.BackHandler
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.agentteams.mobile.core.ChatExecution
import org.agentteams.mobile.core.AccountSession
import org.agentteams.mobile.core.DeviceDictation
import org.agentteams.mobile.core.LiveDictation
import org.agentteams.mobile.core.correctDictation
import org.agentteams.mobile.core.dictationContext
import org.agentteams.mobile.core.transcribeSpeech

internal val AccountSession.dictationKey get() = "dictation.autoCorrect.$controller.$userId"

// Only use a speculative transcript after the full silence window. A resumed
// phrase invalidates it even when the decoder has already finished.
internal class LocalSpeechWindow(
    private val scope: CoroutineScope,
    private val continuous: Boolean,
    private val speculative: Boolean = true,
    private val recognize: suspend (ShortArray) -> String,
) {
    private val inference = Mutex()
    private var heard = false
    private var quiet = 0
    private var prediction: Deferred<Result<String>>? = null
    val finished get() = quiet >= if (continuous) 16000 else 11200

    fun append(samples: ShortArray, end: Int, read: Int, peak: Float) {
        if (peak > 0.025f) {
            heard = true
            quiet = 0
            prediction?.cancel()
            prediction = null
        } else if (heard) {
            quiet += read
            if (speculative && quiet >= 5600 && prediction == null) {
                val snapshot = samples.copyOf(end)
                prediction = scope.async(Dispatchers.Default) {
                    inference.withLock {
                        runCatching { recognize(snapshot) }
                    }
                }
            }
        }
    }

    suspend fun transcript(audio: ShortArray): String =
        prediction?.await()?.getOrThrow() ?: inference.withLock { recognize(audio) }
}

@SuppressLint("MissingPermission") // Only called after the RECORD_AUDIO permission result.
private suspend fun recordAudio(window: LocalSpeechWindow?, preview: ((ShortArray) -> Unit)?, volume: (Float) -> Unit, finished: () -> Boolean) = withContext(Dispatchers.IO) {
    val size = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
    check(size > 0) { "设备无法使用麦克风" }
    val recorder = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, 16000,
        AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(size, 6400))
    try {
        recorder.startRecording()
        check(recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "无法启动录音" }
        val samples = ShortArray(16000 * 60)
        var count = 0
        var nextPreview = 48000
        while (!finished() && window?.finished != true && count < samples.size) {
            ensureActive()
            val read = recorder.read(samples, count, minOf(1600, samples.size - count))
            check(read > 0) { "录音中断，请重试" }
            var peak = 0
            for (i in count until count + read) peak = maxOf(peak, kotlin.math.abs(samples[i].toInt()))
            count += read
            val level = (peak / 8000f).coerceAtMost(1f)
            volume(level)
            if (preview != null && count >= nextPreview) {
                nextPreview += 48000
                preview(samples.copyOf(count))
            }
            window?.append(samples, count, read, level)
        }
        samples.copyOf(count)
    } finally {
        if (recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) recorder.stop()
        recorder.release()
    }
}

internal fun hasDeviceRecognizer(context: android.content.Context) =
    Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)

@Composable internal fun RowScope.SpeechInput(enabled: Boolean, model: AppViewModel, route: Pair<String, ChatExecution?>, append: (String, Boolean) -> Unit,
    error: (String?) -> Unit, navigation: Boolean = false,
    continuous: Boolean = false, feedback: (String) -> Unit = {}, longPress: (() -> Unit)? = null,
    cloud: AccountSession? = null, dictationRoom: String? = null,
    normal: @Composable RowScope.(@Composable () -> Unit) -> Unit) {
    val context = LocalContext.current
    val latestRoute by rememberUpdatedState(route)
    var recordedRoute by remember { mutableStateOf<Pair<String, ChatExecution?>?>(null) }
    val onResult by rememberUpdatedState(append)
    var active by remember { mutableStateOf<SpeechRecognizer?>(null) }
    val scope = rememberCoroutineScope()
    var recording by remember { mutableStateOf<Job?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    val busy = active != null || recording != null
    var seconds by remember { mutableIntStateOf(0) }
    var sendAfter by remember { mutableStateOf(false) }
    var dictation by remember { mutableStateOf(DeviceDictation()) }
    var live by remember { mutableStateOf<LiveDictation?>(null) }
    var partial by remember { mutableStateOf("") }
    fun refresh() { partial = live?.preview(dictation.partial) ?: dictation.partial }
    fun checkPartial() { live?.tick(dictation.partial, ::refresh) }
    var levels by remember { mutableStateOf(List(10) { 0f }) }
    fun level(value: Float) { levels = levels.drop(1) + value }
    fun close() {
        live?.cancel()
        live = null
        val recognizer = active
        active = null
        recognizer?.destroy()
        recording?.cancel()
        recording = null
        status = null
    }
    fun finish(send: Boolean = false) {
        if (!busy || status != null) return
        sendAfter = send
        status = "正在转写…"
        active?.stopListening()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { close() }
    BackHandler(busy) { close() }
    LaunchedEffect(enabled, route) { if (!enabled || route != recordedRoute) close() }
    LaunchedEffect(busy, status) {
        if (busy && status != null) {
            delay(60000)
            close()
            error("转写超时，请重新录音")
        }
    }
    DisposableEffect(Unit) { onDispose { close() } }
    LaunchedEffect(busy, status == null) {
        if (!busy || status != null) return@LaunchedEffect
        seconds = 0
        while (seconds < (if (navigation && !continuous) 12 else 60)) {
            delay(1000)
            seconds++
            if (seconds % 3 == 0 && active != null) checkPartial()
        }
        finish()
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (!allowed) { error("请授权麦克风后重试，或继续输入文字"); return@rememberLauncherForActivityResult }
        if (!enabled || busy || latestRoute != recordedRoute) return@rememberLauncherForActivityResult
        dictation = DeviceDictation()
        partial = ""
        val session = model.state.value.session
        val preferences = context.getSharedPreferences("speech", 0)
        live = if (navigation || session == null || dictationRoom == null ||
            !preferences.getBoolean(session.dictationKey, true)) null else LiveDictation(scope) { phrase ->
            val state = model.state.value
            val brief = state.matrix.rooms[dictationRoom]?.dictationContext(session.userId,
                state.tasks.firstOrNull { it.roomId == dictationRoom || it.executionRoomId == dictationRoom }?.title)
            if (brief == null || session.id != state.session?.id || latestRoute != recordedRoute) phrase
            else model.api.correctDictation(session, phrase, brief)
        }
        sendAfter = false
        levels = List(10) { 0f }
        val local = cloud == null && hasDeviceRecognizer(context)
        if (!local) {
            recording = scope.launch {
                val current = coroutineContext.job
                try {
                    val dir = context.cacheDir.resolve("whisper-ff41770")
                    val prepared by lazy { async {
                        runCatching {
                            model.prepareSpeech(dir) { index ->
                                if (current.isActive && status != null) status = "正在下载本地模型（$index/4）"
                            }
                        }
                    } }
                    suspend fun recognize(samples: ShortArray): String {
                        if (cloud != null) {
                            currentCoroutineContext().ensureActive()
                            check(model.state.value.session?.id == cloud.id)
                            return model.api.transcribeSpeech(cloud,samples)
                        }
                        prepared.await().getOrThrow()
                        return transcribe(dir, samples)
                    }
                    val window = if (navigation) LocalSpeechWindow(this,continuous,cloud == null,::recognize) else null
                    val inference = Mutex()
                    var previewJob: Job? = null
                    val preview: ((ShortArray) -> Unit)? = if (navigation || cloud != null) null else { snapshot ->
                        if (previewJob?.isActive != true) previewJob = launch {
                            val words = runCatching { inference.withLock { recognize(snapshot) } }.getOrNull()
                            ensureActive()
                            if (status == null && !words.isNullOrBlank()) {
                                dictation = dictation.update(words)
                                refresh()
                                checkPartial()
                            }
                        }
                    }
                    val audio = recordAudio(window, preview, { peak ->
                        if (current.isActive) level(peak)
                        if (cloud == null && navigation && peak > 0.025f) prepared.start()
                    }) { status != null }
                    if (cloud != null && window?.finished != true) {
                        error(if (audio.any { it > 200 || it < -200 }) "单段语音过长，未发送。请分段重说" else "未听到语音")
                        return@launch
                    }
                    if (audio.none { it > 128 || it < -128 }) {
                        error("未听到语音，请检查麦克风后重试")
                        return@launch
                    }
                    if (cloud != null) status = "正在百炼识别…" else {
                        status = "正在准备本地转写…"
                        prepared.await().getOrThrow()
                        status = "正在本地转写…"
                    }
                    previewJob?.cancel()
                    val raw = window?.transcript(audio) ?: inference.withLock { recognize(audio) }
                    ensureActive()
                    val text = live?.finish(raw) ?: raw
                    ensureActive()
                    if (text.isBlank()) error("未识别到文字，请重试") else if (latestRoute == recordedRoute) onResult(text, sendAfter)
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    error(when {
                        status == null -> "录音失败，请检查麦克风后重试"
                        cloud != null -> "百炼转写失败，未发送。请检查工作区登录、权限和语音配置。"
                        failure is java.io.IOException -> "无法加载本地模型，请检查模型下载网络后重试"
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
                override fun onRmsChanged(rmsdB: Float) { if (active === recognizer) level((rmsdB / 10f).coerceIn(0f, 1f)) }
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() { if (active === recognizer) status = "正在转写…" }
                override fun onPartialResults(partialResults: Bundle?) {
                    if (active === recognizer) {
                        dictation = dictation.update(partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull())
                        refresh()
                    }
                }
                override fun onEvent(eventType: Int, params: Bundle?) {}
                private fun complete(text: String?, failure: String) {
                    if (active !== recognizer) return
                    val result = dictation.finish(text, navigation, sendAfter)
                    val correction = live
                    if (result == null || latestRoute != recordedRoute || correction == null) {
                        close()
                        if (latestRoute == recordedRoute) {
                            if (result == null) error(failure) else onResult(result.first, result.second)
                        }
                        return
                    }
                    active = null
                    recognizer.destroy()
                    status = "正在转写…"
                    recording = scope.launch(start = CoroutineStart.LAZY) {
                        val fixed = correction.finish(result.first)
                        ensureActive()
                        recording = null
                        status = null
                        if (latestRoute == recordedRoute) onResult(fixed, result.second)
                    }
                    recording?.start()
                }
                override fun onError(code: Int) {
                    complete(null, if (continuous && (code == SpeechRecognizer.ERROR_SPEECH_TIMEOUT || code == SpeechRecognizer.ERROR_NO_MATCH)) "未听到语音" else "语音识别失败（$code），可重新录音")
                }
                override fun onResults(results: Bundle?) {
                    complete(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull(), "未识别到文字，请重试")
                }
            })
            recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                .apply { if (continuous) putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1000L) }
                .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true))
        } catch (_: RuntimeException) {
            close()
            error("无法启动录音，请检查系统语音服务")
        }
    }
    if (continuous) {
        LaunchedEffect(Unit) {
            recordedRoute = route
            permission.launch(Manifest.permission.RECORD_AUDIO)
        }
        LaunchedEffect(status,partial) { feedback(status ?: partial) }
        return
    }
    if (!busy) normal {
        val start = { error(null); recordedRoute = route; permission.launch(Manifest.permission.RECORD_AUDIO) }
        if (longPress != null) {
            Box(Modifier.size(if (navigation) 48.dp else 36.dp,48.dp).combinedClickable(enabled = enabled, onClick = start,
                onLongClickLabel = "持续语音，明确指令自动发送", onLongClick = longPress),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.MicNone, if (navigation) "语音导航" else "语音", Modifier.size(19.dp))
            }
        } else IconButton(modifier = Modifier.size(if (navigation) 48.dp else 36.dp, 48.dp), enabled = enabled, onClick = start) {
            Icon(Icons.Outlined.MicNone, if (navigation) "语音导航" else "语音", Modifier.size(19.dp))
        }
    } else if (navigation) {
        VoiceBubble(status ?: partial.ifBlank { "正在听…" }, ::close) {
            if (status == null) TextButton(onClick = { finish() }) {
                Text("结束录音", color = androidx.compose.ui.graphics.Color.White)
            }
        }
    } else {
        IconButton(onClick = ::close) { Icon(Icons.Filled.Close, "取消录音", Modifier.size(18.dp)) }
        Text(status ?: partial.ifBlank { "录音中…" }, Modifier.weight(1f), style = chatBody,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text("${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}", style = MaterialTheme.typography.bodySmall)
        val color = MaterialTheme.colorScheme.tertiary
        val width = androidx.compose.ui.platform.LocalWindowInfo.current.containerSize.width
        val density = androidx.compose.ui.platform.LocalDensity.current
        if (width >= with(density) { 360.dp.toPx() } && density.fontScale < 1.5f) {
            Canvas(Modifier.padding(start = 6.dp).size(46.dp, 18.dp)) {
                levels.forEachIndexed { index, value ->
                    val x = (index + .5f) * size.width / levels.size
                    val h = maxOf(1.dp.toPx(), value * center.y)
                    drawLine(color, Offset(x, center.y - h), Offset(x, center.y + h), 2.dp.toPx())
                }
            }
        }
        IconButton(enabled = status == null, onClick = { finish() }) {
            Icon(Icons.Filled.Stop, "停止录音并编辑", Modifier.size(20.dp))
        }
        Action("发送", enabled && status == null, primary = true) { finish(true) }
    }
}
