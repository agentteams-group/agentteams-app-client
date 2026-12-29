package org.agentteams.wear

import android.Manifest
import android.app.job.JobScheduler
import android.content.*
import android.os.*
import android.view.WindowInsets
import android.speech.RecognizerIntent
import androidx.activity.ComponentActivity
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.animation.core.*
import androidx.compose.ui.draw.rotate
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.*
import kotlinx.coroutines.*
import org.agentteams.mobile.core.QuestionRequest
import org.agentteams.mobile.core.PersistLimits
import java.time.Instant

private val Green = Color(0xFF1BC67B)
private val Muted = Color(0xFFB0B3BA)
private val Red = Color(0xFFFF767B)
private val Panel = Color(0xFF1B1D20)
private val Type = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, color = Color.White, fontWeight = FontWeight.Light)

class MainActivity : ComponentActivity() {
    private val state by viewModels<WatchState>()
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val roundDemo = BuildConfig.DEBUG && intent.getBooleanExtra("round", false)
        state.start(intent.getStringExtra("demo"))
        inbox(intent)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Green, background = Color.Black)) {
                Watch(state, roundDemo)
            }
        }
        if (roundDemo) window.decorView.post { window.insetsController?.hide(WindowInsets.Type.systemBars()) }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                if (!state.busy && state.page == Page.HOME) state.refresh()
                while (true) {
                    delay(45000)
                    if (state.page == Page.HOME && state.session != null) state.refresh()
                }
            }
        }
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        inbox(intent)
    }
    private fun inbox(intent: Intent) {
        val target = intent.getStringExtra("inbox") ?: return
        state.home()
        state.page = if (target == "pending") Page.PENDING else Page.RECENT
        if (state.session != null) state.refresh()
        intent.removeExtra("inbox")
    }
}

@Composable private fun Line(text: String, color: Color = Color.White, small: Boolean = false, lines: Int = Int.MAX_VALUE) {
    Text(text, color = color, style = if (small) Type.copy(fontSize = 12.sp, lineHeight = 16.sp) else Type,
        maxLines = lines, overflow = TextOverflow.Ellipsis)
}

@Composable private fun Tile(icon: ImageVector, text: String, value: String = "", color: Color = Green,
                             voice: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).clip(RoundedCornerShape(18.dp))
        .background(if (voice) Color(0xFF06261C) else Panel).clickable(enabled = enabled, onClick = onClick)
        .padding(horizontal = 11.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Icon(icon, null, tint = if (enabled) color else Muted, modifier = Modifier.size(16.dp))
        Line(text, if (!enabled) Muted else if (color == Red) Red else Color.White, lines = 1)
        if (value.isNotEmpty()) {
            Spacer(Modifier.weight(1f))
            Line(value, color, small = true, lines = 1)
        }
    }
}

@Composable private fun Field(hint: String, text: String, secret: Boolean = false, change: (String) -> Unit) {
    BasicTextField(text, change, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Panel)
        .heightIn(min = 40.dp).padding(horizontal = 10.dp, vertical = 9.dp),
        textStyle = Type, cursorBrush = SolidColor(Green), singleLine = secret,
        keyboardOptions = KeyboardOptions(keyboardType = if (secret) KeyboardType.Password else KeyboardType.Text),
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        decorationBox = { inner -> Box { if (text.isEmpty()) Line(hint, Muted); inner() } })
}

// Keep the primary controls inside the dial. The next group starts below the fold.
@Composable private fun RoundHome(s: WatchState) {
    val diameter = LocalConfiguration.current.screenWidthDp.dp
    val gap = if (diameter < 210.dp) 4.dp else 6.dp
    Column(Modifier.fillMaxWidth().heightIn(min = diameter - (if (diameter < 210.dp) 44.dp else 51.dp)),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(gap)) {
        Tile(Wave, "语音", s.target?.name ?: "选择助手", voice = true) {
            s.page = if (s.target == null) Page.CHOOSE else Page.TALK
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
            for ((page, count) in listOf(Page.PENDING to s.board.pending.size, Page.RUNS to s.board.active.size)) {
                Column(Modifier.weight(1f).clip(RoundedCornerShape(17.dp)).background(Panel)
                    .clickable { s.page = page }.padding(vertical = gap),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Line(count.toString(), Green)
                    Line(page.label, small = true)
                }
            }
        }
        Box(Modifier.widthIn(max = diameter * 0.65f)) {
            Tile(Icons.Outlined.Notifications, "消息与提醒") { s.page = Page.RECENT }
        }
    }
}

