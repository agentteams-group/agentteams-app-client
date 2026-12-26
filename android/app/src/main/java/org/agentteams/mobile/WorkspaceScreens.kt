package org.agentteams.mobile

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.*
import java.io.File
import java.util.UUID

internal data class PreviewFile(val name: String, val payload: FilePayload, val limit: PreviewLimit? = null, val origin: String? = null)

internal class PreviewRequest(val name: String, val needsConfirmation: suspend () -> Boolean = { false }, val origin: String? = null,
    val load: suspend () -> FilePayload)

@Composable internal fun FilePreviewDialog(request: PreviewRequest,
    switchImage: ((Int) -> Unit)? = null,
    actions: (@Composable (FilePayload, Boolean) -> Unit)? = null, close: () -> Unit) {
    val filename = remember(request) { displayFilename(request.name) }
    var confirmed by remember(request) { mutableStateOf(false) }
    var warning by remember(request) { mutableStateOf(false) }
    var ready by remember(request) { mutableStateOf<PreviewFile?>(null) }
    var failed by remember(request) { mutableStateOf<Exception?>(null) }
    var attempt by remember(request) { mutableIntStateOf(0) }
    LaunchedEffect(request, attempt, confirmed) {
        failed = null
        try {
            if (!confirmed && request.needsConfirmation()) {
                warning = true
                return@LaunchedEffect
            }
            ready = PreviewFile(filename, request.load(), origin = request.origin)
        } catch (limit: PreviewLimit) {
            ready = PreviewFile(filename, FilePayload(ByteArray(0), limit.mime), limit, request.origin)
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            failed = failure
        }
    }
    if (warning && !confirmed) {
        AlertDialog(onDismissRequest = close,
            title = { Text(filename, style = MaterialTheme.typography.titleMedium) },
            text = { Text("可能含有敏感信息，请确认后查看。") },
            confirmButton = { Action("确认查看", primary = true) { confirmed = true } },
            dismissButton = { Action("取消", click = close) })
        return
    }
    val busy = remember(request) { mutableStateOf(false) }
    Dialog(onDismissRequest = { if (!busy.value) close() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().padding(horizontal = 16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Action("返回", !busy.value) { close() }
                    Text("文件预览", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                    val clipboard = LocalClipboardManager.current
                    Action("复制文件名") { clipboard.setText(AnnotatedString(filename)) }
                }
                HorizontalDivider()
                Text(filename, Modifier.padding(top = 8.dp).semantics { heading() },
                    style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                val file = ready
                if (file != null) key(filename) { FilePreviewContent(file, busy, actions, switchImage) }
                else PreviewStatus(failed) { attempt++ }
            }
        }
    }
}

@Composable private fun PreviewStatus(error: Exception?, retry: () -> Unit) {
    Column(Modifier.padding(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val code = (error as? ApiException)?.status
        if (error == null) {
            Text("正在加载文件…")
            LinearProgressIndicator(Modifier.fillMaxWidth())
        } else Text(when {
            code == 403 -> "没有权限访问此文件"
            code == 409 -> "文件版本已变化，请重新打开产物"
            code == 404 -> "文件已移动或删除，请刷新列表"
            code == 401 || error is StorageLoginRequired -> error.localizedMessage.orEmpty()
            code != null -> "加载文件失败（$code）"
            error is java.io.IOException -> "无法加载文件，请检查网络后重试"
            else -> "无法打开文件"
        })
        if (error != null && code !in listOf(401, 403, 404, 409) && error !is StorageLoginRequired) {
            Action("重试", primary = true) { retry() }
        }
    }
}

@Composable internal fun WorkspaceFilesScreen(model: AppViewModel, select: (suspend (List<String>, String?) -> Unit)? = null) {
    val state by model.state.collectAsStateWithLifecycle()
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val voice = state.voice?.takeIf { select == null && it.page == "files" }
    DisposableEffect(voice) {
        onDispose { voice?.let(model::consumeVoice) }
    }
    LaunchedEffect(voice) {
        if (voice != null && voice.scope !in setOf("up_folder","root_folder","folder")) selected = voice.id.ifEmpty { null }
    }
    val teams = state.teams.sortedBy { it.name }
    val team = teams.find { it.name == selected }
    val agent = selected == ".agent-exports"
    val holder = rememberSaveableStateHolder()
    val scopes: @Composable () -> Unit = {
        var choosing by remember { mutableStateOf(false) }
        Box {
            val labels = listOfNotNull("个人文件", "团队文件".takeIf { teams.isNotEmpty() }, "Agent 文件")
            Tabs(labels, if (agent) labels.lastIndex else if (selected == null) 0 else 1, divider = false) { index ->
                voice?.let(model::consumeVoice)
                when {
                    index == 0 -> selected = null
                    index == labels.lastIndex -> selected = ".agent-exports"
                    teams.size == 1 -> selected = teams.first().name
                    else -> choosing = true
                }
            }
            DropdownMenu(choosing, { choosing = false }) {
                teams.forEach { item ->
                    DropdownMenuItem(text = { Text(item.title) }, trailingIcon = {
                        if (item.name == selected) Icon(Icons.Outlined.Check, "已选")
                    }, onClick = { choosing = false; selected = item.name })
                }
            }
        }
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        if (!agent && selected != null && team == null) {
            scopes()
            Text("团队文件区已不可访问")
        } else if (team != null && (state.session?.dashboard == null || state.storageExpired)) {
            scopes()
            Column(Modifier.verticalScroll(rememberScrollState())) { StorageConnection(state, model::loginStorage) }
        } else holder.SaveableStateProvider(selected ?: "") {
            Directory(model, team?.name, select, agent = agent, voice = voice?.takeIf { it.scope in setOf("up_folder","root_folder","folder") || it.id == team?.name.orEmpty() }, scopes = scopes)
        }
    }
}

@Composable internal fun StorageConnection(state: AppState, login: (String) -> Unit) {
    var password by remember { mutableStateOf("") }
    Text(if (state.storageExpired) "Dashboard 连接已过期，请重新连接" else "连接 Dashboard，显示账号头像并访问团队文件", Modifier.padding(vertical = 12.dp))
    Text("${state.session?.controller}dashboard/ · ${state.session?.userId}", style = MaterialTheme.typography.bodySmall)
    OutlinedTextField(password, { password = it }, label = { Text("Dashboard 密码") },
        singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        visualTransformation = PasswordVisualTransformation())
    Action(if (state.storageExpired) "重新连接" else "连接", password.isNotEmpty() && !state.busy, primary = true) { login(password); password = "" }
}

@Composable internal fun ReferencePicker(
    model: AppViewModel, state: AppState, team: Team, initial: List<FileReference>, done: (List<FileReference>) -> Unit,
) {
    var picked by rememberSaveable(team.name, stateSaver = referenceSaver) { mutableStateOf(initial) }
    val keys = picked.map { it.key }.toSet()
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("引用团队文件 · ${team.title}", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
            Action("完成（${picked.size}）", primary = true) { done(picked) }
        }
        if (state.session?.dashboard == null || state.storageExpired) {
            StorageConnection(state, model::loginStorage)
        } else Directory(model, team.name, null, selectedKeys = keys) { file ->
            val ref = file.reference
            when {
                ref == null || !ref.belongsTo(team) -> "无法确认文件归属，请刷新或改用附件"
                ref.key !in keys && picked.size >= MAX_FILE_REFS -> "一次最多引用 $MAX_FILE_REFS 个文件"
                else -> {
                    picked = if (ref.key in keys) picked.filterNot { it.key == ref.key } else picked + ref
                    null
                }
            }
        }
    }
}

@Composable private fun Directory(
    model: AppViewModel, team: String?, select: (suspend (List<String>, String?) -> Unit)?,
    agent: Boolean = false, voice: VoiceTarget? = null, selectedKeys: Set<String> = emptySet(), scopes: (@Composable () -> Unit)? = null,
    toggle: ((WorkspaceFile) -> String?)? = null,
) {
    val root = if (agent) listOf(".agent-exports") else emptyList()
    var directory by rememberSaveable { mutableStateOf(root) }
    var query by rememberSaveable { mutableStateOf("") }
    var mode by rememberSaveable { mutableIntStateOf(0) }
    val folders = remember { mutableStateMapOf<List<String>, List<WorkspaceFile>>() }
    var expanded by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var index by remember { mutableStateOf<FileIndex?>(null) }
    var batch by remember { mutableIntStateOf(0) }
    var fetching by remember { mutableStateOf(false) }
    val searching = query.isNotBlank()
    val active = query.trim().length >= 2
    var error by remember { mutableStateOf<String?>(null) }
    var pending by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewRequest?>(null) }
    var selectedPath by rememberSaveable { mutableStateOf<List<String>?>(null) }
    var generation by remember { mutableIntStateOf(0) }
    val account by model.state.collectAsStateWithLifecycle()
    val thumbnails = remember(account.session?.id, account.session?.dashboard, team, generation) { ChatThumbnails() }
    val thumbnailSlots = remember { kotlinx.coroutines.sync.Semaphore(2) }
    val scope = rememberCoroutineScope()
    BackHandler((query.isNotEmpty() || directory != root) && preview == null) {
        if (query.isNotEmpty()) query = "" else directory = directory.dropLast(1)
    }
    LaunchedEffect(directory, generation, searching) {
        if (searching) return@LaunchedEffect
        error = null
        try { folders[directory] = model.workspaceFiles(directory, team) }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
    }
    LaunchedEffect(active, generation, batch) {
        error = null
        if (!active) { index = null; return@LaunchedEffect }
        fetching = true
        try {
            if (index == null) delay(250)
            index = model.fileIndex(team, index)
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            error = failure.localizedMessage
        } finally { fetching = false }
    }
    LaunchedEffect(directory, expanded, mode, generation, searching) {
        if (searching || mode != 1) return@LaunchedEffect
        try {
            for (key in expanded) {
                val path = key.split('/')
                if (path !in folders) folders[path] = model.workspaceFiles(path, team)
            }
        } catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
    }
    fun open(entry: WorkspaceFile, path: List<String>) {
        if (pending != null || entry.name in listOf("", ".", "..") || '/' in entry.name) return
        if (entry.isDirectory) {
            val key = path.joinToString("/")
            if (mode == 1 && !searching) expanded = if (key in expanded) expanded - key else expanded + key
            else { directory = path; query = "" }
            return
        }
        error = null
        if (toggle != null) {
            error = toggle(entry)
            return
        }
        selectedPath = path
        if (select == null) {
            model.rememberVoiceFile(team,path)
            preview = PreviewRequest(entry.name, origin = if (agent) "Agent 文件" else team ?: "个人文件") { model.workspaceFile(path, team) }
            return
        }
        pending = entry.name
        scope.launch {
            try {
                select(path, team)
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error = failure.localizedMessage
            } finally { pending = null }
        }
    }
    val editable = !agent && select == null && toggle == null && scopes != null &&
        (team == null || directory.firstOrNull() !in setOf("tasks","projects"))
    val local = LocalContext.current
    var adding by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf<Pair<List<String>,Boolean>?>(null) }
    var source by remember { mutableStateOf<Pair<List<String>,Boolean>?>(null) }
    var copy by remember { mutableStateOf(false) }
    var actionError by remember(directory) { mutableStateOf<String?>(null) }
    fun edit(action: suspend FileEditor.() -> Unit) {
        if (!editable || pending != null) return
        pending = "edit"
        actionError = null
        scope.launch {
            try { model.editFiles(team, action); source = null; query = "" }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { actionError = e.localizedMessage ?: "操作失败" }
            finally { pending = null; folders.clear(); index = null; generation++ }
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val target = directory
        if (uri != null) edit {
            val (filename,payload) = readLocalFile(local,uri)
            create(target + filename,payload.bytes)
        }
    }
    name?.let { value ->
        AlertDialog(onDismissRequest = { name = null }, title = { Text("新建文件夹") },
            text = { OutlinedTextField(value,{ name = it },singleLine = true,label = { Text("文件夹名称") }) },
            confirmButton = { TextButton({ val path = directory + value.trim(); name = null; edit { create(path) } }, enabled = value.isNotBlank()) { Text("创建") } },
            dismissButton = { TextButton({ name = null }) { Text("取消") } })
    }
    deleting?.let { (path,folder) ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("删除“" + path.last() + "”？") },
            text = { Text(if (folder) "文件夹中的内容也将删除。" else "将从当前文件区删除。") },
            confirmButton = { TextButton({ deleting = null; edit { transfer(path,folder,null,false) } }) { Text("删除") } },
            dismissButton = { TextButton({ deleting = null }) { Text("取消") } })
    }
    source?.let { (path,folder) ->
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(path.last(),Modifier.weight(1f),maxLines = 1)
            TextButton({ val to = directory; val duplicate = copy; edit { transfer(path,folder,to,duplicate) } },
                enabled = editable && !searching && pending == null && (copy || path.dropLast(1) != directory) && directory.take(path.size) != path) {
                Text(if (copy) "复制到此处" else "移动到此处")
            }
            TextButton({ source = null },enabled = pending == null) { Text("取消") }
        }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (scopes != null) Box(Modifier.weight(2.5f,fill = false).padding(end = 6.dp)) { scopes() }
        SearchField(query, if (scopes == null) "搜索文件或路径" else "搜索文件", Modifier.weight(1f)) { query = it }
        if (editable && !searching && source == null) Box {
            Box(Modifier.size(48.dp).clickable(enabled = pending == null, role = androidx.compose.ui.semantics.Role.Button) { adding = true }, contentAlignment = Alignment.Center) { Icon(Icons.Outlined.MoreHoriz,"文件操作") }
            DropdownMenu(adding,{ adding = false }) {
                DropdownMenuItem({ Text("新建文件夹") },{ adding = false; name = "" })
                DropdownMenuItem({ Text("上传文件") },{ adding = false; picker.launch(arrayOf("*/*")) })
                DropdownMenuItem({ Text("刷新") },{ adding = false; folders.clear(); index = null; generation++ })
            }
        } else Box(Modifier.size(48.dp).clickable(enabled = query.isNotEmpty() || (pending == null && !fetching),
            role = androidx.compose.ui.semantics.Role.Button) {
            if (query.isNotEmpty()) query = "" else {
                folders.clear()
                index = null
                generation++
            }
        }, contentAlignment = Alignment.Center) {
            if (query.isNotEmpty()) Icon(Icons.Outlined.Close, "清空搜索", Modifier.size(19.dp))
            else Icon(Icons.Outlined.Refresh, "刷新", Modifier.size(20.dp))
        }
    }
    if (directory != root) Row(Modifier.horizontalScroll(rememberScrollState())) {
        TextButton(onClick = { query = ""; directory = root }) { Text("根目录") }
        directory.forEachIndexed { index, part ->
            if (index < root.size) return@forEachIndexed
            TextButton(onClick = { query = ""; directory = directory.take(index + 1) }) { Text("/ $part") }
        }
    }
    Tabs(listOf("列表", "目录树", "网格"), mode) { mode = it }
    var previewQuery by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(voice) {
        if (voice != null) {
            directory = if (voice.scope == "up_folder" && directory != root) directory.dropLast(1) else root
            query = voice.query
            previewQuery = voice.query.takeIf { voice.scope == "preview" }
            model.consumeVoice(voice)
        }
    }
    val loading = if (searching) fetching else directory !in folders
    if ((loading && error == null) || pending != null) LinearProgressIndicator(Modifier.fillMaxWidth())
    (actionError ?: error)?.let { ErrorBanner(it) }
    val results = remember(query, index) { if (active) index?.matches(query).orEmpty().filter { team != null || (it.first.firstOrNull() == ".agent-exports") == agent } else emptyList() }
    val more = active && index?.hasMore == true
    LaunchedEffect(previewQuery, query, index, fetching) {
        val requested = previewQuery ?: return@LaunchedEffect
        if (requested != query) { previewQuery = null; return@LaunchedEffect }
        if (index == null || fetching || more || error != null) return@LaunchedEffect
        previewQuery = null
        val files = results.filterNot { it.second.isDirectory }
        val match = files.singleOrNull { it.second.name.equals(query, true) } ?: files.singleOrNull()
        if (match != null) open(match.second, match.first)
    }
    if (searching && !active) Text("请至少输入 2 个字符", Modifier.padding(12.dp))
    if (active && (more || results.size > 200 || error != null)) Row(verticalAlignment = Alignment.CenterVertically) {
        Text(if (results.size > 200) "仅显示前 200 项，请缩小范围" else "已找到 ${results.size} 项",
            Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
        if (more || index == null) Action(if (error == null) "继续搜索" else "重试", !fetching) { batch++ }
    }
    val matches = if (searching) results.take(200) else buildList {
        fun addFolder(parent: List<String>) {
            for (entry in folders[parent].orEmpty().sortedBy { !it.isDirectory }) {
                if (team == null && parent.isEmpty() && entry.name == ".agent-exports") continue
                val path = parent + entry.name
                val key = path.joinToString("/")
                add(path to entry)
                if (mode == 1 && entry.isDirectory && key in expanded) addFolder(path)
            }
        }
        addFolder(directory)
    }
    if (!loading && error == null && matches.isEmpty() && (!searching || active && index != null && !more)) Text(if (!searching) "文件夹为空" else "没有匹配文件", Modifier.padding(12.dp))
    val browsingGrid = rememberLazyGridState()
    val context = LocalContext.current
    val searchGrid = rememberLazyGridState()
    LaunchedEffect(query) { if (searching) searchGrid.scrollToItem(0) }
    LazyVerticalGrid(columns = GridCells.Fixed(if (mode == 2) 2 else 1), modifier = Modifier.fillMaxWidth(),
        state = if (searching) searchGrid else browsingGrid) {
        items(matches, key = { (path, entry) -> path.joinToString("/") + if (entry.isDirectory) "/" else "" }) { (path, entry) ->
            val meta = if (entry.isDirectory) "文件夹" else entry.size?.let { android.text.format.Formatter.formatShortFileSize(context, it) } ?: "文件"
            val prefix = if (searching && path.size > 1) path.dropLast(1).joinToString("/") + " · " else ""
            val activeFile = if (toggle == null) selectedPath == path && !entry.isDirectory else entry.reference?.key in selectedKeys
            val row = Modifier.semantics { selected = activeFile }.clickable { open(entry, path) }
                .then(if (activeFile) Modifier.background(MaterialTheme.colorScheme.primaryContainer) else Modifier)
            @Composable fun thumbnail() {
                if (entry.isDirectory) Box(if (mode == 2) Modifier.fillMaxWidth().aspectRatio(1.6f) else Modifier.size(44.dp),
                    contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.Folder, null, Modifier.size(if (mode == 2) 42.dp else 28.dp), tint = actionPrimary)
                } else FileThumbnail(entry.name, entry.size, thumbnails, path.joinToString("/") + ":" + entry.size, mode == 2) {
                    thumbnailSlots.withPermit { model.workspaceFile(path, team).bytes }
                }
            }
            @Composable fun menu() {
                if (!editable || source != null || (team != null && path.firstOrNull() in setOf("projects","tasks"))) return
                var visible by remember(path) { mutableStateOf(false) }
                Box {
                    IconButton({ visible = true },enabled = pending == null) { Icon(Icons.Outlined.MoreHoriz,"管理" + entry.name) }
                    DropdownMenu(visible,{ visible = false }) {
                        for (duplicate in listOf(false,true)) DropdownMenuItem({ Text(if (duplicate) "复制到" else "移动到") },{
                            visible = false; source = path to entry.isDirectory; copy = duplicate; query = ""; mode = 0
                        })
                        DropdownMenuItem({ Text("删除",color = MaterialTheme.colorScheme.error) },{ visible = false; deleting = path to entry.isDirectory })
                    }
                }
            }
            if (mode == 2) Column(row.heightIn(min = 48.dp).padding(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                thumbnail()
                Text(if (toggle != null && activeFile) "✓ ${entry.name}" else entry.name)
                Text(prefix + meta, style = MaterialTheme.typography.bodySmall)
                menu()
            } else {
                val depth = if (mode == 1 && !searching) (path.size - directory.size - 1).coerceIn(0, 6) else 0
                val arrow = if (mode != 1 || searching || !entry.isDirectory) "" else if (path.joinToString("/") in expanded) "▾ " else "▸ "
                Row(row.fillMaxWidth().heightIn(min = 52.dp)
                    .padding(start = (depth * 14).dp, top = 6.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    thumbnail()
                    Column(Modifier.weight(1f)) {
                        Text(if (toggle != null && activeFile) "✓ ${entry.name}" else arrow + entry.name)
                        Text(prefix + meta, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    menu()
                }
                HorizontalDivider()
            }
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun ColumnScope.FilePreviewContent(file: PreviewFile, processing: MutableState<Boolean>,
    actions: (@Composable (FilePayload, Boolean) -> Unit)?, switchImage: ((Int) -> Unit)?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember(file) { mutableStateOf<String?>(null) }
    var busy by processing
    val safe = safeFilename(file.name)
    val mime = file.payload.mime.substringBefore(';')
    fun openOriginal(share: Boolean) {
        scope.launch {
            busy = true
            try {
                openAttachment(context, safe, file.payload, share)
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                status = if (failure is android.content.ActivityNotFoundException) "设备没有可打开此文件的应用，可以先导出文件。" else failure.localizedMessage
            } finally { busy = false }
        }
    }
    val ext = file.name.substringAfterLast('.').lowercase()
    val slides = ext in setOf("pptx", "ppt")
    val isPdf = mime == "application/pdf" || ext == "pdf"
    val isImage = mime.startsWith("image/") || ext in setOf("jpg", "jpeg", "png", "webp", "gif")
    var source by remember { mutableStateOf(false) }
    val text = remember(file) {
        if (file.payload.mime.startsWith("text/") || ext in setOf("md", "txt", "json", "csv", "log", "html", "htm", "kt", "js", "py", "go", "ts", "css", "yml", "yaml", "sh", "xml", "java", "rs", "sql", "tsx")) {
            val bytes = file.payload.bytes
            bytes.decodeToString(endIndex = minOf(bytes.size, 128 * 1024)) + if (bytes.size > 128 * 1024) "\n… 可导出查看全文" else ""
        } else null
    }
    val size = file.limit?.size ?: file.payload.bytes.size.toLong()
    val format = if (ext in setOf("pptx", "ppt", "pdf") || isVideoFile(file.name) || isImage) ext.uppercase() else mime
    val metadata = if (size >= 0) "$format · ${android.text.format.Formatter.formatShortFileSize(context, size)}" else format
    if (!slides) Text(metadata, style = MaterialTheme.typography.bodySmall)
    if (file.limit == null && size <= 2_000_000 && ext in setOf("md", "json", "html", "htm")) Tabs(listOf("预览", "源码"), if (source) 1 else 0) { source = it == 1 }
    val writeOriginal: suspend (java.io.OutputStream) -> Unit = { stream ->
        file.limit?.download?.invoke(stream) ?: stream.write(file.payload.bytes)
    }
    if (slides) {
        Box(Modifier.weight(1f).fillMaxWidth()) {
            if (file.limit == null) DocumentView(file, true, Modifier.fillMaxSize())
            else Text("超出预览大小限制，可直接下载原文件。", Modifier.padding(end = 50.dp))
            Column(Modifier.align(Alignment.TopEnd), horizontalAlignment = Alignment.End) {
                SaveDocument(safe, mime, "下载原文件", processing, button = { label, enabled, launch ->
                    var export by remember { mutableStateOf(false) }
                    Box {
                        IconButton(onClick = { export = true }, enabled = enabled) { Icon(Icons.Outlined.MoreHoriz, "文件操作") }
                        DropdownMenu(export, { export = false }) {
                            file.origin?.let { origin -> Text(origin, Modifier.padding(horizontal = 12.dp)) }
                            Text(metadata, Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.bodySmall)
                            DropdownMenuItem(text = { Text(label) }, onClick = { export = false; launch() })
                            if (file.limit == null) {
                                DropdownMenuItem(text = { Text("分享原文件") }, onClick = { export = false; openOriginal(true) })
                                actions?.invoke(file.payload, busy)
                            }
                        }
                    }
                }, write = writeOriginal)
            }
        }
        status?.let { Text(it) }
        return
    } else Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (file.limit != null) Text("超出预览大小限制，可直接下载原文件。")
        else if (remember(file) { file.payload.previewAsVideo(file.name) }) {
            ChatVideoAttachment(file.name, size, autoPlay = true) { file.payload }
        }
        else if (isAudioFile(file.name) || mime.startsWith("audio/")) {
            AudioPreview(file.payload.bytes) { openOriginal(false) }
        }
        else if (text != null) when {
            source -> Text(text, fontFamily = FontFamily.Monospace)
            ext == "md" -> MarkdownText(text)
            ext == "html" || ext == "htm" -> DocumentView(file, false)
            ext == "json" -> Text(runCatching { org.json.JSONObject(text).toString(2) }.getOrDefault(text), fontFamily = FontFamily.Monospace)
            else -> Text(text, fontFamily = FontFamily.Monospace)
        }
        else if (isPdf || isImage) InlinePreview(file, isPdf, if (busy) null else switchImage)
        else {
            Text("当前格式不支持直接预览，可用其他应用打开或下载原文件。")
            Action("用系统应用预览", !busy) {
                openOriginal(false)
            }
        }
    }
    status?.let { Text(it) }
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Column {
            SaveDocument(safe, mime, "下载原文件", processing, write = writeOriginal)
        }
        if (file.limit == null) {
            Action("分享原文件", !busy) { openOriginal(true) }
            actions?.invoke(file.payload, busy)
        }
    }
}

internal suspend fun openAttachment(context: Context, name: String, payload: FilePayload, share: Boolean) {
    val saved = withContext(Dispatchers.IO) {
        val directory = File(context.cacheDir, "previews/${UUID.randomUUID()}")
        check(directory.mkdirs()) { "无法创建预览目录" }
        File(directory, safeFilename(name)).apply { writeBytes(payload.bytes) }
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", saved)
    val mime = payload.mime.substringBefore(';')
    val intent = if (share) {
        val send = Intent(Intent.ACTION_SEND).setType(mime)
            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        Intent.createChooser(send, "分享原文件")
    } else Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(intent)
}

@Composable internal fun SaveDocument(name: String, mime: String, label: String, processing: MutableState<Boolean>,
    button: (@Composable (String, Boolean, () -> Unit) -> Unit)? = null,
    write: suspend (java.io.OutputStream) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by processing
    var status by remember { mutableStateOf<String?>(null) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(mime)) { uri ->
        if (uri != null) scope.launch {
            busy = true
            status = null
            try {
                withContext(Dispatchers.IO) {
                    val output = context.contentResolver.openOutputStream(uri) ?: error("无法打开目标文件")
                    output.use { write(it) }
                }
                status = "文件已导出"
            } catch (failure: Exception) {
                // Only the fresh document from ACTION_CREATE_DOCUMENT belongs to this attempt.
                val removed = withContext(NonCancellable + Dispatchers.IO) {
                    runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }.getOrDefault(false)
                }
                if (failure is CancellationException) throw failure
                val reason = when ((failure as? ApiException)?.status) {
                    401 -> "下载凭据已过期，请重新连接"
                    403 -> "没有权限下载此文件"
                    404 -> "原文件已移动或删除"
                    409 -> "文件版本已变化，请重新打开产物"
                    else -> "导出失败，请检查网络和存储空间后重新下载"
                }
                status = if (removed) reason else "$reason。保存位置可能有未完成的文件。"
            } finally { busy = false }
        }
    }
    status?.let { Text(it) }
    val title = if (busy) "正在处理…" else label
    if (button == null) Action(title, !busy) { save.launch(name) }
    else button(title, !busy) { save.launch(name) }
}

internal fun decodeImage(bytes: ByteArray, size: Int): Bitmap {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val scaled = BitmapFactory.Options().apply {
        inSampleSize = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / inSampleSize > size) inSampleSize *= 2
    }
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, scaled) ?: error("无法预览图片")
}

@Composable private fun InlinePreview(file: PreviewFile, pdf: Boolean, switchImage: ((Int) -> Unit)?) {
    var zoom by remember { mutableFloatStateOf(1f) }
    val cache = LocalContext.current.cacheDir
    var page by remember(file) { mutableIntStateOf(0) }
    val preview by produceState<Result<Pair<Bitmap, Int>>?>(initialValue = null, file, page) {
        value = null
        value = withContext(Dispatchers.IO) {
            runCatching {
                if (!pdf) {
                    decodeImage(file.payload.bytes, 1600) to 1
                } else {
                    val temporary = File.createTempFile("preview-", ".pdf", cache)
                    try {
                        temporary.writeBytes(file.payload.bytes)
                        val descriptor = ParcelFileDescriptor.open(temporary, ParcelFileDescriptor.MODE_READ_ONLY)
                        val renderer = try { PdfRenderer(descriptor) } catch (failure: Exception) { descriptor.close(); throw failure }
                        renderer.use {
                            it.openPage(page).use { current ->
                                val ratio = minOf(1f, 1600f / maxOf(current.width, current.height).coerceAtLeast(1))
                                val bitmap = Bitmap.createBitmap((current.width * ratio).toInt().coerceAtLeast(1),
                                    (current.height * ratio).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
                                bitmap.eraseColor(android.graphics.Color.WHITE)
                                current.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                bitmap to it.pageCount
                            }
                        }
                    } finally { temporary.delete() }
                }
            }
        }
    }
    when (val current = preview) {
        null -> LinearProgressIndicator(Modifier.fillMaxWidth())
        else -> current.fold(onSuccess = { (bitmap, pages) ->
            Row {
                Action("适配", zoom != 1f) { zoom = 1f }
                Action("缩小", zoom > 1f) { zoom -= .5f }
                Action("放大", zoom < 3f) { zoom += .5f }
            }
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val width = maxWidth * zoom
                val pan = if (switchImage == null || zoom > 1f) Modifier.horizontalScroll(rememberScrollState())
                    else Modifier.pointerInput(file, switchImage) {
                        var distance = 0f
                        detectHorizontalDragGestures(onDragStart = { distance = 0f }, onDragEnd = {
                            if (kotlin.math.abs(distance) > 40.dp.toPx()) switchImage(if (distance < 0) 1 else -1)
                        }) { _, delta -> distance += delta }
                    }
                Row(pan) {
                    Image(bitmap.asImageBitmap(), contentDescription = file.name, modifier = Modifier.width(width)
                        .aspectRatio(bitmap.width.toFloat() / bitmap.height))
                }
            }
            if (pages > 1) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    TextButton(enabled = page > 0, onClick = { page-- }) { Text("上一页") }
                    Text("${page + 1} / $pages", Modifier.padding(top = 13.dp))
                    TextButton(enabled = page + 1 < pages, onClick = { page++ }) { Text("下一页") }
                }
            }
        }, onFailure = { Text("无法预览，可导出文件后打开。") })
    }
}
