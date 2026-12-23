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
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var selectedProject by rememberSaveable { mutableStateOf<String?>(null) }
    var selectedTask by rememberSaveable { mutableStateOf<String?>(null) }
    var byName by rememberSaveable { mutableStateOf(false) }
    var format by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableIntStateOf(0) }
    LaunchedEffect(state.voice) {
        val voice = state.voice?.takeIf { it.page == "artifacts" } ?: return@LaunchedEffect
        val task = state.tasks.find { it.id == voice.id }
        tab = 0
        format = voice.query
        type = 0
        byName = false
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

    val types = listOf("全部", "图片", "文档", "数据", "代码", "其他")
    val personal = tab == 1
    val listing = !personal && selectedTask == null
    val candidates = if (selectedProject == null) visible else tasks
    val kinds = remember(candidates, state.session?.id) { mutableStateMapOf<String, Set<String>>() }
    var failed by remember(candidates) { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    val filtering = listing && type != 0
    LaunchedEffect(filtering, candidates, retry, state.session?.id) {
        if (!filtering) return@LaunchedEffect
        failed = false
        for (entry in candidates) {
            if (entry.id in kinds) continue
            try { kinds[entry.id] = model.taskFiles(entry).map { category(it.displayName) }.toSet() }
            catch (e: Exception) { if (e is CancellationException) throw e; failed = true }
        }
    }
    fun matches(entry: BoardTask) = !filtering || types[type] in kinds[entry.id].orEmpty()
    fun root() { selectedTask = null; selectedProject = null; tab = 0 }
    BackHandler(selectedProject != null || personal) { if (selectedTask != null) selectedTask = null else root() }
    val project = tasks.firstOrNull()
    val title = when {
        personal -> "我的产物"
        task != null -> listOf(task.projectTitle, task.title).filter { it.isNotBlank() }.joinToString(" / ")
        project != null -> project.projectLabel
        team.isNotEmpty() -> state.teams.firstOrNull { it.name == team }?.title ?: team
        else -> "全部产物"
    }
    val toolbar: @Composable RowScope.() -> Unit = {
        var locations by remember { mutableStateOf(false) }
        var options by remember { mutableStateOf(false) }
        Box(Modifier.weight(1f)) {
            Row(Modifier.heightIn(min = 48.dp).clickable { locations = true },
                verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelMedium,
                    maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                Icon(Icons.Outlined.ExpandMore, "切换位置", Modifier.size(18.dp))
            }
            DropdownMenu(locations, { locations = false }) {
                DropdownMenuItem(text = { Text("全部产物") }, onClick = { locations = false; root() })
                if (project != null) DropdownMenuItem(text = { Text(project.projectLabel) },
                    onClick = { locations = false; selectedTask = null })
                if (task != null) DropdownMenuItem(text = { Text("查看任务 · " + task.title) },
                    onClick = { locations = false; model.openTask(task.id) })
                DropdownMenuItem(text = { Text("我的产物") }, onClick = { locations = false; root(); tab = 1 })
            }
        }
        Box {
            IconButton({ options = true }) { Icon(Icons.Outlined.Tune, "筛选与排序", Modifier.size(20.dp)) }
            DropdownMenu(options, { options = false }) {
                val order = if (listing) "最近活动" else "原始顺序"
                listOf(order, "按名称").forEachIndexed { index, label ->
                    DropdownMenuItem(text = { Text(label) }, trailingIcon = {
                        if ((index == 1) == byName) Icon(Icons.Outlined.Check, "已选")
                    }, onClick = { options = false; byName = index == 1 })
                }
                if (!personal) {
                    HorizontalDivider()
                    (listOf("" to "全部团队") + state.teams.map { it.name to it.title }).forEach { (id, label) ->
                        DropdownMenuItem(text = { Text(label) }, trailingIcon = {
                            if (id == team) Icon(Icons.Outlined.Check, "已选")
                        }, onClick = { options = false; if (team != id) { team = id; root() } })
                    }
                }
            }
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        if (format.isEmpty()) Tabs(types, type) { type = it }
        key(tab, selectedProject, selectedTask, state.session?.id) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 92.dp)) {
                if (format.isNotEmpty()) {
                    TextButton(onClick = { format = "" }) { Text("$format · 清除筛选") }
                    Text("查找最近 20 个任务的产物")
                    TaskFileRows(sortedTasks(visible, state, false).take(20), model, format = format)
                } else if (personal || task != null) {
                    state.session?.let { ArtifactOrganizer(it, task, model, byName, types[type], { type = 0 }, toolbar) }
                } else {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, content = toolbar)
                    val pending = filtering && kinds.size < candidates.size
                    if (filtering && failed) Action("部分任务加载失败，重试") { retry++ }
                    else if (pending) LinearProgressIndicator(Modifier.fillMaxWidth())
                    if (selectedProject != null) {
                        tasks.filter(::matches).forEach { entry ->
                            SummaryRow(entry.title, entry.assignee.removePrefix("@").substringBefore(':'), entry.stage.label,
                                account = state.taskAvatar(entry)) { selectedTask = entry.id }
                        }
                    } else projects.forEach { (id, group) ->
                        val count = group.count(::matches)
                        if (count > 0) {
                            val icon = state.teams.singleOrNull { it.matches(group.first().teamId) }?.icon
                            SummaryRow(group.first().projectLabel, "$count 项任务", account = icon) { selectedProject = id }
                        }
                    }
                    if (!pending && candidates.none(::matches)) Text(if (state.loading) "正在加载…" else "暂无匹配的产物")
                }
            }
        }
    }
    VoiceDock(state.copy(selectedTask = task?.id), model, "artifacts")
}