@Composable private fun Watch(s: WatchState, roundDemo: Boolean) {
    BackHandler(s.page != Page.HOME) { s.back() }
    val round = LocalConfiguration.current.isScreenRound || roundDemo
    val roundHome = round && s.page == Page.HOME && (s.demo || s.session != null)
    val compact = roundHome && LocalConfiguration.current.screenWidthDp < 210
    val edge = if (compact) 12.dp else if (round) 19.dp else 8.dp
    val scope = rememberCoroutineScope()
    // Keep the list position while reading a card or composing its reply.
    val listScroll = rememberScrollState()
    val pageScroll = rememberScrollState()
    val scroll = when (s.page) {
        Page.PENDING, Page.RECENT, Page.RUNS -> listScroll
        else -> pageScroll
    }
    val focus = remember { FocusRequester() }
    LaunchedEffect(s.page, s.session?.id, s.issue, s.prompt) {
        if (s.page == Page.HOME) listScroll.scrollTo(0)
        if (scroll !== listScroll || s.issue.isNotBlank()) scroll.scrollTo(0)
        focus.requestFocus()
    }
    val backGesture = if (s.page == Page.HOME) Modifier else Modifier.pointerInput(s.page) {
        var offset = 0f
        detectHorizontalDragGestures(
            onDragStart = { offset = 0f },
            onDragEnd = { if (offset > size.width * .35f) s.back() }
        ) { _, delta -> offset += delta }
    }
    Column(Modifier.fillMaxSize().then(backGesture).clip(if (roundDemo) CircleShape else RectangleShape).background(Color.Black).onRotaryScrollEvent {
        scope.launch { scroll.scrollBy(it.verticalScrollPixels) }; true
    }.focusRequester(focus).focusable().verticalScroll(scroll)
        .padding(horizontal = if (round) 25.dp else 10.dp)
        .padding(top = edge, bottom = if (roundHome) 0.dp else edge),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (s.busy && roundHome) CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 1.dp)
            else if (s.page == Page.HOME) Image(painterResource(R.drawable.brand), null, Modifier.size(20.dp))
            Line(if (roundHome && s.issue == "已提交") s.issue else if (s.page == Page.DETAIL) s.item?.label.orEmpty() else s.page.label, Muted, true)
        }

        if (s.busy && !roundHome) LinearProgressIndicator(Modifier.fillMaxWidth(0.52f))
        if (!roundHome && s.issue.isNotBlank()) Line(s.issue, Green, true)
        val trust = s.prompt
        if (trust != null) {
            Line(if (trust.changed) "根证书已变更" else "核对根证书 SHA-256", Red, true)
            Line(trust.address, Muted, true)
            Line(trust.fingerprint.chunked(12).joinToString("\n"), Color.White, true)
            Tile(Icons.AutoMirrored.Outlined.ArrowForward, "一致，信任") { s.confirm(true) }
            Tile(Icons.Outlined.Close, "取消") { s.confirm(false) }
        } else if (s.session == null && !s.demo) {
            var address by remember { mutableStateOf("https://") }
            var user by remember { mutableStateOf("") }
            var password by remember { mutableStateOf("") }
            Field("实例地址", address) { address = it }
            if (address.startsWith("http://", true)) Line("HTTP 未加密，仅限可信局域网", Red, true)
            Field("用户名", user) { user = it }
            Field("密码", password, true) { password = it }
            Tile(Icons.AutoMirrored.Outlined.ArrowForward, "登录") {
                if (!s.busy && password.isNotEmpty() && user.isNotBlank()) {
                    s.login(address, user, password)
                    password = ""
                }
            }
        } else when (s.page) {
            Page.HOME -> {
                if (round) {
                    if (s.issue.isNotBlank() && s.issue != "已提交") Line(s.issue, Green, true)
                    RoundHome(s)
                } else {
                    Tile(Wave, "语音", s.target?.name ?: "选择助手", voice = true) {
                        s.page = if (s.target == null) Page.CHOOSE else Page.TALK
                    }
                    Tile(Icons.Outlined.MailOutline, "待处理", s.board.pending.size.toString()) { s.page = Page.PENDING }
                    Tile(Bolt, "执行中", s.board.active.size.toString()) { s.page = Page.RUNS }
                    Tile(Icons.Outlined.Notifications, "消息与提醒") { s.page = Page.RECENT }
                }
                val height = if (round) LocalConfiguration.current.screenHeightDp.dp else 0.dp
                Column(Modifier.fillMaxWidth().heightIn(min = height),
                    verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    val outer = Modifier.fillMaxWidth(if (round) 0.88f else 1f)
                    Box(outer) { Tile(Icons.Outlined.Person, "切换助手", color = Muted) { s.page = Page.CHOOSE } }
                    Tile(Icons.Outlined.Settings, "设置", color = Muted) { s.page = Page.SETTINGS }
                    Box(outer) { Tile(Icons.Outlined.Refresh, "刷新", color = Muted) { s.refresh() } }
                }
            }
            Page.PENDING, Page.RUNS, Page.RECENT -> {
                val items = when (s.page) {
                    Page.PENDING -> s.board.pending
                    Page.RUNS -> s.board.active
                    else -> s.board.recent
                }
                val health = if (s.page == Page.RECENT) s.board.health else emptyList()
                for (notice in health) {
                    Line(notice.title, Green, true, 2)
                    Line(notice.detail, lines = 3)
                    Line(java.text.DateFormat.getDateTimeInstance().format(java.util.Date.from(notice.instant)), Muted)
                }
                if (items.isEmpty() && health.isEmpty()) Line("暂无内容", Muted)
                for (card in items) {
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Panel)
                        .clickable { s.detail(card) }.padding(10.dp)) {
                        Line(card.label + "  " + card.route.name, Green, true, 1)
                        Line(card.title, lines = 2)
                    }
                }
            }
            Page.CHOOSE -> {
                if (s.board.routes.isEmpty()) Line("暂无可用助手", Muted)
                for (route in s.board.routes) Tile(Icons.Outlined.Person, route.name) { s.chosen = route; s.home() }
            }
            Page.SETTINGS -> Settings(s)
            Page.DETAIL -> s.item?.let { Detail(s, it, roundDemo) }
            Page.TALK -> Talk(s)
        }
        if (round && !roundHome) Spacer(Modifier.height(20.dp))
    }
}

