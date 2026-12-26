package org.agentteams.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.Alignment
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import org.agentteams.mobile.core.*

data class VoiceTarget(
    val page: String, val id: String = "", val query: String = "", val scope: String = "",
    val event: String? = null
)

internal data class VoiceChoice(val title: String, val target: VoiceTarget)
internal val inboxPages = setOf("inbox", "approvals", "questions", "mentions", "reminders", "expiring", "unread", "failed_messages")
private val homePages = inboxPages + setOf("home", "archived_chats", "assistants", "teams", "workbench", "files", "account", "archived_tasks")
private const val unsupported = "当前版本暂不支持该项能力"

internal fun AppState.voiceTask(): BoardTask? {
    val room = selectedRoom
    return if (room != null) tasks.singleOrNull { it.executionRoomId == room.id }
    else tasks.find { it.id == selectedTask }
}

private fun String.keyName() = filter(Char::isLetterOrDigit).lowercase()
private fun <T> List<T>.matching(name: String, labels: (T) -> List<String>): List<T> {
    val key = name.keyName()
    if (key.isEmpty()) return emptyList()
    val exact = filter { item -> labels(item).any { it.equals(name, true) } }
    if (exact.isNotEmpty()) return exact
    val names = map { it to labels(it).map(String::keyName) }
    return names.filter { key in it.second }.ifEmpty {
        names.filter { (_, values) -> values.any { key in it } }
    }.map { it.first }
}

