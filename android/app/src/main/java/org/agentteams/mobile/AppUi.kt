@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.HelpOutline
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.paint
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.core.view.WindowCompat
import org.agentteams.mobile.core.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import android.net.ConnectivityManager
import android.net.Network
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.launch
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged


@Composable fun AppRoot(model: AppViewModel) {
    val state by model.state.collectAsStateWithLifecycle()
    val owner = LocalLifecycleOwner.current
    val context = LocalContext.current
    LaunchedEffect(model, owner) {
        var previous: Network? = null
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            val manager = requireNotNull(context.getSystemService(ConnectivityManager::class.java))
            callbackFlow<Network?> {
                val callback = object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) { trySend(network) }
                    override fun onLost(network: Network) { trySend(null) }
                }
                manager.registerDefaultNetworkCallback(callback)
                trySend(manager.activeNetwork)
                awaitClose { manager.unregisterNetworkCallback(callback) }
            }.distinctUntilChanged().collectLatest { network ->
                if (network == null) model.disconnected() else {
                    val changed = previous != null && previous != network
                    previous = network
                    model.runForeground(changed)
                }
            }
        }
    }
    AppTheme {
        Surface(Modifier.fillMaxSize()) {
            when {
                state.loadingSession -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                state.session == null -> LoginScreen(state.busy, model::login)
                else -> key(state.session?.id) {
                    val holder = rememberSaveableStateHolder()
                    val room = state.selectedRoom
                    val taskId = state.selectedTask
                    val route = when {
                        room != null && taskId != null -> "task-room:$taskId:${room.id}"
                        room != null -> "room:${room.id}"
                        taskId != null -> "task:$taskId"
                        else -> "home"
                    }
                    val savedRoomRoutes = remember { mutableMapOf<String, String>() }
                    val revokedRooms = state.knownPrivateRooms.filterNot(state::canAccessRoom)
                    LaunchedEffect(route, revokedRooms) {
                        if (room != null) savedRoomRoutes[route] = room.id
                        savedRoomRoutes.entries.removeAll { (key, id) ->
                            (id in revokedRooms).also { if (it) holder.removeState(key) }
                        }
                    }
                    val images = remember(state.session, state.storageExpired) {
                        val session = requireNotNull(state.session)
                        model.images(if (state.storageExpired) session.copy(dashboard = null) else session)
                    }
                    val speech = remember(state.session?.id) { NavigationSpeech() }
                    CompositionLocalProvider(LocalImages provides images, LocalNavigationSpeech provides speech) {
                        Box(Modifier.fillMaxSize()) {
                            key(route) {
                                holder.SaveableStateProvider(route) {
                                    when {
                                        room != null -> ChatScreen(state, model, room)
                                        taskId != null -> TaskDetailScreen(state.tasks.firstOrNull { it.id == taskId }, state, model)
                                        else -> Dashboard(state, model)
                                    }
                                }
                            }
                            NavigationSpeechHost(state,model,speech,route)
                        }
                    }
                }
            }
            state.trustPrompt?.let { prompt ->
                AlertDialog(
                    onDismissRequest = { model.answerTrust(false) },
                    title = { Text(if (prompt.changed) "根证书已更换，重新信任？" else "信任此 AgentTeams 实例？") },
                    text = {
                        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(prompt.address)
                            Text("AgentTeams Local Root CA\nSHA-256  " + prompt.fingerprint.chunked(4).joinToString(" "),
                                style = MaterialTheme.typography.bodySmall)
                            Text(if (prompt.scanned) "根证书指纹与二维码一致。请确认二维码来自自己的部署主机。"
                                else "请与部署主机 Dashboard「局域网连接」中的根证书指纹核对。")
                            Text("仅在此 App 内信任，不修改系统设置。")
                        }
                    },
                    confirmButton = { TextButton(onClick = { model.answerTrust(true) }) { Text("信任并登录") } },
                    dismissButton = { TextButton(onClick = { model.answerTrust(false) }) { Text("取消") } }
                )
            }
            state.error?.let { error ->
                AlertDialog(onDismissRequest = model::dismissError, title = { Text("操作未完成") }, text = { Text(error) },
                    confirmButton = { TextButton(onClick = model::dismissError) { Text("知道了") } })
            }
        }
    }
}

