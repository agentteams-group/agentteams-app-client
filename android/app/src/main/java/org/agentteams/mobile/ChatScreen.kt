@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import android.provider.OpenableColumns
import android.widget.TextView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import kotlinx.serialization.json.*
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import io.noties.markwon.Markwon
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.*
import java.text.DateFormat
import java.util.Date
import java.util.UUID

@Composable fun ChatScreen(state: AppState, model: AppViewModel, destination: RoomDestination) {
    val room = state.matrix.rooms[destination.id]
    val timeline = room?.messages.orEmpty()
    var thread by rememberSaveable { mutableStateOf<String?>(null) }
    val messages = remember(timeline, thread) {
        visibleTimeline(timeline).filter { (thread == null || it.id == thread || it.threadId == thread) &&
            (it.body.isNotBlank() || it.attachment != null || it.content.obj("org.agentteams.run") != null || it.content.obj("org.agentteams.approval") != null) }
    }
    var query by rememberSaveable { mutableStateOf<String?>(null) }
    var contextOpen by remember { mutableStateOf(false) }
    var reply by rememberSaveable { mutableStateOf<String?>(null) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var redacting by remember { mutableStateOf<String?>(null) }
    var failed by rememberSaveable { mutableStateOf(false) }
    val approvals = state.approvals.filter { it.roomId == destination.id }.associateBy { it.eventId }
    val members = room?.members.orEmpty().filterKeys { it != state.session?.userId }
    val archived = state.archivedRooms.any { it.room_id == destination.id }
    val relatedTasks = state.tasks.filter { it.roomId == destination.id || it.sourceRoomId == destination.id }
    var ready by remember(destination.id) { mutableStateOf(false) }
    var roomError by remember(destination.id) { mutableStateOf<String?>(null) }
    var target by rememberSaveable(destination.id) { mutableStateOf(destination.target.orEmpty()) }
    var targetInitialized by rememberSaveable(destination.id) { mutableStateOf(false) }
    var draft by rememberSaveable(destination.id) { mutableStateOf("") }
    var transaction by rememberSaveable(destination.id) { mutableStateOf(UUID.randomUUID().toString()) }
    var loadingHistory by remember { mutableStateOf(false) }
    var focusedEvent by rememberSaveable(destination.eventId) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    var follow by rememberSaveable { mutableStateOf(destination.eventId == null) }
    val context = LocalContext.current
    var filesOpen by rememberSaveable { mutableStateOf(false) }
    var attachmentsOpen by remember { mutableStateOf(false) }
    var sendingFile by remember { mutableStateOf(false) }
    var draftPreview by remember { mutableStateOf<PreviewFile?>(null) }
    draftPreview?.let { FilePreviewDialog(it) { draftPreview = null } }
    val attachment = state.attachments[destination.id]
    val execution = state.execution(destination.id, target)
    val queue = state.queues[destination.id].orEmpty()
    var showQueue by rememberSaveable { mutableStateOf(false) }
    var stopping by rememberSaveable(execution?.runId) { mutableStateOf(false) }
    val running = execution?.status == "running" && !stopping
    val canSteer = running && execution?.steer == true && editing == null && !draft.trimStart().startsWith("/") &&
        (attachment == null || execution.media)
    val valid = ready && !state.sending && !sendingFile && (draft.isNotBlank() || attachment != null)
    val stopTransaction = rememberSaveable(execution?.runId) { UUID.randomUUID().toString() }
    val document = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            sendingFile = true
            scope.launch {
                try {
                    val (name, file) = withContext(Dispatchers.IO) {
                        val resolver = context.contentResolver
                        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                            if (it.moveToFirst()) it.getString(0) else null
                        } ?: "附件"
                        val input = resolver.openInputStream(uri) ?: error("无法打开附件")
                        val bytes = input.use {
                            val output = java.io.ByteArrayOutputStream()
                            val buffer = ByteArray(8192)
                            var count = it.read(buffer)
                            while (count != -1) {
                                require(output.size() + count <= 64 * 1024 * 1024) { "文件超过 64 MB" }
                                output.write(buffer, 0, count)
                                count = it.read(buffer)
                            }
                            output.toByteArray()
                        }
                        name to FilePayload(bytes, resolver.getType(uri) ?: "application/octet-stream")
                    }
                    model.attach(destination.id, AttachmentDraft(name, file))
                    transaction = UUID.randomUUID().toString()
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    roomError = failure.localizedMessage
                } finally { sendingFile = false }
            }
        }
    }
    fun back() {
        when {
            query != null -> query = null
            thread != null -> thread = null
            else -> model.back()
        }
    }
    BackHandler { back() }
    fun locate(event: String) {
        val index = messages.indexOfFirst { it.id == event }
        if (index < 0) roomError = "原消息已撤回或尚未加载，请加载更早消息"
        else {
            query = null
            follow = false
            scope.launch { list.scrollToItem(messages.lastIndex - index) }
        }
    }

    suspend fun prepare() {
        ready = false; roomError = null
        try {
            model.loadRoom(destination.id); ready = true
            val current = model.state.value
            val candidates = current.assistants.filter { it.matrixUserID.isNotEmpty() && it.matrixUserID in current.matrix.rooms[destination.id]?.members.orEmpty() }
            if (!targetInitialized) {
                if (target.isEmpty() && candidates.size == 1) target = candidates[0].matrixUserID
                targetInitialized = true
            }
        } catch (error: Exception) { if (error is CancellationException) throw error; roomError = error.localizedMessage }
    }
    LaunchedEffect(destination.id, archived) { prepare() }
    LaunchedEffect(room?.id) { if (room == null && ready) { ready = false; roomError = "你已离开这个房间。" } }
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress to list.canScrollBackward }.collect { (scrolling, away) ->
            if (scrolling) follow = !away
            else if (!away) follow = true
        }
    }
    val atEnd = follow
    LaunchedEffect(messages.lastOrNull()?.revisionId, destination.eventId, atEnd, ready) {
        if (destination.eventId != null && !focusedEvent && ready) {
            focusedEvent = true
            locate(destination.eventId)
        } else if (ready && atEnd && thread == null && query == null && messages.isNotEmpty()) {
            list.scrollToItem(0)
            if (!archived) model.markRead(destination.id)
        }
    }
    Scaffold(modifier = Modifier.imePadding(), topBar = {
        Row(Modifier.statusBarsPadding().fillMaxWidth().heightIn(min = 51.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = ::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
            Avatar(destination.name, account = state.avatarKey(destination.target))
            Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                Text(destination.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(if (thread != null) "话题" else if (destination.target != null) "助手" else "协作房间 · ${members.size + 1} 位成员",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            IconButton(onClick = { query = if (query == null) "" else null }) { Icon(Icons.Outlined.Search, "搜索会话", Modifier.size(19.dp)) }
            IconButton(onClick = { contextOpen = true }) { Icon(Icons.Outlined.MoreHoriz, "会话上下文") }
        }
    }, bottomBar = {
        if (archived) Text("已归档 · 只读", modifier = Modifier.navigationBarsPadding().padding(12.dp))
        else if (room?.encrypted != true) Column(Modifier.navigationBarsPadding().padding(horizontal = 11.dp, vertical = 6.dp)) {
            if (!atEnd) TextButton(onClick = { follow = true; scope.launch { list.scrollToItem(0) } }, modifier = Modifier.align(Alignment.End)) { Text("↓ 新消息") }
            HorizontalDivider()
            if (reply != null || editing != null) Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (editing != null) "正在编辑" else "引用 · " + (timeline.find { it.id == reply }?.body ?: "原消息已撤回"),
                    Modifier.weight(1f), maxLines = 2)
                Action("取消") { reply = null; if (editing != null) draft = ""; editing = null }
            }
            if (failed) ErrorBanner("发送失败，草稿已保留")
            if (members.size > 1) {
                var menu by remember { mutableStateOf(false) }
                Box {
                    TextButton(onClick = { menu = true }) { Text(members[target]?.let { "发送给 @$it" } ?: "@ 提及成员") }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        (mapOf("" to "全房间") + members).forEach { (id, name) ->
                            DropdownMenuItem(text = { Text(name) }, onClick = { target = id; transaction = UUID.randomUUID().toString(); menu = false })
                        }
                    }
                }
            }
            attachment?.let {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${it.name} · ${it.file.mime} · ${it.file.bytes.size} B", Modifier.weight(1f).clickable { draftPreview = PreviewFile(it.name, it.file) }, maxLines = 2)
                    Action("移除", !state.sending) { model.attach(destination.id, null); transaction = UUID.randomUUID().toString() }
                }
            }
            if (queue.isNotEmpty()) {
                TextButton(onClick = { showQueue = !showQueue }) { Text("排队的消息 · ${queue.size} 条") }
                if (showQueue) LazyColumn(Modifier.heightIn(max = 180.dp)) {
                    items(queue, key = { it.transaction }) { entry ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(listOfNotNull(if (entry.failed) "发送失败" else null, entry.attachment?.name, entry.text).joinToString(" "), Modifier.weight(1f))
                            Action(if (entry.failed) "重试" else "立即发送", !state.sending) { scope.launch { model.dispatchQueued(destination.id, entry) } }
                            Action("移除", !state.sending) { model.removeQueued(destination.id, entry) }
                        }
                    }
                }
            }
            if (execution != null && execution.status in setOf("running", "stopping", "stopped")) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val status = when {
                        execution.status == "stopped" -> "已停止"
                        !running -> "停止中"
                        else -> "正在执行"
                    }
                    Text("${members[execution.agentId] ?: destination.name} · $status", Modifier.weight(1f),
                        color = MaterialTheme.colorScheme.tertiary, style = MaterialTheme.typography.bodySmall)
                    if (running) {
                        Action("排队", valid && editing == null && reply == null && thread == null) {
                            model.enqueue(destination.id, QueuedMessage(draft.trim(), target.ifBlank { null }, transaction, execution, attachment, buildJsonObject {}))
                            draft = ""; transaction = UUID.randomUUID().toString()
                            model.attach(destination.id, null)
                        }
                        if (execution.stop) Action("停止", ready && !state.sending, danger = true) {
                            scope.launch {
                                if (model.state.value.execution(destination.id, target) == execution) {
                                    stopping = model.send(destination.id, "停止当前执行", null, stopTransaction, execution.control("stop", stopTransaction))
                                }
                            }
                        }
                    }
                }
            }
            if (sendingFile || (attachment != null && state.sending)) LinearProgressIndicator(Modifier.fillMaxWidth())
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(13.dp))
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(13.dp)).padding(end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box {
                    IconButton(onClick = { attachmentsOpen = true }, enabled = ready && !sendingFile && !state.sending && editing == null) { Icon(Icons.Outlined.Add, "附件") }
                    DropdownMenu(expanded = attachmentsOpen, onDismissRequest = { attachmentsOpen = false }) {
                        DropdownMenuItem(text = { Text("从我的文件选择") }, onClick = { attachmentsOpen = false; filesOpen = true })
                        DropdownMenuItem(text = { Text("照片") }, onClick = { attachmentsOpen = false; document.launch(arrayOf("image/*")) })
                        DropdownMenuItem(text = { Text("上传设备文件") }, onClick = { attachmentsOpen = false; document.launch(arrayOf("*/*")) })
                    }
                }
                BasicTextField(draft, { draft = it; failed = false; transaction = UUID.randomUUID().toString() },
                    Modifier.weight(1f).heightIn(min = 48.dp).semantics { contentDescription = "消息输入框" }, maxLines = 6,
                    textStyle = MaterialTheme.typography.bodyMedium.copy(color = MaterialTheme.colorScheme.onSurface),
                    decorationBox = { input ->
                        Box(Modifier.padding(vertical = 8.dp), contentAlignment = Alignment.CenterStart) {
                            if (draft.isEmpty()) Text(if (canSteer) "补充当前任务…" else "写消息…", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            input()
                        }
                    })
                SpeechInput(ready && !state.sending, append = { text ->
                    draft = listOf(draft, text).filter { it.isNotBlank() }.joinToString(" ")
                    transaction = UUID.randomUUID().toString()
                }, error = { roomError = it })
                Action(if (state.sending) "发送中" else if (failed) "重试" else if (canSteer) "发送补充" else "发送", valid, primary = true) {
                    val text = draft.trim()
                    val submittedId = transaction
                    val editId = editing
                    val extra = buildJsonObject {
                        if (canSteer) execution.control("steer", transaction).forEach { (key, value) -> put(key, value) }
                        if (editId != null) {
                            putJsonObject("m.new_content") { put("msgtype", "m.text"); put("body", text) }
                            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", editId) }
                        } else if (reply != null || thread != null) putJsonObject("m.relates_to") {
                            thread?.let { put("rel_type", "m.thread"); put("event_id", it) }
                            putJsonObject("m.in_reply_to") { put("event_id", reply ?: thread) }
                        }
                    }
                    scope.launch {
                        if (model.state.value.execution(destination.id, target) != execution) return@launch
                        val sent = model.send(destination.id, if (editId == null) text else "* $text",
                            target.takeIf { it.isNotEmpty() && editId == null }, transaction, extra, attachment)
                        failed = !sent && transaction == submittedId
                        if (sent) {
                            model.attach(destination.id, null)
                            if (transaction == submittedId) {
                                draft = ""
                                transaction = UUID.randomUUID().toString()
                            }
                            editing = null
                            reply = null
                            follow = true
                            list.scrollToItem(0)
                        }
                    }
                }
            }
        }
    }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            query?.let { term ->
                OutlinedTextField(term, { query = it }, label = { Text("搜索已加载的 ${messages.size} 条消息") }, modifier = Modifier.fillMaxWidth())
                if (term.isNotBlank()) LazyColumn(Modifier.heightIn(max = 180.dp)) {
                    items(messages.filter { it.body.contains(term, true) }) { hit ->
                        SummaryRow(hit.body, Date(hit.timestamp).toString()) { locate(hit.id) }
                    }
                }
            }
            state.syncError?.let { ErrorBanner("会话同步：$it") }
            roomError?.let { error ->
                ErrorBanner(error)
                Row {
                    TextButton(onClick = { scope.launch { prepare() } }) { Text("重试") }
                    if (!ready && !archived) TextButton(onClick = { model.join(destination.id) }, enabled = !state.busy) { Text("加入此房间") }
                }
            }
            if (room?.encrypted == true) {
                Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Icon(Icons.Default.Lock, null, Modifier.size(40.dp))
                    Text("这个房间已启用端到端加密", style = MaterialTheme.typography.titleMedium)
                    Text("请在支持加密的 Matrix 客户端中继续对话。")
                }
            } else {
                if (!ready && roomError == null) LinearProgressIndicator(Modifier.fillMaxWidth())
                LazyColumn(Modifier.fillMaxSize(), state = list, reverseLayout = true, contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    items(messages.asReversed(), key = { it.id }) { message -> MessageBubble(message, state, approvals[message.id], model, ::locate) { action ->
                        when (action) {
                            "引用" -> { reply = message.id; editing = null }
                            "话题" -> thread = message.threadId ?: message.id
                            "编辑" -> { editing = message.id; reply = null; draft = message.body }
                            "撤回" -> redacting = message.id
                        }
                        transaction = UUID.randomUUID().toString()
                    } }
                    if (room?.previousBatch != null) item {
                        TextButton(onClick = {
                            loadingHistory = true
                            scope.launch {
                                try { model.older(destination.id) }
                                catch (error: Exception) { if (error is CancellationException) throw error; roomError = error.localizedMessage }
                                finally { loadingHistory = false }
                            }
                        }, enabled = !loadingHistory, modifier = Modifier.fillMaxWidth()) { Text(if (loadingHistory) "加载中…" else "加载更早消息") }
                    }
                }
            }
        }
    }
    LaunchedEffect(state.busy) {
        if (!state.busy && !ready && room != null && roomError != null) prepare()
    }
    redacting?.let { id ->
        AlertDialog(onDismissRequest = { redacting = null }, title = { Text("撤回这条消息？") },
            confirmButton = { Action("撤回", danger = true) { model.redact(destination.id, id); redacting = null } },
            dismissButton = { Action("取消") { redacting = null } })
    }
    if (contextOpen) ModalBottomSheet(onDismissRequest = { contextOpen = false }) {
        LazyColumn(contentPadding = PaddingValues(16.dp)) {
            item { ReminderPanel(destination.id, state, model) }
            item { SectionTitle("成员") }
            items(members.entries.toList()) { (id, displayName) ->
                val agent = state.assistants.find { it.matrixUserID == id }
                val role = when {
                    agent == null -> "成员"
                    agent in state.managers -> "Manager"
                    state.teams.any { it.leaderName == agent.name } -> "Leader"
                    else -> "Worker"
                }
                ListItem(leadingContent = { Avatar(displayName, true, state.avatarKey(id)) },
                    headlineContent = { Text(agent?.name ?: displayName) },
                    supportingContent = { Text(id) }, trailingContent = { Text(role) })
            }
            item { SectionTitle("关联任务") }
            items(relatedTasks) { SummaryRow(it.title, it.stage.label) { contextOpen = false; model.openRoomTask(it.id) } }
            item { SectionTitle("会话文件") }
            items(messages.filter { it.attachment != null }) { SummaryRow(it.body, it.sender) { contextOpen = false; locate(it.id) } }
        }
    }
    if (filesOpen) ModalBottomSheet(onDismissRequest = { filesOpen = false }) {
        WorkspaceFilesScreen(model) { path, team ->
            model.attach(destination.id, AttachmentDraft(path.last(), model.workspaceFile(path, team)))
            transaction = UUID.randomUUID().toString()
            filesOpen = false
        }
    }
}