internal fun AppState.voiceChoices(command: NavigationAction): List<VoiceChoice> {
    val (action, target, scope) = command
    fun one(page: String, id: String = "", query: String = "", filter: String = "") =
        listOf(VoiceChoice("", VoiceTarget(page, id, query, filter)))
    fun roomPage(page: String, query: String = "") =
        selectedRoom?.let { one("room", it.id, query, page) }.orEmpty()
    when (action) {
        "locate" -> return when (scope) {
            "back" -> one("back")
            "previous_chat" -> previousChat?.takeIf { id -> rooms.any { it.id == id } }?.let { one("room", it) }.orEmpty()
            "new_chat","main_chat" -> {
                val parent = selectedRoom?.id?.let { topicParent(it) ?: it }
                val candidates = assistantRooms.filter { it.id == parent }.ifEmpty { if (scope == "new_chat") assistantRooms else emptyList() }
                candidates.map { VoiceChoice(it.name, VoiceTarget("room",it.id,scope = if (scope == "new_chat") "chat_topics" else "")) }
            }
            "topic" -> topics.values.flatten().filter { !it.archived && canAccessRoom(it.roomId) && it.roomId in matrix.rooms }
                .matching(target) { listOf(it.title) }.map { VoiceChoice(it.title,VoiceTarget("room",it.roomId)) }
            "all_messages" -> rooms.filter { !it.encrypted && target.isNotBlank() && it.messages.any { msg -> msg.body.contains(target,true) } }
                .map { VoiceChoice(it.name,VoiceTarget("room",it.id,target,"search")) }
            "team_members" -> voiceChoices(NavigationAction("open_team",target))
            "offline" -> {
                val names = assistants.filter { it.phase != "Running" || it.state in setOf("Stopped","Sleeping") }.map { it.name }
                error(if (names.isEmpty()) "暂无离线助手" else "离线助手：" + names.joinToString("、"))
            }
            "next_approval","next_question","next_reminder" -> {
                val items = when (scope) {
                    "next_approval" -> approvals.map { it.roomId to it.eventId }
                    "next_question" -> questions.map { it.roomId to it.eventId }
                    else -> reminders.map { it.first to it.second.id }
                }.filter { it.first in matrix.rooms && canAccessRoom(it.first) }
                if (items.isEmpty()) emptyList() else {
                    val next = (items.indexOfFirst { it.second == voiceEvents[scope] } + 1) % items.size
                    val (id,event) = items[next]
                    listOf(VoiceChoice("",VoiceTarget("room",id,scope=scope,event=event)))
                }
            }
            "members" -> roomPage("chat_context")
            "gallery" -> roomPage("chat_files")
            "queue","latest_message","first_unread","latest_reply","thread","readers","activity","reply","attach","mention" -> roomPage(scope,target)
            "up_folder","root_folder","folder" -> one("files",query=target,filter=scope)
            "recent_file" -> lastFile?.let { listOf(VoiceChoice("",it)) }.orEmpty()
            "latest_artifact","artifact_type" -> one("artifacts",query=target,filter=scope)
            "node_outputs" -> voiceTask()?.let { one("artifacts",it.id) }.orEmpty()
            "by_project","by_status","reset_board" -> one("board",filter=scope)
            "completed","failed","cancelled","pending","today","yesterday","today_completed","recent_task",
            "parent_task","active_node","failed_node","team_tasks","project_tasks" -> {
                val current = voiceTask()
                val zone = java.time.ZoneId.systemDefault()
                val date = java.time.LocalDate.now(zone).minusDays(if (scope == "yesterday") 1 else 0)
                fun time(value: String?) = value?.let { runCatching { java.time.Instant.parse(it) }.getOrNull() }
                val latest = if (scope == "recent_task") tasks.mapNotNull { time(it.created) }.maxOrNull() else null
                tasks.filter { task ->
                    when (scope) {
                        "completed","failed","cancelled","pending" -> task.stage.name.equals(scope,true)
                        "recent_task" -> latest != null && time(task.created) == latest
                        "today","yesterday","today_completed" -> time(if (scope == "today_completed") task.finished else task.created)?.atZone(zone)?.toLocalDate() == date &&
                            (scope != "today_completed" || task.stage == TaskStage.COMPLETED)
                        "team_tasks" -> task.teamId.contains(target,true) || teams.any { it.name == task.teamId && it.title.contains(target,true) }
                        "project_tasks" -> task.projectId.contains(target,true) || task.projectTitle.contains(target,true)
                        else -> current != null && task.id != current.id && task.teamId == current.teamId && task.projectId == current.projectId &&
                            (if (scope == "parent_task") task.taskId == (current.parentTaskId ?: current.mainTaskId)
                            else (task.parentTaskId ?: task.mainTaskId) == current.taskId &&
                                (if (scope == "failed_node") task.stage == TaskStage.FAILED else task.stage in setOf(TaskStage.ACTIVE,TaskStage.ASSIGNED)))
                    }
                }.map { VoiceChoice(it.title + " · " + it.id,VoiceTarget("task",it.id)) }
            }
            else -> error(unsupported)
        }
        "open_task_board" -> return one("board")
        "open_artifacts" -> return one("artifacts")
        "open_page" -> return when (target) {
            in homePages -> one(target)
            "recent_chat" -> HomeDigest(this).recent.firstOrNull()?.let { one("room", it.id) }.orEmpty()
            "chat_topics", "reminder_settings" -> {
                val id = selectedRoom?.id ?: error("请先打开助手会话。")
                if (assistantRooms.none { it.id == (topicParent(id) ?: id) }) error("请先打开助手会话。")
                roomPage(if (target == "chat_topics") target else "chat_context")
            }
            "chat_tasks", "chat_files", "chat_context" -> roomPage(target)
            else -> error(unsupported)
        }
        "filter_tasks" -> return when (scope) {
            "active", "blocked", "review" -> one("board", filter = scope)
            "assignee" -> tasks.map { it.assignee }.distinct().matching(target) {
                listOf(it, it.removePrefix("@").substringBefore(':'))
            }.map { VoiceChoice(it, VoiceTarget("board", it, scope = scope)) }
            else -> error(unsupported)
        }
        "search" -> return when (scope) {
            "tasks" -> one("board", query = target)
            "files" -> one("files", query = target)
            "current_chat" -> roomPage("search", target)
            else -> error(unsupported)
        }
        "open_assistant" -> return assistantRooms.matching(target) {
            listOf(it.name, it.name.removeSuffix("助手"))
        }.map { VoiceChoice(it.name, VoiceTarget("room", it.id)) }
        "open_room", "search_room" -> {
            val panel = when {
                action == "search_room" -> "search"
                scope == "files" -> "chat_files"
                scope == "context" -> "chat_context"
                scope.isEmpty() -> ""
                else -> error(unsupported)
            }
            if (action == "open_room" && target.isEmpty()) return roomPage(panel)
            val name = if (action == "search_room") scope else target
            return rooms.matching(name) { listOf(it.name, it.id) }.map {
                VoiceChoice(it.name + " · " + it.id, VoiceTarget("room", it.id, if (panel == "search") target else "", panel))
            }
        }
        "open_team", "open_team_chat", "open_team_files", "search_team_files", "preview_file" -> {
            val query = action == "search_team_files" || action == "preview_file"
            if (action == "preview_file" && scope.isEmpty()) return one("files", query = target, filter = "preview")
            return teams.matching(if (query) scope else target) { listOf(it.name, it.title) }.mapNotNull { team ->
                val destination = when (action) {
                    "open_team", "open_team_chat" -> {
                        if (rooms.none { it.id == team.teamRoomID }) return@mapNotNull null
                        if (action == "open_team") VoiceTarget("team", team.name) else VoiceTarget("room", team.teamRoomID)
                    }
                    else -> VoiceTarget("files", team.name, if (query) target else "", if (action == "preview_file") "preview" else "")
                }
                VoiceChoice(team.title + " · " + team.name, destination)
            }
        }
        "clarify_task" -> error("请说出任务名称。")
        "clarify_assistant" -> error("请说出助手或团队名称。")
        "open_task", "open_task_chat", "open_task_source", "open_task_artifacts", "open_subtask", "open_task_view" -> {
            val name = if (action == "open_subtask") scope else target
            val parents = if (name.isEmpty()) listOfNotNull(voiceTask())
                else tasks.matching(name) { listOf(it.title, it.taskId, it.id, it.runId) }.ifEmpty { tasks.byPronunciation(name) }
            return parents.flatMap { task ->
                val label = listOf(task.title, task.teamId, task.taskId).filter(String::isNotBlank).joinToString(" · ")
                if (action == "open_subtask") {
                    val children = task.subtasks(tasks).matching(target) { listOf(it.title, it.taskId) }
                    if (children.isNotEmpty()) return@flatMap children.map {
                        VoiceChoice(label + " / " + it.title, VoiceTarget("task", it.id))
                    }
                }
                val destination = when (action) {
                    "open_task_artifacts" -> VoiceTarget("artifacts", task.id)
                    "open_task_chat", "open_task_source" -> VoiceTarget(action, task.id)
                    "open_subtask" -> VoiceTarget("task", task.id, scope = "topology")
                    "open_task_view" -> {
                        check(scope in setOf("overview", "events", "topology")) { unsupported }
                        VoiceTarget("task", task.id, scope = scope)
                    }
                    else -> VoiceTarget("task", task.id)
                }
                listOf(VoiceChoice(label, destination))
            }
        }
        else -> error(unsupported)
    }
}

