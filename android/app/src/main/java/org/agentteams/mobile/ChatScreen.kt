@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import android.util.LruCache
import android.view.View
import android.widget.TextView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.input.key.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import kotlinx.serialization.json.*
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import io.noties.markwon.Markwon
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.agentteams.mobile.core.*
import java.text.DateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale
import java.util.UUID

private val messageClock = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)

@Composable private fun rememberChatDay(): Pair<LocalDate, ZoneId> {
    val context = LocalContext.current
    fun current() = ZoneId.systemDefault().let { LocalDate.now(it) to it }
    var day by remember { mutableStateOf(current()) }
    DisposableEffect(context) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) { day = current() }
        }
        val filter = IntentFilter(Intent.ACTION_DATE_CHANGED).apply {
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        onDispose { context.unregisterReceiver(receiver) }
    }
    return day
}

// Keep the separator in the same lazy item so event lookup and history anchors still count messages.
@Composable private fun TimelineEntry(
    timestamp: Long, previous: Long?, today: LocalDate, zone: ZoneId, modifier: Modifier, content: @Composable (String) -> Unit,
) {
    val local = remember(timestamp, zone) { Instant.ofEpochMilli(timestamp).atZone(zone) }
    val date = local.toLocalDate()
    val prior = remember(previous, zone) { previous?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDate() } }
    Column {
        if (prior != date) {
            val label = when (date) {
                today -> "今天"
                today.minusDays(1) -> "昨天"
                else -> "${date.monthValue}月${date.dayOfMonth}日"
            }
            Row(Modifier.padding(bottom = 6.dp).semantics { heading() },
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                HorizontalDivider(Modifier.weight(1f))
                Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                HorizontalDivider(Modifier.weight(1f))
            }
        }
        Box(modifier) { content(remember(local) { local.format(messageClock) }) }
    }
}

@Composable internal fun Modifier.historyAnchor(list: LazyListState, follow: Boolean): Modifier {
    var height by remember(list) { mutableIntStateOf(0) }
    return onSizeChanged { size ->
        // A reversed timeline is anchored to the composer. Hold the top edge while reading history.
        if (!follow && height > 0 && height != size.height && !list.isScrollInProgress) {
            list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset + height - size.height)
        }
        height = size.height
    }
}

@Composable internal fun HistoryJump(
    messages: List<ChatMessage>, events: Map<String, MatrixEvent>, unread: Int,
    modifier: Modifier = Modifier, onClick: () -> Unit,
) {
    // Matrix edits can update an earlier bubble without incrementing notification_count.
    val latest = remember(messages, events) {
        messages.maxOfOrNull { row ->
            val time = row.editedAt ?: row.timestamp
            // A collapsed tool row also represents later calls and results.
            maxOf(time, row.sourceIds.maxOfOrNull { events[it]?.origin_server_ts ?: 0L } ?: 0L)
        } ?: 0L
    }
    val baseline = rememberSaveable { latest }
    ElevatedButton(onClick, modifier, contentPadding = PaddingValues(horizontal = 12.dp)) {
        Icon(Icons.Outlined.ArrowDownward, contentDescription = null, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(6.dp))
        Text(if (unread > 0 || latest > baseline) "新消息" else "回到最新")
    }
}

