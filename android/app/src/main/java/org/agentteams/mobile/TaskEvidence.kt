package org.agentteams.mobile

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.platform.testTag
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.window.Dialog
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccessTime
import androidx.compose.material.icons.outlined.Autorenew
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.PersonOutline
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.*
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable internal fun TaskTimeline(task: BoardTask, meta: TaskMetadata?, children: List<BoardTask>, model: AppViewModel) {
    var nodes by remember(task.id) { mutableStateOf(emptyMap<BoardTask, TaskMetadata>()) }
    var refresh by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var failed by remember { mutableStateOf(false) }
    val previous = remember(children) {
        children.mapNotNull { it.previousAttempt() }.distinctBy { it.id }
            .filterNot { old -> children.any { it.id == old.id } }
    }
    LaunchedEffect(children, refresh) {
        loading = true
        failed = false
        val loaded = mutableMapOf<BoardTask, TaskMetadata>()
        for (child in children + previous) {
            if (child.stage == TaskStage.PENDING && child.executionRoomId == null && child.created.isEmpty()) continue
            try {
                val detail = model.taskMeta(child)
                val node = if (child in previous) child.withAttemptDetails(detail) ?: continue else child
                loaded[node] = detail
            }
            catch (e: Exception) {
                if (e is CancellationException) throw e
                if ((e as? ApiException)?.status != 404) {
                    failed = true
                    nodes.entries.find { it.key.id == child.id }?.let { loaded[it.key] = it.value }
                }
            }
        }
        nodes = loaded
        loading = false
    }
    val events = remember(task, meta, nodes) { taskEvents(task, meta, nodes) }
    val previousIds = remember(previous) { previous.mapTo(mutableSetOf()) { it.id } }
    if (failed) {
        ErrorBanner("部分节点事件未能读取")
        Action("重试", !loading) { refresh++ }
    }
    if (events.isEmpty() && !loading && !failed) Text("暂无已记录的事件")
    else TimelineRows(task, events, previousIds, loading, model::openTask)
}