@Composable private fun Detail(s: WatchState, item: Item, roundDemo: Boolean) {
    val approval = item.approval
    val run = item.run
    var confirm by remember(item) { mutableStateOf<Action?>(null) }
    Line(item.route.name, Green, true)
    if (item.question != null) { Questions(s, item, item.question); return }
    val review = approval?.taskId != null
    val title = if (review) item.title.removeSuffix(" · 待你确认") else item.title
    Line(title)
    item.reason?.let { Line(it, Muted, true) }
    if (approval != null) {
        if (!review && approval.parameters.isNotBlank()) Line(approval.parameters, small = true)
        approval.riskDetails?.let { risk ->
            val impact = if (review) risk.removePrefix("是否批准「$title」这份提交？") else risk
            Line(impact, Muted, true)
        }
    }
    confirm?.let { action ->
        val allow = action is Action.Decision && action.allow
        val question = when {
            action is Action.Persist -> if (item.task?.status != "blocked" && item.task?.persist?.paused == true)
                "关闭巡检并恢复任务？将解除时间和预算限制。" else "关闭巡检并解除时间和预算限制？"
            action is Action.Control -> "确认停止执行？"
            !allow -> "确认拒绝？"
            review -> "确认批准交付？"
            else -> "确认批准一次？"
        }
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { confirm = null },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)
        ) {
            Column(
                Modifier.fillMaxSize().clip(if (roundDemo) CircleShape else RectangleShape)
                    .background(Color.Black).padding(horizontal = 24.dp)
                    .verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(9.dp, Alignment.CenterVertically)
            ) {
                Text(question, style = Type, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                Text(title, style = Type.copy(fontSize = 12.sp, lineHeight = 16.sp), color = Muted,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                    IconButton(onClick = { confirm = null }, modifier = Modifier.size(48.dp)
                        .background(Panel, CircleShape)) {
                        Icon(Icons.Outlined.Close, "取消", tint = Muted)
                    }
                    val tint = if (allow) Green else Red
                    IconButton(onClick = {
                        if (confirm == action && !s.busy) {
                            confirm = null
                            s.submit(action)
                        }
                    }, modifier = Modifier.size(48.dp).background(tint.copy(alpha = .16f), CircleShape)) {
                        Icon(Icons.Outlined.Check, question.removeSuffix("？"), tint = tint)
                    }
                }
            }
        }
    }
    when {
        approval != null && approval.allowed() -> Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) {
            for (allow in listOf(false, true)) {
                val color = if (allow) Green else Red
                IconButton(onClick = { confirm = Action.Decision(item, allow) },
                    modifier = Modifier.size(44.dp).background(color.copy(alpha = 0.16f), CircleShape)) {
                    Icon(if (allow) Icons.Outlined.Check else Icons.Outlined.Close, if (allow) "批准" else "拒绝",
                        tint = color, modifier = Modifier.size(21.dp))
                }
            }
        }
        approval != null -> Line("请在 Web 或手机端核对后处理", Green, true)
        run != null -> {
            if (run.steer) Tile(Wave, "追加指令") { s.page = Page.TALK }
            if (run.stop) Tile(Stop, "停止执行", color = Red) { confirm = Action.Control(item, null) }
        }
        item.task != null -> {
            val watch = item.task.persist
            val paused = item.task.status != "blocked" && watch?.paused == true
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (watch != null) {
                    val angle = if (item.task.status == "blocked" || watch.paused || watch.state.endsWith("unavailable")) 0f else
                        rememberInfiniteTransition(label = "persist").animateFloat(
                            0f, 360f, infiniteRepeatable(tween(5000, easing = LinearEasing)), label = "rotation"
                        ).value
                    Icon(Icons.Outlined.Refresh, null, Modifier.size(16.dp).rotate(angle), tint = Color.White)
                    Spacer(Modifier.width(6.dp))
                }
                Text("持续模式 · " + (if (item.task.status == "blocked") "任务受阻" else watch?.label ?: "已关闭"))
            }
            if (watch != null) {
                if (paused) watch.reason?.let { Text(it) }
                else if (watch.state == "usage_unavailable") Text("等待用量上报后再巡检。")
                if (watch.goal.isNotEmpty()) Text(watch.goal)
                if (watch.limitSummary.isNotEmpty()) Text(watch.limitSummary)
                if (paused) {
                    Text("已完成的工作会保留。进行中的步骤仍可提交，恢复后再派发新步骤。")
                    if (!item.mayManage) Text("请联系管理员调整限制后恢复。")
                }
            }
            if (item.mayManage) {
                if (watch != null && watch.generation.isBlank()) {
                    Text("缺少巡检版本，请刷新后重试。")
                } else {
                    var editing by remember(item) { mutableStateOf(false) }
                    if (watch != null && !watch.paused && item.task.status != "blocked" && !watch.state.endsWith("unavailable")) {
                        Tile(Icons.Outlined.Refresh, if (editing) "收起" else "调整限制") { editing = !editing }
                    }
                    if (watch == null || paused || editing) Limits(s, item)
                    if (watch != null) Tile(Icons.Outlined.Close, if (paused) "关闭并恢复" else "关闭巡检", color = Red) {
                        confirm = Action.Persist(item, "off")
                    }
                }
            }
        }
        item.route.agent.isNotBlank() -> Tile(Icons.AutoMirrored.Outlined.ArrowBack, "语音回复") { s.page = Page.TALK }
    }
    if (review && approval.parameters.isNotBlank()) {
        var expanded by remember(item) { mutableStateOf(false) }
        TextButton(onClick = { expanded = !expanded }) {
            Line(if (expanded) "收起详情" else "提交详情", Green, true)
        }
        if (expanded) Line(approval.parameters, small = true)
    }
}

