package org.agentteams.mobile

import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.Image
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.window.Popup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt
import kotlinx.serialization.json.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*

@Composable internal fun pendingLabel(requests: List<PendingDecision>): String? {
    if (requests.isEmpty()) return null
    var now by remember(requests) { mutableLongStateOf(System.currentTimeMillis()) }
    val pending = requests.filter { (it.expiresAt ?: Long.MAX_VALUE) > now }
    val deadline = pending.mapNotNull { it.expiresAt }.minOrNull()
    if (deadline != null) LaunchedEffect(deadline) {
        kotlinx.coroutines.delay((deadline - System.currentTimeMillis()).coerceAtLeast(0))
        now = System.currentTimeMillis()
    }
    return (pending.firstOrNull { it.label != "等待回执" } ?: pending.firstOrNull())?.label
}

@Composable internal fun RunContent(message: ChatMessage, state: AppState, model: AppViewModel, link: TaskLink?, linked: Boolean, runLabel: String?, focusedCall: String?, review: (String) -> Unit, focusedActivity: String? = null, stop: (() -> Unit)? = null, hiddenRecipient: String? = null, historical: Boolean = false, onMessage: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        val room = state.selectedRoom?.id
        val answer = if (message.runProcess != null && message.blocks.isEmpty()) listOf(buildJsonObject {
            put("type", "text"); put("text", message.body)
        }) else message.blocks
        val process = message.runProcess
        val blocks = process?.blocks.orEmpty().filterNot { it.hidesReasoningActivity(process?.streaming == true) } +
            answer.filterNot { it.hidesReasoningActivity(message.streaming) }
        fun isStep(type: String?) = type == "thinking" || type == "tool_call"
        val lastText = blocks.indexOfLast { it.text("type") == "text" }
        val lastStep = blocks.indexOfLast { isStep(it.text("type")) }
        // Compose one item per contiguous process, so added steps cannot move its saved state.
        var index = 0
        while (index < blocks.size) {
            val start = index
            val block = blocks[index++]
            val type = block.text("type")
            if (isStep(type)) {
                while (index < blocks.size && isStep(blocks[index].text("type"))) index++
                val label = runLabel.takeIf { index > lastStep }
                RunSteps(blocks.subList(start, index), label != null, label, focusedCall, stop.takeIf { label != null },
                    completed = message.completed && !message.stopped && index > lastStep,
                    continuedToolActive = message.continuedToolActive)
                continue
            }
            val data = block.obj("payload") ?: block
            when (type) {
                "text" -> {
                    val text = message.hidingAssistantAddress(message.withoutQuote(data.text("text") ?: message.body), hiddenRecipient)
                    val label = when {
                        linked -> ""
                        link?.room in state.deletedRooms -> "（任务已删除）"
                        state.loading || !state.taskIndexComplete -> "（正在同步任务）"
                        else -> "（任务暂不可访问）"
                    }
                    val answerText = if (link == null) text else text.replace(link.markdown, label)
                    if (start == lastText && start > lastStep && answerText.isNotBlank())
                        MessageText(answerText, message.sender == state.session?.userId, true, historical = historical && !message.streaming, openMenu = onMessage)
                    else MarkdownText(answerText, onMessage = onMessage)
                }
                "confirmation" -> {
                    val chat = state.matrix.rooms[room]
                    val user = state.session?.userId.orEmpty()
                    val question = QuestionRequest.parse(message, room.orEmpty()).firstOrNull { it.requestId == data.text("confirmation_id") }
                    if (chat != null && question != null && state.assistants.any { it.matrixUserID == message.sender }) {
                        key(question.id) {
                            RoomQuestion(question, user, chat.messages, state.sending, question.id in state.submitted,
                                state.writable(chat.id), message.decisionActivity, focusedActivity) { selected, custom, txn ->
                                model.answer(question, selected, custom, txn)
                            }
                        }
                    } else Text(when (data.text("status")) {
                        "answered" -> "已答复"
                        "cancelled" -> "已取消"
                        "expired" -> "已失效"
                        else -> message.body
                    })
                }
                "error", "end" -> when (block.runEndKind) {
                    "failed" -> ErrorBanner(data.text("title") ?: message.body)
                    "quiet", "completed" -> Unit
                    "cancelled" -> if (!message.stopped) Text("已停止", style = MaterialTheme.typography.bodySmall)
                    else -> Text(data.text("title") ?: message.body, style = MaterialTheme.typography.bodySmall)
                }
                "review.report" -> {
                    val chatRoom = state.matrix.rooms[room]
                    val editable = chatRoom != null && state.writable(chatRoom.id) && !state.sending &&
                        state.assistants.any { it.matrixUserID == message.sender } && message.sender in chatRoom.members
                    key(message.id, index) {
                        ReviewCard(data, message.id, message.revisionId, editable, message.body, review)
                    }
                    state.tasks.filter { it.projectId == data.text("project_id") && it.roomId == state.selectedRoom?.id }
                        .forEach { task -> Action(task.title) { model.openRoomTask(task.id) } }
                }
                else -> Text(message.body)
            }
        }
    }
}

