package org.agentteams.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import org.agentteams.mobile.core.*
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal val TaskStage.boardGroup: TaskStage get() = when (this) {
    TaskStage.FAILED, TaskStage.PAUSED -> TaskStage.BLOCKED
    TaskStage.ASSIGNED, TaskStage.REVISION -> TaskStage.ACTIVE
    else -> this
}

private val boardOrder = listOf(TaskStage.BLOCKED, TaskStage.REVIEW, TaskStage.ACTIVE,
    TaskStage.PENDING, TaskStage.COMPLETED, TaskStage.CANCELLED, TaskStage.UNKNOWN)

@Composable private fun StageName(stage: TaskStage, small: Boolean) {
    val (icon, color) = when (stage) {
        TaskStage.BLOCKED -> Icons.Outlined.Block to MaterialTheme.colorScheme.error
        TaskStage.REVIEW -> Icons.Outlined.Schedule to Color(0xffce840a)
        TaskStage.ACTIVE -> Icons.Outlined.Timelapse to Color(0xff3888c7)
        TaskStage.COMPLETED -> Icons.Outlined.CheckCircle to Color(0xff19b768)
        TaskStage.CANCELLED -> Icons.Outlined.Cancel to MaterialTheme.colorScheme.onSurfaceVariant
        else -> Icons.Outlined.RadioButtonUnchecked to MaterialTheme.colorScheme.onSurfaceVariant
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(icon, null, Modifier.size(if (small) 13.dp else 16.dp), tint = color)
        val title = when (stage) {
            TaskStage.BLOCKED -> "受阻或暂停"
            TaskStage.PENDING -> "待开始"
            else -> stage.label
        }
        Text(if (small) "$title 0" else title, fontSize = if (small) 12.sp else 16.sp,
            fontWeight = if (small) FontWeight.Normal else FontWeight.SemiBold,
            color = if (small) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
    }
}

@Composable internal fun StatusBoard(
    state: AppState, tasks: List<BoardTask>, rows: Map<BoardTask, List<BoardTask>>, filtered: Boolean,
    loadMeta: (suspend (BoardTask) -> TaskMetadata)?, actionModel: AppViewModel?, open: (String) -> Unit,
) {
    val groups = tasks.groupBy { it.stage.boardGroup }
    val stages = boardOrder.filter { it in groups }
    val empty = boardOrder.filter { it !in groups && it != TaskStage.UNKNOWN }
    val density = LocalDensity.current
    val colors = MaterialTheme.colorScheme
    val heights = remember { mutableStateMapOf<TaskStage, Int>() }
    Column(Modifier.fillMaxSize().background(if (isSystemInDarkTheme()) colors.surfaceContainer else Color(0xfff6f7f8))
        .padding(horizontal = 14.dp)) {
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val columns = when {
                density.fontScale > 1.5f || maxWidth < 244.dp -> 1
                density.fontScale > 1.15f || maxWidth < 320.dp -> 2
                else -> 3
            }
            var free = constraints.maxHeight - with(density) { (12 + 54 * stages.size).dp.roundToPx() }
            val bonus = mutableSetOf<TaskStage>()
            if (columns > 1 && stages.all { it in heights }) {
                free -= stages.sumOf { heights.getValue(it) }
                for (stage in stages) {
                    val needed = heights.getValue(stage) + with(density) { 9.dp.roundToPx() }
                    if (groups.getValue(stage).size > columns && free >= needed) {
                        bonus.add(stage)
                        free -= needed
                    }
                }
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 12.dp)) {
                if (stages.isEmpty()) item {
                    Text(when {
                        state.loading -> "正在加载任务…"
                        state.resourceErrors.any { it.startsWith("任务") } -> "任务加载失败，请刷新"
                        filtered -> "无筛选结果"
                        else -> "暂无任务"
                    }, Modifier.padding(vertical = 16.dp))
                }
                for (stage in stages) {
                    val group = groups.getValue(stage)
                    val limit = if (stage in bonus) 2 * columns else columns
                    val scrollRows = group.size > limit && stage in heights
                    val chunks = (if (scrollRows) group else group.take(limit)).chunked(columns)
                    item(key = stage.name) {
                        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                            Row(Modifier.semantics { heading() }) { StageName(stage, false) }
                            Text(group.size.toString(), Modifier.padding(start = 6.dp), color = colors.onSurfaceVariant, fontSize = 14.sp)
                        }
                    }
                    val tileRow: @Composable (Int, List<BoardTask>) -> Unit = { index, chunk ->
                        Row(Modifier.fillMaxWidth().padding(bottom = if (index == chunks.lastIndex) 6.dp else 9.dp)
                            .onSizeChanged { if (index == 0) heights[stage] = it.height },
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            val count = minOf(columns, group.size)
                            chunk.forEach { task ->
                                key(task.id) {
                                    TaskActionAnchor(Modifier.weight(1f), task, state, actionModel) { selected, press ->
                                        BoardTile(Modifier.fillMaxWidth(), task, rows[task].orEmpty(), state.taskIndexComplete,
                                            count > 1, loadMeta, open, selected, press)
                                    }
                                }
                            }
                            repeat(count - chunk.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                    if (scrollRows) {
                        item(key = "scroll:" + stage.name) {
                            val rowHeight = with(density) { heights.getValue(stage).toDp() }
                            val height = if (limit > columns) rowHeight * 2 + 9.dp else rowHeight
                            LazyColumn(Modifier.fillMaxWidth().height(height).testTag("board.scroll." + stage.name)) {
                                itemsIndexed(chunks, key = { _, chunk -> chunk.first().id }) { i, chunk -> tileRow(i, chunk) }
                            }
                        }
                    } else {
                        itemsIndexed(chunks, key = { _, chunk -> "row:" + chunk.first().id }) { i, chunk -> tileRow(i, chunk) }
                    }
                }
            }
        }
        if (empty.isNotEmpty() && !filtered && state.taskIndexComplete && state.resourceErrors.none { it.startsWith("任务") }) {
            Surface(Modifier.fillMaxWidth().padding(vertical = 10.dp), shape = RoundedCornerShape(12.dp),
                border = BorderStroke(1.dp, colors.outlineVariant)) {
                Column(Modifier.padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val width = if (density.fontScale > 1.15f) 2 else if (empty.size > 4) 3 else 4
                    empty.chunked(width).forEach { line ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                            line.forEach { StageName(it, true) }
                        }
                    }
                }
            }
        }
    }
}