@Composable private fun Limits(s: WatchState, item: Item) {
    val watch = item.task?.persist
    var goal by remember(item) { mutableStateOf("") }
    var hours by remember(item) { mutableStateOf("") }
    var budget by remember(item) { mutableStateOf("") }
    val needsTime = watch?.expired == true
    val needsBudget = watch?.state == "budget_reached"
    if (watch == null) Field("目标与验收条件", goal) { goal = it }
    else Text("时长从现在起算。留空沿用原限制。")
    Field(if (needsTime) "从现在起延长几小时" else "时长（小时，选填）", hours) { hours = it }
    Field(if (needsBudget) "提高 Token 总预算" else "Token 总预算（选填）", budget) { budget = it }
    val duration = hours.trim().toIntOrNull()?.takeIf { it > 0 }
    val deadline = duration?.let { Instant.now().plusSeconds(it * 3600L).toString() }
        ?.takeUnless { it.startsWith("+") }
    val tokens = budget.trim().toLongOrNull()
    val error = when {
        hours.isNotBlank() && deadline == null -> "请输入有效的正整数小时数。"
        budget.isNotBlank() && tokens == null -> "请输入整数 Token 总预算。"
        else -> PersistLimits.validate(watch, deadline, tokens)
    }
    if (error != null) Text(error)
    val title = if (watch == null) "开启巡检" else if (watch.paused) "调整并恢复" else "保存限制"
    val changed = watch == null || deadline != null || tokens != null
    Tile(Icons.Outlined.Refresh, title, enabled = !s.busy && error == null && changed) {
        s.submit(Action.Persist(item, "follow_up", watch?.goal ?: goal.trim(), deadline, tokens))
    }
}