@Composable
internal fun BoxScope.VoiceDock(state: AppState, model: AppViewModel, page: String) {
    EdgeTools {
        VoiceNavigation(state, model, page)
    }
}

@Composable
internal fun VoiceInbox(state: AppState, model: AppViewModel, page: String) {
    val user = state.session?.userId.orEmpty()
    val rows = when (page) {
        "questions" -> state.questions.map { RoomDestination(it.roomId, it.questions.joinToString { q -> q.text }, eventId = it.eventId) }
        "reminders" -> state.reminders.map { (room, message) -> RoomDestination(room, message.body, eventId = message.id) }
        "mentions" -> state.rooms.filter { it.mentionCount(user) > 0 }.map {
            RoomDestination(it.id, it.name, eventId = it.lastMention(user), mention = true)
        }
        "unread" -> state.rooms.filter { it.unread > 0 }.map { RoomDestination(it.id, it.name + " · " + it.unread) }
        "failed_messages" -> state.rooms.filter { state.queues[it.id]?.any { item -> item.failed } == true }
            .map { RoomDestination(it.id, it.name) }
        else -> state.approvals.filter { page != "expiring" || it.expiresAt != null }.sortedBy { it.expiresAt ?: Long.MAX_VALUE }.map {
            val deadline = it.expiresAt?.let { time -> java.text.DateFormat.getDateTimeInstance().format(java.util.Date(time)) }
            RoomDestination(it.roomId, listOfNotNull(it.tool, deadline).joinToString(" · "), eventId = it.eventId)
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp)) {
        item {
            SectionTitle(when (page) {
                "questions" -> "待回答"
                "reminders" -> "助手提醒"
                "mentions" -> "提到我的消息"
                "unread" -> "未读会话"
                "failed_messages" -> "发送失败的队列"
                "expiring" -> "审批截止时间"
                else -> "待审批"
            })
        }
        if (rows.isEmpty()) item { Text("当前已加载内容中没有匹配项") }
        items(rows) { row ->
            TextButton(onClick = { model.openRoom(row.id, eventId = row.eventId, mention = row.mention) }) { Text(row.name) }
        }
    }
}