private val stamp = DateTimeFormatter.ofPattern("MM/dd HH:mm")
internal fun taskStamp(value: String?): String? = runCatching {
    stamp.format(Instant.parse(value).atZone(ZoneId.systemDefault()))
}.getOrNull()

@Composable internal fun TaskElapsed(task: BoardTask, detail: TaskMetadata?, small: Boolean) {
    val active = task.stage.boardGroup == TaskStage.ACTIVE
    val now by produceState(Instant.now(), active) {
        while (active) {
            value = Instant.now()
            delay(1000)
        }
    }
    Text((if (active) "已用 " else "耗时 ") + (task.boardElapsed(detail, now) ?: "—"),
        fontSize = if (small) 12.sp else 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium)
}

@Composable private fun BoardTile(
    modifier: Modifier, task: BoardTask, children: List<BoardTask>, complete: Boolean, small: Boolean,
    loadMeta: (suspend (BoardTask) -> TaskMetadata)?, open: (String) -> Unit,
    selected: Boolean, longPress: (() -> Unit)?,
) {
    val colors = MaterialTheme.colorScheme
    val detail by produceState<TaskMetadata?>(null, task.id, task.status, task.created, task.finished) {
        value = null
        val needsEnd = task.stage.boardGroup in setOf(TaskStage.COMPLETED, TaskStage.CANCELLED, TaskStage.BLOCKED, TaskStage.REVIEW)
        if (loadMeta != null && (task.created.isBlank() || (needsEnd && task.finished == null))) {
            try {
                value = loadMeta(task).takeIf { (it.task_id == null || it.task_id == task.taskId) &&
                    (it.team_id.isBlank() || it.team_id == task.teamId) && (it.project_id.isBlank() || it.project_id == task.projectId) }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* Missing metadata must not hide the card. */ }
        }
    }
    val created = taskStamp(task.created) ?: taskStamp(detail?.created_at)
    val date = created?.let { "创建 $it" } ?: "创建时间未知"
    val team = task.teamId.ifEmpty { task.assignee.ifEmpty { "未分配" } }
    val accent = colors.tertiary
    Surface(modifier = modifier, shape = RoundedCornerShape(12.dp),
        color = if (selected) colors.tertiaryContainer else colors.surface,
        border = BorderStroke(1.dp, if (selected) accent else colors.outlineVariant), shadowElevation = 1.dp) {
        Column(Modifier.combinedClickable(onClick = { open(task.id) }, onLongClickLabel = "任务操作",
            onLongClick = longPress).padding(if (small) 10.dp else 14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                Icon(Icons.Outlined.People, null, Modifier.size(12.dp), tint = colors.onSurfaceVariant)
                Text(team, Modifier.weight(1f), fontSize = 11.sp, lineHeight = 14.sp, color = colors.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!small) Text(date, color = colors.onSurfaceVariant, fontSize = 12.sp)
            }
            Text(task.title, fontSize = if (small) 13.sp else 16.sp, fontWeight = FontWeight.Medium,
                lineHeight = if (small) 18.sp else 21.sp, minLines = if (small) 3 else 1,
                maxLines = if (small) 3 else 4, overflow = TextOverflow.Ellipsis)
            if (task.stage.boardGroup == TaskStage.BLOCKED || task.stage == TaskStage.REVISION) {
                val step = children.firstOrNull { it.stage.boardGroup == TaskStage.BLOCKED }
                val message = if (task.stage == TaskStage.PAUSED) listOfNotNull(task.stage.label, task.persist?.reason).joinToString(" · ")
                    else step?.title ?: task.stage.label
                Text(message, fontSize = 12.sp, color = colors.error, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            val done = children.count { it.stage == TaskStage.COMPLETED }
            val total = if (complete) children.size else 0
            if (total > 0) LinearProgressIndicator(progress = { done.toFloat() / total },
                modifier = Modifier.fillMaxWidth().height(3.dp), color = Color(0xff19b768), trackColor = colors.outlineVariant,
                gapSize = 0.dp, drawStopIndicator = {})
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                val percent = if (!small && total > 0) " · ${(done * 100 + total / 2) / total}%" else ""
                Text(if (total > 0) "子任务 $done/$total$percent" else task.assignee, Modifier.weight(1f),
                    fontSize = 11.sp, lineHeight = 14.sp, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!small) TaskElapsed(task, detail, false)
            }
            if (small) {
                TaskElapsed(task, detail, true)
                Text(date, fontSize = 10.sp, lineHeight = 14.sp, color = colors.onSurfaceVariant)
            }
        }
    }
}

@Composable internal fun TaskActionAnchor(
    modifier: Modifier, task: BoardTask, state: AppState, model: AppViewModel?,
    content: @Composable (Boolean, (() -> Unit)?) -> Unit,
) {
    var selected by remember(task.id) { mutableStateOf(false) }
    Box(modifier) {
        content(selected, if (model == null) null else ({ selected = true }))
        if (selected && model != null) {
            val close = { selected = false }
            val gap = with(LocalDensity.current) { 6.dp.roundToPx() }
            var pointer by remember { mutableStateOf<IntOffset?>(null) }
            val placement = remember(gap) { CardPosition(gap) { pointer = it } }
            Popup(popupPositionProvider = placement, onDismissRequest = close, properties = PopupProperties(focusable = true)) {
                val surface = MaterialTheme.colorScheme.surface
                Box(Modifier.drawBehind {
                    pointer?.let { tip ->
                        val center = androidx.compose.ui.geometry.Offset(tip.x.toFloat(), tip.y.toFloat())
                        rotate(45f, pivot = center) {
                            drawRect(surface, center - androidx.compose.ui.geometry.Offset(5.dp.toPx(), 5.dp.toPx()),
                                androidx.compose.ui.geometry.Size(10.dp.toPx(), 10.dp.toPx()))
                        }
                    }
                }) {
                    TaskDetails(task, state, model, close)
                }
            }
        }
    }
}

private class CardPosition(val gap: Int, val pointer: (IntOffset) -> Unit) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection,
        popupContentSize: IntSize): IntOffset {
        val left = anchorBounds.center.x - popupContentSize.width / 2
        val below = anchorBounds.bottom + gap
        val top = if (below + popupContentSize.height <= windowSize.height) below
            else anchorBounds.top - gap - popupContentSize.height
        val x = left.coerceIn(gap, maxOf(gap, windowSize.width - popupContentSize.width - gap))
        pointer(IntOffset(anchorBounds.center.x - x, if (top == below) gap else popupContentSize.height - gap))
        return IntOffset(x, top.coerceAtLeast(gap))
    }
}