@Composable internal fun TimelineRows(task: BoardTask, events: List<TaskEvent>, previousIds: Set<String>,
    loading: Boolean, openTask: (String) -> Unit) {
    val clock = remember { DateTimeFormatter.ofPattern("MM-dd HH:mm:ss").withZone(ZoneId.systemDefault()) }
    if (loading) {
        SectionTitle("正在加载事件…")
        LinearProgressIndicator(Modifier.fillMaxWidth())
    } else if (events.isNotEmpty()) {
        val count = events.count { it.task.id in previousIds }
        val suffix = if (count == 0) "" else "（含返工前 $count 条）"
        SectionTitle("事件时间线 · ${events.size}$suffix")
    }
    events.forEach { event ->
        val node = event.task
        val open = node.id != task.id
        val prior = node.id in previousIds
        val label = if (prior) "打开返工前记录" else "打开子任务"
        Column(Modifier.fillMaxWidth().then(if (open) Modifier.clickable(onClickLabel = label) { openTask(node.id) }
            else Modifier).heightIn(min = 48.dp).padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row {
                Text("● ", color = event.stage.color())
                Text(event.label, Modifier.weight(1f), style = MaterialTheme.typography.labelMedium)
                Text(clock.format(event.time), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val actor = event.actorLabel
            Text(listOfNotNull(if (prior) "返工前" else null, if (open) node.title else "当前任务", actor).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            event.note?.takeIf { it.isNotBlank() }?.let { Text(it) }
        }
        HorizontalDivider()
    }
}

@Composable internal fun TaskGraph(
    rows: List<List<BoardTask>>,
    current: String,
    avatarFor: (BoardTask) -> AvatarKey? = { null },
    open: (String) -> Unit
) {
    var zoom by rememberSaveable { mutableStateOf<Float?>(null) }
    val margin = 44.dp
    val origin = with(LocalDensity.current) { margin.roundToPx() }
    val horizontal = rememberScrollState(origin)
    val vertical = rememberScrollState(origin)
    val scope = rememberCoroutineScope()
    val columns = (rows.maxOfOrNull { it.size } ?: 1).coerceAtLeast(1)
    val naturalWidth = 142.dp * columns
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val fit = (maxWidth / naturalWidth).coerceIn(.6f, 1f)
        val scale = zoom ?: fit
        Row {
            Action("缩小", scale > .6f) { zoom = (scale - .2f).coerceAtLeast(.6f) }
            Action("适配") {
                zoom = null
                scope.launch {
                    horizontal.scrollTo(origin)
                    vertical.scrollTo(origin)
                }
            }
            Action("放大", scale < 2f) { zoom = (scale + .2f).coerceAtMost(2f) }
        }
    }
    val height = 68.dp * LocalDensity.current.fontScale.coerceAtLeast(1f) + 30.dp
    val positions = rows.flatMapIndexed { y, row -> row.mapIndexed { x, task ->
        task.taskId to (x + (columns - row.size) / 2f to y)
    } }.toMap()
    val line = MaterialTheme.colorScheme.outline
    val canvasHeight = (height * rows.size).coerceIn(180.dp, 340.dp)
    BoxWithConstraints(Modifier.fillMaxWidth().height(canvasHeight).testTag("task.topology")
        .background(MaterialTheme.colorScheme.surfaceContainerLow)) {
        val fit = (maxWidth / naturalWidth).coerceIn(.6f, 1f)
        val width = 142.dp * (zoom ?: fit)
        val gestures = Modifier.pointerInput(horizontal, vertical, fit) {
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false)
                var distance = Offset.Zero
                var dragging = false
                do {
                    // Claim both axes together before the surrounding detail page takes a vertical swipe.
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val pan = event.calculatePan()
                    distance += pan
                    val pinch = event.changes.count { it.pressed } >= 2
                    if (pinch) zoom = ((zoom ?: fit) * event.calculateZoom()).coerceIn(.6f, 2f)
                    if (dragging || pinch || distance.getDistance() > viewConfiguration.touchSlop) {
                        dragging = true
                        horizontal.dispatchRawDelta(-pan.x)
                        vertical.dispatchRawDelta(-pan.y)
                        event.changes.forEach { it.consume() }
                    }
                } while (event.changes.any { it.pressed })
            }
        }
        Box(gestures.horizontalScroll(horizontal, enabled = false).verticalScroll(vertical, enabled = false)
            .padding(margin).size(maxOf(maxWidth, width * columns), maxOf(canvasHeight, height * rows.size)),
            contentAlignment = Alignment.Center) {
            Box(Modifier.requiredSize(width * columns, height * rows.size)) {
                Canvas(Modifier.matchParentSize()) {
                    val nodeWidth = width.toPx()
                    val lane = height.toPx()
                    val inset = lane / 2 - 15.dp.toPx()
                    rows.flatten().forEach { task ->
                        val (x, y) = positions.getValue(task.taskId)
                        val end = Offset((x + .5f) * nodeWidth, (y + .5f) * lane - inset)
                        task.dependencies.filter { it in positions }.ifEmpty { listOfNotNull(task.parentTaskId) }.distinct().forEach dependency@{ id ->
                            val (fromX, fromY) = positions[id] ?: return@dependency
                            if (fromY >= y) return@dependency
                            val start = Offset((fromX + .5f) * nodeWidth, (fromY + .5f) * lane + inset)
                            val first = Offset(start.x, start.y + 15.dp.toPx())
                            val last = Offset(end.x, end.y - 15.dp.toPx())
                            drawLine(line, start, first, 1.dp.toPx())
                            if (y == fromY + 1) drawLine(line, first, last, 1.dp.toPx())
                            else {
                                val gutter = if (x < columns / 2f) 2.dp.toPx() else size.width - 2.dp.toPx()
                                drawLine(line, first, Offset(gutter, first.y), 1.dp.toPx())
                                drawLine(line, Offset(gutter, first.y), Offset(gutter, last.y), 1.dp.toPx())
                                drawLine(line, Offset(gutter, last.y), last, 1.dp.toPx())
                            }
                            drawLine(line, last, end, 1.dp.toPx())
                            val arrow = 4.dp.toPx()
                            drawLine(line, end - Offset(arrow, arrow), end, 1.dp.toPx())
                            drawLine(line, end + Offset(arrow, -arrow), end, 1.dp.toPx())
                        }
                    }
                }
                rows.forEachIndexed { y, row ->
                    // A solitary node can use the empty space on both sides without moving its connectors.
                    val span = if (row.size == 1) minOf(columns, 2) else 1
                    row.forEach { task ->
                        val x = positions.getValue(task.taskId).first - (span - 1) / 2f
                        GraphNode(task, task.id == current, avatarFor(task),
                            Modifier.offset(x = width * x + 6.dp, y = height * y + 15.dp).size(width * span - 12.dp, height - 30.dp)) {
                            open(task.id)
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun GraphNode(task: BoardTask, current: Boolean, portrait: AvatarKey?, modifier: Modifier, open: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val (accent, icon) = when (task.stage) {
        TaskStage.COMPLETED -> Color(0xff07c160) to Icons.Outlined.CheckCircle
        TaskStage.ACTIVE -> Color(0xfff4bd2b) to Icons.Outlined.Autorenew
        TaskStage.REVISION -> Color(0xffee7d89) to Icons.Outlined.Replay
        TaskStage.BLOCKED, TaskStage.FAILED -> Color(0xffee7d89) to Icons.Outlined.ErrorOutline
        else -> Color(0xff94a3b8) to Icons.Outlined.AccessTime
    }
    val owner = portrait?.name ?: task.assignee.removePrefix("@").substringBefore(':')
    val avatar = portrait ?: owner.takeUnless { it.isBlank() || it == "." || it == ".." }?.let { AvatarKey("agent", it) }
    Card(onClick = open, colors = CardDefaults.cardColors(containerColor = colors.surface),
        elevation = CardDefaults.cardElevation(defaultElevation = 2.dp),
        modifier = modifier.semantics {
            selected = current
            stateDescription = task.stage.label
        }) {
        Box(Modifier.fillMaxSize()) {
            Box(Modifier.align(Alignment.CenterStart).width(3.dp).fillMaxHeight().background(accent))
            Column(Modifier.align(Alignment.CenterStart).fillMaxWidth().padding(horizontal = 9.dp, vertical = 4.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(Modifier.padding(end = if (current) 8.dp else 0.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Icon(icon, null, Modifier.size(13.dp), tint = task.stage.color())
                    Text(task.title, style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (avatar == null) Icon(Icons.Outlined.PersonOutline, null, Modifier.size(16.dp), tint = colors.onSurfaceVariant)
                    else Avatar(owner, true, avatar)
                    Text(owner.ifBlank { "待分配" }, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
                    if (task.stage != TaskStage.COMPLETED) {
                        Text(task.stage.label, Modifier.background(accent.copy(alpha = .13f), CircleShape).padding(horizontal = 3.dp),
                            maxLines = 1, style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
                    }
                }
            }
            if (current) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(6.dp).background(colors.onSurface, CircleShape))
        }
    }
}

@Composable internal fun TaskTracePanel(task: BoardTask, model: AppViewModel) {
    var data by remember(task.id) { mutableStateOf<TaskTraceBundle?>(null) }
    var error by remember(task.id) { mutableStateOf<String?>(null) }
    var generation by remember(task.id) { mutableIntStateOf(0) }
    var loading by remember(task.id) { mutableStateOf(true) }
    LaunchedEffect(task.id, generation) {
        loading = true; error = null
        try { data = model.taskTraces(task) }
        catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            if (failure is ApiException && failure.status in setOf(401, 403, 404)) data = null
            error = if (failure is ApiException && failure.status == 503 &&
                failure.message.orEmpty().contains("configure observability")) "当前部署尚未配置 Trace 采集。" else failure.localizedMessage
        }
        finally { loading = false }
    }
    data?.let { bundle ->
        if (bundle.traces.isEmpty()) Text("暂无已采集的执行链路")
        else {
            TraceSummary(remember(bundle) { bundle.timeline() })
        }
        if (!bundle.retrieval_complete) Text("查询未完成，当前只展示部分链路")
        if (bundle.gaps.isNotEmpty()) {
            val notes = remember(bundle) { bundle.gaps.map { it.substringBefore(':') }.distinct().joinToString(" · ") { gapLabel(it) } }
            Text(notes, style = MaterialTheme.typography.bodySmall)
        }
    }
    if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it) }
    TextButton(onClick = { generation++ }, enabled = !loading) { Text(if (error == null) "刷新执行分析" else "重试") }
}

@Composable internal fun TraceSummary(rows: List<TraceRow>) {
    val workers = remember(rows) { rows.workerUsage() }
    val total = remember(rows) { rows.usage() }
    val calls = remember(rows) { rows.sumOf { row -> row.steps.count { it.data.text("type") == "GENERATION" } } }
    val tools = remember(rows) { rows.mapNotNull { it.toolCount() }.takeIf { it.isNotEmpty() }?.sum() }
    Text(total.label, style = MaterialTheme.typography.titleMedium)
    Text("模型 $calls 次 · 工具 ${tools?.let { "$it 次" } ?: "未上报"}", style = MaterialTheme.typography.bodySmall)
    workers.forEachIndexed { index, (name, usage) ->
        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(9.dp).background(Color.hsv((index * 137.5f + 235f) % 360f, .65f, .82f), CircleShape))
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(name, style = MaterialTheme.typography.titleSmall)
                Text(usage.label, style = MaterialTheme.typography.bodySmall)
            }
            val tokens = usage.tokens
            val sum = total.tokens
            if (tokens != null && sum != null && sum > 0) Text("%.1f%%".format(tokens * 100.0 / sum))
        }
    }
}

@Composable internal fun TraceValue(title: String, value: String) {
    Text(title, style = MaterialTheme.typography.labelLarge)
    var clipped by remember(value) { mutableStateOf(false) }
    val preview = if (value.length <= 400) value else value.take(if (value[399].isHighSurrogate()) 399 else 400) + "…"
    Text(preview, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall,
        maxLines = 8, overflow = TextOverflow.Ellipsis, onTextLayout = { clipped = it.hasVisualOverflow })
    if (value.length > 400 || clipped) {
        TraceDetails("查看完整$title") { value }
    }
}

@Composable private fun TraceDetails(title: String, content: () -> String) {
    var open by remember { mutableStateOf(false) }
    Action(title) { open = true }
    if (open) Dialog(onDismissRequest = { open = false }) {
        Surface(shape = MaterialTheme.shapes.medium) {
            Column(Modifier.fillMaxWidth().fillMaxHeight(.8f).padding(horizontal = 14.dp, vertical = 8.dp)) {
                Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                    Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                    Action("关闭") { open = false }
                }
                val value = content()
                val chunks = remember(value) { traceChunks(value) }
                LazyColumn(Modifier.weight(1f)) {
                    items(chunks.size) { index ->
                        SelectionContainer {
                            Text(chunks[index], fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
        }
    }
}

private fun gapLabel(kind: String) = when (kind) {
    "collection_completeness_not_proven" -> "仅为本次查询快照"
    "no_trace_for_task" -> "部分任务没有链路"
    "unfinished_span" -> "部分步骤无结束时间"
    "content_capture_disabled" -> "未启用正文采集"
    "input_capture_failed" -> "输入采集失败"
    "output_capture_failed" -> "输出采集失败"
    "input_truncated" -> "服务端已截断输入"
    "output_truncated" -> "服务端已截断输出"
    "no_observations" -> "缺少执行步骤"
    "task_identity_missing" -> "缺少任务标识"
    "uncorrelated_trace" -> "存在未关联的链路"
    "upstream_trace_unavailable_or_not_requested" -> "未获取上游链路"
    else -> kind
}
