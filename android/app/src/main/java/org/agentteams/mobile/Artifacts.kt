package org.agentteams.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import org.agentteams.mobile.core.*

@Composable internal fun BoxScope.Artifacts(state: AppState, model: AppViewModel) {
    var team by rememberSaveable { mutableStateOf("") }
    var selectedProject by rememberSaveable { mutableStateOf<String?>(null) }
    var selectedTask by rememberSaveable { mutableStateOf<String?>(null) }
    var byName by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.voice) {
        val voice = state.voice?.takeIf { it.page == "artifacts" } ?: return@LaunchedEffect
        val task = state.tasks.find { it.id == voice.id }
        team = task?.teamId.orEmpty()
        selectedProject = task?.projectGroup
        selectedTask = task?.id
        model.consumeVoice(voice)
    }
    val visible = state.tasks.filter { team.isEmpty() || it.teamId == team }
    val groups = sortedTasks(visible, state, byName).groupBy { it.projectGroup }
    val projects = if (byName) groups.entries.sortedBy { it.value.first().projectLabel }.associate { it.toPair() } else groups
    val tasks = projects[selectedProject].orEmpty()
    val task = tasks.find { it.id == selectedTask }
    BackHandler(selectedProject != null) { if (selectedTask != null) selectedTask = null else selectedProject = null }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            TaskFilter(team.ifEmpty { "全部团队" }, listOf("" to "全部团队") + state.teams.map { it.name to it.title }) {
                team = it; selectedProject = null; selectedTask = null
            }
            if (task == null) Action(if (byName) "按名称" else "最近活动") { byName = !byName }
            else Action(if (byName) "按名称" else "原始顺序") { byName = !byName }
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            TextButton(onClick = { selectedProject = null; selectedTask = null }) { Text("全部产物") }
            tasks.firstOrNull()?.let { TextButton(onClick = { selectedTask = null }) { Text("/ ${it.projectLabel}") } }
            if (task != null) TextButton(onClick = { model.openTask(task.id) }) { Text("/ ${task.title}") }
        }
        when {
            task != null -> TaskFileRows(listOf(task), model, byName)
            tasks.isNotEmpty() -> tasks.forEach { entry ->
                SummaryRow(entry.title, entry.assignee.removePrefix("@").substringBefore(':'), entry.stage.label, account = state.taskAvatar(entry)) { selectedTask = entry.id }
            }
            projects.isEmpty() -> Text(if (state.loading) "正在加载…" else "暂无可查看的任务")
            else -> projects.forEach { (id, group) ->
                val icon = state.teams.singleOrNull { it.matches(group.first().teamId) }?.icon
                SummaryRow(group.first().projectLabel, "${group.size} 项任务", account = icon) { selectedProject = id }
            }
        }
    }
    VoiceDock(state.copy(selectedTask = task?.id), model, "artifacts")
}

private fun category(name: String) = when (name.substringAfterLast('.').lowercase()) {
    "jpg", "jpeg", "png", "gif", "webp" -> "图片"
    "md", "txt", "pdf", "doc", "docx", "ppt", "pptx", "html" -> "文档"
    "json", "csv", "xlsx", "xml" -> "数据"
    "py", "kt", "js", "tsx", "css", "java", "rs", "go", "ts", "sql", "sh" -> "代码"
    else -> "其他"
}

@Composable internal fun ArtifactRow(file: TaskFile, owner: String, active: Boolean, open: () -> Unit) {
    val type = category(file.displayName)
    val icon = when (type) {
        "图片" -> Icons.Outlined.Image
        "文档" -> Icons.Outlined.Description
        "数据" -> Icons.Outlined.TableChart
        "代码" -> Icons.Outlined.Code
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }
    val colors = MaterialTheme.colorScheme
    val row = remember { BringIntoViewRequester() }
    var focused by remember { mutableStateOf(false) }
    if (focused) LaunchedEffect(row) {
        withFrameNanos { }
        row.bringIntoView()
    }
    Row(Modifier.fillMaxWidth().bringIntoViewRequester(row).onFocusChanged { focused = it.isFocused }
        .semantics { selected = active }.clickable(onClick = open)
        .background(if (active) colors.primaryContainer else colors.surface).heightIn(min = 52.dp).padding(vertical = 6.dp, horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        if (file.sensitive) Icon(Icons.Outlined.Warning, "可能含有敏感信息", Modifier.size(20.dp), tint = colors.error)
        else Icon(icon, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            Text(file.displayName, style = MaterialTheme.typography.labelMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text("$type · $owner", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (file.directory.isNotEmpty()) Text(file.directory, style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        file.size?.let { Text("$it B", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant) }
    }
    HorizontalDivider()
}

@Composable internal fun TaskFileRows(tasks: List<BoardTask>, model: AppViewModel, byName: Boolean = false) {
    var entries by remember(tasks) { mutableStateOf<List<Pair<BoardTask, TaskFile>>?>(null) }
    var type by rememberSaveable { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    var preview by remember { mutableStateOf<PreviewRequest?>(null) }
    var selectedFile by rememberSaveable { mutableStateOf<String?>(null) }
    var error by remember(tasks) { mutableStateOf<String?>(null) }
    val types = listOf("全部", "图片", "文档", "数据", "代码", "其他")
    Tabs(types, type) { type = it }
    LaunchedEffect(tasks, retry) {
        error = null
        val result = mutableListOf<Pair<BoardTask, TaskFile>>()
        for (task in tasks) {
            try { result += model.taskFiles(task).map { task to it } }
            catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error = "${task.title} · ${failure.localizedMessage}"
            }
        }
        entries = result
    }
    val matches = entries.orEmpty().filter { type == 0 || category(it.second.displayName) == types[type] }
    if (entries == null) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it); Action("重试") { retry++ } }
    if (entries != null && matches.isEmpty() && error == null) Text("暂无匹配产物")
    val sorted = if (byName) matches.sortedBy { it.second.displayName.lowercase() } else matches
    sorted.forEach { (task, file) ->
        val key = "${task.id}/${file.name}"
        ArtifactRow(file, task.title, selectedFile == key) {
            selectedFile = key
            preview = model.taskPreview(task, file)
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}