@Composable internal fun TaskQuickBar(canChat: Boolean, canArchive: Boolean, canCancel: Boolean, canDelete: Boolean,
    loading: Boolean, message: String?, chat: () -> Unit, archive: () -> Unit, cancel: () -> Unit, delete: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(Modifier.padding(8.dp), shape = RoundedCornerShape(14.dp), shadowElevation = 5.dp) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (loading) {
                CircularProgressIndicator(Modifier.padding(14.dp).size(20.dp))
            } else if (message != null || !(canChat || canArchive || canCancel || canDelete)) {
                Text(message ?: "暂无可用操作", Modifier.padding(12.dp))
            } else {
                @Composable fun action(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector,
                    color: Color, click: () -> Unit) {
                    Row(Modifier.clickable(onClick = click).heightIn(min = 48.dp).padding(horizontal = 13.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        Icon(icon, null, Modifier.size(17.dp), tint = color)
                        Text(label, color = color, fontSize = 14.sp)
                    }
                }
                if (canChat) action("协作", Icons.Outlined.ChatBubbleOutline, colors.tertiary, chat)
                if (canArchive) {
                    if (canChat) VerticalDivider(Modifier.height(16.dp))
                    action("归档", Icons.Outlined.Inventory2, colors.onSurface, archive)
                }
                if (canCancel) {
                    if (canChat || canArchive) VerticalDivider(Modifier.height(16.dp))
                    action("取消", Icons.Outlined.Cancel, colors.error, cancel)
                }
                if (canDelete) {
                    if (canChat || canArchive || canCancel) VerticalDivider(Modifier.height(16.dp))
                    action("删除", Icons.Outlined.Delete, colors.error, delete)
                }
            }
        }
    }
}
