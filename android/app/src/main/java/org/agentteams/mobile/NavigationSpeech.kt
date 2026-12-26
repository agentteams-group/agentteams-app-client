package org.agentteams.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.serialization.json.buildJsonObject
import org.agentteams.mobile.core.*
import java.util.UUID

internal val AccountSession.cloudSpeechKey get() = "continuous.dashscope.$controller.$userId"

internal class NavigationSpeech {
    var insertDraft: ((String, String) -> Boolean)? = null
    fun fill(room: String?, content: String): Boolean =
        room != null && content.isNotBlank() && insertDraft?.invoke(room, content) == true

    var toolsExpanded by mutableStateOf(true)
    var toolsPosition by mutableFloatStateOf(.5f)
    var enabled by mutableStateOf(false)
    var paused by mutableStateOf(false)
    var covered by mutableStateOf(false)
    var expanded by mutableStateOf(false)
    var jump by mutableStateOf<String?>(null)
    var composerRoom by mutableStateOf<String?>(null)
        private set
    fun activeIn(room: String?) = enabled && (composerRoom == null || composerRoom == room)
    fun start(room: String? = null) {
        composerRoom = room
        expanded = false; paused = false; enabled = true
    }
}

internal val LocalNavigationSpeech = staticCompositionLocalOf<NavigationSpeech?> { null }

internal fun List<BoardTask>.byPronunciation(text: String): List<BoardTask> {
    if (android.os.Build.VERSION.SDK_INT < 29 || text.length !in 2..48 || text.none { it in '一'..'龥' }) return emptyList()
    val latin = android.icu.text.Transliterator.getInstance("Han-Latin; Latin-ASCII; Lower")
    fun key(value: String) = " " + latin.transliterate(value.filter(Char::isLetterOrDigit)).trim() + " "
    val query = key(text)
    return filter { query in key(it.title) }
}

internal fun AppState.quickVoice(text: String): NavigationAction? {
    localNavigation(text)?.let { return it }
    val name = spokenTask(text) ?: return null
    if (tasks.none { name in it.title.filter(Char::isLetterOrDigit).lowercase() } &&
        tasks.byPronunciation(name).isEmpty()) return null
    return NavigationAction("open_task", name)
}

private data class SpeechDelivery(val room: String, val run: ChatExecution?, val words: String, val queue: Boolean,
                                   val stop: Boolean = false) {
    fun matches(active: ChatExecution?) = active?.status != "stopping" &&
        active?.takeIf { it.status == "running" } == run && (!stop || run?.stop == true && !run.group)
}

