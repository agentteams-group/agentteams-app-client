package org.agentteams.mobile

import android.Manifest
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
import kotlinx.coroutines.delay

@Composable internal fun SpeechInput(enabled: Boolean, append: (String) -> Unit, error: (String) -> Unit) {
    val context = LocalContext.current
    val onResult by rememberUpdatedState(append)
    var active by remember { mutableStateOf<SpeechRecognizer?>(null) }
    var transcribing by remember { mutableStateOf(false) }
    var seconds by remember { mutableIntStateOf(0) }
    fun close() {
        val recognizer = active
        active = null
        recognizer?.destroy()
    }
    DisposableEffect(Unit) { onDispose { close() } }
    LaunchedEffect(active) {
        seconds = 0
        while (active != null && !transcribing) { delay(1000); seconds++ }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (!allowed) { error("请授权麦克风后重试，或继续输入文字"); return@rememberLauncherForActivityResult }
        val local = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        if (!local && !SpeechRecognizer.isRecognitionAvailable(context)) {
            error("设备没有可用的语音识别服务"); return@rememberLauncherForActivityResult
        }
        try {
            val recognizer = if (Build.VERSION.SDK_INT >= 31 && local) SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                else SpeechRecognizer.createSpeechRecognizer(context)
            active = recognizer
            transcribing = false
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() { if (active === recognizer) transcribing = true }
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
    IconButton(enabled = enabled, onClick = { permission.launch(Manifest.permission.RECORD_AUDIO) }) {
        Icon(Icons.Outlined.MicNone, "语音", Modifier.size(19.dp))
    }
    if (active != null) AlertDialog(onDismissRequest = ::close, title = { Text(if (transcribing) "正在转写…" else "录音中 · $seconds 秒") },
        confirmButton = { Action("完成", !transcribing, primary = true) { transcribing = true; active?.stopListening() } },
        dismissButton = { Action("取消") { close() } })
}