// Keep a single editor in the composition so changing rows preserves the IME and selection.
@OptIn(ExperimentalLayoutApi::class)
@Composable private fun ChatComposer(
    draft: String, placeholder: String, onDraft: (String) -> Unit,
    trailing: @Composable RowScope.() -> Unit, leading: @Composable RowScope.() -> Unit,
) {
    val focus = LocalFocusManager.current
    var expanded by remember { mutableStateOf(false) }
    val imeVisible = WindowInsets.isImeVisible
    var seenIme by remember(expanded) { mutableStateOf(false) }
    LaunchedEffect(expanded, imeVisible) {
        if (expanded && imeVisible) seenIme = true
        if (expanded && seenIme && !imeVisible) focus.clearFocus()
    }
    val lines = if (!expanded) 1 else if (LocalDensity.current.fontScale >= 1.3f) 3 else 6
    Layout(content = {
        Row(verticalAlignment = Alignment.CenterVertically, content = leading)
        BasicTextField(draft, onDraft, Modifier.onFocusChanged { expanded = it.isFocused }
            .semantics { contentDescription = "消息输入框" }
            .onPreviewKeyEvent { event ->
                if (event.key != Key.Tab || event.type != KeyEventType.KeyDown ||
                    event.isCtrlPressed || event.isAltPressed || event.isMetaPressed) return@onPreviewKeyEvent false
                focus.moveFocus(if (event.isShiftPressed) FocusDirection.Previous else FocusDirection.Next)
            }, maxLines = lines, textStyle = chatBody.copy(color = MaterialTheme.colorScheme.onSurface),
            decorationBox = { input ->
                Box(Modifier.heightIn(min = if (expanded) 40.dp else 48.dp)
                    .padding(horizontal = if (expanded) 10.dp else 4.dp, vertical = 6.dp), contentAlignment = Alignment.CenterStart) {
                    if (draft.isEmpty()) Text(placeholder, style = chatBody, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    input()
                }
            })
        Row(verticalAlignment = Alignment.CenterVertically, content = trailing)
    }, modifier = Modifier.fillMaxWidth()) { children, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val left = children[0].measure(loose)
        val right = children[2].measure(loose)
        val width = constraints.maxWidth
        val available = if (expanded) width else (width - left.width - right.width).coerceAtLeast(0)
        val input = children[1].measure(loose.copy(minWidth = available, maxWidth = available))
        val barHeight = maxOf(left.height, right.height, if (expanded) 0 else input.height)
        val barTop = if (expanded) input.height else 0
        layout(width, barTop + barHeight) {
            left.placeRelative(0, barTop + (barHeight - left.height) / 2)
            right.placeRelative(width - right.width, barTop + (barHeight - right.height) / 2)
            if (expanded) input.placeRelative(0, 0)
            else input.placeRelative(left.width, (barHeight - input.height) / 2)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable fun ChatScreen(state: AppState, model: AppViewModel, destination: RoomDestination) {
    val focus = LocalFocusManager.current
    val room = state.matrix.rooms[destination.id]?.displayingTeami(state.managers.firstOrNull()?.matrixUserID)
    val team = state.teams.firstOrNull { it.teamRoomID == destination.id }
    val thumbnails = remember(state.session, destination.id) { ChatThumbnails() }
    val teamIcon = remember(state.teams, state.tasks, destination.id) { state.roomAvatar(destination.id) }
    val timeline = remember(room?.events) { room?.messages.orEmpty() }
    val receipt = remember(room?.events) { room?.latestRevision }
    var topicAnchor by rememberSaveable { mutableStateOf<String?>(null) }
    val agents = state.agentIds
    val visible = remember(room?.timeline, agents, state.session?.userId, timeline) {
        room?.timeline?.visibleMessages(agents).orEmpty()
            .compactAnsweredQuestions(state.session?.userId.orEmpty(), agents, timeline)
    }
    val topic = remember(visible, topicAnchor) { topicAnchor?.let { visible.topic(it) } }
    val thread = topic?.root
    var query by rememberSaveable { mutableStateOf<String?>(null) }
    val managerInput = if (thread == null && query == null) state.managerInput(destination.id) else null
    val allMessages = topic?.messages ?: visible
    val inputs = remember(managerInput,allMessages,room?.events) {
        managerInput?.let { secureInputs(allMessages,room?.events.orEmpty(),it.manager,it.session.userId) }
    }
    val secureMarkers = inputs?.cards.orEmpty()
    val messages = remember(allMessages,inputs) {
        if (inputs == null || inputs.hidden.isEmpty()) allMessages else allMessages.filterNot { it.id in inputs.hidden }
    }
    val pendingReply = remember(allMessages, room?.events, agents, state.session?.userId) {
        state.session?.userId?.let { room?.awaitingAssistantReply(allMessages, it, agents) }
    }
    var pendingReplyVisible by remember(pendingReply?.id) {
        mutableStateOf(pendingReply?.assistantWaitDeadline?.let { it > System.currentTimeMillis() } == true)
    }
    LaunchedEffect(pendingReply?.id) {
        val end = pendingReply?.assistantWaitDeadline ?: return@LaunchedEffect
        kotlinx.coroutines.delay((end - System.currentTimeMillis()).coerceAtLeast(0))
        pendingReplyVisible = false
    }
    val elapsed = remember(messages, timeline, agents) { turnSeconds(messages, timeline, agents) }
    var contextOpen by remember { mutableStateOf(false) }
    var reply by rememberSaveable { mutableStateOf<String?>(null) }
    var priorDraft by rememberSaveable { mutableStateOf("") }
    var priorReply by rememberSaveable { mutableStateOf<String?>(null) }
    var priorRefs by rememberSaveable(stateSaver = referenceSaver) { mutableStateOf(emptyList<FileReference>()) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var redacting by remember { mutableStateOf<String?>(null) }
    val members = room?.members.orEmpty().filterKeys { it != state.session?.userId }
    val archived = state.archivedRooms.any { it.room_id == destination.id }
    val relatedTasks = state.tasks.filter { it.roomId == destination.id || it.fromRoom(destination.id) }
    var ready by remember(destination.id) { mutableStateOf(false) }
    var roomError by remember(destination.id) { mutableStateOf<String?>(null) }
    var target by rememberSaveable(destination.id) { mutableStateOf(destination.target.orEmpty()) }
    var targetInitialized by rememberSaveable(destination.id) { mutableStateOf(false) }
    var draft by rememberSaveable(destination.id) { mutableStateOf("") }
    var transaction by rememberSaveable(destination.id) { mutableStateOf(UUID.randomUUID().toString()) }
    var failedRoute by rememberSaveable(transaction) { mutableStateOf<List<String?>?>(null) }
    val failed = failedRoute != null
    var loadingHistory by remember { mutableStateOf(false) }
    var historyError by remember(destination.id) { mutableStateOf(false) }
    var seekingMention by remember { mutableStateOf(destination.mention) }
    var seek by remember { mutableStateOf(destination.eventId ?: "".takeIf { destination.mention }) }
    var mentionRevision by remember { mutableStateOf<String?>(null) }
    val highlightAlpha = remember { Animatable(1f) }
    var seekError by remember { mutableStateOf<String?>(null) }
    var pagesLeft by remember { mutableIntStateOf(5) }
    var highlight by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val roomList = rememberLazyListState()
    val list = if (thread == null) roomList else key(thread) { rememberLazyListState() }
    var pulledHistory by remember(list) { mutableStateOf(false) }
    val historyScroll = remember(list) {
        object : NestedScrollConnection {
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                if (source == NestedScrollSource.UserInput && consumed.y + available.y > 0) pulledHistory = true
                return Offset.Zero
            }
        }
    }
    var follow by rememberSaveable { mutableStateOf(destination.eventId == null) }
    val context = LocalContext.current
    var filesOpen by rememberSaveable { mutableStateOf(false) }
    var referencePreview by remember(destination.id) { mutableStateOf<FileReference?>(null) }
    var referencesOpen by rememberSaveable { mutableStateOf(false) }
    val enteredAt = remember(destination.id) { Instant.now() }
    val noticedTasks = remember(destination.id) { mutableSetOf<String>() }
    var newTasks by remember(destination.id) { mutableStateOf(emptyList<BoardTask>()) }
    val assistantRoom = state.assistantRooms.firstOrNull { it.id == (state.topicParent(destination.id) ?: destination.id) }
    var topicsOpen by remember(destination.id) { mutableStateOf(false) }
    if (topicsOpen && assistantRoom != null) TopicBrowser(state,model,assistantRoom) { topicsOpen = false }
    val assistant = assistantRoom != null
    val assistantPeer = assistantRoom?.let { it.target?.takeIf(String::isNotBlank)
        ?: members.keys.singleOrNull { id -> id in agents } }
    val groupReadStatus = state.matrix.usesGroupReadStatus(destination.id, assistant)
    val historyEnd = if (assistant) messages.indexOfLast { it.sender == state.session?.userId } else messages.size
    LaunchedEffect(state.tasks, state.taskIndexComplete, assistant) {
        if (!assistant || !state.taskIndexComplete) return@LaunchedEffect
        val created = state.tasks.filter { task ->
            task.sourceRoomId == destination.id && task.parentTaskId == null &&
                (task.kind == "main" || task.mainTaskId == task.taskId) &&
                !state.archived(task.executionRoomId.orEmpty()) &&
                runCatching { Instant.parse(task.created) }.getOrNull()?.let { !it.isBefore(enteredAt) } == true &&
                noticedTasks.add(task.id)
        }
        if (created.isNotEmpty() && thread == null && query == null) newTasks = created
    }
    LaunchedEffect(newTasks) {
        if (newTasks.isNotEmpty()) {
            kotlinx.coroutines.delay(6520)
            newTasks = emptyList()
        }
    }
    val referenceTeam = remember(state.teams, state.tasks, destination.id) { state.referenceTeam(destination.id) }
    var refs by rememberSaveable(destination.id, stateSaver = referenceSaver) { mutableStateOf(emptyList<FileReference>()) }
    referencePreview?.let { ref ->
        ReferencePreview(ref, referenceTeam, state, model) { referencePreview = null }
    }
    fun restoreDraft() {
        draft = priorDraft
        reply = priorReply
        refs = priorRefs
        priorDraft = ""; priorReply = null; priorRefs = emptyList()
    }
    val refsAllowed = refs.all { it.belongsTo(referenceTeam) }
    var attachmentsOpen by remember { mutableStateOf(false) }
    var inputError by remember { mutableStateOf<String?>(null) }
    var sendingFile by remember { mutableStateOf(false) }
    var draftPreview by remember { mutableStateOf<PreviewRequest?>(null) }
    draftPreview?.let { FilePreviewDialog(it) { draftPreview = null } }
    val attachment = state.attachments[destination.id]
    val execution = remember(room?.events, room?.members, agents, target) { state.execution(destination.id, target) }
    val queue = state.queues[destination.id].orEmpty()
    val stopRequest = remember(room?.events, execution, state.session?.userId) {
        execution?.let { room?.latestStop(state.session?.userId, it) }
    }
    var stopSent by remember(execution?.agentId, execution?.runId, stopRequest) { mutableStateOf(false) }
    val stopping = execution?.status == "running" && (stopSent || (stopRequest != null && stopRequest.rejection == null))
    val stopRejected = stopRequest?.rejection.takeUnless { stopping }
    val synced = state.syncReady && room?.fullMembership == true
    val running = execution?.status == "running" && !stopping
    val decisions = remember(execution, room?.events, state.submitted, state.session?.userId) {
        execution?.pendingDecisions(destination.id, timeline, state.session?.userId.orEmpty(), state.submitted).orEmpty()
    }
    val waiting = pendingLabel(decisions)
    val runLabel = when {
        execution?.status == "stopping" || stopping -> "停止中"
        stopRejected != null && running -> "停止被拒绝"
        running -> waiting ?: "执行中"
        else -> null
    }
    val summaryId = remember(runLabel, messages, execution) {
        if (runLabel == null || execution == null) null else messages.lastOrNull { message ->
            execution.appliesTo(message) && message.blocks.any { it.text("type") in setOf("thinking", "tool_call") }
        }?.id
    }
    val supplement = execution.takeUnless { stopping }.supplementFor(draft, attachment != null, editing != null)
    val control = remember(supplement, transaction) { supplement?.control("steer", transaction) }
    val canSteer = control != null
    val writable = state.writable(destination.id)
    val controlAllowed = execution?.group != true || state.writable(destination.id, GROUP_CONTROL_EVENT)
    val route = control.draftRoute(target, reply, thread, editing, attachment?.name)
    val changedRoute = failed && failedRoute != route
    val valid = ready && writable && (target.isEmpty() || target in members) && !state.sending && !sendingFile &&
        (draft.isNotBlank() || attachment != null || refs.isNotEmpty()) && refsAllowed && !changedRoute && (!failed || state.syncReady)
    val stopTransaction = rememberSaveable(execution?.agentId, execution?.runId, stopRequest?.rejection) { UUID.randomUUID().toString() }
    fun pickFile(uri: android.net.Uri?) {
        if (uri != null) {
            inputError = null
            sendingFile = true
            scope.launch {
                try {
                    val (name, file) = readLocalFile(context, uri)
                    model.attach(destination.id, AttachmentDraft(name, file))
                    transaction = UUID.randomUUID().toString()
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    inputError = when (failure) {
                        is SecurityException -> "文件读取权限已失效，请重新复制或选择文件"
                        is IllegalArgumentException -> failure.message ?: "无法读取该文件"
                        else -> "无法读取附件，请重新选择文件"
                    }
                } finally { sendingFile = false }
            }
        }
    }
    val document = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), ::pickFile)
    fun canReplaceDraft() = draft.isEmpty() && refs.isEmpty() && attachment == null && editing == null && reply == null &&
        !sendingFile && !state.sending

    fun recover(message: ChatMessage) {
        val id = destination.id
        val user = state.session?.userId ?: return
        val rejected = room?.rejectedSupplement(message.id, user, agents) ?: return
        val recipient = rejected.target ?: return
        if (!canReplaceDraft()) {
            inputError = "请先处理当前草稿或引用，再取回补充"
            return
        }
        val initial = transaction
        inputError = null
        sendingFile = message.attachment != null
        scope.launch {
            try {
                val file = message.attachment?.let { uri ->
                    AttachmentDraft(message.content.text("filename") ?: "附件", model.attachment(uri))
                }
                val current = model.state.value
                if (transaction != initial || current.session?.id != state.session?.id || !current.writable(id) ||
                    current.attachments[id] != null || current.matrix.rooms[id]?.rejectedSupplement(message.id, user, agents) != rejected) {
                    inputError = "草稿或回执已更新，请重新核对"
                    return@launch
                }
                target = recipient
                refs = message.fileRefs
                draft = rejected.text.withoutReferenceSuffix(refs)
                reply = message.replyId
                topicAnchor = message.threadId
                if (file != null) model.attach(id, file)
                transaction = UUID.randomUUID().toString()
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                inputError = "无法取回原附件，请稍后重试"
            } finally { sendingFile = false }
        }
    }
    fun back() {
        when {
            query != null -> query = null
            seek != null -> { seek = null; seekError = null }
            thread != null -> { topicAnchor = null; follow = !roomList.canScrollBackward }
            else -> model.back()
        }
    }
    BackHandler { back() }
    fun locate(event: String) {
        seekingMention = false
        highlight = null
        follow = false
        query = null
        seekError = null
        pagesLeft = 5
        seek = event
    }

    fun loadOlder() {
        if (!ready || loadingHistory || room?.previousBatch == null || query != null || seek != null) return
        loadingHistory = true
        historyError = false
        follow = false
        scope.launch {
            try { model.older(destination.id, skipInvisiblePages = true, topic = topicAnchor) }
            catch (error: Exception) {
                if (error is CancellationException) throw error
                historyError = true
            } finally { loadingHistory = false }
        }
    }
    val autoHistory by rememberUpdatedState { if (!historyError) loadOlder() }
    LaunchedEffect(list) {
        snapshotFlow { pulledHistory to list.isScrollInProgress }.collect { (pulled, moving) ->
            if (pulled && !moving) {
                pulledHistory = false
                if (!list.canScrollForward) autoHistory()
            }
        }
    }

    LaunchedEffect(seek, ready, room?.previousBatch, seekError, thread, loadingHistory) {
        val requested = seek ?: return@LaunchedEffect
        val event = requested.ifEmpty { room?.lastMention(state.session?.userId.orEmpty()).orEmpty() }
        if (!ready || loadingHistory || seekError != null) return@LaunchedEffect
        follow = false
        val match = visible.find { it.containsEvent(event) }
        if (match != null) {
            if (match.threadId != null && (thread == null || match !in messages)) {
                topicAnchor = match.threadId
                return@LaunchedEffect
            }
            val index = messages.indexOf(match)
            if (index < 0) {
                topicAnchor = null
                return@LaunchedEffect
            }
            list.scrollToItem(messages.lastIndex - index + if (summaryId == null && runLabel != null && thread == null) 1 else 0)
            follow = !list.canScrollBackward
            mentionRevision = if (seekingMention) room?.messages?.firstOrNull { it.id == event }?.revisionId else null
            seekingMention = false
            highlightAlpha.snapTo(1f)
            highlight = event
            seek = null
            return@LaunchedEffect
        }
        if (room?.previousBatch == null || room.events[event]?.unsigned?.obj("redacted_because") != null) {
            seekError = "原消息已撤回或暂时不可访问"
        } else if (pagesLeft <= 0) {
            seekError = "尚未找到，继续查找更早消息"
        } else {
            pagesLeft--
            try { model.older(destination.id, limit = 100) }
            catch (e: Exception) {
                if (e is CancellationException) throw e
                seekError = e.localizedMessage
            }
        }
    }
    suspend fun prepare() {
        ready = false; roomError = null
        try {
            model.loadRoom(destination.id); ready = true
            val current = model.state.value
            if (!targetInitialized) {
                // Membership count alone never selects a Worker in a group.
                val chat = current.matrix.rooms[destination.id]
                val user = current.session?.userId
                if (target.isEmpty() && chat != null && user != null && current.referenceTeam(destination.id) == null) {
                    target = chat.workerRecipient(user, current.workers).orEmpty()
                }
                targetInitialized = true
            }
        } catch (error: Exception) { if (error is CancellationException) throw error; roomError = error.localizedMessage }
    }
    LaunchedEffect(destination.id, archived) { prepare() }
    LaunchedEffect(state.syncReady) {
        if (state.syncReady && !ready && roomError != null) prepare()
    }
    LaunchedEffect(room?.fullMembership) {
        if (ready && !archived && room?.fullMembership == false) prepare()
    }
    LaunchedEffect(destination.id, ready, room?.pendingHistory?.latest, state.syncError) {
        if (!ready || archived || state.syncError != null) return@LaunchedEffect
        try {
            val seen = mutableSetOf<String>()
            while (true) {
                val current = model.state.value.matrix.rooms[destination.id] ?: break
                val cursor = current.previousBatch ?: break
                if (current.pendingHistory == null || current.encrypted || !seen.add(cursor)) break
                model.older(destination.id, limit = 100)
            }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            // Manual pagination can retry from the last successful page.
        }
    }
    LaunchedEffect(destination.id, ready, room?.missingRoots, state.syncError) {
        if (ready && room != null && room.missingRoots.isNotEmpty() && state.syncError == null && !room.encrypted) {
            try { model.recoverEdits(destination.id, room.missingRoots) }
            catch (e: Exception) {
                if (e is CancellationException) throw e
                roomError = "未能恢复修订消息，请重试"
            }
        }
    }
    LaunchedEffect(room?.id) { if (room == null && ready) { ready = false; roomError = "你已离开这个房间。" } }
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress to list.canScrollBackward }.collect { (scrolling, away) ->
            if (scrolling) follow = !away
            else if (!away) follow = true
        }
    }
    var voiceQueue by remember(destination.id) { mutableIntStateOf(0) }
    var voiceReaders by remember(destination.id) { mutableStateOf<ChatMessage?>(null) }
    voiceReaders?.let { event ->
        if (room != null) ReadingDetails(room.readMembers(event,state.agentIds,state.humanIds,includeUnconfirmed = !assistant),
            state, { model.loadReceipts(room.id,event.revisionId) }) { voiceReaders = null }
    }
    val atEnd = follow
    var panel by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(state.voice) {
        val voice = state.voice?.takeIf { it.page == "room" && it.id == destination.id } ?: return@LaunchedEffect
        topicAnchor = null
        contextOpen = voice.scope == "chat_context"
        topicsOpen = voice.scope == "chat_topics" && assistantRoom != null
        query = voice.query.takeIf { voice.scope == "search" && room?.encrypted == false }
        panel = when {
            room?.encrypted != false -> null
            voice.scope == "chat_tasks" -> "任务"
            voice.scope == "chat_files" -> "文件"
            else -> null
        }
        if (room != null && !room.encrypted) {
            val mine = state.session?.userId
            val last = messages.lastOrNull { it.sender != mine }
            when (voice.scope) {
                "latest_message","activity" -> { follow = true; if (messages.isNotEmpty()) list.requestScrollToItem(0) }
                "latest_reply" -> last?.let { locate(it.id) } ?: run { inputError = "没有已加载的回复" }
                "first_unread" -> {
                    val marker = room.fullyRead?.let { room.events[it]?.origin_server_ts }
                    val incoming = messages.filter { it.sender != mine }
                    val first = if (marker != null) incoming.firstOrNull { it.timestamp > marker }
                        else incoming.getOrNull(incoming.size - room.unread)
                    if (first != null && room.unread > 0) locate(first.id) else inputError = "没有可定位的未读消息"
                }
                "queue" -> if (queue.isEmpty()) inputError = "没有排队消息" else voiceQueue++
                "readers" -> {
                    voiceReaders = messages.lastOrNull { it.sender == mine && room.events[it.id]?.content?.obj(READ_AUDIENCE) != null }
                    if (voiceReaders == null) inputError = "没有可查看阅读状态的消息"
                }
                "thread" -> topicAnchor = messages.lastOrNull { it.threadId != null }?.threadId ?: messages.lastOrNull()?.id
                "attach" -> if (writable && !state.sending && editing == null) attachmentsOpen = true
                "reply" -> if (writable && !state.sending && editing == null && reply == null && !failed && last != null) {
                    reply = last.id
                    transaction = UUID.randomUUID().toString()
                }
                "mention" -> {
                    val id = members.keys.singleOrNull { it.contains(voice.query,true) || members[it]?.contains(voice.query,true) == true }
                    if (writable && editing == null && id != null && target.isBlank() && !failed && !state.sending) {
                        target = id
                        transaction = UUID.randomUUID().toString()
                    } else inputError = "请确认提及对象"
                }
            }
        }
        model.consumeVoice(voice)
    }
    val unobscured = androidx.compose.ui.platform.LocalWindowInfo.current.isWindowFocused &&
        !contextOpen && !filesOpen && !referencesOpen && panel == null && draftPreview == null && referencePreview == null
    val highlightedKey = highlight?.let { event -> messages.firstOrNull { it.containsEvent(event) }?.timelineKey }
    val minVisiblePixels = with(LocalDensity.current) { 40.dp.roundToPx() }
    val targetVisible by remember(list, highlightedKey, minVisiblePixels) {
        derivedStateOf {
            val layout = list.layoutInfo
            highlightedKey != null && layout.visibleItemsInfo.any {
                it.key == highlightedKey && minOf(it.offset + it.size, layout.viewportEndOffset) -
                    maxOf(it.offset, layout.viewportStartOffset) >= minOf(it.size, minVisiblePixels)
            }
        }
    }
    LaunchedEffect(highlight, targetVisible, unobscured, query, seek) {
        if (highlight == null || !targetVisible || !unobscured || query != null || seek != null) return@LaunchedEffect
        kotlinx.coroutines.delay(300)
        if (!archived) {
            mentionRevision?.let { event -> scope.launch { model.markRead(destination.id, mention = event) } }
        }
        kotlinx.coroutines.delay(1000)
        highlightAlpha.animateTo(0f, tween(550))
        highlight = null
    }
    LaunchedEffect(list.isScrollInProgress, targetVisible, thread) {
        if (list.isScrollInProgress && !targetVisible) highlight = null
    }
    val readingMention = highlight != null && mentionRevision != null
    LaunchedEffect(receipt, atEnd, ready, thread, query, seek, unobscured, list.canScrollBackward, list.isScrollInProgress, readingMention) {
        if (ready && !readingMention && seek == null && atEnd && thread == null && query == null && messages.isNotEmpty()) {
            if (list.canScrollBackward && !list.isScrollInProgress) list.requestScrollToItem(0)
            if (unobscured && !archived && !list.canScrollBackward && !list.isScrollInProgress && receipt != room?.fullyRead) model.markRead(destination.id)
        }
    }
    val receiveAttachment by rememberUpdatedState<(android.net.Uri) -> Unit> { uri ->
        if (attachment == null) pickFile(uri) else inputError = "请先发送或移除已有附件"
    }
    val receiver = remember {
        ReceiveContentListener { incoming ->
            val clip = incoming.clipEntry.clipData
            val uri = clip.getItemAt(0).uri
            when {
                uri?.scheme != "content" -> incoming
                clip.itemCount > 1 -> { inputError = "请一次拖入一个文件"; incoming }
                else -> { receiveAttachment(uri); null }
            }
        }
    }
    val attachable = ready && writable && !sendingFile && !state.sending && editing == null
    val content = if (attachable) Modifier.contentReceiver(receiver) else Modifier
    val stop: (() -> Unit)? = if (running && execution.stop && controlAllowed &&
        ready && synced && !state.sending && writable) ({
        if (!stopSent && model.state.value.controlReady(destination.id, execution)) {
            stopSent = true
            scope.launch {
                if (!model.send(destination.id, "停止当前执行", null, stopTransaction,
                        execution.control("stop", stopTransaction), controlRun = execution)) {
                    stopSent = false
                    inputError = "停止请求未确认，请核对运行状态"
                }
            }
        }
    }) else null
    fun submit() {
        inputError = null
        val text = referenceBody(draft.trim(), refs)
        val submittedId = transaction
        val editId = editing
        val extra = buildJsonObject {
            control?.forEach { (key, value) -> put(key, value) }
            if (editId != null) {
                put("m.new_content", buildJsonObject { put("msgtype", "m.text"); put("body", text) }.withReferences(refs))
                putJsonObject("m.relates_to") { put("rel_type", "m.replace"); put("event_id", editId) }
            } else messageRelations(reply, thread).withReferences(refs).forEach { (key, value) -> put(key, value) }
        }
        scope.launch {
            if (model.state.value.execution(destination.id, target) != execution) {
                inputError = "执行状态已变化，请确认发送目标"
                return@launch
            }
            val sent = model.send(destination.id, if (editId == null) text else "* $text",
                target.takeIf { it.isNotEmpty() && editId == null }, submittedId, extra, attachment, controlRun = supplement)
            if (!sent && transaction == submittedId) failedRoute = route
            if (sent) {
                model.attach(destination.id, null)
                if (transaction == submittedId) {
                    if (editId != null) restoreDraft() else { draft = ""; reply = null; refs = emptyList() }
                    transaction = UUID.randomUUID().toString()
                }
                editing = null
                if (follow && editId == null) {
                    // Apply the new anchor with the next layout as the IME and message list resize.
                    list.requestScrollToItem(0)
                }
            }
        }
    }
    val sendEnabled = valid && (!canSteer || (synced && controlAllowed))
    var voiceSend by remember { mutableStateOf<String?>(null) }
    val navigationSpeech = LocalNavigationSpeech.current
    val covered = !unobscured || thread != null || query != null || topicsOpen
    SideEffect { navigationSpeech?.covered = covered }
    val insertDraft by rememberUpdatedState<(String, String) -> Boolean> { roomId, content ->
        if (roomId != destination.id || (!assistant && navigationSpeech?.composerRoom != roomId) || !ready || !writable || state.sending ||
            sendingFile || failed || editing != null || !unobscured) false
        else {
            voiceSend = null
            draft += (if (draft.isEmpty()) "" else " ") + content
            transaction = UUID.randomUUID().toString()
            true
        }
    }
    DisposableEffect(navigationSpeech, destination.id) {
        val handler: (String, String) -> Boolean = { roomId, content -> insertDraft(roomId, content) }
        navigationSpeech?.insertDraft = handler
        onDispose { if (navigationSpeech?.insertDraft === handler) navigationSpeech.insertDraft = null }
    }
    LaunchedEffect(voiceSend) {
        val pending = voiceSend ?: return@LaunchedEffect
        voiceSend = null
        if (pending == transaction && sendEnabled && unobscured && model.state.value.selectedRoom?.id == destination.id) submit()
    }
    Scaffold(modifier = content.imePadding(), topBar = {
        Row(Modifier.statusBarsPadding().fillMaxWidth().heightIn(min = 51.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = ::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
            if (assistant && thread == null) {
                val agent = state.assistants.firstOrNull { it.matrixUserID == assistantPeer }
                val online = agent?.phase == "Running" && agent.state !in setOf("Stopped", "Sleeping")
                var actions by remember(destination.id) { mutableStateOf(false) }
                val role = state.teams.firstOrNull { it.leaderDMRoomID == destination.id }
                    ?.let { "团队助手 · ${it.title}" } ?: "AgentTeams 平台助手"
                val resumed = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
                val pending = remember(timeline, state.submitted, assistantPeer, state.session?.userId) {
                    val user = state.session?.userId.orEmpty()
                    timeline.asReversed().any { message ->
                        if (message.sender != assistantPeer) return@any false
                        val approval = Approval.parse(message, destination.id)
                        (approval != null && !approval.expired() && approval.id !in state.submitted &&
                            approval.receipt(timeline) == null && !approval.sentBy(user, timeline)) ||
                            QuestionRequest.parse(message, destination.id).any {
                                it.allows(user) && !it.expired() && it.id !in state.submitted &&
                                    !it.resolved(timeline) && !it.sentBy(user, timeline)
                            }
                    }
                }
                val deadline = room?.typingUntil?.get(assistantPeer) ?: 0L
                var typing by remember(deadline) { mutableStateOf(deadline > System.currentTimeMillis()) }
                LaunchedEffect(deadline) {
                    kotlinx.coroutines.delay((deadline - System.currentTimeMillis()).coerceAtLeast(0))
                    typing = false
                }
                val mode = AssistantMotion.resolve(
                    online && resumed && state.syncReady && android.animation.ValueAnimator.areAnimatorsEnabled(), agent,
                    typing || running || pendingReplyVisible || timeline.lastOrNull()?.let { it.sender == assistantPeer && it.streaming } == true,
                    pending || waiting != null || stopping || execution?.status == "stopping")
                val busy = mode == AssistantMotion.WORKING
                val angle = if (busy) {
                    rememberInfiniteTransition(label = "助手头像").animateFloat(
                        initialValue = 0f, targetValue = 0f, label = "左右转动",
                        animationSpec = infiniteRepeatable(keyframes {
                            durationMillis = 1890
                            12f at durationMillis / 4
                            -12f at durationMillis * 3 / 4
                        })
                    )
                } else null
                Spacer(Modifier.width(48.dp))
                Box(Modifier.weight(1f),contentAlignment = Alignment.Center) {
                    Column(Modifier.clickable { actions = !actions },horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(Modifier.graphicsLayer {
                            rotationY = angle?.value ?: 0f
                            rotationX = if (busy && actions) -14f else rotationY * .35f
                        }) {
                            AssistantPortrait(model.api, state.session, agent?.name, mode) {
                                Avatar(destination.name, account = state.avatarKey(assistantPeer, room) ?: teamIcon, size = 32)
                            }
                        }
                        Text(destination.name,Modifier.semantics { heading() },style = MaterialTheme.typography.labelSmall,
                            maxLines = 1,overflow = TextOverflow.Ellipsis)
                    }
                    DropdownMenu(actions, onDismissRequest = { actions = false }) {
                        Text(when {
                            agent?.state == "Sleeping" || agent?.phase == "Sleeping" -> "$role · 助手休眠中"
                            agent != null && !online -> "$role · 助手不在线"
                            else -> role
                        },
                            Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = MaterialTheme.typography.bodySmall)
                        if (assistantRoom != null) DropdownMenuItem(text = { Text("切换与管理会话") },
                            onClick = { actions = false; topicsOpen = true })
                        DropdownMenuItem(text = { Text("提醒设置") },leadingIcon = { Icon(Icons.Outlined.Build,null) },
                            onClick = { actions = false; contextOpen = true })
                    }
                }
            } else {
                val group = team?.let { state.groupAvatars(it) }.orEmpty()
                if (group.size > 1) GroupAvatar(group)
                else Avatar(destination.name, account = state.assistantAvatar(destination) ?: teamIcon)
                Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                    Text(destination.name, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(if (thread != null) "话题" else if (destination.target != null) "助手" else "${members.size + 1} 位成员",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                        if (room?.encrypted == false) RoomTokenMeter(state, model.api, destination.id)
                    }
                }
            }
            IconButton(onClick = { query = if (query == null) "" else null }) { Icon(Icons.Outlined.Search, "搜索会话", Modifier.size(19.dp)) }
            IconButton(onClick = { contextOpen = true }) { Icon(Icons.Outlined.MoreHoriz, "会话上下文") }
        }
    }, bottomBar = {
        if (archived) Text("已归档 · 只读", modifier = Modifier.navigationBarsPadding().padding(12.dp))
        else if (ready && room?.encrypted != true && !writable)
            Text("只读 · 当前账号无发言权限", Modifier.navigationBarsPadding().padding(12.dp))
        else if (room?.encrypted != true) Column(Modifier.navigationBarsPadding().padding(horizontal = 11.dp, vertical = 6.dp)) {
            HorizontalDivider()
            if (reply != null || editing != null) Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (editing != null) "正在编辑" else "引用 · " + (timeline.find { it.id == reply }?.quotedBody ?: "原消息已撤回"),
                    Modifier.weight(1f), maxLines = 2)
                Action("取消", !state.sending) {
                    reply = null
                    inputError = null
                    if (editing != null) restoreDraft()
                    editing = null
                    transaction = UUID.randomUUID().toString()
                }
            }
            if (changedRoute) Row(verticalAlignment = Alignment.CenterVertically) {
                Text("原发送目标已变化，草稿已保留", Modifier.weight(1f),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                Action("改为新草稿") { transaction = UUID.randomUUID().toString() }
            } else if (failed) ErrorBanner("发送失败，草稿已保留")
            inputError?.let { ErrorBanner(it) }
            val pickTarget = members.isNotEmpty() && (members.size > 1 || destination.target == null)
            if (pickTarget && target.isNotEmpty()) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                var menu by remember { mutableStateOf(false) }
                Box(Modifier.weight(1f)) {
                    TextButton(onClick = { menu = true }) { Text(members[target]?.let { "发送给 @$it" } ?: "成员已离开，请重选") }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        (mapOf("" to "全房间") + members).forEach { (id, name) ->
                            DropdownMenuItem(
                                text = { Text(name) },
                                leadingIcon = if (id.isBlank()) null else ({ Avatar(name, true, state.avatarKey(id)) }),
                                onClick = { target = id; transaction = UUID.randomUUID().toString(); menu = false })
                        }
                    }
                }
            }
            if (refs.isNotEmpty()) {
                if (!refsAllowed) ErrorBanner("无法确认引用文件所属团队，请移除后重新选择")
                ReferenceDraft(refs, !state.sending) { ref ->
                    refs = refs - ref
                    transaction = UUID.randomUUID().toString()
                }
            }
            attachment?.let {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f).heightIn(min = 48.dp).clickable(onClickLabel = "预览附件") {
                        draftPreview = PreviewRequest(it.name) { it.file }
                    }, verticalArrangement = Arrangement.Center) {
                        Text(it.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(it.file.mime, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("${it.file.bytes.size} B", style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    Action("移除", !state.sending) { inputError = null; model.attach(destination.id, null); transaction = UUID.randomUUID().toString() }
                }
            }
            if (queue.isNotEmpty()) QueuedMessages(queue, members, expandRequest = voiceQueue,
                canSend = { ready && state.queuedExecution(destination.id, it) != null }, sending = state.sending,
                dispatch = { entry -> scope.launch { model.dispatchQueued(destination.id, entry) } },
                remove = { model.removeQueued(destination.id, it) })
            if (canSteer && !controlAllowed) Text("无补充权限，可排队发送", style = MaterialTheme.typography.bodySmall)
            val progress = state.upload?.takeIf { it.first == destination.id }?.second
            if (progress != null) LinearProgressIndicator({ progress / 100f }, Modifier.fillMaxWidth())
            else if (sendingFile || (attachment != null && state.sending)) LinearProgressIndicator(Modifier.fillMaxWidth())
            Spacer(Modifier.height(6.dp))
            val capsule = RoundedCornerShape(24.dp)
            Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer, capsule)
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant, capsule).padding(horizontal = 6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                key(destination.id, target, thread, reply, editing, state.session?.id, room?.encrypted) {
                    SpeechInput(ready && writable && !state.sending && !sendingFile && !failed, model, transaction to execution, dictationRoom = destination.id, append = { text, send ->
                        val content = voiceDraftContent(text)
                        if (content != null && content.isBlank()) return@SpeechInput
                        draft = listOf(draft, content ?: text).filter { it.isNotBlank() }.joinToString(" ")
                        transaction = UUID.randomUUID().toString()
                        if (send && content == null) voiceSend = transaction
                    }, error = { inputError = it }, longPress = navigationSpeech?.takeIf {
                        !it.activeIn(destination.id) && editing == null && thread == null && reply == null &&
                            (assistant || state.tasks.any { task -> task.roomId == destination.id } || state.selectedTask != null)
                    }?.let { speech -> { speech.start(destination.id) } }) { mic ->
                        ChatComposer(draft, if (canSteer) "补充当前任务…" else "输入消息…",
                            onDraft = { draft = it; inputError = null; transaction = UUID.randomUUID().toString() },
                            trailing = {
                                if (navigationSpeech?.enabled == true && navigationSpeech.composerRoom == destination.id) {
                                    TextButton(onClick = { navigationSpeech.enabled = false }) { Text("停止") }
                                } else mic()
                                Action(if (state.sending) "发送中" else if (failed) "重试" else "发送", sendEnabled, primary = true) { submit() }
                            }) {
                            if (editing == null) Box {
                                IconButton(onClick = { attachmentsOpen = true }, enabled = attachable, modifier = Modifier.size(36.dp, 48.dp)) {
                                    Icon(Icons.Outlined.Add, "添加附件")
                                }
                                DropdownMenu(expanded = attachmentsOpen, onDismissRequest = { attachmentsOpen = false }) {
                                    if (running && valid && !failed && editing == null) {
                                        DropdownMenuItem(text = { Text("排队发送") }, onClick = {
                                            attachmentsOpen = false
                                            if (model.state.value.execution(destination.id, target) == execution) {
                                                model.enqueue(destination.id, QueuedMessage(referenceBody(draft.trim(), refs), target.ifBlank { null }, transaction,
                                                    execution, attachment, messageRelations(reply, thread).withReferences(refs)))
                                                draft = ""; refs = emptyList(); reply = null; transaction = UUID.randomUUID().toString()
                                                model.attach(destination.id, null)
                                            } else inputError = "执行已变化，请确认发送目标"
                                        })
                                    }
                                    if (referenceTeam != null) DropdownMenuItem(text = { Text("引用团队文件") },
                                        onClick = { attachmentsOpen = false; referencesOpen = true })
                                    DropdownMenuItem(text = { Text("从我的文件选择") }, onClick = { attachmentsOpen = false; filesOpen = true })
                                    DropdownMenuItem(text = { Text("照片") }, onClick = { attachmentsOpen = false; document.launch(arrayOf("image/*")) })
                                    DropdownMenuItem(text = { Text("上传设备文件") }, onClick = { attachmentsOpen = false; document.launch(arrayOf("*/*")) })
                                    DropdownMenuItem(text = { Text("粘贴图片") }, onClick = {
                                        attachmentsOpen = false
                                        val clipboard = context.getSystemService(android.content.ClipboardManager::class.java)
                                        val uri = clipboard?.primaryClip?.takeIf { it.itemCount > 0 && it.description.hasMimeType("image/*") }
                                            ?.getItemAt(0)?.uri?.takeIf { it.scheme == "content" }
                                        if (uri != null) pickFile(uri) else inputError = "剪贴板里没有可读取的图片"
                                    })
                                }
                            }
                            if (!assistant) Box {
                                var menu by remember { mutableStateOf(false) }
                                IconButton(enabled = members.isNotEmpty() && ready && writable && !state.sending && !sendingFile, onClick = { menu = true },
                                    modifier = Modifier.size(36.dp, 48.dp)) {
                                    Icon(Icons.Outlined.AlternateEmail, "提及成员",
                                        Modifier.size(18.dp))
                                }
                                DropdownMenu(menu, { menu = false }) {
                                    members.forEach { (id, name) ->
                                        DropdownMenuItem(text = { Text(name) }, leadingIcon = { Avatar(name, true, state.avatarKey(id)) },
                                            trailingIcon = if (editing == null && target == id) ({ Icon(Icons.Outlined.Check, "已选择") }) else null,
                                            onClick = {
                                                if (editing == null) target = id else draft = "${draft.trimEnd()} $id".trimStart()
                                                transaction = UUID.randomUUID().toString()
                                                menu = false
                                            })
                                    }
                                }
                            }
                            if (ready && writable) ContextMeter(state, model.api, destination.id, groupReadStatus, timeline)
                        }
                    }
                }
            }
        }
    }) { padding ->
        // Let only the timeline scroll under the assistant controls. Banners and
        // search results still need the whole toolbar inset.
        val floating = assistant && thread == null && query == null && ready && room?.encrypted != true &&
            state.syncError == null && roomError == null && seek == null && panel == null
        val direction = LocalLayoutDirection.current
        val top = padding.calculateTopPadding()
        val overlap = if (floating) (top - WindowInsets.statusBars.asPaddingValues().calculateTopPadding()).coerceAtLeast(0.dp) else 0.dp
        val background = MaterialTheme.colorScheme.background
        Box(Modifier.fillMaxSize().padding(start = padding.calculateStartPadding(direction),
            end = padding.calculateEndPadding(direction), top = top - overlap, bottom = padding.calculateBottomPadding())) {
            Column(Modifier.fillMaxSize()) {
                query?.let { term ->
                    SearchField(term, "搜索当前房间", Modifier.padding(horizontal = 12.dp)) { query = it }
                    if (term.isNotBlank() && room != null && !room.encrypted) key(room.id, term.trim()) {
                        RoomSearchResults(room, term.trim(), model, state, ::locate)
                    }
                }
                state.syncError?.let { SyncStatus(it) }
                if (state.syncError == null && seek != null && ready) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(seekError ?: "正在定位原消息…", Modifier.weight(1f).padding(start = 12.dp))
                        if (seekError != null) Action("重试") { pagesLeft = 5; seekError = null }
                        Action("取消") { seek = null; seekError = null }
                    }
                }
                roomError?.takeIf { state.syncError == null }?.let { error ->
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
                    if (state.syncError == null && !ready && roomError == null) LinearProgressIndicator(Modifier.fillMaxWidth())
                    val (today, zone) = rememberChatDay()
                    LazyColumn(Modifier.fillMaxSize().historyAnchor(list, follow).nestedScroll(historyScroll)
                        .then(if (overlap > 0.dp) Modifier.drawWithCache {
                            val height = (overlap + 16.dp).toPx()
                            val fade = Brush.verticalGradient(0f to background,
                                overlap.toPx() / height to background.copy(alpha = .93f),
                                1f to Color.Transparent, endY = height)
                            onDrawWithContent { drawContent(); drawRect(fade) }
                        } else Modifier)
                        .pointerInput(focus) { awaitEachGesture { awaitFirstDown(requireUnconsumed = false); focus.clearFocus() } },
                        state = list,
                        reverseLayout = true, contentPadding = PaddingValues(start = 12.dp, end = 12.dp,
                            top = 12.dp + overlap, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(0.dp)) {
                        if (summaryId == null && runLabel != null && thread == null) item(key = "current-run") {
                            RunSteps(emptyList(), true, runLabel, stop = stop)
                        }
                        itemsIndexed(messages.asReversed(), key = { _, message -> message.timelineKey },
                            contentType = { _, message ->
                                when {
                                    message.attachment != null -> "attachment"
                                    message.blocks.isNotEmpty() || message.runProcess != null -> "run"
                                    else -> "message"
                                }
                            }) { index, message ->
                            val hit = highlight?.takeIf(message::containsEvent)
                            val focusedActivity = hit?.takeIf { id -> message.decisionActivity.any { it.containsEvent(id) } }
                            val focusedCall = hit?.let { id -> timeline.firstOrNull { it.containsEvent(id) } }
                                ?.blocks?.firstOrNull { it.text("type") == "tool_call" }
                                ?.let { (it.obj("payload") ?: it).text("tool_call_id") }
                            val bg = if (hit != null && focusedCall == null) MaterialTheme.colorScheme.primary.copy(alpha = 0.14f * highlightAlpha.value) else androidx.compose.ui.graphics.Color.Transparent
                            fun ChatMessage.displayTime() = previewId?.let { room?.events?.get(it)?.origin_server_ts } ?: timestamp
                            val position = messages.lastIndex - index
                            // Keep a visible reply open across the minute boundary and new arrivals.
                            val onScreen by remember(list, message.timelineKey) {
                                derivedStateOf { list.layoutInfo.visibleItemsInfo.any { it.key == message.timelineKey } }
                            }
                            var reading by remember { mutableStateOf(false) }
                            LaunchedEffect(onScreen, index == 0, message.revisionId) {
                                reading = onScreen && (reading || (index == 0 && message.recentForReading(System.currentTimeMillis())))
                            }
                            val showFull = reading || (index == 0 && message.recentForReading(System.currentTimeMillis()))
                            val previous = messages.getOrNull(position - 1)
                            val inlineReply = messages.inlineReplyAt(position, agents)
                            val compactApproval = inlineReply != null && previous?.sender == message.sender &&
                                message.decisionActivity.any { "org.agentteams.approval" in it.content } &&
                                messages.getOrNull(position + 1)?.let {
                                    it.sender == message.sender && it.threadId == message.threadId && it.replyId == inlineReply
                                } == true
                            val process = message.processOnly(agents)
                            val gap = if (process || previous?.processOnly(agents) == true) 0.dp else 9.dp
                            TimelineEntry(message.displayTime(), previous?.displayTime(), today, zone, Modifier.padding(top = gap).background(bg, RoundedCornerShape(10.dp)).semantics {
                                isTraversalGroup = true
                                if (hit != null) stateDescription = "已定位到此消息"
                            }) { time ->
                                val waitingForDecision = runLabel != null && execution?.appliesTo(message) == true
                                Column {
                                    MessageBubble(message, !showFull && position < historyEnd && hit == null && !message.streaming && !message.stopped, time, elapsed[message.id], state, model, thumbnails, previous, inlineReply, compactApproval, waitingForDecision, runLabel.takeIf { message.id == summaryId }, focusedCall, focusedActivity, stop, ::locate, assistantPeer, groupReadStatus, managerInput, secureMarkers[message.id],
                                        fillReminder = if (!writable || !canReplaceDraft() || draft.isNotEmpty()) null else { value ->
                                            draft = value
                                            inputError = null
                                            transaction = UUID.randomUUID().toString()
                                        }, preview = { referencePreview = it }, review = { text ->
                                        if (!canReplaceDraft()) {
                                            inputError = "请先处理当前草稿或引用，再选择审查问题"
                                        } else {
                                            inputError = null
                                            draft = text
                                            reply = message.id
                                            target = message.sender
                                            transaction = UUID.randomUUID().toString()
                                        }
                                    }) { action ->
                                        when (action) {
                                            "取回草稿" -> return@MessageBubble recover(message)
                                            "引用" -> { if (editing != null) restoreDraft(); reply = message.id; editing = null }
                                            "话题" -> { topicAnchor = message.id; follow = false }
                                            "编辑" -> {
                                                if (attachment != null || editing != null || failed || sendingFile || state.sending) {
                                                    inputError = "请先处理当前附件或编辑，再编辑消息"
                                                    return@MessageBubble
                                                }
                                                inputError = null
                                                priorDraft = draft
                                                priorReply = reply
                                                priorRefs = refs
                                                reply = null
                                                editing = message.id
                                                draft = message.displayBody
                                                refs = message.fileRefs
                                            }
                                            "撤回" -> redacting = message.id
                                        }
                                        transaction = UUID.randomUUID().toString()
                                    }
                                    if (pendingReplyVisible && pendingReply?.id == message.id) {
                                        CircularProgressIndicator(Modifier.padding(start = if (assistant) 0.dp else 36.dp, top = 6.dp)
                                            .size(12.dp).semantics { contentDescription = "助手已读，等待回复" },
                                            strokeWidth = 1.5.dp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                        if (room?.previousBatch != null && seek == null && query == null) item(key = "older-history") {
                            val label = when {
                                loadingHistory -> "加载中…"
                                historyError -> "加载历史失败，点按重试"
                                else -> "加载更早消息"
                            }
                            TextButton(onClick = ::loadOlder, enabled = ready && !loadingHistory,
                                modifier = Modifier.fillMaxWidth()) { Text(label) }
                        }
                    }
                }
            }
            if (ready && !atEnd && list.canScrollBackward && messages.isNotEmpty() && room?.encrypted != true && query == null && panel == null) key(thread) {
                HistoryJump(messages, room?.events.orEmpty(), room?.unread ?: 0,
                    Modifier.align(Alignment.BottomEnd).padding(end = 12.dp, bottom = 8.dp)) {
                    follow = true
                    scope.launch { list.scrollToItem(0) }
                }
            }
            if (room != null && !room.encrypted && query == null && thread == null && assistant) {
                ConversationHandle(room.id in state.roomProgress.pending, newTasks, navigation = { VoiceNavigation(state, model, "chat") }) {
                    if (it == "任务") newTasks = emptyList()
                    panel = it
                }
            } else {
                VoiceDock(state, model, "chat")
            }
            if (room != null && !room.encrypted && query == null && thread == null) {
                panel?.let { kind ->
                    ConversationPanel(kind, room, visible, state, model, referenceTeam, { panel = null }, ::locate)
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
            item { ReminderPanel(destination.id, state, model) { contextOpen = false; locate(it) } }
            item { SectionTitle("成员") }
            items(room?.members.orEmpty().entries.toList()) { (id, displayName) ->
                val agent = state.assistants.find { it.matrixUserID == id }
                val role = when {
                    (team?.admin?.matrixUserID ?: team?.admin?.matrixUserId) == id -> "管理员"
                    id == state.session?.userId && team?.isAdmin(state.profile, id) == true -> "管理员"
                    agent == null -> "成员"
                    agent in state.managers -> "AgentTeams 平台助手"
                    state.teams.any { it.leaderName == agent.name } -> "Leader"
                    else -> "Worker"
                }
                ListItem(leadingContent = { Avatar(displayName, true, state.avatarKey(id)) },
                    headlineContent = { Text(if (id == state.session?.userId) "$displayName（你）" else if (agent != null && agent in state.managers) "Teami" else agent?.name ?: displayName) },
                    supportingContent = if (agent != null && agent in state.managers) null else ({ Text(id) }), trailingContent = { Text(role) })
            }
            item { SectionTitle("关联任务") }
            items(relatedTasks) { task ->
                val owner = task.assignee.removePrefix("@").substringBefore(':')
                SummaryRow(task.title, "$owner · ${task.stage.label}", account = state.taskAvatar(task)) {
                    contextOpen = false
                    model.openRoomTask(task.id)
                }
            }
            item { SectionTitle("会话文件") }
            val files = visible.flatMap { if (it.hasFile) it.imageAlbum.ifEmpty { listOf(it) } else it.relatedFiles }
            items(files.asReversed()) { entry ->
                SummaryRow(entry.flaggedArtifact?.name ?: entry.content.text("filename") ?: entry.body, entry.sender, account = state.avatarKey(entry.sender)) {
                    contextOpen = false
                    locate(entry.id)
                }
            }
            items(visible.asReversed().filter { it.fileRefs.isNotEmpty() }) { entry ->
                entry.fileRefs.forEach { ref ->
                    SummaryRow(ref.name, "引用 · ${entry.sender}", account = state.avatarKey(entry.sender)) {
                        contextOpen = false
                        locate(entry.id)
                    }
                }
            }
            item { SectionTitle("最近活动") }
            items(visible.asReversed().filter { it.body.isNotBlank() && (it.isReminder || it.content["org.agentteams.progress_only"] != JsonPrimitive(true)) }.take(10)) { entry ->
                val sender = room?.members?.get(entry.sender) ?: entry.sender
                val time = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(entry.timestamp))
                SummaryRow(sender, entry.displayBody, time, account = state.avatarKey(entry.sender)) {
                    contextOpen = false
                    locate(entry.id)
                }
            }
        }
    }
    if (referencesOpen && referenceTeam != null) ModalBottomSheet(onDismissRequest = { referencesOpen = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        ReferencePicker(model, state, referenceTeam, refs) { picked ->
            if (refs != picked) {
                refs = picked
                transaction = UUID.randomUUID().toString()
                inputError = null
            }
            referencesOpen = false
        }
    }
    if (filesOpen) ModalBottomSheet(onDismissRequest = { filesOpen = false }) {
        WorkspaceFilesScreen(model) { path, team ->
            model.attach(destination.id, AttachmentDraft(path.last(), model.workspaceFile(path, team, preview = false)))
            inputError = null
            transaction = UUID.randomUUID().toString()
            filesOpen = false
        }
    }
}

@Composable private fun RoomSearchResults(room: ChatRoom, term: String, model: AppViewModel, state: AppState, locate: (String) -> Unit) {
    var events by remember { mutableStateOf(emptyList<MatrixEvent>()) }
    var cursor by remember { mutableStateOf<String?>(null) }
    var request by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(true) }
    var unsupported by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(request) {
        busy = true
        failure = null
        if (request == 0) kotlinx.coroutines.delay(300)
        try {
            val page = model.searchRoom(room.id, term, cursor)
            if (page == null) unsupported = true
            else {
                events = events + page.events
                cursor = page.nextBatch
            }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            failure = e.localizedMessage ?: "搜索失败"
        } finally { busy = false }
    }
    val matches = remember(room.events, events) { room.searchResults(term, events) }
    val summary = when {
        unsupported -> "服务端不支持搜索，仅搜索已加载的 ${room.messages.size} 条消息"
        failure != null -> "服务端搜索失败，显示已有结果 · $failure"
        busy -> "正在搜索房间历史…"
        matches.isEmpty() -> "未找到匹配消息"
        else -> "已找到 ${matches.size} 条消息"
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(summary, Modifier.weight(1f).padding(vertical = 6.dp), style = MaterialTheme.typography.bodySmall)
        if (!busy && !unsupported && (failure != null || cursor != null)) {
            Action(if (failure != null) "重试" else "更多结果") { request++ }
        }
    }
    LazyColumn(Modifier.heightIn(max = 180.dp)) {
        items(matches, key = { it.id }) { hit ->
            val start = (hit.body.indexOf(term, ignoreCase = true) - 12).coerceAtLeast(0)
            val excerpt = (if (start > 0) "…" else "") + hit.body.drop(start).take(90).replace('\n', ' ')
            val date = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(hit.timestamp))
            SummaryRow(excerpt, "${room.members[hit.sender] ?: hit.sender} · $date", account = state.avatarKey(hit.sender, room)) { locate(hit.id) }
        }
    }
}

private val markdownToken = Regex("[`*#\\[]|(^|\\s)_\\S+_")

@Composable internal fun QueuedMessages(queue: List<QueuedMessage>, members: Map<String, String>, expandRequest: Int = 0,
    canSend: (QueuedMessage) -> Boolean, sending: Boolean, dispatch: (QueuedMessage) -> Unit, remove: (QueuedMessage) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(expandRequest) { if (expandRequest > 0) expanded = true }
    TextButton(onClick = { expanded = !expanded }) { Text("排队的消息 · ${queue.size} 条") }
    if (!expanded) return
    LazyColumn(Modifier.heightIn(max = 180.dp)) {
        itemsIndexed(queue, key = { _, entry -> entry.transaction }) { index, entry ->
            val agent = entry.execution.agentId
            val name = members[agent]?.takeIf { title -> members.values.count { it == title } == 1 } ?: agent
            val relation = entry.extra.obj("m.relates_to")
            val thread = relation?.text("event_id")
            val quote = relation?.obj("m.in_reply_to")?.text("event_id")
            val enabled = canSend(entry)
            val label = listOfNotNull("${index + 1}", "@${name.removePrefix("@")}", if (thread != null) "话题" else null,
                if (quote != null && quote != thread) "引用" else null, if (entry.failed) "发送失败" else null,
                if (entry.manualOnly && !entry.failed) "执行已中断，请手动发送或移除" else null,
                if (!enabled) "待确认目标" else null).joinToString(" · ")
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(label, style = MaterialTheme.typography.bodySmall,
                        color = if (entry.failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                    val refs = entry.extra.fileReferences()
                    Text(listOfNotNull(entry.attachment?.name, entry.text.withoutReferenceSuffix(refs)).joinToString(" "))
                    refs.forEach { Text("引用 · ${it.name}", style = MaterialTheme.typography.bodySmall) }
                }
                Action(if (entry.failed) "重试" else "立即发送", enabled && !sending) { dispatch(entry) }
                Action("移除", !sending) { remove(entry) }
            }
        }
    }
}

@Composable internal fun MessageText(body: String, mine: Boolean, agent: Boolean = false, manager: Boolean = false, historical: Boolean = false, openMenu: () -> Unit) {
    val team = if (mine && manager) remember(body) { SquadCatalog.deploymentTeam(body) } else null
    if (team != null) {
        var details by rememberSaveable { mutableStateOf(false) }
        Row(Modifier.background(MaterialTheme.colorScheme.primaryContainer, RoundedCornerShape(11.dp))
            .combinedClickable(onLongClick = openMenu, onClick = { details = true })
            .padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("部署小队 · $team", style = chatBody)
            Icon(Icons.Outlined.ChevronRight, "查看部署指令", Modifier.size(18.dp))
        }
        if (details) AlertDialog(onDismissRequest = { details = false }, title = { Text("部署指令") },
            text = { SelectionContainer {
                Text(body.lines().joinToString("\n") { it.trimStart() }, Modifier.verticalScroll(rememberScrollState()))
            } },
            confirmButton = { TextButton(onClick = { details = false }) { Text("关闭") } })
        return
    }
    val dark = MaterialTheme.colorScheme.surface.luminance() < 0.5f
    val bg = when {
        mine -> if (dark) Color(0xff163829) else Color(0xffedf8f1)
        agent -> if (dark) Color(0xff242628) else Color(0xfff6f7f8)
        else -> if (dark) Color(0xff1b1d22) else Color(0xfff1f2f4)
    }
    val density = LocalDensity.current
    val limit = with(density) { 138.sp.toDp() }
    val collapse = historical && LocalContext.current.getSystemService(android.view.accessibility.AccessibilityManager::class.java)?.isTouchExplorationEnabled != true
    var expanded by rememberSaveable(body) { mutableStateOf(false) }
    var overflow by remember(body, limit) { mutableStateOf(false) }
    Column(Modifier.widthIn(max = if (mine) 310.dp else 736.dp).background(bg, RoundedCornerShape(15.dp))
        .combinedClickable(onClickLabel = "打开消息菜单", onLongClick = openMenu, onClick = openMenu)
        .padding(horizontal = 12.dp, vertical = 9.dp)) {
        Box(if (collapse && !expanded) Modifier.heightIn(max = limit).clipToBounds() else Modifier) {
            Box(Modifier.wrapContentHeight(Alignment.Top, unbounded = true).onSizeChanged {
                overflow = it.height > with(density) { limit.roundToPx() } + 1
            }) {
                if (body.contains(markdownToken) || hasTable(body) || LocalMessageMentions.current?.hasMention(body) == true)
                    MarkdownText(body, onMessage = openMenu)
                else if (agent && !mine && "\n\n" in body) {
                    val paragraphs = remember(body) { body.split(Regex("\\n{2,}")) }
                    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(9.dp)) {
                        paragraphs.forEach { Text(it, style = chatBody) }
                    }
                } else Text(body, style = chatBody)
            }
            if (collapse && overflow && !expanded) Box(Modifier.align(Alignment.BottomCenter)
                .matchParentSize().background(Brush.verticalGradient(0.85f to Color.Transparent, 1f to bg)))
        }
        if (collapse && overflow) Text(if (expanded) "收起" else "展开全文",
            Modifier.clickable { expanded = !expanded }.padding(vertical = 6.dp),
            color = if (dark) Color(0xffaaeaca) else Color(0xff18603e), style = MaterialTheme.typography.labelMedium)
    }
}

// Keep the interactive process row when a streamed answer replaces its preview.
internal val ChatMessage.timelineKey: String
    get() = (runProcess ?: this).let { it.previewId ?: it.id }

private fun ChatMessage.processOnly(agents: Set<String>) = sender in agents && !stopped && quoteId(true) == null &&
    blocks.isNotEmpty() && blocks.all { it.text("type") == "thinking" || it.text("type") == "tool_call" }

internal fun List<ChatMessage>.inlineReplyAt(index: Int, agents: Set<String>): String? {
    val message = this[index]
    val target = message.replyId ?: return null
    for (i in index - 1 downTo 0) {
        val prior = this[i]
        if (prior.containsEvent(target)) return target
        if (message.sender !in agents || prior.sender != message.sender || prior.threadId != message.threadId) break
        if (prior.replyId == target) return target
        if (!prior.processOnly(agents)) break
    }
    return null
}

@Composable private fun MessageBubble(message: ChatMessage, historical: Boolean, time: String, elapsed: Long?, state: AppState, model: AppViewModel, thumbnails: ChatThumbnails, previous: ChatMessage?, inlineReply: String?, compactApproval: Boolean, waitingForDecision: Boolean, runLabel: String?, focusedCall: String?, focusedActivity: String?, stop: (() -> Unit)?, locate: (String) -> Unit, assistantPeer: String?, groupReadStatus: Boolean, managerInput: ManagerInputContext?, secureMarker: SecureInputMarker?, fillReminder: ((String) -> Unit)?, preview: (FileReference) -> Unit, review: (String) -> Unit, action: (String) -> Unit) {
    val reminder = message.isReminderFor(state.session?.userId.orEmpty()) &&
        message.content.text("msgtype") == "m.text" &&
        !message.content.obj("org.agentteams.assistant_reminder")?.text("requestId").isNullOrBlank()
    val mine = message.sender == state.session?.userId
    val room = state.matrix.rooms[state.selectedRoom?.id]?.displayingTeami(state.managers.firstOrNull()?.matrixUserID)
    val name = if (mine) "你" else room?.members?.get(message.sender)?.removePrefix("@")?.substringBefore(':') ?: message.sender
    var menu by remember { mutableStateOf(false) }
    val clipboard = LocalClipboardManager.current
    val tracked = mine && room?.events?.get(message.id)?.content?.obj(READ_AUDIENCE) != null
    val readers = if (!tracked) emptyList() else
        remember(room.events, room.receipts, room.threadReceipts, state.agentIds, state.humanIds, message.revisionId, groupReadStatus) {
            room.readMembers(message, state.agentIds, state.humanIds, includeUnconfirmed = groupReadStatus)
        }
    val read = mine && !tracked && remember(room?.events, room?.receipts, room?.threadReceipts, room?.members, state.agentIds, message.revisionId) {
        room?.readBy(message, state.agentIds) == true
    }
    var showReaders by remember(message.revisionId) { mutableStateOf(false) }
    if (showReaders && room != null) {
        ReadingDetails(readers, state, { model.loadReceipts(room.id, message.revisionId) }) { showReaders = false }
    }
    val steer = mine && room?.events?.get(message.id)?.groupSteer == true
    val accepted = steer && remember(room?.events, state.agentIds, message.id) {
        (message.content["targets"] as? JsonArray)?.size == 1 &&
            room?.groupAck(message.id, state.agentIds)?.content?.text("status") == "accepted"
    }
    val rejected = remember(room?.events, room?.members, state.agentIds, steer, message.id) {
        if (steer && !accepted)
            room.rejectedSupplement(message.id, message.sender, state.agentIds)
        else null
    }
    val direct = !mine && state.selectedRoom?.target == message.sender
    val process = compactApproval || message.processOnly(state.agentIds)
    val answerText = message.questionAnswerTo(previous, state.agentIds)
    val quote = message.quoteId(message.sender in state.agentIds)
    val directReply = inlineReply.takeIf { answerText != null || compactApproval }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!direct && process && previous?.sender == message.sender) Spacer(Modifier.width(28.dp))
        else if (!mine && !direct) Box(if (process) Modifier.padding(top = 10.dp).semantics { contentDescription = "$name · $time" } else Modifier) {
            Avatar(name, true, state.avatarKey(message.sender, room))
        }
        Column(Modifier.weight(1f), horizontalAlignment = if (mine) Alignment.End else Alignment.Start, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (!process && !mine && !direct) Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.labelMedium.copy(fontSize = 15.sp, lineHeight = 21.sp))
            rejected?.let { result ->
                val reason = when {
                    result.replyId != null -> "收到拒绝回执，Agent 也已回复，请先核对"
                    result.reason in setOf("run_ended", "run_ending") -> "补充被拒绝，该轮已结束"
                    else -> "运行时拒绝了补充"
                }
                Text(reason, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                Row {
                    result.replyId?.let { id -> Action("查看回复") { locate(id) } }
                    if (result.target != null && room != null && state.writable(room.id)) {
                        Action("取回草稿", !state.sending) { action("取回草稿") }
                    }
                }
            }
            if (directReply == null) quote?.let { id ->
                val original = room?.messages?.find { it.containsEvent(id) }
                val excerpt = original?.let {
                    it.hidingAssistantAddress(it.quotedBody, it.redundantAssistantRecipient(state.session?.userId, assistantPeer))
                }
                Text("↳ " + (excerpt ?: "原消息已撤回或尚未加载"),
                    Modifier.clickable { locate(id) }, maxLines = if (mine) 2 else 1, overflow = TextOverflow.Ellipsis,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            }
            val request = if (room != null && state.assistants.any { it.matrixUserID == message.sender })
                Approval.parse(message, room.id) else null
            val recipient = message.redundantAssistantRecipient(state.session?.userId, assistantPeer)
            val caption = message.displayBody.takeUnless {
                message.attachment != null && it == (message.content.text("filename") ?: message.body)
            }.orEmpty()
            val raw = caption.ifBlank { if (message.fileRefs.isEmpty()) "" else "引用 ${message.fileRefs.size} 个工作空间文件" }
            val text = message.hidingAssistantAddress(raw, recipient)
            val healthTitle = if (message.sender in state.agentIds) message.modelHealthTitle else null
            val link = remember(text) { taskLink(text) }
            val linkedTask = if (room != null) link?.resolve(room.id, state.tasks) else null
            var member by remember(message.id) { mutableStateOf<String?>(null) }
            val people = room?.members.orEmpty()
            val mentions = remember(people, message.content) { MessageMentions(people, message) { member = it } }
            member?.let { id ->
                val label = people[id] ?: id.substringBefore(':').removePrefix("@")
                AlertDialog(onDismissRequest = { member = null }, title = { Text(label) },
                    text = { SelectionContainer { Text(id) } }, icon = { Avatar(label, account = state.avatarKey(id)) },
                    confirmButton = { TextButton(onClick = { member = null }) { Text("关闭") } })
            }
            CompositionLocalProvider(LocalMessageMentions provides mentions) { Box {
                if (managerInput != null && secureMarker != null) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (secureMarker.message.isNotBlank()) MessageText(secureMarker.message,false,direct) { menu = true }
                    key(managerInput,secureMarker.id) { ManagerSecureInputCard(managerInput,secureMarker,model) }
                }
                else if (message.blocks.isNotEmpty() || message.runProcess != null) RunContent(message, state, model, link, linkedTask != null, runLabel, focusedCall, review, focusedActivity, stop, recipient, historical) { menu = true }
                else if (reminder && request == null) {
                    ReminderCard(message, time, fillReminder) { menu = true }
                }
                else if (healthTitle != null) {
                    var expanded by remember(message.id) { mutableStateOf(false) }
                    Text(if (expanded) "▾ $healthTitle" else "▸ $healthTitle",
                        modifier = Modifier.clickable { expanded = !expanded }.padding(vertical = 6.dp),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (expanded) MessageText(raw, mine, direct) { menu = true }
                }
                else if (request?.prompt == null && text.isNotBlank()) MessageText(
                    answerText?.let { message.hidingAssistantAddress(it, recipient) } ?: text, mine, direct || message.sender in state.agentIds, managerInput != null, historical
                ) { menu = true }
                if (menu) DropdownMenu(expanded = true, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text("复制") }, onClick = { clipboard.setText(AnnotatedString(raw)); menu = false })
                    if (message.videoAttachment && room != null && message.sender in state.agentIds) {
                        message.artifactOwner(room.id, state.tasks)?.let { task ->
                            DropdownMenuItem(text = { Text("查看所属任务") }, onClick = {
                                menu = false; model.openRoomTask(task.id)
                            })
                        }
                    }
                    if (tracked) DropdownMenuItem(text = { Text("阅读状态") }, onClick = { menu = false; showReaders = true })
                    val actions = mutableListOf("话题")
                    if (room != null && state.writable(room.id)) {
                        actions.add("引用")
                        if (mine && !message.hasFile && room.events[message.id]?.groupSteer != true) actions.add("编辑")
                    }
                    if (mine && room != null && state.writable(room.id, "m.room.redaction")) actions.add("撤回")
                    actions.forEach { label -> DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; action(label) }) }
                }
            } }
            val meta = message.content.obj("org.agentteams.coordination")?.obj("channel_meta")?.obj("teamharness_coordination")
            val taskId = meta?.text("task_id") ?: meta?.text("main_task_id")
            val task = linkedTask ?: if (taskId == null) null else state.tasks.singleOrNull { it.taskId == taskId && room != null && room.id in listOf(it.sourceRoomId, it.executionRoomId) }
            if (task != null) {
                val children = remember(task, state.tasks) { task.subtasks(state.tasks) }
                OutlinedCard(onClick = { model.openRoomTask(task.id) }) {
                    Column(Modifier.fillMaxWidth().padding(9.dp)) {
                        Text(task.title, style = MaterialTheme.typography.labelMedium)
                        Text("${task.assignee.substringBefore(':').removePrefix("@")} · ${task.stage.label}")
                        Text("来自 $name · 查看任务", style = MaterialTheme.typography.bodySmall)
                        task.currentStep(children)?.let { step ->
                            Text("${step.stage.label} · ${step.title}", maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                        StepProgress(children, state.taskIndexComplete)
                    }
                }
            }
            if (message.fileRefs.isNotEmpty()) {
                val owner = room?.let { state.referenceTeam(it.id) }
                ReferenceList(message.fileRefs, owner, state, model, thumbnails, preview)
            }
            if (message.imageAlbum.isNotEmpty()) ChatGallery(message.imageAlbum, state, model, thumbnails, showCaption = true)
            else if (message.hasFile) ChatAttachment(message, state, model, thumbnails)
            val images = message.relatedFiles.filter {
                it.content.text("msgtype") == "m.image" && it.attachment != null && it.flaggedArtifact == null
            }
            val documents = message.relatedFiles.filter { it !in images && !it.videoAttachment && it.flaggedArtifact == null }
            var allFiles by rememberSaveable(message.id) { mutableStateOf(false) }
            val hiddenFiles = if (allFiles) emptyList() else documents.drop(3)
            for (delivery in message.relatedFiles) if (delivery !in hiddenFiles) key(delivery.id) {
                when {
                    images.size < 2 || delivery !in images -> ChatAttachment(delivery, state, model, thumbnails)
                    delivery == images.first() -> ChatGallery(images, state, model, thumbnails)
                }
            }
            if (documents.size > 3) Action(if (allFiles) "收起文件" else "展开其余 ${documents.size-3} 个文件") { allFiles = !allFiles }
            if (request != null && room != null) {
                val status = requestStatus(request.receipt(room.messages), request.expiresAt,
                    request.id in state.submitted || request.sentBy(state.session?.userId.orEmpty(), room.messages),
                    state.writable(room.id))
                ApprovalCard(request, state.sending, status, message.decisionActivity, focusedActivity) { approve, txn -> model.answer(request, approve, txn) }
            }
            if (!process && !reminder) Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                val muted = MaterialTheme.colorScheme.onSurfaceVariant
                val style = MaterialTheme.typography.bodyMedium
                if (mine && groupReadStatus) {
                    Text(time, color = muted, style = style)
                    Text(when {
                        accepted -> "已加入当前执行"
                        steer && rejected == null -> "补充待确认"
                        else -> readers.readSummary(group = true)
                    },
                        if (readers.isNotEmpty()) Modifier.clickable(role = Role.Button, onClickLabel = "查看已读和未读成员") {
                            showReaders = true
                        } else Modifier,
                        color = muted, style = style)
                } else {
                    val status = when {
                        message.stopped -> "已停止"
                        message.streaming && !waitingForDecision -> "正在输出…"
                        accepted -> "$time 已加入当前执行" + if (read) " · 已读" else ""
                        elapsed == 0L -> "$time · 用时不到 1 秒"
                        elapsed != null -> "$time · 用时 " + if (elapsed < 60) "$elapsed 秒" else "${elapsed / 60} 分 ${elapsed % 60} 秒"
                        readers.isNotEmpty() -> "$time ${readers.readSummary()}"
                        read -> "$time 已读"
                        mine -> "$time 已发送"
                        else -> time
                    }
                    Text(status, if (tracked) Modifier.clickable(onClickLabel = "查看阅读状态") { showReaders = true } else Modifier,
                        color = muted, style = style)
                }
                if (!direct && directReply != null) Text("↳ 原消息", Modifier.clickable(onClickLabel = "定位原消息") { locate(directReply) },
                    color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            }
        }
        if (mine) Avatar("我", true, state.avatarKey(message.sender, room))
    }
}

