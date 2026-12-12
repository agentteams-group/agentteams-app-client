package org.agentteams.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*

@Composable internal fun Artifacts(state: AppState, model: AppViewModel) {
    var team by rememberSaveable { mutableStateOf("") }
    var selectedProject by rememberSaveable { mutableStateOf<String?>(null) }
    var selectedTask by rememberSaveable { mutableStateOf<String?>(null) }
    var byName by rememberSaveable { mutableStateOf(false) }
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
                SummaryRow(entry.title, entry.assignee, entry.stage.label) { selectedTask = entry.id }
            }
            projects.isEmpty() -> Text(if (state.loading) "正在加载…" else "暂无可查看的任务")
            else -> projects.forEach { (id, group) ->
                SummaryRow(group.first().projectLabel, "${group.size} 项任务") { selectedProject = id }
            }
        }
    }
}

private fun category(name: String) = when (name.substringAfterLast('.').lowercase()) {
    "jpg", "jpeg", "png", "gif", "webp" -> "图片"
    "md", "txt", "pdf", "doc", "docx", "ppt", "pptx", "html" -> "文档"
    "json", "csv", "xlsx", "xml" -> "数据"
    "py", "kt", "js", "tsx", "css", "java", "rs", "go", "ts", "sql", "sh" -> "代码"
    else -> "其他"
}

@Composable internal fun TaskFileRows(tasks: List<BoardTask>, model: AppViewModel, byName: Boolean = false) {
    var entries by remember(tasks) { mutableStateOf<List<Pair<BoardTask, TaskFile>>?>(null) }
    var type by rememberSaveable { mutableIntStateOf(0) }
    var retry by remember { mutableIntStateOf(0) }
    var preview by remember { mutableStateOf<PreviewFile?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember(tasks) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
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
    val matches = entries.orEmpty().filter { type == 0 || category(it.second.name) == types[type] }
    if (entries == null || busy) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it); Action("重试") { retry++ } }
    if (entries != null && matches.isEmpty() && error == null) Text("暂无匹配产物")
    val sorted = if (byName) matches.sortedBy { it.second.name } else matches
    sorted.forEach { (task, file) ->
        SummaryRow(file.name, "${category(file.name)} · ${task.title}", file.size?.let { "$it B" }.orEmpty()) {
            if (!busy) scope.launch {
                busy = true
                try { preview = previewFile(file.name) { model.taskFile(task, file) } }
                catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    error = failure.localizedMessage
                } finally { busy = false }
            }
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}