@Composable internal fun LoginScreen(busy: Boolean, login: (LoginEntry, String, String, (LoginFailure?) -> Unit) -> Unit) = AppTheme(dark = false) {
    var address by rememberSaveable { mutableStateOf("") }
    var expectedRoot by rememberSaveable { mutableStateOf<String?>(null) }
    var username by rememberSaveable { mutableStateOf("") }
    // Deliberately not saveable: passwords never enter saved instance state.
    var password by remember { mutableStateOf("") }
    var failure by remember(address, username, password) { mutableStateOf<LoginFailure?>(null) }
    var scanError by remember(address) { mutableStateOf<String?>(null) }
    var showAddressHelp by rememberSaveable { mutableStateOf(false) }
    if (showAddressHelp) {
        AlertDialog(
            onDismissRequest = { showAddressHelp = false },
            title = { Text("地址说明") },
            text = { Text("填写打开 AgentTeams 工作区的网址，包含 HTTP 或 HTTPS。在同一局域网内，可以扫描 Dashboard 设置中「局域网连接」的二维码。") },
            confirmButton = { TextButton(onClick = { showAddressHelp = false }) { Text("知道了") } },
        )
    }
    var scanning by rememberSaveable { mutableStateOf(false) }
    if (scanning) {
        AddressScanner(onDismiss = { scanning = false }) { raw ->
            scanning = false
            val entry = loginEntry(raw)
            if (entry == null) {
                scanError = "请扫描 Dashboard「局域网连接」中的地址二维码。"
            } else {
                if (entry.address != address || expectedRoot != entry.expectedRoot) password = ""
                address = entry.address
                expectedRoot = entry.expectedRoot
                failure = null
                scanError = null
            }
        }
    }
    val workspaceAddress = remember(address) { runCatching { ServerAddress(address) }.getOrNull() }
    val addressError = if (address.isNotEmpty() && workspaceAddress == null) {
        "请输入有效的 HTTP 或 HTTPS 地址，检查主机名和端口。"
    } else {
        failure?.takeIf { it.field == LoginField.CONTROLLER || it.field == LoginField.MATRIX }?.message
    }
    val credentialError = failure?.takeIf { it.field == LoginField.CREDENTIALS }?.message
    val valid = workspaceAddress != null && username.isNotBlank() && password.isNotEmpty()
    val window = LocalActivity.current?.window
    val view = LocalView.current
    DisposableEffect(window, view) {
        val bars = window?.let { WindowCompat.getInsetsController(it, view) }
        val lightStatus = bars?.isAppearanceLightStatusBars
        val lightNavigation = bars?.isAppearanceLightNavigationBars
        bars?.isAppearanceLightStatusBars = false
        bars?.isAppearanceLightNavigationBars = false
        onDispose {
            if (bars != null && lightStatus != null && lightNavigation != null) {
                bars.isAppearanceLightStatusBars = lightStatus
                bars.isAppearanceLightNavigationBars = lightNavigation
            }
        }
    }
    val overlay = Color(0xFF101E26)
    val sectionStyle = MaterialTheme.typography.titleMedium
    Scaffold(
        modifier = Modifier.fillMaxSize().background(overlay)
            .paint(painterResource(R.drawable.workspace_night), sizeToIntrinsics = false, contentScale = ContentScale.Crop)
            .background(Brush.verticalGradient(listOf(overlay.copy(alpha = 0.36f), overlay.copy(alpha = 0.56f), overlay.copy(alpha = 0.43f))))
            .imePadding(),
        containerColor = Color.Transparent,
    ) { padding ->
        val headerInset = (60.dp - padding.calculateTopPadding()).coerceAtLeast(0.dp)
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(
                Modifier.widthIn(max = 432.dp).fillMaxWidth().padding(top = headerInset + 16.dp, bottom = 20.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Image(painterResource(R.drawable.agentteams_login_brand), contentDescription = null, modifier = Modifier.size(52.dp))
                Text("AgentTeams", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = Color.White)
            }
            Column(
                modifier = Modifier.widthIn(max = 432.dp).fillMaxWidth()
                    .background(MaterialTheme.colorScheme.surface, RoundedCornerShape(16.dp))
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("地址", style = sectionStyle)
                        IconButton(onClick = { showAddressHelp = true }) {
                            Icon(Icons.Outlined.Info, contentDescription = "地址说明")
                        }
                        Spacer(Modifier.weight(1f))
                        IconButton(enabled = !busy, onClick = {
                            scanError = null
                            scanning = true
                        }) { Icon(Icons.Outlined.QrCodeScanner, contentDescription = "扫码填入地址") }
                    }
                    scanError?.let { ErrorBanner(it) }
                    LoginInput(address, { if (address != it) expectedRoot = null; address = it }, label = "地址", placeholder = "https://at.example.com", enabled = !busy,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                        errorMessage = addressError)
                    if (workspaceAddress?.usesUnencryptedHttp == true) {
                        Text("HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。",
                            color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite })
                    }
                    if (addressError != null) ErrorBanner(addressError)
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("账号", style = sectionStyle)
                    LoginInput(username, { username = it }, label = "用户名或完整 Matrix ID", enabled = !busy,
                        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false), errorMessage = credentialError)
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("密码", style = sectionStyle)
                    LoginInput(password, { password = it }, label = "密码", enabled = !busy,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        visualTransformation = PasswordVisualTransformation(), errorMessage = credentialError)
                }
                failure?.takeIf { it.field == LoginField.CREDENTIALS || it.field == LoginField.RATE_LIMIT }?.let { ErrorBanner(it.message.orEmpty()) }
                Button(
                    onClick = {
                        failure = null
                        login(LoginEntry(address, expectedRoot), username, password) { result ->
                            if (result == null) password = "" else failure = result
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                    enabled = valid && !busy,
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = actionPrimary,
                        contentColor = actionPrimaryInk,
                        disabledContainerColor = MaterialTheme.colorScheme.primaryContainer,
                        disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                ) {
                    if (busy) {
                        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = LocalContentColor.current)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (busy) "正在进入…" else "进入工作区",
                        style = MaterialTheme.typography.labelLarge.copy(fontSize = 15.sp, lineHeight = 20.sp))
                }
            }
            Column(
                modifier = Modifier.fillMaxWidth().padding(vertical = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text("随时随地，连接你的7*24 Agent助手团队",
                    textAlign = TextAlign.Center, color = Color.White,
                    style = MaterialTheme.typography.titleLarge.copy(
                        fontSize = 17.sp, lineHeight = 23.sp, lineBreak = LineBreak.Heading
                    ))
                Text("人与Agent团队，协作进化",
                    textAlign = TextAlign.Center, style = MaterialTheme.typography.bodySmall, color = Color(0xFFDDE9E9))
            }
        }
    }
}