@Composable internal fun RoomQuestion(question: QuestionRequest, user: String, messages: List<ChatMessage>,
                                     sending: Boolean, submitted: Boolean, writable: Boolean,
                                     activity: List<ChatMessage> = emptyList(), focusedActivity: String? = null,
                                     send: suspend (Map<String, Set<String>>, Map<String, String>, String) -> Boolean) {
    val answers = question.submissions(user, messages).take(2).toList()
    val receipt = question.receipt(messages)
    val status = requestStatus(receipt, question.expiresAt, submitted || answers.isNotEmpty(), writable)
        ?: if (!question.allows(user)) "等待 ${question.requestedOf} 答复" else null
    // The receipt identifies the question but not which device's submission was accepted.
    val text = when {
        answers.size < 2 -> answers.firstOrNull()?.text("answer")
        receipt == "answered" -> "已提交不同答复，回执未指明采用哪一份"
        else -> "已提交不同答复"
    }
    QuestionCard(question, user, sending, status, text, activity, focusedActivity,
        showQuestion = activity.isNotEmpty() && answers.size < 2, send = send)
}

@Composable internal fun ReviewCard(data: JsonObject, event: String, revision: String, editable: Boolean, body: String = "", review: (String) -> Unit) {
    val issues = remember(data) { data.reviewIssues }
    val counts = remember(issues) { issues.groupingBy { it.text("id") }.eachCount() }
    val blockers = issues.count { it.text("severity") == "blocker" }
    val verdict = when (data.text("verdict")) {
        "pass" -> "审查通过"
        "revision_needed" -> "需修订"
        else -> "阻塞"
    }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var selected by key(event, revision) { rememberSaveable { mutableStateOf(listOf<String>()) } }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().semantics { stateDescription = if (expanded) "已展开" else "已收起" }
            .clickable(role = Role.Button, onClickLabel = if (expanded) "收起问题" else "展开问题") { expanded = !expanded }
            .heightIn(min = 48.dp).padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                val note = data.conversationNote(body)
                if (note != null) Text(note)
                else Text(data.text("title")?.ifBlank { null } ?: "审查报告", style = MaterialTheme.typography.labelMedium)
                Text("第 ${data["round"]} 轮 · $verdict · $blockers 阻断 · ${issues.size - blockers} 建议",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                data.text("summary")?.takeIf { it.isNotBlank() }?.let {
                    Text(it, maxLines = if (expanded) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
                }
            }
            Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null, Modifier.size(16.dp))
        }
        if (expanded) {
            for (issue in issues) {
                HorizontalDivider()
                val id = requireNotNull(issue.text("id"))
                val severity = if (issue.text("severity") == "blocker") "阻断" else "建议"
                val selectable = editable && counts[id] == 1
                val toggle = if (!selectable) Modifier else Modifier.toggleable(id in selected, role = Role.Checkbox) {
                    selected = if (it) selected + id else selected - id
                }.heightIn(min = 48.dp)
                Row(Modifier.fillMaxWidth().then(toggle).padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (selectable) Checkbox(id in selected, onCheckedChange = null)
                    Column(Modifier.weight(1f)) {
                        Text("$severity · ${issue.text("anchor")?.ifBlank { null } ?: id}")
                        issue.text("repro")?.takeIf { it.isNotBlank() }?.let { Text("复现：$it", style = MaterialTheme.typography.bodySmall) }
                        issue.text("owner_node")?.takeIf { it.isNotBlank() }?.let { Text("责任节点：$it", style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
            if (editable && counts.containsValue(1)) {
                val draft = data.reviewDraft(event, selected.toSet())
                Box(Modifier.padding(horizontal = 10.dp)) {
                    Action("引用所选问题到输入框", draft != null, primary = true) { draft?.let(review) }
                }
            }
        }
    }
}

@Composable internal fun RunSteps(blocks: List<JsonObject>, streaming: Boolean, runLabel: String? = null, focusedCall: String? = null, stop: (() -> Unit)? = null, completed: Boolean = false, continuedToolActive: Boolean = false) {
    // A live preview follows new calls until the user explicitly opens or closes it.
    var disclosure by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val expanded = disclosure == true
    val calls = remember(blocks) {
        blocks.map { if (it.text("type") == "tool_call") ToolStep(it.obj("payload") ?: it) else null }
    }
    val focusedIndex = if (focusedCall == null) -1 else calls.indexOfFirst { it?.data?.text("tool_call_id") == focusedCall }
    val header = remember { BringIntoViewRequester() }
    val scope = rememberCoroutineScope()
    LaunchedEffect(focusedIndex) {
        if (focusedIndex >= 0) disclosure = true
    }
    val tools = calls.filterNotNull()
    val groups = remember(calls) { subagentRows(calls) }
    val counts = processCounts(groups, blocks.size, tools.size, streaming)
    val failed = tools.count { it.failed }
    val current = tools.lastOrNull { streaming && it.running } ?: tools.lastOrNull()
    val title = if (blocks.isEmpty()) "等待进展" else if (current == null) "思考摘要" else current.lineTitle
    val status = runLabel ?: "进行中"
    val summaryStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 14.sp, lineHeight = 20.sp)
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().bringIntoViewRequester(header).semantics { stateDescription = if (expanded) "已展开" else "已收起" }
            .clickable(enabled = blocks.isNotEmpty(), role = Role.Button, onClickLabel = if (expanded) "收起执行过程" else "展开执行过程") {
                disclosure = !expanded
                if (!expanded) scope.launch {
                    withFrameNanos { }
                    header.bringIntoView()
                }
            }
            .heightIn(min = 48.dp).padding(top = if (!streaming && !expanded) 20.dp else 7.dp, bottom = 4.dp)
            .padding(horizontal = 2.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (streaming) {
                val tint = when {
                    status.startsWith("等待") -> if (androidx.compose.foundation.isSystemInDarkTheme()) androidx.compose.ui.graphics.Color(0xfff6c36b) else androidx.compose.ui.graphics.Color(0xff87510b)
                    status.contains("拒绝") -> MaterialTheme.colorScheme.error
                    else -> MaterialTheme.colorScheme.tertiary
                }
                CircularProgressIndicator(Modifier.size(12.dp), color = tint, strokeWidth = 1.5.dp)
                if (groups.none { it.name.isNotEmpty() } || status !in listOf("进行中", "执行中")) {
                    Text(status, style = summaryStyle, color = tint)
                }
                if (stop != null) Row(Modifier.clickable(role = Role.Button, onClick = stop)
                    .sizeIn(minWidth = 48.dp, minHeight = 34.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Stop, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.error)
                    Text("停止", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }
                Text(if (tools.isNotEmpty() && runLabel?.startsWith("等待") != true) counts else title, Modifier.weight(1f),
                    style = summaryStyle, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } else {
                if (completed) {
                    Icon(Icons.Outlined.CheckCircle, "执行过程", Modifier.size(16.dp), tint = androidx.compose.ui.graphics.Color(0xff29ca65))
                    Text("已完成", style = summaryStyle)
                } else Icon(Icons.Outlined.List, "执行过程", Modifier.size(16.dp), tint = muted)
                Text(counts, Modifier.weight(1f), style = summaryStyle,
                    color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (expanded && failed > 0) {
                Text("$failed 次失败", Modifier.semantics { contentDescription = "$failed 次工具调用失败" },
                    style = MaterialTheme.typography.bodySmall, color = muted)
                Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(15.dp), tint = MaterialTheme.colorScheme.error)
            }
            if (blocks.isNotEmpty()) Icon(if (expanded) Icons.Outlined.ExpandMore else Icons.Outlined.ChevronRight,
                null, Modifier.size(16.dp), tint = muted)
        }
        val preview = streaming && disclosure == null && tools.isNotEmpty()
        if (expanded || preview) {
            val rows = groups
            val accessibility = LocalContext.current.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
            val largeRows = LocalDensity.current.fontScale >= 1.3f || accessibility?.isTouchExplorationEnabled == true || focusedIndex >= 0
            val rowHeight = with(LocalDensity.current) { (if (largeRows) 48.dp else 26.dp).roundToPx().toDp() }
            val timed = tools.any { it.durationLabel != null } || blocks.any { it["step_interval_ms"] != null }
            fun stepKey(index: Int): Any = calls[index]?.data?.text("tool_call_id")?.takeIf { it.isNotBlank() } ?: index
            @Composable fun Step(index: Int, reveal: (() -> Unit)? = null, nested: Boolean = false) {
                val step = calls[index]
                val paired = !preview && !largeRows && if (step == null) calls.getOrNull(index + 1) != null
                    else index > 0 && calls[index - 1] == null && !nested
                val height = if (paired) 22.dp else rowHeight
                if (step != null) ToolDetails(step, streaming || continuedToolActive, index == focusedIndex, reveal, height, nested, timed)
                else {
                    val block = blocks[index]
                    val data = block.obj("payload") ?: block
                    val text = data.text("content") ?: data.text("text") ?: "思考摘要"
                    val gap = (block["step_interval_ms"] as? JsonPrimitive)?.longOrNull
                    if (data["activity_only"] == JsonPrimitive(true)) {
                        Text(text, Modifier.padding(start = 6.dp).heightIn(min = height),
                            style = MaterialTheme.typography.bodyMedium, color = muted)
                        return
                    }
                    var open by rememberSaveable { mutableStateOf(false) }
                    Row(Modifier.fillMaxWidth().clickable(role = Role.Button,
                        onClickLabel = if (open) "收起思考" else "展开思考") { open = !open }
                        .padding(end = 4.dp).heightIn(min = height), verticalAlignment = Alignment.CenterVertically) {
                        StepMarker(if (streaming && data["isStreaming"] == JsonPrimitive(true)) "进行中" else "已完成")
                        if (timed) TimeColumn(gap = gap, height = height)
                        Icon(Icons.Outlined.Lightbulb, "思考", Modifier.padding(end = 4.dp).size(15.dp))
                        val title = text.lineSequence().firstOrNull { it.isNotBlank() }?.trim() ?: "思考摘要"
                        if (open) SelectionContainer(Modifier.weight(1f)) {
                            Text(text, style = MaterialTheme.typography.bodyMedium, color = muted)
                        } else Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
                            color = muted, maxLines = if (largeRows) 4 else 1, overflow = TextOverflow.Ellipsis)
                        if (!paired || open) Icon(if (open) Icons.Outlined.ExpandMore else Icons.Outlined.ChevronRight,
                            null, Modifier.padding(start = 4.dp).size(16.dp), tint = muted)
                    }
                }
            }
            @Composable fun Group(row: SubagentRow, reveal: (() -> Unit)? = null) {
                if (row.name.isEmpty()) {
                    Step(row.indices.first(), reveal)
                    return
                }
                var open by rememberSaveable { mutableStateOf(false) }
                LaunchedEffect(focusedIndex) { if (focusedIndex in row.indices) open = true }
                val robots = intArrayOf(R.drawable.childbot_1,R.drawable.childbot_2,R.drawable.childbot_3,
                    R.drawable.childbot_4,R.drawable.childbot_5,R.drawable.childbot_6)
                Row(Modifier.fillMaxWidth().semantics { stateDescription = if (open) "已展开" else "已折叠" }
                    .clickable(role = Role.Button) {
                        open = !open
                        if (open) reveal?.invoke()
                    }.heightIn(min = if (preview || largeRows) rowHeight else 22.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Image(painterResource(robots[row.avatar - 1]),null,Modifier.size(18.dp))
                    Text(row.name,Modifier.widthIn(max = 120.dp),style = MaterialTheme.typography.labelMedium,
                        maxLines = 1,overflow = TextOverflow.Ellipsis)
                    Text(row.task,Modifier.weight(1f),style = MaterialTheme.typography.bodySmall,color = muted,
                        maxLines = 1,overflow = TextOverflow.Ellipsis)
                    Text(row.status,style = MaterialTheme.typography.labelSmall,
                        color = when (row.status) {
                            "失败" -> MaterialTheme.colorScheme.error
                            "已完成" -> MaterialTheme.colorScheme.tertiary
                            else -> muted
                        })
                    Icon(if (open) Icons.Outlined.ExpandMore else Icons.Outlined.ChevronRight,null,Modifier.size(16.dp))
                }
                if (open) Column(Modifier.padding(start = 12.dp)) {
                    for (index in row.indices) key(stepKey(index)) { Step(index, reveal, nested = true) }
                }
            }
            if (tools.isEmpty() && rows.size <= 4) {
                for (row in rows) key(row.key) { Group(row) }
            } else {
                val list = rememberLazyListState()
                LaunchedEffect(list) {
                    list.interactionSource.interactions.collect {
                        if (it is DragInteraction.Start && disclosure == null) disclosure = true
                    }
                }
                LaunchedEffect(focusedIndex, if (preview) rows.size else 0) {
                    if (focusedIndex >= 0) {
                        val match = rows.indexOfFirst { focusedIndex in it.indices }
                        if (match >= 0) list.scrollToItem(match)
                    } else if (preview) list.scrollToItem(rows.lastIndex)
                }
                LazyColumn(Modifier.fillMaxWidth().heightIn(max = if (preview) rowHeight * 4 else 260.dp).drawWithContent {
                    drawContent()
                    val info = list.layoutInfo
                    if (info.totalItemsCount > 0 && (list.canScrollBackward || list.canScrollForward)) {
                        val unit = size.height / info.totalItemsCount
                        val width = 2.dp.toPx()
                        drawRect(muted.copy(alpha = 0.5f), Offset(size.width - width, list.firstVisibleItemIndex * unit),
                            Size(width, info.visibleItemsInfo.size * unit))
                    }
                }, state = list) {
                    items(rows.size, key = { rows[it].key }) { index ->
                        Group(rows[index]) {
                            disclosure = true
                            scope.launch {
                                withFrameNanos { }
                                list.scrollToItem(index)
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun TimeColumn(step: ToolStep? = null, gap: Long? = null, height: Dp) {
    val label = if (gap == null) step?.durationLabel else if (gap < 100) "${gap}ms" else "%.1fs".format(java.util.Locale.ROOT, gap / 1000.0)
    val width = with(LocalDensity.current) { 42.dp * fontScale }
    if (label == null) {
        Spacer(Modifier.width(width))
        return
    }
    val detail = if (step == null) "距上一步结束 $gap 毫秒" else remember(step.startedAt, step.finishedAt, step.timingEstimated) {
        val format = DateTimeFormatter.ofPattern("HH:mm:ss.SSS").withZone(ZoneId.systemDefault())
        buildString {
            append("${step.durationMs} 毫秒")
            if (step.timingEstimated) append("（估算）")
            step.startedAt?.let { append("\n开始  " + format.format(Instant.ofEpochMilli(it))) }
            step.finishedAt?.let { append("\n结束  " + format.format(Instant.ofEpochMilli(it))) }
        }
    }
    var held by remember(detail) { mutableStateOf(false) }
    Box(Modifier.semantics(mergeDescendants = true) { contentDescription = if (step == null) detail else "工具耗时 $detail" }
        .onFocusChanged { if (!it.hasFocus) held = false }
        .onKeyEvent {
            if (it.key != Key.Enter && it.key != Key.DirectionCenter && it.key != Key.Spacebar) return@onKeyEvent false
            held = it.type == KeyEventType.KeyDown
            true
        }.focusable()
        .pointerInput(detail) {
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                held = true
                try {
                    while (true) {
                        val change = awaitPointerEvent().changes.singleOrNull() ?: break
                        if (!change.pressed) {
                            change.consume()
                            break
                        }
                        val p = change.position
                        if (change.isConsumed || p.x < 0 || p.y < 0 || p.x >= size.width || p.y >= size.height ||
                            (p - down.position).getDistance() > viewConfiguration.touchSlop) break
                    }
                } finally { held = false }
            }
        }.width(width).heightIn(min = height), contentAlignment = Alignment.CenterStart) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (held) Popup(popupPositionProvider = TooltipDefaults.rememberPlainTooltipPositionProvider()) {
            Surface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.inverseSurface,
                contentColor = MaterialTheme.colorScheme.inverseOnSurface) {
                Text(detail, Modifier.padding(horizontal = 10.dp, vertical = 6.dp), style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable private fun StepMarker(status: String) {
    val marker = Modifier.padding(end = 5.dp).size(16.dp)
    when (status) {
        "进行中" -> CircularProgressIndicator(marker.semantics { contentDescription = status },
            color = MaterialTheme.colorScheme.tertiary, strokeWidth = 1.5.dp)
        "失败" -> Icon(Icons.Outlined.ErrorOutline, status, marker, tint = MaterialTheme.colorScheme.error)
        "已完成" -> Icon(Icons.Outlined.CheckCircle, status, marker, tint = androidx.compose.ui.graphics.Color(0xff29ca65))
        else -> Icon(Icons.Outlined.HelpOutline, status, marker, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable private fun ToolDetails(step: ToolStep, active: Boolean, focused: Boolean, reveal: (() -> Unit)?, rowHeight: Dp, nested: Boolean, timed: Boolean) {
    val row = remember { BringIntoViewRequester() }
    LaunchedEffect(focused) {
        if (focused) row.bringIntoView()
    }
    var details by rememberSaveable { mutableStateOf(false) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val tint = when {
        step.failed -> MaterialTheme.colorScheme.error
        active && step.running -> MaterialTheme.colorScheme.tertiary
        else -> muted
    }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth().bringIntoViewRequester(row)
        .then(if (focused) Modifier.background(MaterialTheme.colorScheme.primaryContainer) else Modifier)
        .semantics { stateDescription = if (details) "详情已展开" else "详情已收起" }
        .clickable(role = Role.Button, onClickLabel = if (details) "收起详情" else "展开详情") {
            details = !details
            if (details) {
                reveal?.invoke()
                scope.launch {
                    withFrameNanos { }
                    row.bringIntoView()
                }
            }
        }
        .heightIn(min = rowHeight).padding(end = 4.dp), verticalArrangement = Arrangement.Center) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            StepMarker(step.statusLabel(active))
            if (timed) TimeColumn(step, height = rowHeight)
            if (step.name == "context_compaction") ContextWand()
            else {
                val icon = when (step.tool) {
                    "read", "read_file", "readfile" -> Icons.Outlined.Description
                    "write", "write_file", "writefile", "edit", "edit_file", "editfile", "patch", "apply_patch", "applypatch" -> Icons.Outlined.Edit
                    "list_directory", "listdirectory" -> Icons.Outlined.Folder
                    "search", "search_files", "grep", "web_search", "websearch" -> Icons.Outlined.Search
                    "spawn_agent" -> Icons.Outlined.PersonAdd
                    "wait_agent", "close_agent", "subagent" -> Icons.Outlined.People
                    else -> if (step.isCommand) Icons.Outlined.Terminal else Icons.Outlined.Build
                }
                val product = when (step.product) {
                    ToolProduct.BOT -> R.drawable.tool_bot
                    ToolProduct.GITHUB -> R.drawable.tool_gh
                    ToolProduct.A2A -> R.drawable.tool_a2a
                    ToolProduct.HARNESS -> R.drawable.agentteams_brand
                    ToolProduct.MCP -> R.drawable.tool_mcp
                    null -> null
                }
                if (product != null) Image(painterResource(product),null,Modifier.padding(end = 4.dp).size(if (nested) 12.dp else 15.dp))
                else Icon(icon, if (step.isCommand) "终端" else null, Modifier.padding(end = 4.dp).size(if (nested) 12.dp else 15.dp),
                    tint = if (nested) muted else LocalContentColor.current)
            }
            val title = if (details && !step.isCommand) listOfNotNull(step.action, step.name.takeIf { it.isNotBlank() })
                .joinToString(" · ") else step.lineTitle
            Text(title,
                Modifier.weight(1f), maxLines = if (rowHeight >= 48.dp) 4 else 1, overflow = TextOverflow.Ellipsis,
                color = if (active && step.running) tint else if (nested) muted else LocalContentColor.current,
                style = if (nested) MaterialTheme.typography.bodySmall else MaterialTheme.typography.bodyMedium)
            Icon(if (details) Icons.Outlined.ExpandMore else Icons.Outlined.ChevronRight,
                null, Modifier.padding(start = 4.dp).size(16.dp), tint = muted)
        }
        if (details && !step.isCommand) step.target?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        if (details && step.failed) step.summary?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = tint, maxLines = if (step.failed) 2 else 1, overflow = TextOverflow.Ellipsis)
        }
    }
    if (details) Column(Modifier.padding(horizontal = 10.dp).padding(bottom = 8.dp)) {
        listOf("参数" to step.arguments, "结果" to step.data["result"], "错误" to step.data["error"],
            "说明" to step.data["note"]).forEach { (name, field) ->
            if (field != null && field != JsonNull) key(name) {
                val value = remember(field) { (field as? JsonPrimitive)?.content ?: field.toString() }
                var showAll by rememberSaveable { mutableStateOf(false) }
                var overflow by remember(value) { mutableStateOf(false) }
                val clipboard = LocalContext.current.getSystemService(android.content.ClipboardManager::class.java)
                val inline = value.length <= 40 && '\n' !in value
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(name, style = MaterialTheme.typography.labelMedium)
                        if (inline) SelectionContainer { Text(value, style = MaterialTheme.typography.bodySmall, color = muted) }
                    }
                    if (overflow || showAll) Action(if (showAll) "收起内容" else "展开全文") { showAll = !showAll }
                    Action("复制$name") { clipboard?.setPrimaryClip(android.content.ClipData.newPlainText(name, value)) }
                }
                if (!inline) SelectionContainer {
                    Text(value, style = MaterialTheme.typography.bodySmall,
                        maxLines = if (showAll) Int.MAX_VALUE else 8, overflow = TextOverflow.Ellipsis,
                        onTextLayout = { if (!showAll) overflow = it.isLineEllipsized(it.lineCount - 1) })
                }
            }
        }
    }
}

@Composable internal fun ReminderPanel(room: String, state: AppState, model: AppViewModel, locate: (String) -> Unit) {
    val team = state.teams.find { it.leaderDMRoomID == room }
    val manager = state.managers.find { it.roomID == room }
    val scope = when {
        team != null && team.isAdmin(state.profile, state.session?.userId) -> mapOf("team" to team.name)
        manager != null && state.profile?.isPlatformAdmin == true -> mapOf("manager" to manager.name)
        else -> return
    }
    var view by remember { mutableStateOf<ReminderSettings?>(null) }
    var enabled by remember { mutableStateOf(false) }
    var minutes by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val coroutine = rememberCoroutineScope()
    val seconds = minutes.toDoubleOrNull()?.takeIf { it.isFinite() }?.times(60)?.roundToInt() ?: 0
    fun request(save: Boolean) {
        busy = true
        coroutine.launch {
            try {
                if (save) model.saveReminder(scope, requireNotNull(view), enabled, seconds)
                val current = model.reminder(scope, room)
                enabled = current.context.enabled
                minutes = (current.context.everySeconds / 60.0).toString()
                view = current
                error = null
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                error = if ((e as? ApiException)?.status == 409) "配置已变化，请重新读取" else e.localizedMessage
            } finally { busy = false }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Action(if (view == null) "助手提醒设置" else "重新读取", !busy) { request(false) }
        view?.context?.lastMessageId?.takeIf { it.isNotBlank() }?.let { id ->
            Action("查看最近提醒", !busy) { locate(id) }
        }
    }
    error?.let { ErrorBanner(it) }
    if (view != null) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Switch(enabled, { enabled = it }, enabled = !busy)
            Text("定时提醒")
            Spacer(Modifier.weight(1f))
            Action("保存", !busy && seconds in 30..31536000, primary = true) { request(true) }
        }
        OutlinedTextField(minutes, { minutes = it }, enabled = enabled && !busy, label = { Text("提醒间隔（分钟）") }, singleLine = true)
    }
}
