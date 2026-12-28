package org.agentteams.mobile

import android.os.Build
import android.text.InputType
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.GroupAdd
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.widget.doAfterTextChanged
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*
import java.time.Duration
import java.time.Instant
import java.util.UUID

internal data class ManagerInputContext(val session: AccountSession, val room: String, val manager: String)

internal fun AppState.managerInput(room: String): ManagerInputContext? {
    val account = session ?: return null
    if (profile?.isPlatformAdmin != true || matrix.rooms[room]?.encrypted != false || archived(room)) return null
    if (!canAccessRoom(room)) return null
    val target = managers.firstOrNull { it.roomID == (topicParent(room) ?: room) }?.matrixUserID ?: return null
    if (!target.startsWith("@") || ':' !in target || target == account.userId) return null
    return ManagerInputContext(account,room,target)
}
private fun AppViewModel.active(context: ManagerInputContext): Boolean =
    state.value.let { it.selectedRoom?.id == context.room && it.managerInput(context.room) == context }

private class SquadDeploymentDraft(val template: SquadTemplate) {
    var name by mutableStateOf(template.name)
    var repository by mutableStateOf("")
    var selectedModel by mutableStateOf("")
    var request = UUID.randomUUID()
    var error by mutableStateOf<String?>(null)
    var uncertain by mutableStateOf(false)

    fun edited() {
        request = UUID.randomUUID()
        error = null
        uncertain = false
    }
}