@Composable private fun MessageBubble(message: ChatMessage, state: AppState, approval: Approval?, model: AppViewModel, locate: (String) -> Unit, action: (String) -> Unit) {
    val mine = message.sender == state.session?.userId
    var file by remember(message.id) { mutableStateOf<PreviewFile?>(null) }
    var saved by remember(message.id) { mutableStateOf(false) }
    var working by remember(message.id) { mutableStateOf(false) }
    var error by remember(message.id) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    fun attachmentAction(block: suspend () -> Unit) {
        working = true; error = null
        scope.launch {
            try { block() }
            catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
            finally { working = false }
        }
    }
    val room = state.matrix.rooms[state.selectedRoom?.id]
    val name = if (mine) "你" else room?.members?.get(message.sender)?.removePrefix("@")?.substringBefore(':') ?: message.sender
    var menu by remember { mutableStateOf(false) }
    val clipboard = LocalClipboardManager.current
    val read = mine && room?.readBy(message, state.assistants.map { it.matrixUserID }.toSet()) == true
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!mine) Avatar(name, true, state.avatarKey(message.sender))
        Column(Modifier.weight(1f), horizontalAlignment = if (mine) Alignment.End else Alignment.Start, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (!mine) Text(name, style = MaterialTheme.typography.labelMedium)
                val time = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(message.timestamp))
                Text(when { message.streaming -> "正在输出…"; mine && read -> "$time 已读"; mine -> "$time 已发送"; else -> time },
                    color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.labelSmall)
                if (mine) Text(name, style = MaterialTheme.typography.labelMedium)
            }
            message.replyId?.let { id ->
                Text("↳ " + (room?.messages?.find { it.id == id }?.body ?: "原消息已撤回或尚未加载"),
                    Modifier.clickable { locate(id) }, maxLines = 2, style = MaterialTheme.typography.bodySmall)
            }
            Box {
                val shape = if (mine) RoundedCornerShape(11.dp, 0.dp, 11.dp, 11.dp) else RoundedCornerShape(0.dp, 11.dp, 11.dp, 11.dp)
                val bg = if (mine) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer
                if (message.blocks.isNotEmpty()) RunContent(message, state, model)
                else if (message.body.isNotBlank()) Box(Modifier.widthIn(max = 310.dp).background(bg, shape)
                    .combinedClickable(onLongClick = { menu = true }, onClick = { menu = true }).padding(horizontal = 9.dp, vertical = 6.dp)) {
                    if (message.body.contains(Regex("[`*_#\\[]"))) MarkdownText(message.body)
                    else Text(message.body)
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text("复制") }, onClick = { clipboard.setText(AnnotatedString(message.body)); menu = false })
                    val actions = mutableListOf("话题")
                    if (room != null && state.writable(room.id)) {
                        actions.add("引用")
                        if (mine && message.attachment == null) actions.add("编辑")
                        if (mine) actions.add("撤回")
                    }
                    actions.forEach { label -> DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; action(label) }) }
                }
            }
            val meta = message.content.obj("org.agentteams.coordination")?.obj("channel_meta")?.obj("teamharness_coordination")
            val taskId = meta?.text("task_id") ?: meta?.text("main_task_id")
            val task = state.tasks.singleOrNull { it.taskId == taskId && room != null && room.id in listOf(it.sourceRoomId, it.executionRoomId) }
            if (task != null) {
                val children = state.tasks.filter { it.parentTaskId == task.taskId && it.teamId == task.teamId && it.projectId == task.projectId }
                OutlinedCard(onClick = { model.openRoomTask(task.id) }) {
                    Column(Modifier.fillMaxWidth().padding(9.dp)) {
                        Text(task.title, style = MaterialTheme.typography.labelMedium)
                        Text("${task.assignee} · ${task.stage.label}")
                        if (children.isNotEmpty()) {
                            val done = children.count { it.stage == TaskStage.COMPLETED }
                            Text("$done / ${children.size} 个步骤完成")
                            LinearProgressIndicator({ done.toFloat() / children.size }, Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.tertiary)
                        }
                    }
                }
            }
            message.attachment?.let { url ->
                Row {
                    TextButton(enabled = !working, onClick = { attachmentAction { file = PreviewFile(message.content.text("filename") ?: message.body, model.attachment(url)) } }) { Text("查看文件") }
                    TextButton(enabled = !working && !saved, onClick = { attachmentAction { model.saveAttachment(message); saved = true } }) {
                        Text(if (saved) "已保存" else "保存到我的文件")
                    }
                }
                val teams = state.teams.filter { team -> team.isAdmin(state.profile, state.session?.userId) ||
                    team.humanMembers.any { it.name == state.profile?.name } }
                var teamMenu by remember { mutableStateOf(false) }
                var savedTeam by remember { mutableStateOf<String?>(null) }
                if (teams.isNotEmpty()) Box {
                    TextButton(onClick = { teamMenu = true }, enabled = !working) { Text(savedTeam ?: "保存到团队文件区") }
                    DropdownMenu(expanded = teamMenu, onDismissRequest = { teamMenu = false }) {
                        teams.forEach { team ->
                            DropdownMenuItem(text = { Text(team.title) }, onClick = {
                                teamMenu = false
                                attachmentAction { model.saveAttachment(message, team.name); savedTeam = "已保存到 ${team.title}" }
                            })
                        }
                    }
                }
                if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { ErrorBanner(it) }
            }
            if (approval != null && !state.archivedRooms.any { it.room_id == approval.roomId }) ApprovalCard(approval, state.sending, model)
            state.questions.filter { it.eventId == message.id && it.roomId == state.selectedRoom?.id }.forEach {
                QuestionCard(it, state, model)
            }
            if (approval == null && message.content.obj("org.agentteams.approval")?.text("status") == "pending" &&
                Approval.parse(message, state.selectedRoom?.id.orEmpty())?.id in state.submitted) Text("已提交，等待运行时确认", style = MaterialTheme.typography.labelSmall)
        }
        if (mine) Avatar("我", true, state.avatarKey(message.sender))
    }
    file?.let { FilePreviewDialog(it) { file = null } }
}