internal fun category(name: String) = when (name.substringAfterLast('.').lowercase()) {
    "jpg", "jpeg", "png", "gif", "webp" -> "图片"
    "md", "txt", "pdf", "doc", "docx", "ppt", "pptx", "html" -> "文档"
    "json", "csv", "xlsx", "xml" -> "数据"
    "py", "kt", "js", "tsx", "css", "java", "rs", "go", "ts", "sql", "sh" -> "代码"
    else -> "其他"
}

@Composable internal fun ArtifactRow(file: TaskFile, owner: String, active: Boolean,
                                    thumbnail: (@Composable () -> Unit)? = null,
                                    badge: @Composable () -> Unit = {}, open: () -> Unit) {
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
        else if (thumbnail != null) thumbnail()
        else Icon(icon, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(file.displayName, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelMedium,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                badge()
            }
            Text("$type · $owner", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (file.directory.isNotEmpty()) Text(file.directory, style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        file.size?.let { Text("$it B", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant) }
    }
    HorizontalDivider()
}

@Composable internal fun DeliveryRow(model: AppViewModel, task: BoardTask, file: TaskFile, active: Boolean, open: () -> Unit) {
    ArtifactRow(file, task.title, active, thumbnail = {
        val key = listOf(task.id,task.teamId,task.taskId,file.name,file.artifactId,file.version,file.size).joinToString("\u0000")
        FileThumbnail(file.displayName, file.size, model.taskCovers(), key) { model.taskCover(task,file) }
    }, open = open)
}

@Composable internal fun TaskFileRows(tasks: List<BoardTask>, model: AppViewModel, byName: Boolean = false, format: String = "") {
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
    val matches = entries.orEmpty().filter {
        val name = it.second.displayName
        val ext = name.substringAfterLast('.', "").lowercase()
        val accepted = when (format) {
            "" -> true
            "图片" -> category(name) == "图片"
            "视频" -> ext in setOf("mp4","mov","webm")
            "word" -> ext in setOf("doc","docx")
            "excel" -> ext in setOf("xls","xlsx")
            "ppt" -> ext in setOf("ppt","pptx")
            else -> ext == format.lowercase()
        }
        accepted && (type == 0 || category(name) == types[type])
    }
    if (entries == null) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it); Action("重试") { retry++ } }
    if (entries != null && matches.isEmpty() && error == null) Text("暂无匹配产物")
    val sorted = if (byName) matches.sortedBy { it.second.displayName.lowercase() } else matches
    sorted.forEach { (task, file) ->
        val key = "${task.id}/${file.name}"
        DeliveryRow(model, task, file, selectedFile == key) {
            selectedFile = key
            preview = model.taskPreview(task, file)
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}