@Composable private fun LoginInput(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    enabled: Boolean,
    keyboardOptions: KeyboardOptions,
    placeholder: String = label,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    errorMessage: String? = null
) {
    val colors = MaterialTheme.colorScheme
    val textStyle = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, lineHeight = 20.sp)
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = Modifier.fillMaxWidth().semantics {
            contentDescription = label
            if (errorMessage != null) error(errorMessage)
        },
        enabled = enabled,
        singleLine = true,
        keyboardOptions = keyboardOptions,
        visualTransformation = visualTransformation,
        cursorBrush = SolidColor(colors.onSurface),
        textStyle = textStyle.copy(color = colors.onSurface),
        decorationBox = { input ->
            Box(
                modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp)
                    .background(colors.surfaceContainer, RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                contentAlignment = Alignment.CenterStart
            ) {
                if (value.isEmpty()) {
                    Text(placeholder, Modifier.clearAndSetSemantics {}, color = colors.onSurfaceVariant,
                        style = textStyle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                input()
            }
        }
    )
}

@Composable internal fun Dashboard(state: AppState, model: AppViewModel) {
    val tab = state.selectedTab
    var boardSearch by rememberSaveable { mutableStateOf(false) }
    var boardQuery by rememberSaveable { mutableStateOf("") }
    var byProject by rememberSaveable { mutableStateOf(false) }
    var sortName by rememberSaveable { mutableStateOf(false) }
    var account by remember { mutableStateOf(false) }
    var archivedChats by remember { mutableStateOf(false) }
    var work by rememberSaveable { mutableIntStateOf(0) }
    var pending by rememberSaveable { mutableStateOf(false) }
    val pages = rememberSaveableStateHolder()
    var teamName by rememberSaveable { mutableStateOf<String?>(null) }
    var inbox by rememberSaveable { mutableStateOf("inbox") }
    LaunchedEffect(state.voice) {
        val target = state.voice ?: return@LaunchedEffect
        if (target.page == "board") {
            byProject = target.scope == "by_project"
            boardQuery = target.query
            boardSearch = target.query.isNotBlank()
        }
        teamName = target.id.takeIf { target.page == "team" }
        pending = target.page in inboxPages
        inbox = if (pending) target.page else "inbox"
        account = target.page == "account"
        archivedChats = target.page == "archived_chats"
        work = when (target.page) {
            "artifacts" -> 1
            "files" -> 2
            else -> 0
        }
        if (target.page !in setOf("board", "artifacts", "files", "archived_tasks")) model.consumeVoice(target)
    }
    if (archivedChats) TopicBrowser(state, model, null) { archivedChats = false }
    if (tab == 1 && teamName != null) {
        Box(Modifier.fillMaxSize()) {
            pages.SaveableStateProvider("team:$teamName") {
                TeamPage(state, model, state.teams.firstOrNull { it.name == teamName }) { teamName = null }
            }
            VoiceDock(state, model, "team")
        }
        return
    }
    val titles = listOf("助手", "团队", "工作台", "首页")
    val icons = listOf(Icons.Outlined.ChatBubbleOutline, Icons.Outlined.People, Icons.Outlined.WorkOutline, Icons.Outlined.Home)
    val onHome = !pending && tab == 3
    val onBoard = !pending && tab == 2 && work == 0
    fun closeSearch() { boardSearch = false; boardQuery = "" }
    BackHandler(onBoard && boardSearch) { closeSearch() }
    BackHandler(pending) { pending = false }
    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        Box(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().background(if (onHome) MaterialTheme.colorScheme.surfaceContainer else MaterialTheme.colorScheme.surface).padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (onBoard && boardSearch) {
                    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
                    SearchField(boardQuery, "搜索任务、Run ID、负责人或项目", Modifier.weight(1f).focusRequester(focus)) { boardQuery = it }
                    TextButton(onClick = ::closeSearch) { Text("取消") }
                    LaunchedEffect(Unit) { focus.requestFocus() }
                } else {
                    if (pending) {
                        IconButton(onClick = { pending = false }) { Icon(Icons.Default.Close, "返回") }
                    } else {
                        Image(painterResource(R.drawable.agentteams_brand), contentDescription = null, modifier = Modifier.size(32.dp))
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (pending) "待处理与提醒" else titles[tab], Modifier.weight(1f).semantics { heading() },
                        style = if (onHome) MaterialTheme.typography.titleLarge.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Normal)
                        else MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (!pending) {
                        val count = state.reminders.size + state.questions.size + state.approvals.size + state.attention.size +
                            state.invites.size + state.rooms.sumOf { it.mentionCount(state.session?.userId.orEmpty()) }
                        val bell: @Composable () -> Unit = {
                            IconButton(onClick = { inbox = "inbox"; pending = true }) {
                                BadgedBox(badge = { if (count > 0) Badge { Text(if (count > 99) "99+" else "$count") } }) {
                                    Icon(Icons.Outlined.Notifications, "待处理与提醒，${count} 条")
                                }
                            }
                        }
                        if (onBoard) {
                            Surface(shape = RoundedCornerShape(24.dp), shadowElevation = 2.dp,
                                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
                                Row {
                                    IconButton(onClick = { boardSearch = true }) { Icon(Icons.Outlined.Search, "搜索任务") }
                                    bell()
                                }
                            }
                            Spacer(Modifier.width(6.dp))
                        } else bell()
                    }
                    IconButton(onClick = { account = true }, modifier = Modifier.semantics { contentDescription = "账号与连接" }) {
                        Avatar(state.profile?.name ?: "我", small = true, account = state.avatarKey(state.session?.userId))
                    }
                }
            }
        }
        state.syncError?.let { SyncStatus(it) } ?: ResourceErrors(state.resourceErrors)
        if (!pending && tab == 2) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Tabs(listOf("任务", "产物", "文件"), work, divider = false) { work = it } }
                if (onBoard) {
                    var show by remember { mutableStateOf(false) }
                    Box {
                        IconButton(onClick = { show = true }) { Icon(Icons.Outlined.MoreHoriz, "看板设置") }
                        DropdownMenu(expanded = show, onDismissRequest = { show = false }) {
                            DropdownMenuItem(text = { Text(if (byProject) "按状态" else "按项目") },
                                onClick = { show = false; byProject = !byProject })
                            DropdownMenuItem(text = { Text(if (sortName) "最近活动" else "按名称") },
                                onClick = { show = false; sortName = !sortName })
                            DropdownMenuItem(text = { Text("刷新任务") }, enabled = !state.loading,
                                onClick = { show = false; model.refresh() })
                        }
                    }
                }
            }
            HorizontalDivider()
        }
        Box(Modifier.weight(1f)) {
            val page = if (pending) -1 else if (onHome) 5 else if (tab == 2) tab + work else tab
            pages.SaveableStateProvider(page) {
                when (page) {
                    -1 -> if (inbox == "inbox") WorkbenchScreen(state, model) else VoiceInbox(state, model, inbox)
                    0 -> AssistantsScreen(state, model)
                    1 -> TeamRoomsScreen(state, model) { teamName = it }
                    2 -> TaskBoardScreen(state, model::consumeVoice, boardQuery, byProject, sortName, model::taskMeta, model, model::openTask)
                    3 -> Artifacts(state, model)
                    4 -> WorkspaceFilesScreen(model)
                    5 -> HomeScreen(state, model, showInbox = { inbox = it; pending = true }, showTasks = {
                        closeSearch()
                        work = 0
                        model.selectTab(2)
                    })
                }
            }
            if (page != 3) VoiceDock(state, model, when {
                onHome -> "home"
                pending || tab == 0 -> "assistants"
                tab == 1 -> "teams"
                else -> "workbench"
            })
        }
        if (!pending) {
            HorizontalDivider()
            Row(Modifier.padding(horizontal = 9.dp, vertical = 5.dp)) {
                listOf(3, 0, 2, 1).forEach { index ->
                    val title = titles[index]
                    Column(Modifier.weight(1f).background(if (tab == index) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surface, RoundedCornerShape(8.dp))
                        .selectable(tab == index, role = Role.Tab) { model.selectTab(index) }.heightIn(min = 51.dp).padding(5.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                        Icon(icons[index], null, Modifier.size(20.dp))
                        Text(title, style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
        }
    }
    if (account) AccountSheet(state, model) { account = false }
}

@Composable private fun ReportingTimezoneSetting(api: ApiClient, session: AccountSession) {
    val scope = rememberCoroutineScope()
    var current by remember { mutableStateOf<ReportingTimezone?>(null) }
    var busy by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var choosing by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf("") }
    suspend fun sync(update: String? = null) {
        if (busy) return
        busy = true
        failed = false
        try {
            val result = api.reportingTimezone(session, update)
            current = result
            selection = result.timezone
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
        } finally {
            busy = false
        }
    }
    LaunchedEffect(Unit) { sync() }
    Text("Agent 回复时区", style = MaterialTheme.typography.titleMedium)
    if (busy) LinearProgressIndicator()
    if (failed) {
        Text(if (current == null) "无法读取时区，请检查连接和服务版本" else "保存失败，请重试",
            color = MaterialTheme.colorScheme.error)
        if (current == null) TextButton(onClick = { scope.launch { sync() } }) { Text("重新加载") }
    }
    current?.let { value ->
        val follow = "跟随实例 (${value.defaultTimezone})"
        Text("当前生效 · ${value.effectiveTimezone}", style = MaterialTheme.typography.bodySmall)
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(onClick = { choosing = true }, enabled = !busy, modifier = Modifier.weight(1f)) {
                Text(selection.ifEmpty { follow })
            }
            TextButton(onClick = { scope.launch { sync(selection) } }, enabled = !busy && selection != value.timezone) {
                Text("保存")
            }
        }
        if (choosing) {
            var filter by remember { mutableStateOf("") }
            val zones = remember {
                listOf("") + (java.util.TimeZone.getAvailableIDs().filter { '/' in it } + "UTC").distinct().sorted()
            }
            AlertDialog(onDismissRequest = { choosing = false }, title = { Text("回复时区") },
                text = {
                    Column {
                        OutlinedTextField(filter, { filter = it }, label = { Text("搜索时区") }, singleLine = true)
                        LazyColumn(Modifier.heightIn(max = 320.dp)) {
                            items(zones.filter { it.isEmpty() || it.contains(filter, ignoreCase = true) }) { zone ->
                                Text(zone.ifEmpty { follow }, Modifier.fillMaxWidth().clickable {
                                    selection = zone
                                    choosing = false
                                }.padding(vertical = 14.dp))
                            }
                        }
                    }
                }, confirmButton = { TextButton(onClick = { choosing = false }) { Text("取消") } })
        }
    }
}

@Composable private fun AccountSheet(state: AppState, model: AppViewModel, close: () -> Unit) {
    var editing by remember { mutableStateOf(false) }
    var updated by remember { mutableStateOf(false) }
    val session = state.session ?: return
    val connected = session.unifiedAvatarGateway || (session.dashboard != null && !state.storageExpired)
    if (editing && connected) {
        AvatarEditor(state, model) { editing = false; updated = it }
        return
    }
    var confirm by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.padding(24.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("账号与连接", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)
            key(session) { ReportingTimezoneSetting(model.api, session) }
            val preferences = LocalContext.current.getSharedPreferences("speech",0)
            val key = session.cloudSpeechKey
            var cloud by remember(key) { mutableStateOf(preferences.getBoolean(key,false)) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("会话持续语音使用百炼（中文）",Modifier.weight(1f))
                Switch(checked = cloud, onCheckedChange = {
                    cloud = it
                    preferences.edit().putBoolean(key,it).apply()
                })
            }
            Text("开启后长按会话麦克风，录音逐段上传至百炼并按量计费。离开会话时暂停。",style = MaterialTheme.typography.bodySmall)
            Row(Modifier.fillMaxWidth().clickable(enabled = connected && state.profile != null) { editing = true },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Avatar("我", account = state.avatarKey(state.session?.userId))
                Column(Modifier.weight(1f)) {
                    Text(state.profile?.name ?: "同步中")
                    Text(state.session?.userId.orEmpty(), style = MaterialTheme.typography.bodySmall)
                }
                Text(if (!connected) "连接后可更换头像" else if (updated) "头像已更新" else "更换头像")
            }
            TextButton(onClick = { model.refresh(); close() }, enabled = !state.loading) { Text("刷新数据") }
            Text("Matrix", style = MaterialTheme.typography.labelLarge)
            Text(state.session?.matrix.orEmpty())
            Text("Controller", style = MaterialTheme.typography.labelLarge)
            Text(state.session?.controller.orEmpty())
            if (state.session?.dashboard == null || state.storageExpired) {
                Column { StorageConnection(state, model::loginStorage) }
            } else Text("Dashboard 已连接 · 团队文件", style = MaterialTheme.typography.bodySmall)
            Text("登录凭据由 Android Keystore 加密保护，密码不会保存。", style = MaterialTheme.typography.bodySmall)
            OutlinedButton(onClick = model::clearMessageCache, enabled = !state.busy) { Text("清除消息缓存") }
            OutlinedButton(onClick = { confirm = true }, enabled = !state.busy) { Text("退出登录") }
            Spacer(Modifier.height(16.dp))
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("退出当前账号？") },
        text = { Text("将清除这台设备保存的登录凭据。") },
        confirmButton = { TextButton(onClick = { confirm = false; close(); model.logout() }) { Text("退出登录") } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("取消") } })
}

