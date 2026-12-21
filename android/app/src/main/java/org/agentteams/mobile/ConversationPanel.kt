@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.Assignment
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive
import org.agentteams.mobile.core.*
import java.text.DateFormat
import java.util.Date
import kotlin.math.roundToInt

@Composable internal fun ConversationHandle(unread: Boolean, newTasks: List<BoardTask> = emptyList(), navigation: @Composable () -> Unit = {}, open: (String) -> Unit) {
    EdgeTools(unread, newTasks, open) {
        navigation()
        IconButton(onClick = { open("任务") }) {
            BadgedBox(badge = { if (unread) Badge() }) {
                Icon(Icons.AutoMirrored.Outlined.Assignment, if (unread) "会话任务，有更新" else "会话任务", Modifier.size(18.dp))
            }
        }
        IconButton(onClick = { open("文件") }) { Icon(Icons.Outlined.FolderOpen, "会话文件", Modifier.size(18.dp)) }
    }
}

@Composable internal fun EdgeTools(
    unread: Boolean = false, newTasks: List<BoardTask> = emptyList(),
    open: ((String) -> Unit)? = null, actions: @Composable () -> Unit,
) {
    val speech = LocalNavigationSpeech.current ?: remember { NavigationSpeech() }
    val expanded = speech.toolsExpanded
    val position = speech.toolsPosition
    val height = if (!expanded) 48.dp else if (open == null) 96.dp else 192.dp
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.TopEnd) {
        val travel = with(LocalDensity.current) { (maxHeight - height).toPx().coerceAtLeast(1f) }
        AnimatedVisibility(expanded && newTasks.isNotEmpty(),
            modifier = Modifier.offset { IntOffset(0, (travel * position).roundToInt()) }.padding(end = 54.dp),
            enter = slideInHorizontally(tween(520)) { -it / 2 } + fadeIn(tween(520))) {
            Surface(onClick = { open?.invoke("任务") }, shape = RoundedCornerShape(9.dp),
                color = MaterialTheme.colorScheme.primaryContainer, modifier = Modifier.widthIn(max = 220.dp)) {
                Column(Modifier.padding(horizontal = 10.dp, vertical = 6.dp).heightIn(min = 48.dp),
                    verticalArrangement = Arrangement.Center) {
                    Text(if (newTasks.size > 1) "${newTasks.size} 个任务已创建" else "任务已创建", style = MaterialTheme.typography.labelMedium)
                    Text(newTasks.firstOrNull()?.title.orEmpty(), maxLines = 2, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        Column(Modifier.offset { IntOffset(0, (travel * position).roundToInt()) }.height(height),
            verticalArrangement = Arrangement.Bottom) {
            Surface(shape = RoundedCornerShape(topStart = 20.dp, bottomStart = 20.dp),
                tonalElevation = 3.dp, shadowElevation = 3.dp) {
                Column {
                    if (expanded) actions()
                    IconButton(modifier = Modifier.draggable(rememberDraggableState { delta ->
                        speech.toolsPosition = (speech.toolsPosition + delta / travel).coerceIn(0f, 1f)
                    }, Orientation.Vertical), onClick = {
                        speech.toolsExpanded = !expanded
                        if (expanded) speech.expanded = false
                    }) {
                        BadgedBox(badge = { if (unread && !expanded) Badge() }) {
                            val label = when {
                                expanded -> "收起右侧工具栏"
                                speech.enabled -> if (speech.paused) "展开右侧工具栏，持续语音已暂停" else "展开右侧工具栏，持续语音中"
                                unread -> "右侧工具栏，有任务更新"
                                else -> "展开右侧工具栏"
                            }
                            Icon(if (expanded) Icons.Outlined.ChevronRight else Icons.Outlined.ChevronLeft, label,
                                Modifier.size(18.dp), tint = if (!expanded && speech.enabled && !speech.paused)
                                    androidx.compose.ui.graphics.Color(0xff19b85c) else LocalContentColor.current)
                        }
                    }
                }
            }
        }
    }
}

@Composable internal fun ConversationPanel(kind: String, room: ChatRoom, messages: List<ChatMessage>, state: AppState,
    model: AppViewModel, team: Team?, close: () -> Unit, locate: (String) -> Unit) {
    val large = LocalDensity.current.fontScale >= 1.4f
    val scope = rememberCoroutineScope()
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewRequest?>(null) }
    var reference by remember { mutableStateOf<FileReference?>(null) }
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = large)) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(if (large) 1f else .72f).padding(horizontal = 16.dp)) {
            Text("会话$kind", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium)
            if (kind == "任务") {
                val rows = remember(state.tasks, state.archivedRooms, room.id) {
                    boardRows(state.tasks, state.archivedRooms.map { it.room_id }.toSet(), "").filterKeys { it.fromRoom(room.id) }
                }
                val tasks = sortedTasks(rows.keys.toList(), state, false).sortedBy {
                    it.stage == TaskStage.COMPLETED || it.stage == TaskStage.CANCELLED
                }
                LaunchedEffect(room.id, state.roomProgress) {
                    if (room.id in state.roomProgress.pending) model.seeRoomTasks(room.id)
                }
                var filter by rememberSaveable(room.id) { mutableStateOf<TaskStage?>(null) }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(listOf(null, TaskStage.ACTIVE, TaskStage.REVIEW, TaskStage.COMPLETED)) { stage ->
                        FilterChip(selected = filter == stage, onClick = { filter = stage },
                            label = { Text(stage?.label ?: "全部") })
                    }
                }
                fun stageOf(task: BoardTask): TaskStage {
                    val steps = rows.getValue(task)
                    return if (state.taskIndexComplete && task.stage == TaskStage.ACTIVE &&
                        steps.isNotEmpty() && steps.all { it.stage == TaskStage.COMPLETED }
                    ) TaskStage.REVIEW else task.stage
                }
                val shown = tasks.filter { filter == null || stageOf(it) == filter }
                LazyColumn {
                    if (shown.isEmpty()) item { Text(if (state.loading) "正在刷新…" else "暂无关联任务") }
                    items(shown, key = { it.id }) { task ->
                        val stage = stageOf(task)
                        Column(Modifier.fillMaxWidth().clickable { model.openRoomTask(task.id) }.padding(vertical = 10.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                if (stage == TaskStage.COMPLETED) Icon(Icons.Outlined.CheckCircle, null, Modifier.size(16.dp), androidx.compose.ui.graphics.Color(0xff29ca65))
                                if (stage == TaskStage.ACTIVE) CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
                                Text(task.title, style = MaterialTheme.typography.labelMedium, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                            }
                            Text("${task.assignee} · ${stage.label}", style = MaterialTheme.typography.bodySmall, color = stage.color())
                            val steps = rows.getValue(task)
                            if (steps.isNotEmpty()) StepProgress(steps, state.taskIndexComplete)
                        }
                        HorizontalDivider()
                    }
                }
            } else {
                val files = remember(messages, team) {
                    messages.flatMap { listOf(it) + it.relatedFiles }.distinctBy { it.id }
                        .filter { it.hasFile || it.fileRefs.any { ref -> ref.belongsTo(team) } }
                        .sortedByDescending { it.timestamp }
                }
                LazyColumn {
                    if (files.isEmpty()) item { Text("当前记录中暂无文件") }
                    items(files, key = { it.id }) { message ->
                        val time = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(message.timestamp))
                        val sender = room.members[message.sender] ?: message.sender
                        @Composable fun entry(name: String, type: String, bytes: String?, click: () -> Unit) {
                            Column(Modifier.fillMaxWidth().clickable(onClick = click).padding(vertical = 9.dp)) {
                                Text(name, style = MaterialTheme.typography.labelMedium)
                                Text(listOfNotNull(sender, time, type, bytes?.let { "$it B" }).joinToString(" · "),
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            HorizontalDivider()
                        }
                        if (message.hasFile) {
                            val name = message.flaggedArtifact?.name ?: message.content.text("filename") ?: message.body
                            val info = message.content.obj("info")
                            val source = if ("org.agentteams.task_artifact" in message.content) "交付件" else "附件"
                            entry(name, "$source · ${name.substringAfterLast('.', "文件")}", (info?.get("size") as? JsonPrimitive)?.content) {
                                val url = message.attachment
                                if (url == null || message.flaggedArtifact != null) { close(); locate(message.id) }
                                else preview = PreviewRequest(name) { model.attachment(url) }
                            }
                        }
                        message.fileRefs.filter { it.belongsTo(team) }.forEach { ref ->
                            entry(ref.name, "引用 · ${ref.name.substringAfterLast('.', "文件")}", ref.size?.toString()) { reference = ref }
                        }
                    }
                    item {
                        error?.let { ErrorBanner(it) }
                        if (room.previousBatch != null) Action(if (loading) "加载中…" else "加载更早记录", !loading) {
                            loading = true
                            error = null
                            scope.launch {
                                try { model.older(room.id) }
                                catch (e: Exception) { if (e is CancellationException) throw e; error = e.localizedMessage }
                                finally { loading = false }
                            }
                        }
                    }
                }
            }
        }
        preview?.let { FilePreviewDialog(it) { preview = null } }
        reference?.let { ReferencePreview(it, team, state, model) { reference = null } }
    }
}
