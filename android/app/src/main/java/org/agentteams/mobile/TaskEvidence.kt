package org.agentteams.mobile

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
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
    LaunchedEffect(children, refresh) {
        loading = true
        failed = false
        val loaded = mutableMapOf<BoardTask, TaskMetadata>()
        val previous = children.mapNotNull { it.previousAttempt() }.distinctBy { it.id }
            .filterNot { old -> children.any { it.id == old.id } }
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
    val clock = remember { DateTimeFormatter.ofPattern("MM-dd HH:mm:ss").withZone(ZoneId.systemDefault()) }
    if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
    if (failed) {
        ErrorBanner("部分节点事件未能读取")
        Action("重试", !loading) { refresh++ }
    }
    if (events.isEmpty() && !loading && !failed) Text("暂无已记录的事件")
    else if (events.isNotEmpty()) SectionTitle("事件时间线 · ${events.size}")
    events.forEach { event ->
        val node = event.task
        val open = node.id != task.id
        Column(Modifier.fillMaxWidth().then(if (open) Modifier.clickable(onClickLabel = "打开子任务") { model.openTask(node.id) }
            else Modifier).heightIn(min = 48.dp).padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row {
                Text("● ", color = event.stage.color())
                Text(event.label, Modifier.weight(1f), style = MaterialTheme.typography.labelMedium)
                Text(clock.format(event.time), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val actor = event.actorLabel
            Text(listOfNotNull(if (open) node.title else "当前任务", actor).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            event.note?.takeIf { it.isNotBlank() }?.let { Text(it) }
        }
        HorizontalDivider()
    }
}

@Composable internal fun TaskGraph(rows: List<List<BoardTask>>, current: String, open: (String) -> Unit) {
    var zoom by rememberSaveable { mutableFloatStateOf(1f) }
    val columns = rows.maxOfOrNull { it.size } ?: 1
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val fit = (maxWidth / (142.dp * columns)).coerceIn(.6f, 1.5f)
        Row {
            Action("缩小", zoom > .6f) { zoom = (zoom - .2f).coerceAtLeast(.6f) }
            Action("适配") { zoom = fit }
            Action("放大", zoom < 2f) { zoom = (zoom + .2f).coerceAtMost(2f) }
        }
    }
    val width = 142.dp * zoom
    val height = 68.dp * LocalDensity.current.fontScale.coerceAtLeast(1f) + 30.dp
    val positions = rows.flatMapIndexed { y, row -> row.mapIndexed { x, task ->
        task.taskId to (x + (columns - row.size) / 2f to y)
    } }.toMap()
    val line = MaterialTheme.colorScheme.outline
    Row(Modifier.fillMaxWidth().pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false)
            do {
                val event = awaitPointerEvent()
                if (event.changes.count { it.pressed } >= 2) {
                    zoom = (zoom * event.calculateZoom()).coerceIn(.6f, 2f)
                    event.changes.forEach { it.consume() }
                }
            } while (event.changes.any { it.pressed })
        }
    }.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.Center) {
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
                row.forEach { task ->
                    val x = positions.getValue(task.taskId).first
                    val color = task.stage.color()
                    OutlinedCard(onClick = { open(task.id) }, border = BorderStroke(if (task.id == current) 2.dp else 1.dp, if (task.id == current) MaterialTheme.colorScheme.onSurface else color.copy(alpha = .45f)),
                        colors = CardDefaults.outlinedCardColors(containerColor = color.copy(alpha = .12f)),
                        modifier = Modifier.offset(x = width * x + 6.dp, y = height * y + 15.dp).size(width - 12.dp, height - 30.dp)
                            .semantics { selected = task.id == current }) {
                        Column(Modifier.padding(horizontal = 9.dp, vertical = 5.dp)) {
                            Text(task.title, style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(task.stage.label, color = color, style = MaterialTheme.typography.labelSmall)
                        }
                    }
                }
            }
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
            error = if (failure is ApiException && failure.status == 503 &&
                failure.message.orEmpty().contains("configure observability")) "当前部署尚未配置 Trace 采集。" else failure.localizedMessage
        }
        finally { loading = false }
    }
    data?.let { bundle ->
        if (bundle.traces.isEmpty()) Text("暂无已采集的执行链路")
        else {
            val spans = bundle.traces.flatMap { it.observations }
            val models = spans.filter { it.text("type") == "GENERATION" }
            val tools = spans.count { it.text("type") == "TOOL" || it.obj("metadata")?.text("gen_ai.operation.name") == "execute_tool" }
            val tokens = models.mapNotNull(::tokenCount)
            Text("${bundle.traces.size} 条 Trace · ${models.size} 次模型 · $tools 次工具")
            Text(if (tokens.isEmpty()) "Token 未上报" else "${tokens.sum()} Token", style = MaterialTheme.typography.bodySmall)
            bundle.traces.forEach { trace ->
                key(trace.trace.text("id") ?: trace.trace) {
                    var expanded by remember { mutableStateOf(false) }
                    TextButton(onClick = { expanded = !expanded }) {
                        Text((if (expanded) "▾ " else "▸ ") + (trace.trace.text("name") ?: trace.task_id ?: "执行链路"))
                    }
                    if (expanded) {
                        val observations = trace.observations.sortedBy { time(it.text("startTime")) }
                        val start = observations.minOfOrNull { time(it.text("startTime")) } ?: 0
                        val end = observations.maxOfOrNull { maxOf(time(it.text("startTime")), time(it.text("endTime"))) } ?: start
                        observations.forEach { observation ->
                            key(observation.text("id") ?: observation) { TraceSpan(observation, start, maxOf(1, end - start)) }
                        }
                    }
                }
            }
        }
        if (!bundle.retrieval_complete) Text("部分链路尚未采集完整")
        bundle.gaps.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
    }
    if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it) }
    TextButton(onClick = { generation++ }, enabled = !loading) { Text(if (error == null) "刷新 Trace" else "重试") }
}