@Composable
internal fun ManagerSquadEntry(context: ManagerInputContext, model: AppViewModel, onSent: (Boolean) -> Unit) {
    var templates by remember(context) { mutableStateOf(emptyList<SquadTemplate>()) }
    var draft by remember(context) { mutableStateOf<SquadDeploymentDraft?>(null) }
    var showingForm by remember(context) { mutableStateOf(false) }
    fun open(template: SquadTemplate) {
        if (draft?.template !== template) draft = SquadDeploymentDraft(template)
        onSent(false)
        showingForm = true
    }
    var expanded by remember(context) { mutableStateOf(false) }
    var attempt by remember(context) { mutableIntStateOf(0) }
    var loading by remember(context) { mutableStateOf(true) }
    LaunchedEffect(context, attempt) {
        loading = true
        templates = SquadCatalog.load()
        loading = false
    }
    Box {
        DropdownMenuItem(text = { Text("部署小队") }, onClick = { expanded = true },
            leadingIcon = { Icon(Icons.Outlined.GroupAdd,null,Modifier.size(19.dp)) })
        DropdownMenu(expanded,onDismissRequest = { expanded = false }) {
            if (templates.isEmpty()) {
                DropdownMenuItem(text = { Text(if (loading) "正在加载…" else "重新加载小队模板") },
                    enabled = !loading, onClick = { attempt++ })
            }
            templates.forEach { template ->
                DropdownMenuItem(text = { Text(template.title) },onClick = { expanded = false; open(template) })
            }
        }
    }
    if (showingForm) draft?.let {
        SquadDeploymentForm(it,context,model,close = { showingForm = false },sent = {
            showingForm = false
            draft = null
            onSent(true)
        })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SquadDeploymentForm(
    draft: SquadDeploymentDraft, context: ManagerInputContext, model: AppViewModel, close: () -> Unit, sent: () -> Unit,
) {
    val template = draft.template
    var busy by remember(template) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = {
        !busy || it != SheetValue.Hidden
    })
    val theme = MaterialTheme.colorScheme
    val typography = MaterialTheme.typography
    ModalBottomSheet(onDismissRequest = { if (!busy) close() },sheetState = sheet,containerColor = theme.surface) {
        Column(Modifier.fillMaxWidth().imePadding()) {
            Column(
                Modifier.weight(1f,fill = false).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(template.title,style = typography.headlineSmall)
                    Text(template.description,color = theme.onSurfaceVariant,style = typography.bodyMedium)
                    Text("清单版本 ${template.version}",color = theme.onSurfaceVariant,style = typography.bodySmall)
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (field in template.fields) {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(field.label,style = typography.titleSmall)
                            if (field.options.isNotEmpty()) {
                                var expanded by remember { mutableStateOf(false) }
                                Box {
                                    Action(draft.selectedModel.ifEmpty { "当前集群默认模型" } + " ⌄",enabled = !busy) { expanded = true }
                                    DropdownMenu(expanded,onDismissRequest = { expanded = false }) {
                                        (listOf("") + field.options).forEach { option ->
                                            DropdownMenuItem(text = { Text(option.ifEmpty { "当前集群默认模型" }) },onClick = {
                                                if (option != draft.selectedModel) { draft.selectedModel = option; draft.edited() }
                                                expanded = false
                                            })
                                        }
                                    }
                                }
                            } else {
                                val value = when (field.key) { "name" -> draft.name; "repository" -> draft.repository; else -> draft.selectedModel }
                                val placeholder = when (field.key) { "name" -> "输入小队标识"; "repository" -> "owner/repo"; else -> "当前集群默认模型" }
                                BasicTextField(value,onValueChange = {
                                    when (field.key) { "name" -> draft.name = it; "repository" -> draft.repository = it; else -> draft.selectedModel = it }
                                    draft.edited()
                                },enabled = !busy,singleLine = true,textStyle = typography.titleSmall.copy(color = theme.onSurface),
                                    cursorBrush = SolidColor(theme.onSurface),modifier = Modifier.fillMaxWidth().semantics { contentDescription = field.label },
                                    decorationBox = { inner ->
                                        Box(Modifier.fillMaxWidth().heightIn(min = 38.dp).background(theme.surfaceVariant,RoundedCornerShape(8.dp))
                                            .padding(horizontal = 10.dp,vertical = 8.dp),contentAlignment = Alignment.CenterStart) {
                                            if (value.isEmpty()) Text(placeholder,color = theme.onSurfaceVariant,style = typography.titleSmall)
                                            inner()
                                        }
                                    })
                            }
                        }
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("将部署的角色 · Codex",style = typography.titleSmall)
                    OutlinedCard(shape = RoundedCornerShape(12.dp),colors = CardDefaults.outlinedCardColors(containerColor = theme.surface),
                        border = androidx.compose.foundation.BorderStroke(1.dp,theme.outlineVariant)) {
                        template.agents.forEachIndexed { index, agent ->
                            if (index > 0) HorizontalDivider(Modifier.padding(start = 12.dp),color = theme.outlineVariant)
                            Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp,vertical = 7.dp)) {
                                Text(agent.title,style = typography.titleSmall)
                                Text("${draft.name}-${agent.role} · ${agent.skill}",color = theme.onSurfaceVariant,style = typography.bodySmall)
                            }
                        }
                    }
                }
                Row(
                    Modifier.fillMaxWidth().background(theme.surfaceVariant,RoundedCornerShape(10.dp)).padding(10.dp),
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    Icon(Icons.Outlined.Lock,null,Modifier.size(16.dp),tint = theme.onSurfaceVariant)
                    Text(if (template.development)
                        "为本队四个 Worker 启用工具自动审批。需要 GitHub 授权时，Manager 会在私聊发来安全输入卡片。"
                        else "沿用部署的默认工具审批策略。",
                        color = theme.onSurfaceVariant,style = typography.bodySmall)
                }
                draft.error?.let { Text(it,color = theme.error) }
                Spacer(Modifier.height(2.dp))
            }
            HorizontalDivider(color = theme.outlineVariant)
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp),horizontalArrangement = Arrangement.spacedBy(8.dp,Alignment.End),
                verticalAlignment = Alignment.CenterVertically) {
                Action("关闭",enabled = !busy,click = close)
                Action(if (busy) "发送中…" else if (draft.uncertain) "以同一请求重试" else template.submitLabel,enabled = !busy,primary = true) action@{
                    if (busy || !model.active(context)) return@action
                    val id = draft.request
                    val prompt = try { template.deploymentPrompt(draft.name,draft.repository,draft.selectedModel,id) }
                        catch (_: IllegalArgumentException) { draft.error = "请检查小队标识、仓库格式和模型。"; return@action }
                    busy = true
                    draft.error = null
                    scope.launch {
                        try {
                            model.api.deploySquad(context.session,context.room,context.manager,prompt,id.toString())
                            if (model.active(context)) sent()
                        } catch (cancelled: CancellationException) { throw cancelled }
                        catch (failure: Exception) {
                            if (failure is ApiException && failure.status in listOf(401,403)) {
                                draft.error = "默认 Manager 未就绪、会话已失效或当前账号无权发送。"
                            } else {
                                draft.uncertain = true
                                draft.error = "发送结果未确认。请先查看私聊，再用同一请求重试。"
                            }
                        } finally { busy = false }
                    }
                }
            }
        }
    }
}