@Composable private fun WorkbenchScreen(state: AppState, model: AppViewModel) {
    val userId = state.session?.userId.orEmpty()
    val mentions = state.rooms.filter { it.mentionCount(userId) > 0 }
    val approvals = state.approvals
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { SectionTitle("待处理干预 · ${state.questions.size}") }
        if (state.questions.isEmpty()) item { EmptyRow("没有等待你答复的提问") }
        items(state.questions, key = { "question:${it.id}" }) { question ->
            ListItem(headlineContent = { Text(question.questions.joinToString("\n") { it.text }) },
                leadingContent = { Icon(Icons.AutoMirrored.Filled.HelpOutline, null) },
                modifier = Modifier.clickable { model.openRoom(question.roomId, eventId = question.eventId) })
        }
        item { SectionTitle("待处理事项 · ${state.attention.size}") }
        if (state.attention.isEmpty()) item { EmptyRow("没有等待你答复的任务") }
        items(state.attention, key = { it.id }) { work ->
            OutlinedCard(onClick = { model.openRoom(work.item.room_id, work.item.task_title, work.item.event_id.ifEmpty { null }) }, enabled = work.item.room_id.isNotEmpty(), modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(work.item.question)
                    Text("${work.project.title} · ${work.item.task_title}", style = MaterialTheme.typography.bodySmall)
                    if (work.item.room_id.isEmpty()) Text("尚未关联房间，可与 Manager 对话跟进。", style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        item { SectionTitle("待审批 · ${approvals.size}") }
        if (approvals.isEmpty()) item { EmptyRow("没有待处理的工具审批") }
        items(approvals, key = { it.id }) { approval ->
            OutlinedCard(onClick = { model.openRoom(approval.roomId, eventId = approval.eventId) }, modifier = Modifier.fillMaxWidth()) {
                ListItem(headlineContent = { Text(approval.tool) }, leadingContent = { Icon(Icons.Default.PanTool, null) }, supportingContent = { Text("进入房间查看并处理") })
            }
        }
        item { SectionTitle("房间邀请 · ${state.invites.size}") }
        if (state.invites.isEmpty()) item { EmptyRow("没有新的房间邀请") }
        items(state.invites.entries.toList(), key = { it.key }) { invite ->
            OutlinedCard(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(invite.value)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Button(
                            onClick = { model.join(invite.key) },
                            enabled = !state.busy,
                            colors = ButtonDefaults.buttonColors(containerColor = actionPrimary, contentColor = actionPrimaryInk),
                        ) { Text("加入房间") }
                        OutlinedButton(onClick = { model.rejectInvite(invite.key) }, enabled = !state.busy) { Text("拒绝") }
                    }
                }
            }
        }
        val health = state.managers.healthNotices(userId)
        if (health.isNotEmpty()) item { SectionTitle("模型健康提醒") }
        items(health, key = { "health:" + it.id }) { item ->
            ListItem(headlineContent = { Text(item.title) }, supportingContent = { Text(item.detail) },
                overlineContent = { Text(java.text.DateFormat.getDateTimeInstance().format(java.util.Date.from(item.instant))) })
        }
        item { SectionTitle("助手提醒") }
        if (state.reminders.isEmpty()) item { EmptyRow("没有未读的助手提醒") }
        items(state.reminders, key = { "reminder:${it.first}:${it.second.id}" }) { (roomId, message) ->
            val title = message.content.obj("org.agentteams.assistant_reminder")?.text("title").orEmpty()
            SummaryRow(title, message.body, account = state.avatarKey(message.sender, state.matrix.rooms[roomId])) {
                model.openRoom(roomId, eventId = message.id)
            }
        }
        item { SectionTitle("@我的提醒") }
        if (mentions.isEmpty()) item { EmptyRow("没有未读的 @提醒") }
        items(mentions, key = { it.id }) { room ->
            ListItem(headlineContent = { Text(room.name) }, trailingContent = { Badge { Text("${room.mentionCount(userId)}") } },
                modifier = Modifier.clickable { model.openRoom(room.id, eventId = room.lastMention(userId), mention = true) })
        }
    }
}