@Composable private fun Questions(s: WatchState, item: Item, q: QuestionRequest) {
    val answers = remember(item) { mutableStateMapOf<String, Set<String>>() }
    val custom = remember(item) { mutableStateMapOf<String, String>() }
    for (question in q.questions) {
        Line(question.text)
        val id = question.id
        for (option in question.options) {
            val current = answers[id].orEmpty()
            val checked = option.id in current
            Tile(if (checked) Icons.Outlined.CheckCircle else Ring, option.label) {
                custom.remove(id)
                answers[id] = if (checked) current - option.id else if (question.multiSelect) current + option.id else setOf(option.id)
            }
            option.description?.let { Line(it, Muted, true) }
        }
        Field("自定义回答", custom[id].orEmpty()) { custom[id] = it; if (it.isNotBlank()) answers.remove(id) }
    }
    Tile(Icons.AutoMirrored.Outlined.Send, "提交回答") { s.submit(Action.Answer(item, answers.toMap(), custom.toMap())) }
}

@Composable private fun Talk(s: WatchState) {
    val route = s.target ?: return
    val parent = s.item
    val speech = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        it.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { text -> s.draft = text }
    }
    Tile(Mic, "发给 " + route.name, voice = true) {
        try {
            speech.launch(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM))
        } catch (_: ActivityNotFoundException) { s.issue = "没有系统听写服务，可手动输入" }
    }
    Field("轻点输入文字", s.draft) { s.draft = it }
    Tile(Icons.AutoMirrored.Outlined.Send, "确认发送", enabled = !s.busy && s.draft.isNotBlank()) {
        if (s.draft.isNotBlank()) s.submit(if (parent?.run != null) Action.Control(parent, s.draft)
            else Action.Message(route, s.draft, parent))
    }
}

@Composable private fun Settings(s: WatchState) {
    val context = androidx.compose.ui.platform.LocalContext.current
    var enabled by remember { mutableStateOf(context.getSystemService(JobScheduler::class.java).getPendingJob(Reminders.ID) != null) }
    fun toggle() {
        if (Reminders.toggle(context, s.board, !enabled)) enabled = !enabled else s.issue = "系统无法安排检查"
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) toggle() else s.issue = "请允许通知"
    }
    val account = s.session
    var name by remember(account) { mutableStateOf(account?.let { watchDisplayName(it.userId) } ?: "预览") }
    var avatar by remember(account) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(account) {
        if (account != null) {
            try {
                val bytes = s.loadIdentity(account) { name = it }
                avatar = withContext(Dispatchers.Default) {
                    android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* The account initial remains available offline. */ }
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Box(Modifier.size(28.dp).clip(CircleShape).background(Panel), contentAlignment = Alignment.Center) {
            val picture = avatar
            if (picture == null) Line(name.take(1).uppercase(), Green)
            else Image(picture, null, Modifier.fillMaxSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        }
        Line(name, lines = 1)
    }
    if (!s.demo) {
        Tile(Icons.Outlined.Notifications, if (enabled) "关闭提醒" else "开启提醒") {
            if (!enabled && Build.VERSION.SDK_INT >= 33) permission.launch(Manifest.permission.POST_NOTIFICATIONS)
            else toggle()
        }
        Line("系统定期检查，提醒可能延迟", Muted, true)
    }
    var confirmingLogout by remember { mutableStateOf(false) }
    Tile(Icons.AutoMirrored.Outlined.ExitToApp, "退出登录", color = Red, enabled = !s.busy) { confirmingLogout = true }
    if (confirmingLogout) {
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { confirmingLogout = false },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)
        ) {
            Column(Modifier.fillMaxSize().background(Color.Black).verticalScroll(rememberScrollState())
                .padding(horizontal = 28.dp, vertical = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
                Line("退出手表登录？")
                Tile(Icons.Outlined.Close, "取消") { confirmingLogout = false }
                Tile(Icons.AutoMirrored.Outlined.ExitToApp, "确认退出", color = Red) {
                    confirmingLogout = false
                    s.logout()
                }
            }
        }
    }
}