@Composable private fun QuestionCard(request: QuestionRequest, state: AppState, model: AppViewModel) {
    val scope = rememberCoroutineScope()
    val transaction = rememberSaveable(request.id) { UUID.randomUUID().toString() }
    var selected by remember(request.id) { mutableStateOf<Map<String, Set<String>>>(emptyMap()) }
    var custom by remember(request.id) { mutableStateOf<Map<String, String>>(emptyMap()) }
    val submitted = request.id in state.submitted
    OutlinedCard {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("等待人工 · 需要你的回答", style = MaterialTheme.typography.titleSmall)
            request.questions.forEach { question ->
                Text(question.text)
                question.options.forEach { (id, label) ->
                    val choices = selected[question.id].orEmpty()
                    FilterChip(selected = id in choices, enabled = !submitted && !state.sending, label = { Text(label) }, onClick = {
                        selected = selected + (question.id to if (id in choices) choices - id else if (question.multiSelect) choices + id else setOf(id))
                    })
                }
                OutlinedTextField(custom[question.id].orEmpty(), { custom = custom + (question.id to it) },
                    enabled = !submitted && !state.sending, label = { Text("补充回答") })
            }
            if (submitted) Text("已提交，等待运行时确认", style = MaterialTheme.typography.labelSmall)
            else Action("提交答复", !state.sending && request.response(selected, custom, state.session?.userId.orEmpty()) != null, primary = true) {
                scope.launch { model.answer(request, selected, custom, transaction) }
            }
        }
    }
}