@Composable private fun AssistantsScreen(state: AppState, model: AppViewModel) {
    val rooms = state.assistantRooms
    var parent by remember { mutableStateOf<RoomDestination?>(null) }
    var archive by remember { mutableStateOf(false) }
    if (archive || parent != null) TopicBrowser(state,model,parent) { archive = false; parent = null }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 16.dp)) {
        if (rooms.isNotEmpty()) item {
            Row(Modifier.fillMaxWidth(),horizontalArrangement = Arrangement.End) {
                TextButton(onClick = { archive = true }) { Text("已归档会话") }
            }
        }
        if (rooms.isEmpty()) item { EmptyRow(if (state.loading || state.matrix.nextBatch == null) "正在同步会话…" else "暂无可访问的助手。团队群聊可从我的团队进入。") }
        rooms.groupBy { dest -> if (state.teams.any { it.leaderDMRoomID == dest.id }) "团队助手" else "平台助手" }
            .forEach { (section, conversations) ->
                item { SectionTitle(section) }
                items(conversations, key = { it.id }) { destination ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) {
                            ConversationRow(destination.name, state.matrix.rooms.getValue(destination.id), state.assistantAvatar(destination)) { model.openConversation(destination) }
                        }
                        IconButton(onClick = { parent = destination }) { Icon(Icons.Outlined.MoreHoriz, "切换或新建会话") }
                    }
                }
            }
    }
}