internal fun List<ReadMember>.readSummary(group: Boolean = false): String {
    if (isEmpty()) return "已发送"
    val read = count { it.read }
    if (group) return "已读 $read"
    return if (size == 1) { if (read == 1) "已读" else "未读" }
    else "已读 $read · 未读 ${size - read}"
}

@Composable internal fun ReadingDetails(readers: List<ReadMember>, state: AppState, refresh: suspend () -> Unit, close: () -> Unit) {
    var retry by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(retry) {
        failed = false
        loading = true
        try { refresh() }
        catch (e: Exception) { if (e is CancellationException) throw e; failed = true }
        finally { loading = false }
    }
    AlertDialog(onDismissRequest = close, title = { Text("阅读状态", style = MaterialTheme.typography.titleMedium) },
        text = {
            Column {
                if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
                if (failed) ErrorBanner("未能刷新阅读状态")
                if (readers.isEmpty() && !loading && !failed) Text("暂无可用的阅读回执")
                LazyColumn(Modifier.heightIn(max = 320.dp)) {
                    items(readers.sortedByDescending(ReadMember::read), key = { it.id }) { member ->
                        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Avatar(member.name, true, state.avatarKey(member.id))
                            Column(Modifier.weight(1f)) {
                                Text(member.name, style = MaterialTheme.typography.bodyMedium)
                                Text(member.id, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Text(if (member.read) "已读" else "未读", style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
        }, dismissButton = { if (failed) Action("重试") { retry++ } },
        confirmButton = { Action("完成") { close() } })
}

internal class ChatThumbnails {
    private val locks = Array(16) { Mutex() }
    private val cache = object : LruCache<String, Bitmap>(8 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.allocationByteCount
    }

    @Composable fun image(url: String, load: suspend () -> Bitmap): Bitmap? = key(this, url) {
        val cached = remember { cache[url] }
        val thumb by produceState(cached) {
            if (value == null) value = try {
                locks[url.hashCode() and 15].withLock {
                    cache[url] ?: load().also { cache.put(url, it) }
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                null
            }
        }
        thumb
    }
}

@Composable private fun ChatGallery(images: List<ChatMessage>, state: AppState, model: AppViewModel, thumbnails: ChatThumbnails, showCaption: Boolean = false) {
    var selected by rememberSaveable { mutableStateOf(images.first().id) }
    val current = images.find { it.id == selected } ?: images.first()
    var viewing by rememberSaveable { mutableStateOf(false) }
    Box {
        key(current.id) {
            ChatAttachment(current, state, model, thumbnails, viewing, { viewing = it }) { delta ->
                images.getOrNull(images.indexOf(current) + delta)?.let { selected = it.id }
            }
        }
        Text("${images.indexOf(current)+1} / ${images.size}", Modifier.padding(8.dp)
            .background(Color.Black.copy(alpha=.6f), RoundedCornerShape(12.dp)).padding(horizontal=8.dp,vertical=3.dp),
            style=MaterialTheme.typography.labelSmall,color=Color.White)
    }
    if (showCaption && current.body.isNotBlank()) Text(current.body, style = MaterialTheme.typography.bodySmall)
    LazyRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        itemsIndexed(images, key = { _, image -> image.id }) { index, image ->
            val url = requireNotNull(image.attachment)
            val thumb = thumbnails.image(url) {
                withContext(Dispatchers.IO) { decodeImage(model.attachment(url, thumbnail = true).bytes, 600) }
            }
            val chosen = image.id == current.id
            Box(Modifier.size(48.dp).selectable(chosen, role = Role.RadioButton) { selected = image.id }
                .semantics { contentDescription = "第 ${index + 1} 张图片" }
                .then(if (chosen) Modifier.border(2.dp, MaterialTheme.colorScheme.tertiary, RoundedCornerShape(6.dp)) else Modifier)
                .padding(4.dp), contentAlignment = Alignment.Center) {
                if (thumb != null) Image(thumb.asImageBitmap(), null, Modifier.fillMaxSize())
                else Text((index + 1).toString())
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun ChatAttachment(message: ChatMessage, state: AppState, model: AppViewModel, thumbnails: ChatThumbnails,
    viewing: Boolean = false, view: ((Boolean) -> Unit)? = null, switchImage: ((Int) -> Unit)? = null) {
    val owner = state.selectedRoom?.let { message.artifactOwner(it.id, state.tasks) }
    val warning = message.flaggedArtifact
    if (warning != null) {
        val trusted = owner?.takeIf { message.sender in state.agentIds }
        key(state.session, trusted?.id, warning) {
            val processing = remember { mutableStateOf(false) }
            Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                Text(warning.name, style = MaterialTheme.typography.labelMedium)
                if (trusted == null) Text("无法核对所属任务，请前往产物列表确认。", style = MaterialTheme.typography.bodySmall)
                else {
                    if (!warning.sensitive && isAudioFile(warning.name) && (warning.size ?: 0L) in 0L..(64L shl 20)) {
                        ChatAudio({ model.taskCover(trusted, warning) }) { model.openRoomTask(trusted.id) }
                    }
                    if (warning.sensitive) Text("可能含有敏感信息，请确认后下载。", style = MaterialTheme.typography.bodySmall)
                    Text(trusted.title, maxLines = 2, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Action("查看所属任务", !processing.value) { model.openRoomTask(trusted.id) }
                        Column(Modifier.weight(1f)) {
                            SaveDocument(safeFilename(warning.name), "application/octet-stream", if (warning.sensitive) "确认下载" else "下载", processing) { output ->
                                model.downloadArtifact(message, trusted, output)
                            }
                        }
                    }
                }
            }
        }
        return
    }
    val url = message.attachment ?: return
    var file by remember(message.id, url) { mutableStateOf<PreviewRequest?>(null) }
    var originalOpen by rememberSaveable(message.id, url) { mutableStateOf(false) }
    var saved by remember(message.id, message.attachment) { mutableStateOf<List<String>?>(null) }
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
    val filename = message.content.text("filename") ?: message.body
    val info = message.content.obj("info")
    val size = (info?.get("size") as? JsonPrimitive)?.longOrNull
    val image = message.content.text("msgtype") == "m.image"
    val artifact = message.content.obj("org.agentteams.task_artifact")
    val teams = state.teams.filter { team -> team.isAdmin(state.profile, state.session?.userId) ||
        team.humanMembers.any { it.name == state.profile?.name } }
    val savedTeams = remember(message.id, url) { mutableStateMapOf<String, List<String>>() }
    val personalLabel = if (saved == null) "保存到我的文件" else "已保存 · 打开个人文件"
    val original = remember(message.id, url, filename, size) { PreviewRequest(filename, origin = "会话附件") { model.attachment(url, expectedSize = size) } }
    fun open() { error = null; if (view == null) originalOpen = true else view(true) }
    fun personal(payload: FilePayload? = null) = attachmentAction {
        val path = saved
        if (path == null) saved = model.saveAttachment(message, original = payload)
        else file = PreviewRequest(path.last()) { model.workspaceFile(path) }
    }
    var pendingTeam by remember(message.id, url, state.session?.id) { mutableStateOf<Pair<Team, FilePayload?>?>(null) }
    fun saveOrOpen(team: Team, payload: FilePayload?) = attachmentAction {
        val path = savedTeams[team.name]
        if (path == null) savedTeams[team.name] = model.saveAttachment(message, team.name, payload)
        else file = PreviewRequest(path.last()) { model.workspaceFile(path, team.name) }
    }
    fun teamFile(team: Team, payload: FilePayload?) {
        if (team.name in savedTeams) saveOrOpen(team, payload)
        else pendingTeam = team to payload
    }
    pendingTeam?.let { (team, payload) ->
        AlertDialog(onDismissRequest = { pendingTeam = null },
            title = { Text("保存到“${team.title}”？") },
            text = { Text("保存后团队成员可查看“$filename”。") },
            dismissButton = { TextButton({ pendingTeam = null }) { Text("取消") } },
            confirmButton = {
                TextButton({
                    pendingTeam = null
                    if (team in teams) saveOrOpen(team, payload)
                    else error = "当前团队不可写，请重新选择保存位置。"
                }) { Text("保存到团队") }
            })
    }
    @Composable fun FileMenu(payload: FilePayload?, enabled: Boolean, includeArtifact: Boolean = false, overlay: Boolean = false) {
        var menu by remember { mutableStateOf(false) }
        Box {
            IconButton(enabled = enabled, onClick = { menu = true }) {
                Icon(Icons.Outlined.MoreVert, if (includeArtifact) "$filename 文件操作" else "保存到团队文件区",
                    modifier = if (overlay) Modifier.background(Color.Black.copy(alpha = 0.65f), CircleShape).padding(3.dp) else Modifier,
                    tint = if (overlay) Color.White else LocalContentColor.current)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (overlay) DropdownMenuItem(text = { Text("文件详情") }, onClick = { menu = false; open() })
                if (includeArtifact) {
                    owner?.let { DropdownMenuItem(text = { Text("查看所属任务") }, onClick = { menu = false; model.openRoomTask(it.id) }) }
                    DropdownMenuItem(text = { Text(personalLabel) }, onClick = { menu = false; personal() })
                }
                teams.forEach { team ->
                    DropdownMenuItem(text = { Text(if (team.name in savedTeams) "打开 ${team.title} 文件" else "保存到 ${team.title}") },
                        onClick = { menu = false; teamFile(team, payload) })
                }
            }
        }
    }
    if (isAudioFile(filename) || info?.text("mimetype")?.startsWith("audio/") == true || message.content.text("msgtype") == "m.audio") {
        key(message.id, url, state.session?.id) {
            ChatAudio({ model.attachment(url, expectedSize = size).bytes }, ::open)
        }
    }
    if (message.videoAttachment) {
        key(url) {
            val context = LocalContext.current
            ChatVideoAttachment(filename, size, actions = {
                val exporting = remember { mutableStateOf(false) }
                SaveDocument(safeFilename(filename), info?.text("mimetype") ?: "video/mp4", "下载",
                    exporting, button = { _, enabled, launch ->
                        VideoFileMenu(filename, !working && enabled, download = launch,
                            personalLabel = if (saved == null) "个人文件" else "打开个人文件",
                            savePersonal = { personal() },
                            teams = teams.map { team ->
                                val label = if (team.name in savedTeams) "打开 ${team.title}" else team.title
                                label to { teamFile(team, null) }
                            },
                            share = { attachmentAction { openAttachment(context, filename, model.attachment(url, expectedSize = size), share = true) } })
                    }) { output -> output.write(model.attachment(url, expectedSize = size).bytes) }
            }) { model.attachment(url, expectedSize = size) }
        }
    } else if (artifact != null && !image) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                ArtifactRow(TaskFile(artifact.text("name") ?: filename, size = size), owner?.title ?: "任务暂不可访问", working) {
                    if (!working) open()
                }
            }
            FileMenu(null, !working, includeArtifact = true)
        }
    } else {
        val thumb = if (image && (size == null || size <= 4 * 1024 * 1024)) {
            thumbnails.image(url) {
                withContext(Dispatchers.IO) { decodeImage(model.attachment(url, thumbnail = true).bytes, 600) }
            }
        } else null
        if (thumb != null) {
            Box {
                Image(thumb.asImageBitmap(), "查看原图 $filename", Modifier.widthIn(max = 320.dp).fillMaxWidth().aspectRatio(16f / 9)
                    .clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.surfaceVariant)
                    .clickable(enabled = !working) { open() })
                Box(Modifier.align(Alignment.TopEnd)) { FileMenu(null, !working, includeArtifact = true, overlay = true) }
            }
        } else if (!image) {
            val ext = filename.substringAfterLast('.', "").uppercase()
            val formattedSize = size?.let { android.text.format.Formatter.formatShortFileSize(LocalContext.current, it) }
            Row(Modifier.clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.surfaceVariant),
                verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f).heightIn(min = 56.dp).clickable(enabled = !working) { open() }.padding(horizontal = 9.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                    val colors = MaterialTheme.colorScheme
                    FileThumbnail(filename, size, thumbnails, url) { model.attachment(url, expectedSize = size).bytes }
                    Column {
                        Text(filename, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, style = MaterialTheme.typography.labelLarge)
                        Text(listOfNotNull(ext.takeIf { it.isNotEmpty() }, formattedSize).joinToString(" · "),
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    }
                }
                FileMenu(null, !working, includeArtifact = true)
            }
        } else {
            val details = listOfNotNull(filename.takeIf { it != message.body || message.attachmentTarget != null },
                info?.text("mimetype"), size?.let { "$it B" })
            if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodySmall)
            FlowRow {
                Action(if (image) "查看图片" else "查看文件", !working) { open() }
                TextButton(enabled = !working, onClick = { personal() }) { Text(personalLabel) }
                if (teams.isNotEmpty()) FileMenu(null, !working)
            }
        }
    }
    if (working) LinearProgressIndicator()
    error?.let { ErrorBanner(it) }
    (file ?: original.takeIf { viewing || originalOpen })?.let { request ->
        FilePreviewDialog(request, switchImage = switchImage.takeIf { !working && viewing }, actions = if (request !== original) null else { payload, busy ->
            Column {
                if (working) LinearProgressIndicator()
                error?.let { ErrorBanner(it) }
                FlowRow {
                    Action(personalLabel, !working && !busy, primary = saved == null) { personal(payload) }
                    if (teams.isNotEmpty()) FileMenu(payload, !working && !busy)
                }
            }
        }) {
            if (file != null) file = null
            else { originalOpen = false; view?.invoke(false) }
        }
    }
}

@Composable internal fun requestStatus(receipt: String?, expiresAt: Long?, sent: Boolean, writable: Boolean): String? {
    var expired by remember(expiresAt) { mutableStateOf(expiresAt != null && expiresAt <= System.currentTimeMillis()) }
    if (receipt == null && !expired && expiresAt != null) LaunchedEffect(expiresAt) {
        kotlinx.coroutines.delay((expiresAt - System.currentTimeMillis()).coerceAtLeast(0))
        expired = true
    }
    return when {
        receipt == "answered" -> "已答复"
        receipt == "approved" -> "已允许"
        receipt == "rejected" -> "已拒绝"
        receipt == "cancelled" -> "已取消"
        receipt == "expired" || expired -> "已超时"
        sent -> "已提交，等待运行时确认"
        !writable -> "只读"
        else -> null
    }
}

@Composable private fun DecisionActivity(activity: List<ChatMessage>) {
    if (activity.isNotEmpty()) SelectionContainer {
        Column {
            activity.forEach { event ->
                val time = Instant.ofEpochMilli(event.timestamp).atZone(ZoneId.systemDefault()).format(messageClock)
                Text("$time · ${event.sender.substringBefore(':')}  ${event.body}", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable private fun DecisionHistory(summary: String, status: String, title: String = summary, focus: String? = null, content: @Composable () -> Unit) {
    var expanded by rememberSaveable(status) { mutableStateOf(false) }
    if (focus != null) LaunchedEffect(focus) { expanded = true }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column {
        Row(Modifier.fillMaxWidth().semantics { stateDescription = if (expanded) "已展开" else "已收起" }
            .clickable(role = Role.Button, onClickLabel = if (expanded) "收起记录" else "展开记录") { expanded = !expanded }
            .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(if (expanded) title else summary, Modifier.weight(1f), maxLines = if (expanded) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis, color = muted)
            Text(status, style = MaterialTheme.typography.bodySmall,
                color = if (status == "已拒绝") MaterialTheme.colorScheme.error else muted)
            Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null, Modifier.size(16.dp), tint = muted)
        }
        if (expanded) content()
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun QuestionCard(request: QuestionRequest, user: String, sending: Boolean, status: String?,
                                      submittedAnswer: String? = null,
                                      activity: List<ChatMessage> = emptyList(), focusedActivity: String? = null,
                                      showQuestion: Boolean = false,
                                      send: suspend (Map<String, Set<String>>, Map<String, String>, String) -> Boolean) = key(request) {
    val scope = rememberCoroutineScope()
    var transaction by rememberSaveable { mutableStateOf(UUID.randomUUID().toString()) }
    var failed by rememberSaveable { mutableStateOf(false) }
    var submitting by remember { mutableStateOf(false) }
    var selected by rememberSaveable { mutableStateOf(request.initialChoices()) }
    var custom by rememberSaveable { mutableStateOf<Map<String, String>>(emptyMap()) }
    var sent by rememberSaveable { mutableStateOf<String?>(null) }
    val answer = (submittedAnswer ?: sent)?.removePrefix("【干预答复】")?.trim()
    val settled = status == "已答复" || status == "已取消" || status == "已超时"
    val editable = status == null && answer == null && !sending && !submitting
    fun changed() {
        failed = false
        transaction = UUID.randomUUID().toString()
    }
    @Composable fun Body() {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (!settled) Text("提问 · ${request.sender}", style = MaterialTheme.typography.labelMedium)
            if (answer != null || status != null) {
                request.questions.forEach { question ->
                    Text(question.text, style = chatBody)
                    if (answer == null && question.options.isNotEmpty()) {
                        Text(question.options.joinToString(" · ") { it.label }, style = MaterialTheme.typography.bodySmall)
                    }
                }
                if (!answer.isNullOrBlank()) Text(answer, style = chatBody)
                DecisionActivity(activity)
                if (!settled) Text(status ?: "已提交，等待运行时确认", style = MaterialTheme.typography.labelSmall)
                return@Column
            }
            val response = request.response(selected, custom, user)
            if (failed) ErrorBanner("答复未送达，内容已保留")
            request.questions.forEachIndexed { index, question ->
                Text(if (question.multiSelect) "${question.text}（可多选）" else question.text, style = chatBody)
                val freeText = question.options.isEmpty() || question.id in custom
                if (freeText) OutlinedTextField(custom[question.id].orEmpty(), {
                    changed()
                    custom = custom + (question.id to it)
                    if (it.isNotBlank()) selected = selected - question.id
                }, enabled = editable, label = { Text(if (question.options.isEmpty()) "输入回答" else "自行回答") })
                FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    val choices = selected[question.id].orEmpty()
                    question.options.sortedByDescending { it.recommended }.forEach { option ->
                        QuestionChoice(option, option.id in choices, question.multiSelect, editable) {
                            changed()
                            custom = custom - question.id
                            selected = selected + (question.id to when {
                                option.id in choices -> choices - option.id
                                question.multiSelect -> choices + option.id
                                else -> setOf(option.id)
                            })
                        }
                    }
                    if (!freeText) Action("自填", editable) {
                        changed()
                        selected = selected - question.id
                        custom = custom + (question.id to "")
                    }
                    if (index == request.questions.lastIndex) {
                        Action(if (submitting) "正在提交…" else if (failed) "重试答复" else "提交答复",
                            editable && response != null, primary = true) {
                            submitting = true
                            scope.launch {
                                try {
                                    failed = !send(selected, custom, transaction)
                                    if (!failed) sent = response?.first
                                } finally { submitting = false }
                            }
                        }
                    }
                }
            }
        }
    }
    if (settled && status != null) {
        val summary = answer?.takeIf { !showQuestion && it.isNotBlank() } ?: request.questions.first().text
        DecisionHistory(summary, status, "提问 · ${request.sender}", focusedActivity) { Body() }
    } else OutlinedCard(Modifier.fillMaxWidth()) { Body() }
}

@Composable private fun QuestionChoice(option: QuestionOption, chosen: Boolean, multi: Boolean, enabled: Boolean, toggle: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(6.dp)
    val interaction = if (multi) Modifier.toggleable(chosen, enabled, Role.Checkbox) { toggle() }
        else Modifier.selectable(chosen, enabled, Role.RadioButton, toggle)
    Box(Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).then(interaction), contentAlignment = Alignment.Center) {
        Column(Modifier.heightIn(min = 28.dp).background(if (chosen) colors.secondaryContainer else colors.surface, shape)
            .border(1.dp, if (chosen) colors.onSurface else colors.outlineVariant, shape)
            .padding(horizontal = 8.dp, vertical = 4.dp), verticalArrangement = Arrangement.Center) {
            Text(option.label, style = MaterialTheme.typography.labelMedium)
            if (option.recommended) Text("推荐", style = MaterialTheme.typography.labelSmall, color = colors.tertiary)
            option.description?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun ApprovalCard(approval: Approval, sending: Boolean, status: String?,
                                     activity: List<ChatMessage> = emptyList(), focusedActivity: String? = null,
                                     send: suspend (Boolean, String) -> Boolean) {
    var failed by rememberSaveable(approval.id) { mutableStateOf(false) }
    var submitting by remember(approval.id) { mutableStateOf(false) }
    var choice by remember(approval, status) { mutableStateOf<Boolean?>(null) }
    val approveId = rememberSaveable(approval.id) { UUID.randomUUID().toString() }
    val rejectId = rememberSaveable(approval.id) { UUID.randomUUID().toString() }
    val scope = rememberCoroutineScope()
    val settled = status == "已允许" || status == "已拒绝" || status == "已取消" || status == "已超时"
    @Composable fun Body() {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            var details by rememberSaveable(approval.id) { mutableStateOf(false) }
            if (!settled) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("工具审批 · ${approval.tool}", Modifier.weight(1f), style = MaterialTheme.typography.labelMedium)
                if (submitting) Text("正在提交…")
                else if (status != null) Text(status, style = MaterialTheme.typography.labelSmall)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("${approval.sender} · ${approval.runtime}", Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                approval.severity?.let { level ->
                    Text(level, style = MaterialTheme.typography.labelSmall, color = when (level) {
                        "HIGH", "CRITICAL" -> MaterialTheme.colorScheme.error
                        "LOW" -> MaterialTheme.colorScheme.tertiary
                        else -> MaterialTheme.colorScheme.onSurface
                    })
                }
            }
            approval.riskDetails?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            approval.prompt?.let { Text(it, style = chatBody) }
            remember(approval.parameters) { approval.scopeLabel }?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            DecisionActivity(activity)
            if (failed && status == null) ErrorBanner("审批未送达，请重试")
            if (details) SelectionContainer {
                Text(approval.parameters, Modifier.fillMaxWidth().heightIn(max = 180.dp)
                    .verticalScroll(rememberScrollState()), style = MaterialTheme.typography.bodySmall)
            }
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
                maxItemsInEachRow = if (details) 1 else 2) {
                if (approval.parameters.isNotEmpty()) Action(if (details) "收起参数" else "查看工具参数") { details = !details }
                if (!submitting && status == null) {
                    Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End)) {
                        Action("拒绝", !sending) { choice = false }
                        Action("允许本次", !sending, primary = true) { choice = true }
                    }
                }
            }
        }
    }
    if (settled && status != null) key(approval.id) {
        val scopeLabel = remember(approval.parameters) { approval.scopeLabel?.substringAfterLast(" · ") }
        DecisionHistory("工具审批 · ${scopeLabel ?: approval.tool}", status, "工具审批 · ${approval.tool}", focusedActivity) { Body() }
    } else OutlinedCard(Modifier.fillMaxWidth()) { Body() }
    if (status == null) choice?.let { approve ->
        AlertDialog(onDismissRequest = { choice = null }, title = { Text(if (approve) "批准这次工具调用？" else "拒绝这次工具调用？") },
            text = { Text("${approval.sender} · ${approval.tool}\n仅处理请求 ${approval.requestId}，结果将发送到当前协作房间。") },
            confirmButton = { TextButton(enabled = !sending && !submitting, onClick = {
                choice = null
                submitting = true
                scope.launch {
                    try { failed = !send(approve, if (approve) approveId else rejectId) }
                    finally { submitting = false }
                }
            }) { Text(if (approve) "批准本次" else "拒绝本次") } },
            dismissButton = { TextButton(onClick = { choice = null }) { Text("取消") } })
    }
}

private val dividerCell = Regex(":?-+:?")

internal fun hasTable(body: String): Boolean {
    if ('|' !in body || '-' !in body) return false
    var table = false
    for (line in body.lineSequence()) {
        if ('|' !in line) continue
        // Markwon divides the available width equally. Preserve source for overly wide rows.
        if (line.count { it == '|' } > 8) return false
        if (!table && line.trim().trim('|').split('|').all { dividerCell.matches(it.trim()) }) table = true
    }
    return table
}

internal fun markdownRenderer(context: android.content.Context, tables: Boolean, preview: ((ChatWebLink) -> Unit)? = null): Markwon =
    Markwon.builder(context).usePlugin(object : io.noties.markwon.AbstractMarkwonPlugin() {
        override fun configureConfiguration(builder: io.noties.markwon.MarkwonConfiguration.Builder) {
            if (preview != null) builder.linkResolver { view, value ->
                val link = ChatWebLink.parse(value)
                if (link != null) preview(link)
                else if (value.startsWith("https://matrix.to/") || value.startsWith("mailto:")) {
                    io.noties.markwon.LinkResolverDef().resolve(view, value)
                }
            }
        }
        override fun configureTheme(builder: io.noties.markwon.core.MarkwonTheme.Builder) {
            builder.headingTextSizeMultipliers(floatArrayOf(1.2f, 1.15f, 1.1f, 1f, 1f, 1f))
        }
    }).apply {
        if (tables) usePlugin(io.noties.markwon.ext.tables.TablePlugin.create(context))
    }.build()

@Composable fun MarkdownText(body: String, modifier: Modifier = Modifier, onMessage: (() -> Unit)? = null) {
    val context = LocalContext.current
    val tables = remember(body) { hasTable(body) }
    var webLink by remember { mutableStateOf<ChatWebLink?>(null) }
    val chat = onMessage != null
    val markwon = remember(context, tables, chat) {
        if (chat) markdownRenderer(context, tables) { webLink = it } else markdownRenderer(context, tables)
    }
    webLink?.let { ChatWebPreview(it) { webLink = null } }
    val color = MaterialTheme.colorScheme.onSurface.toArgb()
    val linkColor = MaterialTheme.colorScheme.tertiary.toArgb()
    val mentions = LocalMessageMentions.current
    val blue = (if (isSystemInDarkTheme()) androidx.compose.ui.graphics.Color(0xff79b5ff)
        else androidx.compose.ui.graphics.Color(0xff175ccd)).toArgb()
    val rendered = remember(body, markwon, mentions, blue) {
        if (mentions?.hasMention(body) == true) mentions.render(markwon.toMarkdown(body), blue) else null
    }
    // TableRowSpan draws over non-breaking spaces, so expose the original cells to screen readers.
    val layout = if (tables) modifier.fillMaxWidth().semantics { contentDescription = body } else modifier
    AndroidView(modifier = layout, factory = { TextView(it).apply {
        textSize = if (onMessage == null) 12f else chatBody.fontSize.value
        includeFontPadding = false
        if (onMessage != null) androidx.core.widget.TextViewCompat.setLineHeight(this,
            android.util.TypedValue.applyDimension(android.util.TypedValue.COMPLEX_UNIT_SP,
                chatBody.lineHeight.value, resources.displayMetrics).toInt())
    } }, update = { view ->
        view.setTextColor(color)
        view.setLinkTextColor(linkColor)
        val identity = rendered ?: body
        if (view.tag != identity) {
            if (!chat || tables || !body.contains("\n")) {
                if (rendered == null) markwon.setMarkdown(view, body) else markwon.setParsedMarkdown(view, rendered)
            } else {
                // Keep Markdown paragraph boundaries, but shrink their empty line.
                val parsed = android.text.SpannableString(rendered ?: markwon.toMarkdown(body))
                for (i in 1 until parsed.length) {
                    if (parsed[i] == '\n' && parsed[i - 1] == '\n' &&
                        parsed.getSpans(i, i + 1, io.noties.markwon.core.spans.CodeBlockSpan::class.java).isEmpty()) {
                        parsed.setSpan(android.text.style.RelativeSizeSpan(.32f), i, i + 1, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                }
                markwon.setParsedMarkdown(view, parsed)
            }
            view.tag = identity
        }
        if (onMessage != null) {
            view.setOnClickListener(if (rendered == null) View.OnClickListener { onMessage() } else null)
            view.setOnLongClickListener { onMessage(); true }
        }
    })
}

@Composable
private fun ReminderCard(message: ChatMessage, time: String, fill: ((String) -> Unit)?, menu: () -> Unit) {
    val card = message.content.obj("org.agentteams.assistant_reminder")?.obj("card")
        ?.takeIf { it["version"] == JsonPrimitive(1) }
    var expanded by rememberSaveable(message.id) { mutableStateOf(false) }
    val dark = isSystemInDarkTheme()
    val ink = if (dark) Color(0xff90c4ff) else Color(0xff285e9f)
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    Column(Modifier.widthIn(max = 520.dp).fillMaxWidth()
        .background(if (dark) Color(0xff17293d) else Color(0xffeff5fd), RoundedCornerShape(18.dp))
        .padding(start = 16.dp, end = 16.dp, top = 15.dp, bottom = 4.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Notifications, null, Modifier.size(17.dp), tint = ink)
            Spacer(Modifier.width(5.dp))
            Text("主动提醒", color = ink, style = MaterialTheme.typography.labelLarge)
            Spacer(Modifier.weight(1f))
            Text(time, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        card?.text("headline")?.let { Text(it, style = MaterialTheme.typography.titleMedium) }
        if (expanded) {
            SelectionContainer { Text(message.body) }
            card?.text("contextSummary")?.takeIf { it.isNotBlank() }?.let {
                Text("为什么提醒你", style = MaterialTheme.typography.labelLarge)
                Text(it, style = MaterialTheme.typography.bodyMedium)
            }
            val links = (card?.get("sources") as? JsonArray).orEmpty().take(5).mapNotNull {
                val source = it as? JsonObject ?: return@mapNotNull null
                val label = source.text("label") ?: return@mapNotNull null
                val url = source.text("url") ?: return@mapNotNull null
                val parsed = runCatching { java.net.URI(url) }.getOrNull() ?: return@mapNotNull null
                if (parsed.scheme == "https" && !parsed.host.isNullOrBlank() && parsed.userInfo == null) label to url else null
            }
            if (links.isNotEmpty()) Text("信息来源", style = MaterialTheme.typography.labelLarge)
            links.forEach { (name, url) ->
                Text("$name ↗", Modifier.clickable { runCatching { uri.openUri(url) } }, color = ink)
            }
        } else {
            Text(card?.text("preview") ?: message.body, Modifier.combinedClickable(onClick = { expanded = true }, onLongClick = menu),
                maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { expanded = !expanded }, contentPadding = PaddingValues(0.dp)) {
                Text(if (expanded) "收起详情 ⌃" else "查看详情 ﹀", color = ink)
            }
            val action = (card?.get("actions") as? JsonArray)?.firstOrNull() as? JsonObject
            val label = action?.text("label")
            val value = action?.text("draft")
            if (!label.isNullOrBlank() && label.length <= 24 && !value.isNullOrBlank() && value.length <= 500) {
                TextButton(enabled = fill != null, onClick = { fill?.invoke(value) }, contentPadding = PaddingValues(0.dp)) {
                    Text("$label ↗", color = ink.copy(alpha = if (fill == null) .5f else 1f))
                }
            }
        }
    }
}