@Composable
internal fun ManagerSecureInputCard(context: ManagerInputContext, marker: SecureInputMarker, model: AppViewModel) {
    var ticket by remember(context,marker.id) { mutableStateOf<SecureInputTicket?>(null) }
    var credential by remember(context,marker.id) { mutableStateOf("") }
    var error by remember(context,marker.id) { mutableStateOf<String?>(null) }
    var operation by remember(context,marker.id) { mutableStateOf<Job?>(null) }
    var generation by remember(context,marker.id) { mutableIntStateOf(0) }
    var retry by remember(context,marker.id) { mutableIntStateOf(0) }
    var showsDetails by remember(context,marker.id) { mutableStateOf(false) }
    var expired by remember(context,marker.id) { mutableStateOf(false) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val permitted = remember(context.session.controller) { ServerAddress(context.session.controller).acceptsSecureInput }

    val browser = androidx.compose.ui.platform.LocalUriHandler.current
    var accountNotice by remember(context,marker.id) { mutableStateOf<String?>(null) }
    var confirmLogout by remember(context,marker.id) { mutableStateOf(false) }
    fun checkGoogle(current: SecureInputTicket, logout: Boolean) {
        if (operation != null || !model.active(context) || !current.canEnter()) return
        generation++
        accountNotice = null
        error = null
        if (logout) credential = ""
        operation = scope.launch {
            try {
                val result = if (logout) {
                    model.api.logoutAntigravity(context.session, current)
                    "已退出，成员已暂停。"
                } else if (model.api.antigravitySignedIn(context.session, current)) "已登录"
                else "未登录或已暂停，请重新授权。"
                if (model.active(context)) accountNotice = result
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                accountNotice = if (logout) "未能确认退出，请重新检查状态。" else "暂时无法确认登录状态。"
            } finally { operation = null }
        }
    }
    fun openGoogle(current: SecureInputTicket) {
        accountNotice = null
        if (operation != null || !model.active(context)) return
        generation++
        error = null
        credential = ""
        operation = scope.launch {
            try {
                val link = current.verificationLink ?: model.api.startAntigravity(context.session, current)
                if (model.active(context) && !expired && lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                    browser.openUri(link)
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { error = "无法打开 Google，请检查浏览器或重新申请授权。" }
            finally { operation = null }
        }
    }

    fun apply(value: SecureInputTicket) {
        ticket = value
        if (!value.canEnter()) credential = ""
    }
    suspend fun refresh(clearError: Boolean) {
        val observed = generation
        try {
            val value = model.api.secureInput(context.session,marker.id)
            if (observed != generation || !model.active(context)) return
            apply(value)
            if (clearError && !expired) error = null
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) {
            if (observed != generation || !model.active(context)) return
            credential = ""
            ticket = null
            if ((failure as? ApiException)?.status == 410) expired = true
            error = secureFailure(failure)
        }
    }
    fun mutate(cancel: Boolean) {
        if (operation != null || !model.active(context)) return
        val current = ticket?.takeIf { it.canEnter() || (cancel && it.usesExternalLogin && it.pending()) } ?: return
        val envelope = try { if (cancel) null else current.seal(credential) }
            catch (_: Exception) { credential = ""; error = "凭证校验失败，请重新输入。"; return }
        credential = ""
        focus.clearFocus()
        generation++
        error = null
        operation = scope.launch {
            try {
                val result = if (envelope == null) model.api.cancelSecureInput(context.session,marker.id)
                    else model.api.submitSecureInput(context.session,marker.id,envelope)
                if (!model.active(context)) return@launch
                apply(result)
                result.receipt?.let { receipt ->
                    try {
                        model.api.send(context.session,context.room,receipt,"secure-input-${marker.id}-receipt",mention = context.manager,
                            extra = kotlinx.serialization.json.JsonObject(mapOf(SECURE_RECEIPT to kotlinx.serialization.json.JsonPrimitive(marker.id))))
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (_: Exception) { error = "状态已更新，私聊回执未确认。" }
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) {
                val status = (failure as? ApiException)?.status
                if (status in setOf(400,401,403,410)) {
                    if (status == 410) expired = true
                    error = secureFailure(failure)
                    if (status != 400) ticket = null
                } else {
                    refresh(clearError = false)
                    if (error == null && ticket?.status == "pending") error = "已查询状态，结果仍未确认。请核对后再操作。"
                }
            } finally { operation = null }
        }
    }

    LaunchedEffect(context,marker.id,lifecycle,retry) {
        if (!permitted) { error = "安全输入需要 HTTPS Controller。"; return@LaunchedEffect }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (model.active(context)) {
                if (operation == null) refresh(clearError = true)
                if (operation == null && ticket?.status !in setOf("pending","processing")) break
                delay(5_000)
            }
        }
    }
    LaunchedEffect(context,marker.id,ticket?.expiresAt) {
        val expiration = ticket?.expiration ?: return@LaunchedEffect
        delay(Duration.between(Instant.now(),expiration).toMillis().coerceAtLeast(0))
        if (ticket?.status in setOf("pending","processing")) {
            credential = ""
            expired = true
            error = "请求已过期，请让 Manager 重新发起。"
        }
    }
    DisposableEffect(context,marker.id,lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) credential = ""
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); credential = "" }
    }
    val theme = MaterialTheme.colorScheme
    val typography = MaterialTheme.typography
    val density = LocalDensity.current
    OutlinedCard(Modifier.widthIn(max = 360.dp),shape = RoundedCornerShape(12.dp),
        colors = CardDefaults.outlinedCardColors(containerColor = theme.surface),
        border = androidx.compose.foundation.BorderStroke(1.dp,theme.outlineVariant)) {
        Column(Modifier.padding(12.dp),verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Row(Modifier.fillMaxWidth(),verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.size(30.dp).background(actionPrimary.copy(alpha = 0.18f),RoundedCornerShape(8.dp)),
                    contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.Lock,null,Modifier.size(16.dp),tint = theme.onSurface)
                }
                Column(Modifier.weight(1f),verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(ticket?.title ?: "安全输入",style = typography.titleSmall)
                    ticket?.let { current ->
                        Text(current.target,style = typography.bodySmall,color = theme.onSurfaceVariant,
                            modifier = Modifier.semantics { contentDescription = "目标 ${current.target}" })
                    }
                }
                if (ticket?.showsDestination == false || marker.requestDetails != null) {
                    TextButton(onClick = { showsDetails = !showsDetails }) {
                        Text(if (showsDetails) "收起详情" else "详情",style = typography.labelMedium)
                    }
                }
            }
            if (showsDetails) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    ticket?.let { current ->
                        current.model?.takeIf { it.isNotEmpty() && !current.target.endsWith(" · $it") }?.let {
                            Text("模型 $it",style = typography.bodySmall,color = theme.onSurfaceVariant)
                        }
                        if (!current.showsDestination) Text(current.endpoint,style = typography.bodySmall,color = theme.onSurfaceVariant)
                    }
                    marker.requestDetails?.let { Text(it,style = typography.bodySmall,color = theme.onSurfaceVariant) }
                }
            }
            ticket?.let { current ->
                if (current.showsDestination && current.provider != "agent-env") {
                    Text(current.endpoint,style = typography.bodySmall,color = theme.onSurfaceVariant,
                        modifier = Modifier.semantics { contentDescription = "连接地址 ${current.endpoint}" })
                }
                if (current.usesExternalLogin && current.pending() && !expired) {
                    if (current.isBrowserLogin) {
                        Text("请在电脑上用 127.0.0.1 打开本地 Dashboard，在同一张私密卡片中完成 ChatGPT 授权。请勿把回调链接发到聊天。")
                        Action("取消请求", enabled = operation == null) { mutate(true) }
                    } else {
                        key(context, current.id, current.provider, current.name) {
                            DeviceLoginCard(current, operation == null, cancel = { mutate(true) }) { action ->
                                check(model.active(context))
                                model.api.deviceLogin(context.session, current, action).also {
                                    check(model.active(context))
                                }
                            }
                        }
                    }
                } else if (current.canEnter()) {
                    Text(current.description,style = typography.bodyMedium)
                    if (current.isAntigravity) {
                        Action("前往 Google 授权", enabled = operation == null && !expired, primary = true) { openGoogle(current) }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Action("检查状态", enabled = operation == null && !expired) { checkGoogle(current, false) }
                            Action("退出账号", enabled = operation == null && !expired) { confirmLogout = true }
                        }
                        accountNotice?.let { Text(it, style = typography.bodySmall) }
                        if (confirmLogout) {
                            AlertDialog(
                                onDismissRequest = { confirmLogout = false },
                                title = { Text("退出 Google 账号？") },
                                text = { Text("成员 ${current.name} 将暂停处理任务。") },
                                confirmButton = {
                                    TextButton(onClick = {
                                        confirmLogout = false
                                        checkGoogle(current, true)
                                    }) { Text("确认退出") }
                                },
                                dismissButton = { TextButton(onClick = { confirmLogout = false }) { Text("取消") } }
                            )
                        }
                    }
                    AndroidView(
                        factory = { host ->
                            EditText(host).apply {
                                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
                                isSingleLine = true
                                background = null
                                imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_ACTION_DONE
                                importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                    importantForContentCapture = View.IMPORTANT_FOR_CONTENT_CAPTURE_NO
                                }
                                isSaveEnabled = false
                                isSaveFromParentEnabled = false
                                doAfterTextChanged { credential = it?.toString().orEmpty() }
                            }
                        },
                        update = { field ->
                            if (credential.isEmpty() && field.length() != 0) field.text.clear()
                            field.hint = current.placeholder
                            field.contentDescription = current.label
                            field.isEnabled = operation == null
                            field.setTextColor(theme.onSurface.toArgb())
                            field.setHintTextColor(theme.onSurfaceVariant.toArgb())
                            field.textSize = 14f
                            val horizontal = with(density) { 10.dp.roundToPx() }
                            field.setPadding(horizontal,0,horizontal,0)
                        },
                        onRelease = { it.text.clear() },
                        modifier = Modifier.fillMaxWidth().heightIn(min = 40.dp).background(theme.surfaceVariant,RoundedCornerShape(8.dp)),
                    )
                    Text("凭证加密提交，不会发到聊天，也不会作为模型输入。",
                        style = typography.bodySmall,color = theme.onSurfaceVariant)
                    if (credential.isNotEmpty() && !current.valid(credential)) {
                        Text(if (current.isPassword) "请输入有效的单行内容。" else "请输入 1–4096 个无空格的可打印 ASCII 字符。",
                            style = MaterialTheme.typography.bodySmall)
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End,verticalAlignment = Alignment.CenterVertically) {
                        Action("取消请求",enabled = operation == null) { mutate(true) }
                        Spacer(Modifier.width(8.dp))
                        Action(current.submitLabel,enabled = operation == null && current.valid(credential),primary = true) {
                            mutate(false)
                        }
                    }
                } else if (error == null) {
                    if (current.verificationLink != null) {
                        Action("前往 Google 验证账号", enabled = operation == null) { openGoogle(current) }
                    }
                    Text(current.statusLabel,style = typography.labelMedium,
                        color = if (current.status == "saved") theme.tertiary else theme.onSurfaceVariant)
                }
            }
            marker.receipt?.let { receipt ->
                if (ticket == null) Text(receipt.target,style = typography.bodySmall,color = theme.onSurfaceVariant)
                val time = java.text.SimpleDateFormat("HH:mm",java.util.Locale.getDefault()).format(java.util.Date(receipt.timestamp))
                Text("${receipt.label} · $time",style = typography.labelSmall,color = theme.onSurfaceVariant)
            }
            if (expired && marker.receipt != null) return@Column
            if (error != null) {
                Text(error.orEmpty(),style = MaterialTheme.typography.bodySmall)
                if (permitted && operation == null && !expired) TextButton(onClick = { retry++ }) { Text("查询状态") }
            } else if (ticket == null || operation != null) LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
}

private fun secureFailure(failure: Exception): String = when ((failure as? ApiException)?.status) {
    400 -> "凭证校验失败，请检查输入。"
    401,403 -> "当前账号无权处理此请求。"
    410 -> "请求已过期，请让 Manager 重新发起。"
    else -> "暂时无法确认请求状态。"
}