internal val ChatRoom.preview get() = if (encrypted) "加密房间" else lastContent?.displayBody ?: "暂无消息"
internal val ChatRoom.activityLabel get() = lastContent?.let {
    java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault()).format(java.util.Date(it.timestamp))
}.orEmpty()

@Composable internal fun ConversationRow(name: String, room: ChatRoom, account: AvatarKey? = null, group: List<AvatarKey> = emptyList(), open: () -> Unit) {
    SummaryRow(name, room.preview, room.activityLabel, room.unread, account, group, conversation = true, open = open)
}

@Composable fun SectionTitle(title: String) { Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 12.dp).semantics { heading() }) }
@Composable private fun EmptyRow(text: String) { Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(vertical = 8.dp)) }
@Composable fun ErrorBanner(text: String) {
    Text(text, color = MaterialTheme.colorScheme.onErrorContainer, style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }
            .background(MaterialTheme.colorScheme.errorContainer).padding(12.dp))
}
@Composable internal fun SyncStatus(text: String) {
    Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }
            .background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 12.dp, vertical = 8.dp))
}
@Composable private fun ResourceErrors(errors: List<String>) {
    var expanded by remember { mutableStateOf(false) }
    if (errors.isNotEmpty()) Column {
        TextButton(onClick = { expanded = !expanded }) { Text("部分数据暂不可用（${errors.size}）") }
        if (expanded) Column(Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState())) { errors.forEach { ErrorBanner(it) } }
    }
}