// The microphone is in a draggable edge dock. Keep recognition feedback
// fixed to the window, regardless of the dock position.
internal object VoiceCaptionPosition : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize,
        layoutDirection: LayoutDirection, popupContentSize: IntSize) =
        IntOffset(((windowSize.width - popupContentSize.width) / 2).coerceAtLeast(0), 0)
}

@Composable
internal fun VoiceBubble(text: String, dismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit = {}) {
    Popup(popupPositionProvider = VoiceCaptionPosition, onDismissRequest = dismiss, properties = PopupProperties(focusable = true)) {
        Box(Modifier.statusBarsPadding().padding(top = 66.dp)) {
        Surface(shape = MaterialTheme.shapes.large, color = Color(0xED222428), contentColor = Color.White) {
            Column(Modifier.widthIn(min = 160.dp, max = 300.dp).heightIn(max = 340.dp)
                .verticalScroll(rememberScrollState()).padding(20.dp)) {
                if (text.startsWith("正在跳转") || text.startsWith("正在转写")) {
                    CircularProgressIndicator(Modifier.size(18.dp),color = Color.White,strokeWidth = 2.dp)
                }
                Text(text)
                content()
                }
            }
        }
    }
}

@Composable
internal fun VoiceNavigation(state: AppState, model: AppViewModel, page: String) {
    val speech = LocalNavigationSpeech.current
    if (speech != null && speech.activeIn(state.selectedRoom?.id)) {
        IconButton(onClick = { speech.expanded = !speech.expanded }) {
            if (!speech.paused) CircularProgressIndicator(Modifier.size(32.dp),color = Color(0xff19b85c),strokeWidth = 2.dp)
            Icon(Icons.Outlined.MicNone, "持续语音", Modifier.size(18.dp))
        }
        return
    }
    var transcript by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var choices by remember { mutableStateOf(emptyList<VoiceChoice>()) }
    var picked by remember { mutableStateOf<VoiceTarget?>(null) }
    fun close() {
        transcript = null
        picked = null
        notice = null
        choices = emptyList()
    }
    Row {
        SpeechInput(transcript == null, model, "navigation" to null,
            append = { words, _ -> transcript = words.trim() }, error = { notice = it }, navigation = true, longPress = speech?.let { { it.start() } }) { mic -> mic() }
    }
    LaunchedEffect(transcript, picked) {
        val text = transcript ?: return@LaunchedEffect
        voiceDraftContent(text)?.let { content ->
            if (speech?.fill(state.selectedRoom?.id, content) == true) close()
            else notice = "请在可用的助手输入框中填入内容，未发送。"
            return@LaunchedEffect
        }
        try {
            val selection = picked ?: run {
                val session = state.session ?: error("请先登录。")
                val command = state.quickVoice(text) ?: model.api.resolveNavigation(session, text, page, state.voiceTask() != null)
                val matches = state.voiceChoices(command)
                if (matches.isEmpty()) error("找不到可访问的目标，请说出完整名称。")
                if (matches.size > 1) {
                    choices = matches
                    return@LaunchedEffect
                }
                matches.single().target
            }
            speech?.jump = text
            model.navigateByVoice(selection)
            close()
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: IllegalStateException) {
            notice = failure.message ?: unsupported
        } catch (_: Exception) {
            notice = "语音导航暂不可用，请稍后重试。"
        }
    }
    LaunchedEffect(notice) { if (notice != null) { delay(3000); close() } }
    if (transcript != null || notice != null) {
        VoiceBubble(notice ?: if (choices.isEmpty()) "正在跳转…\n$transcript" else "请选择要打开的位置", ::close) {
            choices.forEach { choice ->
                TextButton(onClick = { choices = emptyList(); picked = choice.target }) { Text(choice.title, color = Color.White) }
            }
        }
    }
}