@Composable private fun ApprovalCard(approval: Approval, sending: Boolean, model: AppViewModel) {
    var choice by remember { mutableStateOf<Boolean?>(null) }
    val approveId = rememberSaveable(approval.id) { UUID.randomUUID().toString() }
    val rejectId = rememberSaveable(approval.id) { UUID.randomUUID().toString() }
    val scope = rememberCoroutineScope()
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("工具审批 · ${approval.tool}", style = MaterialTheme.typography.labelMedium)
            var details by rememberSaveable { mutableStateOf(false) }
            if (details) Text(approval.parameters, style = MaterialTheme.typography.bodySmall)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (approval.parameters.isNotEmpty()) TextButton(onClick = { details = !details }) { Text(if (details) "收起参数" else "查看工具参数") }
                Action("拒绝", !sending) { choice = false }
                Action("允许本次", !sending, primary = true) { choice = true }
            }
        }
    }
    choice?.let { approve ->
        AlertDialog(onDismissRequest = { choice = null }, title = { Text(if (approve) "批准这次工具调用？" else "拒绝这次工具调用？") },
            text = { Text("仅处理请求 ${approval.requestId}，结果将发送到当前协作房间。") },
            confirmButton = { TextButton(onClick = { choice = null; scope.launch { model.answer(approval, approve, if (approve) approveId else rejectId) } }) { Text(if (approve) "批准本次" else "拒绝本次") } },
            dismissButton = { TextButton(onClick = { choice = null }) { Text("取消") } })
    }
}

@Composable fun MarkdownText(body: String, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val markwon = remember(context) {
        Markwon.builder(context).usePlugin(object : io.noties.markwon.AbstractMarkwonPlugin() {
            override fun configureTheme(builder: io.noties.markwon.core.MarkwonTheme.Builder) {
                builder.headingTextSizeMultipliers(floatArrayOf(1.2f, 1.15f, 1.1f, 1f, 1f, 1f))
            }
        }).build()
    }
    val color = MaterialTheme.colorScheme.onSurface.toArgb()
    AndroidView(modifier = modifier, factory = { TextView(it).apply {
        textSize = 12f; includeFontPadding = false
    } }, update = { view -> view.setTextColor(color); markwon.setMarkdown(view, body) })
}
