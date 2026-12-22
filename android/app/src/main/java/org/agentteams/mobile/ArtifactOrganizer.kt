package org.agentteams.mobile

import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.*
import org.agentteams.mobile.core.*

internal suspend fun readLocalFile(context: android.content.Context, uri: android.net.Uri) = withContext(Dispatchers.IO) {
    val resolver = context.contentResolver
    val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    } ?: "附件"
    val input = resolver.openInputStream(uri) ?: error("无法打开附件")
    val bytes = input.use {
        val output = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        var count = it.read(buffer)
        while (count != -1) {
            require(output.size() + count <= 64 * 1024 * 1024) { "文件超过 64 MB" }
            output.write(buffer, 0, count)
            count = it.read(buffer)
        }
        output.toByteArray()
    }
    name to FilePayload(bytes, resolver.getType(uri) ?: "application/octet-stream")
}

private data class LibraryRow(val key: String, val file: TaskFile, val stored: String? = null)

@Composable internal fun ArtifactOrganizer(session: AccountSession, task: BoardTask?, model: AppViewModel, byName: Boolean,
    type: String = "全部", resetType: () -> Unit = {}, toolbar: @Composable RowScope.() -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val libraryId = remember(task) { task?.let { ArtifactLibrary.digest(it.teamId, it.projectId, it.taskId) } ?: "personal" }
    var library by remember { mutableStateOf(ArtifactLibrary.empty) }
    var path by rememberSaveable { mutableStateOf("") }
    val parent = path.substringBeforeLast('/', "")
    var files by remember { mutableStateOf(emptyList<LibraryRow>()) }
    var ready by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var creating by remember { mutableStateOf(false) }
    var moveAfterCreate by remember { mutableStateOf<String?>(null) }
    var name by remember { mutableStateOf("") }
    var move by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewRequest?>(null) }
    BackHandler(path.isNotEmpty()) { path = parent }
    LaunchedEffect(task, retry) {
        error = null
        ready = false
        if (task != null) try {
            files = model.taskFiles(task).map {
                LibraryRow("task:" + ArtifactLibrary.digest(task.taskId, it.artifactId.orEmpty(), it.version.orEmpty(), it.name), it)
            }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            error = refreshError("任务产物", e)
        }
        try {
            library = model.artifactLibrary(session, libraryId)
            if (path !in library.folders) path = ""
            ready = true
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            error = refreshError("个人目录", e)
        }
    }

    fun save(change: suspend () -> ArtifactLibrary) {
        if (busy || !ready) return
        busy = true
        error = null
        scope.launch {
            var uploaded = false
            try {
                val next = change()
                uploaded = next.uploads != library.uploads
                check(model.artifactLibrary(session, libraryId) == library) { "目录已变化，请重新加载" }
                library = model.artifactLibrary(session, libraryId, next)
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                error = refreshError(if (uploaded) "文件已存到个人文件 / 任务文件，目录更新失败" else "保存失败", e)
            } finally { busy = false }
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val target = path
        if (uri != null) save {
            val (filename, data) = readLocalFile(context, uri)
            val stored = model.uploadArtifact(session, filename, data)
            resetType()
            library.copy(uploads = listOf(stored) + library.uploads,
                locations = library.locations + ("upload:$stored" to target))
        }
    }
    val rows = remember(library, path, files, type, byName) {
        val uploads = library.uploads.filter { it.length > 37 && displayFilename(it) == it }
            .map { LibraryRow("upload:$it", TaskFile(it.drop(37)), it) }
        val matches = (uploads + files).filter {
            it.key !in library.removed && library.locations[it.key].orEmpty() == path && (type == "全部" || category(it.file.displayName) == type)
        }
        if (byName) matches.sortedBy { it.file.displayName.lowercase() } else matches
    }
    val folders = library.folders.filter { it.substringBeforeLast('/', "") == path }.sorted()
    val drag = remember(path, library) { LibraryDrag() }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (path.isEmpty()) toolbar()
        else Box(Modifier.weight(1f)) {
            DropRow(parent, drag) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { path = parent },
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.SubdirectoryArrowLeft, "返回上一级", Modifier.size(20.dp))
                    Text(path.substringAfterLast('/'), maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        IconButton({ moveAfterCreate = null; name = ""; creating = true }, enabled = ready && !busy) {
            Icon(Icons.Outlined.CreateNewFolder, "新建文件夹", Modifier.size(20.dp))
        }
        IconButton({ picker.launch(arrayOf("*/*")) }, enabled = ready && !busy) {
            Icon(Icons.Outlined.FileUpload, "上传文件", Modifier.size(21.dp))
        }
    }
    if (busy || !ready && error == null) LinearProgressIndicator(Modifier.fillMaxWidth())
    error?.let { ErrorBanner(it); Action("重新加载", enabled = !busy) { retry++ } }
    fun drop(item: String, target: String) {
        library.moving(item, target)?.let { save { it } }
    }
    folders.forEach { folder ->
        key(folder) {
            DropRow(folder, drag) {
                MovableRow("folder:$folder", drag, ready && !busy, { move = it }, ::drop) {
                    Row(Modifier.fillMaxWidth().clickable { path = folder }.heightIn(min = 54.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Icon(Icons.Outlined.Folder, null, tint = MaterialTheme.colorScheme.primary)
                        Text(folder.substringAfterLast('/'), Modifier.weight(1f), style = MaterialTheme.typography.labelMedium,
                            maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Icon(Icons.Outlined.ChevronRight, null)
                    }
                }
            }
            HorizontalDivider()
        }
    }
    val state by model.state.collectAsStateWithLifecycle()
    var locations by remember(session.id, session.dashboard, state.teams, state.storageExpired, files, retry) {
        mutableStateOf(emptyMap<TaskFile, ArtifactLocations>())
    }
    LaunchedEffect(session.id, session.dashboard, state.teams, state.storageExpired, files, retry) {
        if (task != null && files.isNotEmpty()) {
            try {
                locations = model.artifactLocations(session, task, files.map { it.file })
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                // Location lookup is optional and must not block the file list.
            }
        }
    }
    rows.forEach { row ->
        MovableRow(row.key, drag, ready && !busy, { move = it }, ::drop) {
            ArtifactRow(row.file, if (row.stored != null) "个人上传" else task?.title.orEmpty(), false, badge = {
                val found = locations[row.file]
                if (task != null && row.stored == null && found != null) key(row.key) {
                    ArtifactLocationButton(model, session, task, row.file, found,
                        update = { locations = locations + (row.file to it) }, open = { preview = it })
                }
            }) {
                preview = if (row.stored != null) PreviewRequest(row.file.name, origin = "个人上传") {
                    model.workspaceFile(listOf("任务文件", row.stored))
                } else model.taskPreview(requireNotNull(task), row.file)
            }
        }
    }
    if (ready && rows.isEmpty() && folders.isEmpty() && error == null) {
        Column(Modifier.fillMaxWidth().padding(vertical = 36.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Outlined.FolderOpen, null, Modifier.size(36.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(if (type == "全部") "此目录为空" else "暂无匹配的产物")
            Text(if (type == "全部") "从本地上传文件，或先创建文件夹" else "试试切换文件类型", style = MaterialTheme.typography.bodySmall)
        }
    }
    if (creating) {
        val item = moveAfterCreate
        val next = library.adding(name, path)?.let {
            if (item == null) it else it.moving(item, it.folders.last())
        }
        AlertDialog(onDismissRequest = { creating = false }, title = { Text(if (item == null) "新建文件夹" else "新建文件夹并移入") },
            text = { OutlinedTextField(name, { name = it }, singleLine = true, label = { Text("文件夹名称") },
                isError = name.isNotEmpty() && next == null, supportingText = { Text("名称不能重复或包含斜杠") }) },
            confirmButton = { TextButton({ creating = false; if (next != null) save { next } }, enabled = next != null) {
                Text(if (item == null) "创建" else "创建并移入")
            } },
            dismissButton = { TextButton({ creating = false }) { Text("取消") } })
    }
    var removing by remember(libraryId) { mutableStateOf<String?>(null) }
    removing?.let { id ->
        AlertDialog(onDismissRequest = { removing = null }, title = { Text("从我的产物移除？") },
            text = { Text("仅移除你在此目录中的记录，文件夹内的记录也会移除。任务原件和文件区副本会保留。") },
            confirmButton = { TextButton({ removing = null; save { library.deleting(id) } }) { Text("移除") } },
            dismissButton = { TextButton({ removing = null }) { Text("取消") } })
    }
    move?.let { item ->
        AlertDialog(onDismissRequest = { move = null }, title = { Text("移动到") }, text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                (listOf("") + library.folders.sorted()).forEach { target ->
                    if (library.moving(item, target) != null) TextButton({ move = null; drop(item, target) }) {
                        Text(target.ifEmpty { "根目录" })
                    }
                }
                TextButton({ moveAfterCreate = item; move = null; name = ""; creating = true }) { Text("新建文件夹并移入") }
            }
        }, dismissButton = { TextButton({ move = null; removing = item }) { Text("从产物移除", color = MaterialTheme.colorScheme.error) } },
            confirmButton = { TextButton({ move = null }) { Text("取消") } })
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}

internal class LibraryDrag {
    val targets = mutableMapOf<String, Rect>()
    var hover by mutableStateOf<String?>(null)
}

@Composable internal fun DropRow(path: String, drag: LibraryDrag, content: @Composable () -> Unit) {
    DisposableEffect(path, drag) { onDispose { drag.targets.remove(path) } }
    Box(Modifier.onGloballyPositioned { drag.targets[path] = it.boundsInRoot() }
        .background(if (drag.hover == path) MaterialTheme.colorScheme.primaryContainer else androidx.compose.ui.graphics.Color.Transparent,
            RoundedCornerShape(8.dp))) { content() }
}

@Composable internal fun MovableRow(item: String, drag: LibraryDrag, enabled: Boolean, move: (String) -> Unit,
    drop: (String, String) -> Unit, content: @Composable () -> Unit) {
    var offset by remember(item, drag) { mutableStateOf(Offset.Zero) }
    var origin by remember { mutableStateOf(Offset.Zero) }
    val currentDrop by rememberUpdatedState(drop)
    Row(Modifier.fillMaxWidth().zIndex(if (offset == Offset.Zero) 0f else 1f)
        .onGloballyPositioned { origin = it.positionInRoot() }
        .pointerInput(item, enabled, drag) {
            if (enabled) detectDragGesturesAfterLongPress(
                onDragEnd = {
                    val target = drag.hover
                    offset = Offset.Zero
                    drag.hover = null
                    if (target != null) currentDrop(item, target)
                },
                onDragCancel = { offset = Offset.Zero; drag.hover = null },
                onDrag = { change, amount ->
                    change.consume()
                    offset += amount
                    drag.hover = drag.targets.entries.firstOrNull { it.value.contains(origin + change.position) }?.key
                })
        }.graphicsLayer { translationX = offset.x; translationY = offset.y; alpha = if (offset == Offset.Zero) 1f else .8f },
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { content() }
        IconButton({ move(item) }, enabled = enabled) { Icon(Icons.AutoMirrored.Outlined.DriveFileMove, "移动到") }
    }
}
