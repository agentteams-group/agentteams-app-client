@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Chat
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import java.time.Instant
import org.agentteams.mobile.core.*

@Composable fun TaskBoardScreen(
    state: AppState, consume: (VoiceTarget) -> Unit = {}, query: String = "",
    byProject: Boolean = false, sort: Boolean = false,
    loadMeta: (suspend (BoardTask) -> TaskMetadata)? = null,
    actionModel: AppViewModel? = null,
    openTask: (String) -> Unit,
) {
    var collapsed by rememberSaveable { mutableStateOf(emptyList<String>()) }
    val archived = state.archivedRooms.map { it.room_id }.toSet()
    var selected by rememberSaveable { mutableStateOf("") }
    val all = remember(state.tasks, archived) { boardRows(state.tasks, archived, "") }
    val rows = remember(all, query) { if (query.isBlank()) all else boardRows(state.tasks, archived, query) }
    val sorted = sortedTasks(all.keys.toList(), state, sort)
    val ordered = remember(sorted, sort, byProject) {
        if (byProject && sort) sorted.sortedWith(compareBy({ it.projectTitle }, { it.teamId })) else sorted
    }
    val projects = remember(ordered) { ordered.associate { it.projectGroup to it.projectLabel } }
    if (selected.isNotEmpty() && selected !in projects && !state.loading && state.taskIndexComplete &&
        state.resourceErrors.none { it.startsWith("任务") }) {
        LaunchedEffect(selected) { selected = "" }
    }
    var stage by rememberSaveable { mutableStateOf("") }
    var owner by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(state.voice) {
        val target = state.voice?.takeIf { it.page == "board" } ?: return@LaunchedEffect
        selected = ""
        collapsed = emptyList()
        stage = target.scope.takeUnless { it in setOf("reset_board","by_project","by_status") }.orEmpty()
        owner = target.id
        consume(target)
    }
    val visible = ordered.filter { task ->
        task in rows && when (stage) {
            "active" -> task.stage in setOf(TaskStage.ACTIVE, TaskStage.ASSIGNED, TaskStage.REVISION)
            "blocked" -> task.stage.boardGroup == TaskStage.BLOCKED
            "review" -> task.stage == TaskStage.REVIEW
            "assignee" -> task.assignee == owner
            else -> true
        }
    }
    val groups = visible.filter { selected.isEmpty() || it.projectGroup == selected }.groupBy { it.projectGroup }
    Column(Modifier.fillMaxSize()) {
        if (stage.isNotEmpty()) {
            val label = when (stage) {
                "active" -> "进行中"
                "blocked" -> "受阻"
                "review" -> "待验收"
                else -> "负责人 $owner"
            }
            TextButton(onClick = { stage = ""; owner = "" }) { Text("$label · 清除筛选") }
        }
        if (!byProject) {
            StatusBoard(state, visible, rows, query.isNotBlank() || stage.isNotEmpty(), loadMeta, actionModel, openTask)
            return@Column
        }
        if (projects.size > 1 || selected.isNotEmpty()) {
            val label = if (selected.isEmpty()) "全部项目" else projects[selected] ?: "正在同步项目"
            TaskFilter(label, listOf("" to "全部项目") + projects.toList()) { selected = it }
        }
        LazyColumn(Modifier.padding(horizontal = 16.dp)) {
            if (groups.isEmpty()) item {
                Text(when {
                    state.loading -> "正在加载任务…"
                    state.resourceErrors.any { it.startsWith("任务") } -> "任务加载失败，请刷新"
                    query.isBlank() -> "暂无任务"
                    else -> "无筛选结果"
                }, Modifier.padding(vertical = 16.dp))
            }
            groups.forEach { (key, items) ->
                val sample = items.first()
                val title = sample.projectLabel
                if (selected.isEmpty()) item {
                    Row(Modifier.fillMaxWidth().semantics {
                        heading()
                        stateDescription = if (key in collapsed) "已收起" else "已展开"
                    }.clickable { collapsed = if (key in collapsed) collapsed - key else collapsed + key }
                        .heightIn(min = 48.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Text(if (key in collapsed) "▸ $title" else title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                        Text(items.size.toString(), style = MaterialTheme.typography.bodySmall)
                    }
                }
                if (selected.isNotEmpty() || key !in collapsed) items(items, key = { it.id }) { task ->
                    val children = rows[task].orEmpty()
                    val progress = if (children.isEmpty() || !state.taskIndexComplete) "" else " · ${children.count { it.stage == TaskStage.COMPLETED }}/${children.size}"
                    val owner = task.assignee.removePrefix("@").substringBefore(':')
                    val step = task.currentStep(children)
                    val team = task.teamId.takeIf { it.isNotEmpty() }
                    val detail = if (step != null) "${step.stage.label} · ${step.title}" else task.projectTitle
                    val subtitle = listOfNotNull("$owner$progress", team, detail.takeIf { it.isNotBlank() }).joinToString(" · ")
                    TaskActionAnchor(Modifier.fillMaxWidth(), task, state, actionModel) { selectedRow, press ->
                        val tint = if (selectedRow) MaterialTheme.colorScheme.tertiaryContainer else Color.Transparent
                        Box(Modifier.background(tint, RoundedCornerShape(12.dp))) {
                            SummaryRow(task.title, subtitle, task.stage.label, account = state.taskAvatar(task), longPress = press) {
                                openTask(task.id)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable internal fun sortedTasks(tasks: List<BoardTask>, state: AppState, byName: Boolean) =
    remember(tasks, state.matrix.rooms, byName) {
        if (byName) tasks.sortedBy { it.title } else {
            val rooms = state.matrix.rooms.mapValues { (_, room) ->
                room.events.values.filter { it.type == "m.room.message" }.maxOfOrNull { it.origin_server_ts } ?: 0L
            }
            val times = tasks.associate { it.id to it.activityTime(rooms) }
            tasks.sortedByDescending { times[it.id] }
        }
    }

internal val BoardTask.projectGroup get() = "$teamId/$projectId"
internal val BoardTask.projectLabel get() = listOf(teamId, projectTitle).filter { it.isNotEmpty() }.joinToString(" · ")

@Composable internal fun TaskFilter(label: String, choices: List<Pair<String, String>>, select: (String) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { menu = true }, modifier = Modifier.semantics {
            stateDescription = if (menu) "已展开" else "已收起"
        }) {
            Icon(Icons.Default.ArrowDropDown, null, Modifier.size(18.dp))
            Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            choices.forEach { (id, title) -> DropdownMenuItem(text = { Text(title) }, onClick = { select(id); menu = false }) }
        }
    }
}

@Composable internal fun StepProgress(steps: List<BoardTask>, complete: Boolean) {
    if (steps.isEmpty()) return
    val done = steps.count { it.stage == TaskStage.COMPLETED }
    if (!complete) {
        Text("已完成 $done 步 · 部分任务暂未同步")
        return
    }
    Text("已完成 $done / ${steps.size} 步")
    LinearProgressIndicator({ done.toFloat() / steps.size }, Modifier.fillMaxWidth().padding(top = 6.dp), color = MaterialTheme.colorScheme.tertiary)
}

@Composable fun TaskDetailScreen(task: BoardTask?, state: AppState, model: AppViewModel) {
    BackHandler(onBack = model::back)
    Scaffold(topBar = { TopAppBar(expandedHeight = 52.dp, title = { Text("任务详情", style = MaterialTheme.typography.titleSmall) }, navigationIcon = {
        IconButton(onClick = model::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
    }) }) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            if (task != null) TaskDetails(task, state, model)
            else TaskScroll {
                val attempt = state.tasks.previousAttemptById(state.selectedTask)
                if (attempt == null) Text("任务已更新，返回看板查看最新任务。")
                else AttemptDetails(attempt, model)
            }
            VoiceDock(state, model, "task")
        }
    }
}

@Composable private fun TaskScroll(overview: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    val scroll = rememberScrollState()
    // The initial layout lacks the asynchronous spec, results and files.
    var restore by remember { mutableIntStateOf(scroll.value) }
    LaunchedEffect(scroll.maxValue, scroll.isScrollInProgress) {
        if (scroll.isScrollInProgress) restore = 0
        if (restore > 0 && scroll.maxValue != Int.MAX_VALUE && scroll.maxValue >= restore) {
            scroll.scrollTo(restore)
            restore = 0
        }
    }
    val background = if (!overview) Color.Transparent else if (isSystemInDarkTheme()) MaterialTheme.colorScheme.surfaceContainer else Color(0xfff6f7f8)
    Column(Modifier.fillMaxSize().background(background).verticalScroll(scroll).padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(9.dp), content = content)
}

@Composable internal fun TaskPage(page: Int, content: @Composable (Int) -> Unit) {
    val pages = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
    // A Markdown AndroidView must leave the composition before another tab takes its place.
    key(page) {
        pages.SaveableStateProvider(page) { content(page) }
    }
}

@Composable internal fun TaskTabs(page: Int, select: (Int) -> Unit, actions: @Composable RowScope.() -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
        val scale = androidx.compose.ui.platform.LocalDensity.current.fontScale
        val names = listOf("概要", "拓扑", "事件")
        if (maxWidth < 144.dp + maxOf(144.dp, (72 * scale + 60).dp)) {
            Column {
                Tabs(names, page, divider = false, select = select)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, content = actions)
            }
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Tabs(names, page, divider = false, select = select)
            Row(content = actions)
        }
    }
    HorizontalDivider()
}

@Composable private fun DetailPanel(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant), shadowElevation = 1.dp) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable internal fun TaskDescription(task: BoardTask, meta: TaskMetadata?) {
    var expanded by rememberSaveable(task.id) { mutableStateOf(false) }
    val spec = meta?.spec?.takeIf(String::isNotBlank) ?: task.summary?.takeIf(String::isNotBlank)
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
        Column {
            Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }
                .semantics { stateDescription = if (expanded) "已展开" else "已折叠" }
                .heightIn(min = 52.dp).padding(horizontal = 14.dp),
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Text(if (spec == null) "任务信息" else "任务说明", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                Icon(if (expanded) Icons.Outlined.ExpandMore else Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                    null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (expanded) {
                Column(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    spec?.let { MarkdownText(it) }
                    if (task.dependencies.isNotEmpty()) Text("前置依赖 · " + task.dependencies.joinToString())
                    SelectionContainer {
                        Column {
                            Text("任务编号 · ${task.taskId}", style = MaterialTheme.typography.bodySmall)
                            if (task.runId.isNotBlank() && task.runId != task.taskId) Text("Run ID · ${task.runId}", style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            }
        }
    }
}

// A nested detail page shares its topology with the root. Only number its own descendants.
internal class TaskStepOrder(graph: List<List<BoardTask>>, children: List<BoardTask>) {
    data class Row(val node: BoardTask, val number: Int)

    val rows: List<Row>
    val hasParallel: Boolean

    init {
        val ids = children.mapTo(mutableSetOf()) { it.id }
        val layers = graph.map { layer -> layer.filter { it.id in ids } }.filter { it.isNotEmpty() }
        val placed = mutableSetOf<String>()
        var valid = layers.size > 1
        for (layer in graph) {
            // Cycles and missing dependencies are kept visible, but cannot establish parallelism.
            if (layer.any { !placed.containsAll(it.dependencies) || (it.parentTaskId != null && it.parentTaskId !in placed) }) valid = false
            placed.addAll(layer.map { it.taskId })
        }
        hasParallel = valid && layers.any { it.size > 1 }
        rows = buildList {
            layers.forEachIndexed { index, layer ->
                for (node in layer) add(Row(node, if (hasParallel) index + 1 else size + 1))
            }
        }
    }
}

@Composable internal fun TaskNodeList(order: TaskStepOrder, open: (String) -> Unit) {
    DetailPanel {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("子任务", style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
            if (order.hasParallel) Text("同号可并行", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        order.rows.forEachIndexed { index, row ->
            val child = row.node
            if (index > 0) HorizontalDivider()
            Row(Modifier.fillMaxWidth().clickable { open(child.id) }.heightIn(min = 48.dp),
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(row.number.toString().padStart(2, '0'), style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(child.title, style = MaterialTheme.typography.bodyMedium)
                    if (child.assignee.isNotBlank()) Text(child.assignee.removePrefix("@").substringBefore(':'),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Text(child.stage.label, style = MaterialTheme.typography.labelMedium, color = child.stage.color())
                Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable internal fun TaskOverviewCard(task: BoardTask, state: AppState, children: List<BoardTask>, meta: TaskMetadata?, open: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val stageColor = task.stage.color()
    val done = children.count { it.stage == TaskStage.COMPLETED }
    val total = children.size
    DetailPanel {
        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Text(task.projectLabel, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            Text(task.stage.label, Modifier.background(stageColor.copy(alpha = 0.09f), RoundedCornerShape(20.dp))
                .padding(horizontal = 9.dp, vertical = 4.dp), color = stageColor, style = MaterialTheme.typography.labelMedium)
        }
        Text(task.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge.copy(
            lineBreak = androidx.compose.ui.text.style.LineBreak.Heading))
        fun account(value: String?) = value?.takeIf { it.isNotBlank() }?.let { "@" + it.removePrefix("@").substringBefore(':') }
        val admin = state.teams.firstOrNull { it.matches(task.teamId) }?.admin
        val person = account(admin?.matrixUserID ?: admin?.matrixUserId ?: admin?.name)
        val source = account(meta?.initiatedBy)
        Text(if (person != null && person == source) "负责人兼发起人 $person"
            else "负责人 " + (person ?: "未指定") + (source?.let { "  ·  发起人 $it" } ?: ""),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Avatar(task.assignee, true, state.taskAvatar(task))
            Text("负责 Agent " + (account(meta?.assigned_to ?: task.assignee) ?: "未分配"), Modifier.weight(1f),
                style = MaterialTheme.typography.bodyMedium)
            (taskStamp(task.created) ?: taskStamp(meta?.created_at))?.let {
                Text("创建 $it", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
        }
        if (total > 0 && state.taskIndexComplete) {
            LinearProgressIndicator(progress = { done.toFloat() / total }, modifier = Modifier.fillMaxWidth().height(4.dp),
                color = Color(0xff19b768), trackColor = colors.outlineVariant, gapSize = 0.dp, drawStopIndicator = {})
        }
        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            if (total > 0) {
                val label = if (state.taskIndexComplete) "子任务 · $done / $total   ${(done * 100 + total / 2) / total}%"
                    else "已完成 $done 步 · 部分任务暂未同步"
                Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            }
            if (task.stage == TaskStage.REVIEW && meta?.executionTime != null) {
                Text("执行耗时 ${meta.executionTime}", style = MaterialTheme.typography.bodySmall)
            } else TaskElapsed(task, meta, false)
        }
        if (task.stage.boardGroup in setOf(TaskStage.ACTIVE, TaskStage.BLOCKED, TaskStage.REVIEW)) {
            val step = children.firstOrNull { it.stage.boardGroup == TaskStage.BLOCKED } ?: task.currentStep(children)
            if (step != null) {
                HorizontalDivider()
                val color = if (step.stage == TaskStage.ACTIVE && !isSystemInDarkTheme()) Color(0xff266da8) else step.stage.color()
                Row(Modifier.fillMaxWidth().clickable { open(step.id) }.heightIn(min = 48.dp),
                    verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                    Text("${step.stage.label} · ${step.title}", Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = color)
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(16.dp), tint = colors.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable private fun TaskResult(stage: TaskStage, meta: TaskMetadata?, showTime: Boolean = true) {
    if (meta == null) return
    val result = when (val code = meta.result_status) {
        "SUCCESS" -> "成功"
        "SUCCESS_WITH_NOTES" -> "成功，附说明"
        "REVISION_NEEDED" -> "需修订"
        "BLOCKED" -> "阻塞"
        "INTERRUPTED" -> "已中断"
        "FAILED", "FAILURE" -> "失败"
        else -> code
    }
    val duration = when {
        !showTime -> null
        meta.elapsed != null -> "耗时 ${meta.elapsed}"
        stage == TaskStage.ACTIVE -> {
            val running by produceState(meta.activeElapsed(Instant.now()), meta) {
                while (value != null) {
                    delay(1000)
                    value = meta.activeElapsed(Instant.now())
                }
            }
            running?.let { "已用时 $it" }
        }
        else -> meta.executionTime?.let { "执行耗时 $it" }
    }
    val outcome = result?.takeIf { it != stage.label }?.let { if (stage == TaskStage.REVIEW) "提交结果 · $it" else it }
    val details = listOfNotNull(outcome, duration)
    if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodySmall)
}

@Composable private fun AttemptDetails(attempt: BoardTask, model: AppViewModel) {
    var detail by remember(attempt.id) { mutableStateOf<TaskMetadata?>(null) }
    var failed by remember(attempt.id) { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt.id, retry) {
        failed = false
        try { detail = model.taskMeta(attempt) }
        catch (e: Exception) { if (e is CancellationException) throw e; failed = true }
    }
    val previous = detail?.let(attempt::withAttemptDetails)
    when {
        failed -> {
            ErrorBanner("无法读取返工前记录")
            Action("重试") { retry++ }
        }
        detail == null -> LinearProgressIndicator(Modifier.fillMaxWidth())
        previous == null -> Text("返工前记录不可用")
        else -> {
            Text("返工前记录 · ${previous.stage.label}", color = previous.stage.color(), style = MaterialTheme.typography.bodySmall)
            Text(previous.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)
            Text("${previous.projectLabel} · ${previous.assignee}", style = MaterialTheme.typography.bodySmall)
            TaskResult(previous.stage, detail)
            (detail?.result_summary ?: detail?.summary)?.let { SectionTitle("执行结果"); MarkdownText(it) }
            detail?.reviewNote?.let { SectionTitle("验收意见"); MarkdownText(it) }
            TaskTimeline(previous, detail?.copy(task_review = null), emptyList(), model)
        }
    }
}

@Composable internal fun TaskDetails(indexed: BoardTask, state: AppState, model: AppViewModel, closeBar: (() -> Unit)? = null) {
    var meta by remember(indexed.id, indexed.status) { mutableStateOf<TaskMetadata?>(null) }
    val task = indexed.withMetadata(meta)
    var files by remember(indexed.id) { mutableStateOf<List<TaskFile>?>(null) }
    var workbench by rememberSaveable(indexed.id) { mutableStateOf<TaskWorkbench?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var selectedFile by rememberSaveable(task.id) { mutableStateOf<String?>(null) }
    var filesError by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewRequest?>(null) }
    var working by remember { mutableStateOf(false) }
    var cancellation by remember { mutableStateOf<String?>(null) }
    var reason by rememberSaveable { mutableStateOf("") }
    var cancel by remember { mutableStateOf(false) }
    var showTrace by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val graph = remember(task, state.tasks) { taskTopology(task, state.tasks) }
    val children = remember(task, state.tasks) { task.subtasks(state.tasks) }
    val targets = children.ifEmpty { listOf(task) }
    val rooms = targets.mapNotNull { it.executionRoomId }
    val archiveIds = if (rooms.size == targets.size) rooms.distinct() else emptyList()
    val roomArchives = state.archivedRooms.filter { it.room_id in archiveIds }
    var archives by remember(archiveIds) { mutableStateOf<Map<String, ArchiveStatus>>(emptyMap()) }
    var archiveReady by remember(archiveIds, roomArchives) { mutableStateOf(false) }
    var archive by remember(archiveIds, roomArchives, archives) { mutableStateOf(false) }
    val active = (children + task).any { it.stage !in setOf(TaskStage.CANCELLED, TaskStage.COMPLETED, TaskStage.FAILED) }
    val canArchive = archiveIds.isNotEmpty() && archiveIds.all { archives[it]?.let { room -> room.is_task_room && room.can_archive } == true }
    val archived = archiveIds.isNotEmpty() && archiveIds.all { archives[it]?.archived == true }
    val canCancel = task.canCancel && (state.profile?.isPlatformAdmin == true ||
        state.teams.any { it.matches(task.teamId) && it.isAdmin(state.profile, state.session?.userId) })
    suspend fun archiveStatus() {
        archives = archiveIds.mapNotNull { id ->
            try { id to model.archiveStatus(id) }
            catch (failure: ApiException) { if (failure.status == 404) null else throw failure }
        }.toMap()
        archiveReady = true
    }
    fun perform(action: suspend () -> Unit) {
        working = true; error = null
        scope.launch {
            try { action() }
            catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
            finally { working = false }
        }
    }
    if (closeBar == null || state.session != null) LaunchedEffect(indexed.id, indexed.status) {
        try {
            val detail = model.taskMeta(indexed)
            meta = detail
            if (indexed.status != indexed.withMetadata(detail).status) model.refresh()
        }
        catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            if ((failure as? ApiException)?.status != 404) error = failure.localizedMessage
        }
    }
    if (closeBar == null && task.kind == "main" && active && !working) LaunchedEffect(task.id, meta?.persist?.generation) {
        while (true) {
            delay(if (meta?.persist == null) 15000L else 5000L)
            try { meta = model.taskMeta(indexed) }
            catch (failure: CancellationException) { throw failure }
            catch (_: Exception) { error = "任务状态刷新失败，将自动重试" }
        }
    }
    if (closeBar == null) LaunchedEffect(task.id, task.status) {
        try { files = model.taskFiles(task) }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; filesError = failure.localizedMessage }
    }
    LaunchedEffect(archiveIds, roomArchives) {
        try { archiveStatus() }
        catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            archives = emptyMap()
            error = failure.localizedMessage
        }
    }
    var page by rememberSaveable { mutableIntStateOf(0) }
    if (closeBar == null) LaunchedEffect(state.voice) {
        val target = state.voice?.takeIf { it.page == "task" && it.id == indexed.id } ?: return@LaunchedEffect
        page = when (target.scope) {
            "topology" -> 1
            "events" -> 2
            else -> 0
        }
        model.consumeVoice(target)
    }
    var nodeId by rememberSaveable { mutableStateOf(task.id) }
    val node = graph.flatten().firstOrNull { it.id == nodeId } ?: task
    val collaboration = task.executionRoomId ?: meta?.executionRoomId
    val source = (task.sourceRoomId ?: meta?.originRoomId)
        ?.takeIf { it in state.matrix.rooms && it !in state.deletedRooms && state.canAccessRoom(it) }
    val origin = source?.let { meta?.originEvent(it) }
    val deletable = archiveIds.singleOrNull()?.takeIf { archived && archiveReady && state.deletionBlock(it) == null }
    var menu by remember { mutableStateOf(false) }
    var deleting by remember(deletable) { mutableStateOf(false) }
    val canChat = collaboration != null && collaboration in state.matrix.rooms && collaboration !in state.deletedRooms &&
        state.canAccessRoom(collaboration) && !state.archived(collaboration) && archives[collaboration]?.archived != true
    val showChat = collaboration != null && collaboration !in state.deletedRooms &&
        !state.archived(collaboration) && archives[collaboration]?.archived != true
    val openFile: (TaskFile) -> Unit = { file ->
        if (!working) {
            selectedFile = file.name
            preview = model.taskPreview(task, file)
        }
    }
    val enterChat: () -> Unit = {
        if (collaboration != null && canChat) {
            closeBar?.invoke()
            model.openRoom(collaboration, task.title)
        } else if (collaboration != null) {
            error = when (collaboration) {
                in state.matrix.invites -> "已收到协作房间邀请，请先接受邀请"
                in state.matrix.rooms -> "暂时无法访问协作房间，请检查访问权限"
                else -> "你可以查看任务，但尚未加入协作房间。请联系团队负责人邀请你加入。"
            }
        }
    }
    if (deleting && deletable != null) {
        DeleteRoomDialog(state.archivedRooms.first { it.room_id == deletable }, state, { deleting = false }) {
            perform { model.deleteArchived(deletable); if (closeBar != null) closeBar() else model.back() }
        }
    }
    if (cancel && canCancel) AlertDialog(onDismissRequest = { cancel = false }, title = { Text("取消任务") },
        text = { Column {
            Text("取消后保留已完成的结果。")
            OutlinedTextField(reason, { reason = it }, label = { Text("取消原因（必填）") })
        } },
        confirmButton = { TextButton(enabled = reason.isNotBlank(), onClick = {
            cancel = false
            perform {
                val projection = model.cancelTask(task, reason.trim())
                cancellation = if (projection == "pending") "主任务已取消，执行节点正在同步。已完成的结果会保留。"
                    else "已提交取消请求，请以任务状态为准。已完成的结果会保留。"
                reason = ""
            }
        }) { Text("确认取消") } }, dismissButton = { TextButton(onClick = { cancel = false }) { Text("关闭") } })
    if (archive && canArchive && archiveReady) AlertDialog(onDismissRequest = { archive = false }, title = { Text(if (archived) "恢复归档房间？" else "归档协作房间？") },
        text = { Text(if (archived) "恢复后成员可以继续协作。" else (if (active) "任务仍在进行。" else "") + "归档后所有成员停止同步这些房间，仍可查看历史和产物。") },
        confirmButton = { TextButton(onClick = {
            archive = false
            perform {
                try { model.setArchived(archiveIds.filter { archives[it]?.archived != !archived }, !archived) }
                catch (failure: Exception) { if (failure is CancellationException) throw failure; archiveStatus(); throw failure }
                archiveStatus()
                closeBar?.invoke()
            }
        }) { Text("确认") } }, dismissButton = { TextButton(onClick = { archive = false }) { Text("关闭") } })
    if (closeBar != null) {
        TaskQuickBar(showChat, archiveReady && canArchive && !archived, canCancel, deletable != null,
            working || !archiveReady && error == null, cancellation ?: error,
            chat = enterChat,
            archive = { archive = true }, cancel = { cancel = true }, delete = { deleting = true })
        return
    }
    TaskTabs(page, { page = it }) {
        if (showChat) {
            IconButton(onClick = enterChat) {
                Icon(Icons.AutoMirrored.Outlined.Chat, "进入任务房间", Modifier.size(19.dp))
            }
        }
        if (source != null) IconButton(onClick = { model.openRoom(source, eventId = origin) }) {
            val label = if (origin == null) "进入来源会话" else "进入来源会话并定位来源消息"
            Icon(Icons.AutoMirrored.Outlined.Reply, label, Modifier.size(19.dp))
        }
        if (canCancel || (archiveReady && canArchive) || deletable != null) Box {
            IconButton(onClick = { menu = true }, enabled = !working) {
                Icon(Icons.Outlined.MoreHoriz, "更多任务操作", Modifier.size(20.dp))
            }
            DropdownMenu(menu, { menu = false }) {
                if (canCancel) DropdownMenuItem(text = { Text("取消任务", color = MaterialTheme.colorScheme.error) },
                    onClick = { menu = false; cancel = true })
                if (archiveReady && canArchive) DropdownMenuItem(text = { Text(if (archived) "恢复归档房间" else "归档协作房间") },
                    onClick = { menu = false; archive = true })
                if (deletable != null) DropdownMenuItem(text = { Text("永久删除", color = MaterialTheme.colorScheme.error) },
                    onClick = { menu = false; deleting = true })
            }
        }
    }
    if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it) }
    cancellation?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
    TaskPage(page) { selected ->
        TaskScroll(overview = selected == 0) {
            when (selected) {
                0 -> {
                    TaskOverviewCard(task, state, children, meta, model::openTask)
                    val automatic = meta != null && meta?.workbenches == null && task.kind == "main"
                    val choices = if (automatic) TaskWorkbench.suggested(null, task.title, meta?.spec, files.orEmpty())
                        else TaskWorkbench.selected(meta?.workbenches)
                    if (automatic || choices.isNotEmpty()) DetailPanel {
                        Text("任务工作台", style = MaterialTheme.typography.titleSmall)
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            val visible = if (automatic) (choices + listOfNotNull(workbench)).distinct() else choices
                            visible.forEach { choice ->
                                FilterChip(selected = workbench == choice,
                                    onClick = { workbench = if (workbench == choice) null else choice },
                                    label = { Text(choice.title) })
                            }
                            if (automatic && visible.size < TaskWorkbench.entries.size) Box {
                                var open by remember { mutableStateOf(false) }
                                TextButton(onClick = { open = true }) { Text("更多工作台") }
                                DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                                    (TaskWorkbench.entries - visible.toSet()).forEach { desk ->
                                        DropdownMenuItem(text = { Text(desk.title) }, onClick = { workbench = desk; open = false })
                                    }
                                }
                            }
                        }
                        workbench?.takeIf { automatic || it in choices }?.let { selectedDesk ->
                            val matches = files.orEmpty().filter(selectedDesk::accepts)
                            if (filesError != null) ErrorBanner(filesError!!)
                            else if (matches.isEmpty()) Text(if (files == null) "正在读取交付文件…" else "暂无相关交付文件",
                                style = MaterialTheme.typography.bodySmall)
                            matches.forEach { file ->
                                DeliveryRow(model, task, file, selectedFile == file.name) { openFile(file) }
                            }
                            if (canChat) Action("在协作会话中反馈", click = enterChat)
                        }
                    }
                    if (task.kind == "main" && meta != null && task.status in setOf("planned","assigned","in_progress","submitted","blocked","paused")) {
                        PersistPanel(meta?.persist, meta?.status == "blocked", !working && !archived && (canCancel || (task.status == "blocked" && meta?.persist != null &&
                            (state.profile?.isPlatformAdmin == true || state.teams.any { it.matches(task.teamId) && it.isAdmin(state.profile,state.session?.userId) })))) { mode, goal, generation, deadline, budget ->
                            perform {
                                val saved = model.setPersist(task, mode, goal, generation, deadline, budget)
                                meta = meta?.copy(persist = saved)
                                model.refresh()
                            }
                        }
                    }
                    collaboration?.let { RoomTokenMeter(state, model.api, it) }
                    val blocked = task.stage in setOf(TaskStage.BLOCKED, TaskStage.FAILED)
                    if (!blocked) TaskDescription(task, meta)
                    TaskResult(task.stage, meta, showTime = false)
                    task.previousAttempt()?.let { previous ->
                        Action("查看返工前记录") { model.openTask(previous.id) }
                    }
                    meta?.cancellationReason?.let { SectionTitle("取消原因"); Text(it) }
                    val resultText = (meta?.result_summary ?: meta?.summary)?.takeIf(String::isNotBlank)
                    val needsAction = task.stage in setOf(TaskStage.BLOCKED, TaskStage.REVISION, TaskStage.FAILED)
                    if (resultText != null) DetailPanel {
                        Text(if (task.stage == TaskStage.BLOCKED) "阻塞原因" else "执行结果", style = MaterialTheme.typography.titleSmall)
                        MarkdownText(resultText)
                    }
                    if (needsAction) meta?.reviewNote?.let { SectionTitle("验收意见"); MarkdownText(it) }
                    if (blocked) TaskDescription(task, meta)
                    if (files?.isEmpty() != true || filesError != null) DetailPanel {
                        Text("任务产物", style = MaterialTheme.typography.titleSmall)
                        filesError?.let { ErrorBanner(it) }
                        if (files == null && filesError == null) LinearProgressIndicator(Modifier.fillMaxWidth())
                        files.orEmpty().forEach { file ->
                            DeliveryRow(model, task, file, selectedFile == file.name) { openFile(file) }
                        }
                    }
                    if (children.isNotEmpty()) {
                        val order = remember(graph, children) { TaskStepOrder(graph, children) }
                        TaskNodeList(order, model::openTask)
                    }
                    if (files?.isEmpty() == true && filesError == null) Text("暂无产物", style = MaterialTheme.typography.bodySmall)
                }
                1 -> {
                    TaskGraph(graph, node.id, avatarFor = state::taskAvatar) { nodeId = it }
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        graph.flatten().map { it.stage }.distinct().forEach { stage ->
                            Text("● ", color = stage.color())
                            Text(stage.label, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    TaskFilter(node.title, graph.flatten().map { it.id to it.title }) { nodeId = it }
                    var section by rememberSaveable { mutableIntStateOf(0) }
                    Tabs(listOf("子任务概要", "节点产物", "全部产物"), section) { section = it }
                    if (section == 0) {
                        Text("${node.assignee} · ${node.stage.label}")
                        var requirement by remember(node.id, node.status) { mutableStateOf<TaskMetadata?>(null) }
                        var failed by remember(node.id) { mutableStateOf(false) }
                        var retry by remember(node.id) { mutableIntStateOf(0) }
                        LaunchedEffect(node.id, node.status, retry) {
                            failed = false
                            try {
                                requirement = model.taskMeta(node)
                            } catch (e: Exception) {
                                if (e is CancellationException) throw e
                                failed = true
                            }
                        }
                        SectionTitle("任务要求")
                        val spec = requirement?.spec?.takeIf(String::isNotBlank)
                        when {
                            failed -> Action("未能获取最新要求，重试") { retry++ }
                            requirement == null -> Text("正在加载任务要求…")
                            spec == null -> Text("暂未填写节点说明")
                            else -> MarkdownText(spec)
                        }
                        val nodes = graph.flatten()
                        nodes.find { it.taskId == node.parentTaskId }?.let { Text("所属任务 · ${it.title}") }
                        Text("上游 · " + nodes.filter { it.taskId in node.dependencies }.joinToString { it.title }.ifBlank { "无" })
                        Text("下游 · " + nodes.filter { node.taskId in it.dependencies || (it.dependencies.isEmpty() && it.parentTaskId == node.taskId) }.joinToString { it.title }.ifBlank { "无" })
                        node.summary?.let { Text(it) }
                        if (node != task) Action("打开子任务") { model.openTask(node.id) }
                    } else TaskFileRows(if (section == 1) listOf(node) else graph.flatten(), model)
                }
                2 -> {
                    Action(if (showTrace) "收起执行分析" else "查看执行分析") { showTrace = !showTrace }
                    if (showTrace) TaskTracePanel(task, model)
                    TaskTimeline(task, meta, children, model)
                }
            }
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}

@Composable internal fun TaskStage.color(): Color {
    val dark = isSystemInDarkTheme()
    return when (this) {
        TaskStage.PENDING, TaskStage.UNKNOWN, TaskStage.CANCELLED -> MaterialTheme.colorScheme.onSurfaceVariant
        TaskStage.ASSIGNED, TaskStage.ACTIVE -> MaterialTheme.colorScheme.tertiary
        TaskStage.PAUSED, TaskStage.REVIEW -> if (dark) Color(0xFFF6C36B) else Color(0xFF87510B)
        TaskStage.COMPLETED -> if (dark) Color(0xFF6CDC90) else Color(0xFF006D2C)
        TaskStage.REVISION -> if (dark) Color(0xFFEFB4F7) else Color(0xFF7C4888)
        TaskStage.BLOCKED, TaskStage.FAILED -> MaterialTheme.colorScheme.error
    }
}
