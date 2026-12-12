@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Forum
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*

@Composable fun TaskBoardScreen(state: AppState, model: AppViewModel) {
    var query by rememberSaveable { mutableStateOf("") }
    var team by rememberSaveable { mutableStateOf("") }
    var project by rememberSaveable { mutableStateOf("") }
    val teams = state.tasks.map { it.teamId }.filter { it.isNotEmpty() }.distinct().sorted()
    fun projectKey(task: BoardTask) = "${task.teamId}/${task.projectId}"
    val projects = state.tasks.filter { it.projectId.isNotEmpty() && (team.isEmpty() || it.teamId == team) }.distinctBy(::projectKey)
    val width = minOf(320.dp, LocalConfiguration.current.screenWidthDp.dp - 40.dp)
    Column(Modifier.fillMaxSize()) {
        OutlinedTextField(query, { query = it }, label = { Text("搜索任务或项目") }, singleLine = true, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp))
        Row(Modifier.padding(horizontal = 12.dp)) {
            TaskFilter(if (team.isEmpty()) "所有团队" else state.teams.firstOrNull { it.matches(team) }?.title ?: team,
                listOf("" to "所有团队") + teams.map { id -> id to (state.teams.firstOrNull { it.matches(id) }?.title ?: id) }) { team = it; project = "" }
            TaskFilter(projects.firstOrNull { projectKey(it) == project }?.projectTitle ?: "所有项目",
                listOf("" to "所有项目") + projects.map { item ->
                    val teamTitle = if (team.isEmpty()) state.teams.firstOrNull { it.matches(item.teamId) }?.title else null
                    projectKey(item) to listOfNotNull(item.projectTitle, teamTitle).joinToString(" · ")
                }) { project = it }
        }
        LazyRow(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            items(TaskStage.entries) { stage ->
                val tasks = state.tasks.filter {
                    it.stage == stage && (team.isEmpty() || it.teamId == team) && (project.isEmpty() || projectKey(it) == project) &&
                        (query.isEmpty() || it.title.contains(query, true) || it.projectTitle.contains(query, true))
                }
                Column(Modifier.width(width).fillMaxHeight().background(stage.color().copy(alpha = 0.07f), RoundedCornerShape(20.dp)).padding(14.dp)) {
                    Row(Modifier.fillMaxWidth().padding(bottom = 16.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(stage.label, color = stage.color(), style = MaterialTheme.typography.titleMedium)
                        Text("${tasks.size}", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (tasks.isEmpty()) item { Text("暂无任务", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        items(tasks, key = { it.id }) { task ->
                            Card(onClick = { model.openTask(task.id) }, colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), modifier = Modifier.fillMaxWidth()) {
                                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Text(task.title, style = MaterialTheme.typography.titleMedium)
                                    Text(task.projectTitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Icon(Icons.Default.Person, null, Modifier.size(18.dp)); Text(task.assignee, style = MaterialTheme.typography.bodySmall)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun TaskFilter(label: String, choices: List<Pair<String, String>>, select: (String) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { menu = true }) { Text(label, maxLines = 1) }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            choices.forEach { (id, title) -> DropdownMenuItem(text = { Text(title) }, onClick = { select(id); menu = false }) }
        }
    }
}

@Composable fun TaskDetailScreen(task: BoardTask?, state: AppState, model: AppViewModel) {
    BackHandler(onBack = model::back)
    Scaffold(topBar = { TopAppBar(title = { Text("任务详情") }, navigationIcon = {
        IconButton(onClick = model::back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
    }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (task == null) Text("任务已更新，返回看板查看最新任务。")
            else key(task.id) { TaskDetails(task, state, model) }
        }
    }
}

@Composable private fun TaskDetails(task: BoardTask, state: AppState, model: AppViewModel) {
    var meta by remember { mutableStateOf<TaskMetadata?>(null) }
    var files by remember { mutableStateOf<List<TaskFile>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var filesError by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewFile?>(null) }
    var working by remember { mutableStateOf(false) }
    var reason by rememberSaveable { mutableStateOf("") }
    var cancel by remember { mutableStateOf(false) }
    var archive by remember { mutableStateOf(false) }
    var showTrace by rememberSaveable { mutableStateOf(false) }
    var archives by remember { mutableStateOf<Map<String, ArchiveStatus>>(emptyMap()) }
    val scope = rememberCoroutineScope()
    val graph = remember(task, state.tasks) { taskTopology(task, state.tasks) }
    val children = graph.flatten().filter { it.parentTaskId == task.taskId }
    val archiveIds = if (task.stage == TaskStage.COMPLETED && children.all { it.stage == TaskStage.COMPLETED }) {
        val targets = children.ifEmpty { listOf(task) }
        val rooms = targets.mapNotNull { it.executionRoomId }
        if (rooms.size == targets.size) rooms.distinct() else emptyList()
    } else emptyList()
    val canArchive = archiveIds.isNotEmpty() && archiveIds.all { archives[it]?.let { room -> room.is_task_room && room.can_archive } == true }
    val archived = archiveIds.isNotEmpty() && archiveIds.all { archives[it]?.archived == true }
    val canCancel = task.canCancel && (state.profile?.isPlatformAdmin == true ||
        state.teams.any { it.matches(task.teamId) && it.isAdmin(state.profile, state.session?.userId) })
    suspend fun archiveStatus() {
        archives = archiveIds.mapNotNull { id ->
            try { id to model.archiveStatus(id) }
            catch (failure: ApiException) { if (failure.status == 404) null else throw failure }
        }.toMap()
    }
    fun perform(action: suspend () -> Unit) {
        working = true; error = null
        scope.launch {
            try { action() }
            catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
            finally { working = false }
        }
    }
    LaunchedEffect(task.id, task.status) {
        try { meta = model.taskMeta(task) }
        catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            if ((failure as? ApiException)?.status != 404) error = failure.localizedMessage
        }
    }
    LaunchedEffect(task.id, task.status) {
        try { files = model.taskFiles(task) }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; filesError = failure.localizedMessage }
    }
    LaunchedEffect(archiveIds) {
        try { archiveStatus() }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
    }
    Text(task.title, style = MaterialTheme.typography.headlineSmall)
    Text(task.stage.label, color = task.stage.color())
    Text("项目：${task.projectTitle}")
    Text("负责人：${task.assignee}")
    Text("任务编号：${task.taskId}", style = MaterialTheme.typography.bodySmall)
    if (children.isNotEmpty()) Text("子任务：${children.count { it.stage == TaskStage.COMPLETED }} / ${children.size} 已完成")
    (meta?.summary ?: meta?.spec ?: task.summary)?.takeIf { it.isNotBlank() }?.let { SectionTitle("任务说明"); MarkdownText(it) }
    meta?.result_summary?.takeIf { it.isNotBlank() }?.let { SectionTitle("任务结果"); MarkdownText(it) }
    SectionTitle("任务拓扑")
    TaskGraph(graph, task.id, model::openTask)
    meta?.history?.takeIf { it.isNotEmpty() }?.let { entries ->
        SectionTitle("执行记录")
        entries.forEach { entry -> Text(listOfNotNull(entry.ts, entry.note ?: entry.action ?: entry.to).joinToString(" · ")) }
    }
    SectionTitle("任务产物")
    filesError?.let { ErrorBanner(it) }
    if (files == null && filesError == null) LinearProgressIndicator(Modifier.fillMaxWidth())
    if (files?.isEmpty() == true) Text("暂无产物")
    files.orEmpty().forEach { file ->
        TextButton(enabled = !working, onClick = { perform { preview = PreviewFile(file.name, model.taskFile(task, file)) } }) { Text(file.name) }
    }
    TextButton(onClick = { showTrace = !showTrace }) { Text(if (showTrace) "收起 Trace" else "查看 Trace") }
    if (showTrace) TaskTracePanel(task, model)
    val collaboration = children.firstNotNullOfOrNull { it.executionRoomId } ?: task.executionRoomId ?: meta?.executionRoomId
    if (collaboration == null) Text("协作房间尚未创建")
    else if (collaboration != state.roomBeforeTask?.id) {
        if (collaboration in state.matrix.rooms || state.archivedRooms.any { it.room_id == collaboration }) {
            Button(onClick = { model.openRoom(collaboration, task.title) }) { Icon(Icons.Default.Forum, null); Spacer(Modifier.width(8.dp)); Text("进入协作房间") }
        } else Text("尚未加入任务协作房间")
    }
    task.sourceRoomId?.takeIf { it != collaboration && it in state.matrix.rooms }?.let { room -> TextButton(onClick = { model.openRoom(room) }) { Text("查看来源会话") } }
    if (canCancel) OutlinedButton(onClick = { cancel = true }, enabled = !working) { Text("取消任务") }
    if (canArchive) OutlinedButton(onClick = { archive = true }, enabled = !working) { Text(if (archived) "恢复归档房间" else "归档协作房间") }
    if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it) }
    preview?.let { FilePreviewDialog(it) { preview = null } }
    if (cancel) AlertDialog(onDismissRequest = { cancel = false }, title = { Text("取消任务") },
        text = { OutlinedTextField(reason, { reason = it }, label = { Text("取消原因（必填）") }) },
        confirmButton = { TextButton(enabled = reason.isNotBlank(), onClick = {
            cancel = false
            perform { model.cancelTask(task, reason.trim()); reason = "" }
        }) { Text("确认取消") } }, dismissButton = { TextButton(onClick = { cancel = false }) { Text("关闭") } })
    if (archive) AlertDialog(onDismissRequest = { archive = false }, title = { Text(if (archived) "恢复归档房间？" else "归档协作房间？") },
        confirmButton = { TextButton(onClick = {
            archive = false
            perform {
                try { model.setArchived(archiveIds.filter { archives[it]?.archived != !archived }, !archived) }
                catch (failure: Exception) { if (failure is CancellationException) throw failure; archiveStatus(); throw failure }
                archiveStatus()
            }
        }) { Text("确认") } }, dismissButton = { TextButton(onClick = { archive = false }) { Text("关闭") } })
}

internal fun TaskStage.color() = when (this) {
    TaskStage.PENDING, TaskStage.UNKNOWN, TaskStage.CANCELLED -> Color(0xFF777777)
    TaskStage.ASSIGNED, TaskStage.ACTIVE -> Color(0xFF2979C0)
    TaskStage.REVIEW -> Color(0xFFA35C00)
    TaskStage.COMPLETED -> Color(0xFF298C57)
    TaskStage.REVISION -> Color(0xFF94689B)
    TaskStage.BLOCKED, TaskStage.FAILED -> Color(0xFFBC4040)
}
