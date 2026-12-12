@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import android.text.method.LinkMovementMethod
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
import kotlinx.serialization.json.*
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.AttachFile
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
        timeline.filter { (thread == null || it.id == thread || it.threadId == thread) &&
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
    val execution = remember(room, state.assistants, state.session?.userId) {
        room?.execution(state.session?.userId.orEmpty(), state.assistants.map { it.matrixUserID }.toSet())
    }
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
    val stopTransaction = rememberSaveable(execution?.runId) { UUID.randomUUID().toString() }
    val speech = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            val text = result.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
            if (!text.isNullOrBlank()) { draft = listOf(draft, text).filter { it.isNotBlank() }.joinToString(" "); transaction = UUID.randomUUID().toString() }
        }
    }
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
                    model.sendDeviceFile(name, file, destination.id, target.ifEmpty { null })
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
    LaunchedEffect(destination.id) { prepare() }
    LaunchedEffect(room?.id) { if (room == null && ready) { ready = false; roomError = "你已离开这个房间。" } }
    LaunchedEffect(relatedTasks.isEmpty()) {
        if (relatedTasks.isNotEmpty()) try { model.loadArchived() }
        catch (failure: Exception) { if (failure is CancellationException) throw failure }
    }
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
            model.markRead(destination.id)
        }
    }
    Scaffold(modifier = Modifier.imePadding(), topBar = {
        Row(Modifier.statusBarsPadding().fillMaxWidth().heightIn(min = 51.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = ::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
            Avatar(destination.name)
            Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                Text(destination.name, style = MaterialTheme.typography.titleSmall, maxLines = 1)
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
            if (sendingFile) LinearProgressIndicator(Modifier.fillMaxWidth())
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(13.dp))
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(13.dp)).padding(end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box {
                    IconButton(onClick = { attachmentsOpen = true }, enabled = ready && !sendingFile) { Icon(Icons.Outlined.Add, "附件") }
                    DropdownMenu(expanded = attachmentsOpen, onDismissRequest = { attachmentsOpen = false }) {
                        DropdownMenuItem(text = { Text("从我的文件选择") }, onClick = { attachmentsOpen = false; filesOpen = true })
                        DropdownMenuItem(text = { Text("上传设备文件") }, onClick = { attachmentsOpen = false; document.launch(arrayOf("*/*")) })
                    }
                }
                BasicTextField(draft, { draft = it; failed = false; transaction = UUID.randomUUID().toString() },
                    Modifier.weight(1f).padding(vertical = 8.dp), maxLines = 6, enabled = !state.sending,
                    textStyle = MaterialTheme.typography.bodyMedium.copy(color = MaterialTheme.colorScheme.onSurface),
                    decorationBox = { input ->
                        Box {
                            if (draft.isEmpty()) Text("写消息…", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            input()
                        }
                    })
                IconButton(enabled = ready, onClick = {
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    try { speech.launch(intent) }
                    catch (_: ActivityNotFoundException) { roomError = "设备未安装可用的语音识别服务。" }
                }) { Icon(Icons.Outlined.MicNone, "语音", Modifier.size(19.dp)) }
                Action(if (state.sending) "发送中" else if (failed) "重试" else "发送", ready && !state.sending && draft.isNotBlank(), primary = true) {
                    val text = draft.trim()
                    val editId = editing
                    val extra = buildJsonObject {
                        if (editId != null) {
                            putJsonObject("m.new_content") { put("msgtype", "m.text"); put("body", text) }
                            putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", editId) }
                        } else if (reply != null || thread != null) putJsonObject("m.relates_to") {
                            thread?.let { put("rel_type", "m.thread"); put("event_id", it) }
                            putJsonObject("m.in_reply_to") { put("event_id", reply ?: thread) }
                        }
                    }
                    scope.launch {
                        val sent = model.send(destination.id, if (editId == null) text else "* $text",
                            target.takeIf { it.isNotEmpty() && editId == null }, transaction, extra)
                        failed = !sent
                        if (sent) {
                            draft = ""; editing = null; reply = null
                            transaction = UUID.randomUUID().toString()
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
                    if (!ready) TextButton(onClick = { model.join(destination.id) }, enabled = !state.busy) { Text("加入此房间") }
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
            item { SectionTitle("成员") }
            items(members.entries.toList()) { Text("${it.value} · ${it.key}", Modifier.padding(vertical = 5.dp)) }
            item { SectionTitle("关联任务") }
            items(relatedTasks) { SummaryRow(it.title, it.stage.label) { contextOpen = false; model.openRoomTask(it.id) } }
            item { SectionTitle("会话文件") }
            items(messages.filter { it.attachment != null }) { SummaryRow(it.body, it.sender) { contextOpen = false; locate(it.id) } }
        }
    }
    if (filesOpen) ModalBottomSheet(onDismissRequest = { filesOpen = false }) {
        WorkspaceFilesScreen(model) { path ->
            model.sendWorkspaceFile(path, destination.id, target.ifEmpty { null })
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
        if (!mine) Avatar(name, true)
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
                if (message.body.isNotBlank()) Box(Modifier.widthIn(max = 310.dp).background(bg, shape)
                    .combinedClickable(onLongClick = { menu = true }, onClick = { menu = true }).padding(horizontal = 9.dp, vertical = 6.dp)) {
                    if (message.body.contains(Regex("[`*_#\\[]"))) MarkdownText(message.body)
                    else Text(message.body)
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text("复制") }, onClick = { clipboard.setText(AnnotatedString(message.body)); menu = false })
                    val actions = mutableListOf("引用", "话题")
                    if (mine && message.attachment == null) actions.add("编辑")
                    if (mine) actions.add("撤回")
                    actions.forEach { label -> DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; action(label) }) }
                }
            }
            message.attachment?.let { url ->
                Row {
                    TextButton(enabled = !working, onClick = { attachmentAction { file = PreviewFile(message.body, model.attachment(url)) } }) { Text("查看文件") }
                    TextButton(enabled = !working && !saved, onClick = { attachmentAction { model.saveAttachment(message); saved = true } }) {
                        Text(if (saved) "已保存" else "保存到我的文件")
                    }
                }
                error?.let { ErrorBanner(it) }
            }
            if (approval != null) ApprovalCard(approval, state.sending, model)
            state.questions.filter { it.eventId == message.id && it.roomId == state.selectedRoom?.id }.forEach {
                QuestionCard(it, state, model)
            }
            if (approval == null && message.content.obj("org.agentteams.approval")?.text("status") == "pending" &&
                Approval.parse(message, state.selectedRoom?.id.orEmpty())?.id in state.submitted) Text("已提交，等待运行时确认", style = MaterialTheme.typography.labelSmall)
        }
        if (mine) Avatar("我", true)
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
            else Button(enabled = !state.sending && request.response(selected, custom, state.session?.userId.orEmpty()) != null,
                onClick = { scope.launch { model.answer(request, selected, custom, transaction) } }) { Text("提交回答") }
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
            Text("工具审批 · ${approval.tool}", style = MaterialTheme.typography.titleSmall)
            if (approval.parameters.isNotEmpty()) Text(approval.parameters, style = MaterialTheme.typography.bodySmall)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(onClick = { choice = true }, enabled = !sending) { Text("批准本次") }
                OutlinedButton(onClick = { choice = false }, enabled = !sending) { Text("拒绝") }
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
    val markwon = remember(context) { Markwon.create(context) }
    val color = MaterialTheme.colorScheme.onSurface.toArgb()
    AndroidView(modifier = modifier, factory = { TextView(it).apply {
        textSize = 12f; includeFontPadding = false
    } }, update = { view -> view.setTextColor(color); markwon.setMarkdown(view, body) })
}