@Composable
internal fun BoxScope.NavigationSpeechHost(
    state: AppState, model: AppViewModel, speech: NavigationSpeech, route: String,
    listen: @Composable ((String) -> Unit, (String?) -> Unit, (String) -> Unit) -> Unit = { result, error, partial ->
        Row {
            val cloud = state.session?.takeIf { speech.composerRoom != null &&
                LocalContext.current.getSharedPreferences("speech",0).getBoolean(it.cloudSpeechKey,false) }
            SpeechInput(true,model,"navigation" to null,append = { text, _ -> result(text) },
                error = error,navigation = true,continuous = true,feedback = partial,cloud = cloud) {}
        }
    },
) {
    val session = state.session ?: return
    val jump = speech.jump
    LaunchedEffect(jump) { if (jump != null) { delay(650); speech.jump = null } }
    if (jump != null) {
        SpeechCaption("正在跳转…",jump,true)
    }
    if (!speech.activeIn(state.selectedRoom?.id) || (speech.composerRoom != null && speech.covered)) return
    val bound = speech.composerRoom
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val foreground by lifecycle.currentStateAsState()
    if (foreground != Lifecycle.State.RESUMED) return
    val cloud = bound != null && context.getSharedPreferences("speech",0).getBoolean(session.cloudSpeechKey,false)
    // Keep the listening mode above the route. Never take uncommitted words to a new room.
    key(route,bound,session.id,cloud) {
        var cycle by remember { mutableIntStateOf(0) }
        var partial by remember { mutableStateOf("") }
        var held by remember { mutableStateOf("") }
        var words by remember { mutableStateOf<String?>(null) }
        var notice by remember { mutableStateOf<String?>(null) }
        var choices by remember { mutableStateOf(emptyList<VoiceChoice>()) }
        var choice by remember { mutableStateOf<VoiceChoice?>(null) }
        var pending by remember { mutableStateOf<SpeechDelivery?>(null) }
        var sending by remember { mutableStateOf(false) }
        fun resume(keep: Boolean = false) {
            partial = ""; words = null; notice = null; pending = null; choice = null
            if (!keep) { held = ""; choices = emptyList() }
            speech.paused = false; speech.expanded = false; cycle++
        }
        fun pause(reason: String) {
            speech.paused = true; speech.expanded = true; notice = reason
        }
        suspend fun deliver(item: SpeechDelivery) {
            currentCoroutineContext().ensureActive()
            if (lifecycle.currentState != Lifecycle.State.RESUMED || !speech.activeIn(item.room)) return
            val current = model.state.value
            val room = item.room
            val run = item.run
            val active = current.execution(room, "")
            if (voiceDraftContent(item.words) != null || current.session?.id != session.id || current.selectedRoom?.id != room ||
                (bound != room && current.assistantRooms.none { it.id == room }) || !current.syncReady || !current.writable(room) ||
                !item.matches(active) ||
                (run != null && (run.group || !current.controlReady(room,run)))) {
                pause("会话已变化，未发送"); return
            }
            val txn = UUID.randomUUID().toString()
            if (item.stop && run != null) {
                if (!model.send(room,"停止当前执行",null,txn,run.control("stop",txn),controlRun = run)) {
                    pause("停止请求未确认，请核对运行状态"); return
                }
            } else if (run != null && item.queue) {
                model.enqueue(room,QueuedMessage(item.words,null,txn,run,null,buildJsonObject {}))
            } else {
                if (run != null && !run.steer) { pause("当前执行不支持补充"); return }
                val extra = run?.control("steer",txn) ?: buildJsonObject {}
                if (!model.send(room,item.words,null,txn,extra,controlRun = run)) {
                    pause("发送未确认，请先核对会话"); return
                }
            }
            resume()
        }
        val room = state.selectedRoom?.id?.takeIf { id -> id == bound || state.assistantRooms.any { it.id == id } }
        val currentRun = pending?.let { state.execution(it.room,"") }
        LaunchedEffect(pending,currentRun) {
            val request = pending ?: return@LaunchedEffect
            if (!request.matches(currentRun)) {
                pending = null
                pause("执行已变化，请重新说出指令")
            }
        }
        if (!speech.paused && words == null && choice == null) key(cycle) {
            listen({ text -> words = listOf(held,text).filter(String::isNotBlank).joinToString(" ") },
                { reason ->
                    if (reason != null) {
                        if (reason.startsWith("未听到语音") || reason.startsWith("未识别到文字")) resume(true)
                        else pause(reason)
                    }
                }, { partial = it })
        }
        LaunchedEffect(words,choice,sending,speech.paused) {
            try {
                if (sending) {
                    val request = pending ?: return@LaunchedEffect
                    pending = null
                    try { deliver(request) } finally { sending = false }
                    return@LaunchedEffect
                }
                if (speech.paused) return@LaunchedEffect
                val text = words ?: choice?.title ?: return@LaunchedEffect
                voiceDraftContent(text)?.let { content ->
                    pending = null
                    if (speech.fill(state.selectedRoom?.id, content)) {
                        if (bound != null) resume() else speech.enabled = false
                    }
                    else pause("请在可用的助手输入框中填入内容，未发送。")
                    return@LaunchedEffect
                }
                when (text.filter(Char::isLetterOrDigit)) {
                    "停止监听","结束语音","退出持续语音" -> { speech.enabled = false; return@LaunchedEffect }
                    "暂停监听" -> { pause("已暂停"); return@LaunchedEffect }
                    "取消","算了" -> { resume(); return@LaunchedEffect }
                }
                val selection = choice ?: if (choices.isNotEmpty()) {
                    spokenChoice(text,choices.map { it.title })?.let { choices[it] }
                        ?: run { resume(true); return@LaunchedEffect }
                } else {
                    val run = room?.let { state.execution(it,"") }?.takeIf { it.status == "running" }
                    if (text.filter(Char::isLetterOrDigit) == "停止当前执行") {
                        if (room == null || run == null || run.group || !run.stop || !state.controlReady(room,run)) {
                            pause("当前没有可停止的执行")
                        } else {
                            pending = SpeechDelivery(room,run,text,queue=false,stop=true)
                            pause("确认停止当前执行？")
                        }
                        return@LaunchedEffect
                    }
                    val local = if (bound == null) state.quickVoice(text) else null
                    // The device recognizer uses the system language. Bundled Whisper uses Chinese.
                    val brief = if (bound != null && bound == room &&
                        (cloud || java.util.Locale.getDefault().language == "zh" || !hasDeviceRecognizer(context))) {
                        state.matrix.rooms[bound]?.chineseSpeechContext(session.userId, state.tasks.firstOrNull {
                            it.roomId == bound || it.executionRoomId == bound
                        }?.title)
                    } else null
                    val parent = bound?.let { state.topicParent(it) ?: it }
                    val action = local ?: model.api.resolveNavigation(session,text,"chat",state.voiceTask()!=null,
                        continuousRun = run != null, fromComposer = bound != null, context = brief,
                        assistantChat = parent != null && state.assistantRooms.any { it.id == parent })
                    currentCoroutineContext().ensureActive()
                    if (lifecycle.currentState != Lifecycle.State.RESUMED || model.state.value.session?.id != session.id ||
                        model.state.value.selectedRoom?.id != state.selectedRoom?.id) return@LaunchedEffect
                    if (action.action == "hold") { held = text; resume(true); return@LaunchedEffect }
                    if (action.action == "ignore") { resume(); return@LaunchedEffect }
                    if (action.action in setOf("confirm","send","queue","supplement")) {
                        if (room == null) { resume(); return@LaunchedEffect }
                        val request = SpeechDelivery(room,run,text,action.action == "queue" || action.action == "confirm" && run != null)
                        if (action.action == "confirm" || (run == null) != (action.action == "send")) {
                            pending = request; pause("请核对后发送")
                        } else deliver(if (brief != null && !action.correctedText.isNullOrBlank())
                            request.copy(words = action.correctedText.orEmpty()) else request)
                        return@LaunchedEffect
                    }
                    if (bound != null) { resume(); return@LaunchedEffect }
                    val matches = state.voiceChoices(action)
                    if (matches.isEmpty()) { pause("未找到可访问的目标"); return@LaunchedEffect }
                    if (matches.size > 1) { held = ""; choices = matches; resume(true); return@LaunchedEffect }
                    matches.single()
                }
                speech.jump = text
                model.navigateByVoice(selection.target)
                resume()
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { pause("处理失败，请核对后重试") }
        }
        if (jump == null && !speech.expanded && !speech.paused && choices.isEmpty() && (words != null || partial.isNotBlank() || held.isNotBlank())) {
            SpeechCaption(if (words == null) "正在听…" else "正在理解…",words ?: (held + partial),words != null)
        }
        if ((bound != null || speech.toolsExpanded) && (speech.expanded || speech.paused || choices.isNotEmpty())) {
            Surface(Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top=66.dp).widthIn(max=340.dp),
                shape=MaterialTheme.shapes.large,color=Color(0xF3222428),contentColor=Color.White) {
                Column(Modifier.padding(12.dp)) {
                    Text(notice ?: if (choices.isNotEmpty()) "请说序号或标题关键词" else "持续语音")
                    pending?.let { Text(it.words) } ?: partial.takeIf { it.isNotBlank() }?.let { Text(it) }
                    if (choices.isNotEmpty()) Column(Modifier.heightIn(max=200.dp).verticalScroll(androidx.compose.foundation.rememberScrollState())) {
                        choices.forEachIndexed { i,c -> TextButton({ choice = c }) { Text("${i+1}. ${c.title}",color=Color.White) } }
                    }
                    Row {
                        if (pending != null) TextButton({ sending = true },enabled=!sending) { Text(if (pending?.stop == true) "确认停止" else "确认发送",color=Color.White) }
                        TextButton({ if (speech.paused) resume() else pause("已暂停") },enabled=!sending) {
                            Text(if (speech.paused) "继续监听" else "暂停监听",color=Color.White)
                        }
                        TextButton({ speech.enabled = false }) { Text("结束持续语音",color=Color.White) }
                    }
                }
            }
        }
    }
}

@Composable private fun BoxScope.SpeechCaption(title:String,text:String,spinning:Boolean) {
    Surface(Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top=66.dp).widthIn(max=320.dp),
        shape=MaterialTheme.shapes.large,color=Color(0xF3222428),contentColor=Color.White) {
        Column(Modifier.padding(14.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically) {
                if (spinning) CircularProgressIndicator(Modifier.size(16.dp),strokeWidth=2.dp,color=Color.White)
                Text(title,Modifier.padding(start=6.dp))
            }
            Text(text,maxLines=3)
        }
    }
}