@Composable private fun TraceSpan(span: JsonObject, start: Long, duration: Long) {
    var expanded by remember { mutableStateOf(false) }
    val type = span.text("type") ?: "SPAN"
    val failed = span.text("level") == "ERROR" || span.obj("metadata")?.text("agentteams.outcome") == "error"
    val color = when {
        failed -> MaterialTheme.colorScheme.error
        type == "GENERATION" -> TaskStage.ACTIVE.color()
        type == "TOOL" -> MaterialTheme.colorScheme.tertiary
        else -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    val startAt = time(span.text("startTime"))
    val elapsed = span.text("endTime")?.let { maxOf(0, time(it) - startAt) }
    val label = listOfNotNull(span.text("model") ?: type, elapsed?.let { "${it} ms" } ?: "未结束",
        tokenCount(span)?.let { "$it Token" }, "失败".takeIf { failed }).joinToString(" · ")
    OutlinedCard(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(span.text("name") ?: type, style = MaterialTheme.typography.labelLarge)
            Text(label, color = color, style = MaterialTheme.typography.bodySmall)
            Canvas(Modifier.fillMaxWidth().height(5.dp)) {
                val left = ((startAt - start).toFloat() / duration).coerceIn(0f, 1f) * size.width
                val length = ((elapsed ?: 0).toFloat() / duration * size.width).coerceAtLeast(2.dp.toPx())
                drawLine(color.copy(alpha = .16f), Offset(0f, center.y), Offset(size.width, center.y), size.height)
                drawLine(color, Offset(left, center.y), Offset(minOf(size.width, left + length), center.y), size.height)
            }
            if (expanded) {
                span.text("statusMessage")?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                listOf("input", "output", "metadata").forEach { key ->
                    span[key]?.takeUnless { it == JsonNull }?.let { value ->
                        Text(key, style = MaterialTheme.typography.labelLarge)
                        Text((span.text(key) ?: value.toString()).take(32768), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        }
    }
}

private fun time(value: String?): Long = value?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() } ?: 0
private fun tokenCount(span: JsonObject): Long? {
    val usage = span.obj("usageDetails") ?: span.obj("usage") ?: return null
    fun count(key: String) = (usage[key] as? JsonPrimitive)?.longOrNull
    val input = count("input")
    val output = count("output")
    return count("total") ?: if (input == null && output == null) null else (input ?: 0) + (output ?: 0)
}
