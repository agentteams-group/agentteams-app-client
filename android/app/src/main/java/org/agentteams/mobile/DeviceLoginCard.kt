package org.agentteams.mobile

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.PersistableBundle
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*

@Composable
internal fun DeviceLoginCard(
    ticket: SecureInputTicket,
    enabled: Boolean,
    cancel: () -> Unit,
    request: suspend (DeviceLoginAction) -> DeviceLoginState,
) {
    val provider = ticket.deviceProvider ?: return
    val context = LocalContext.current
    val browser = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val phase by lifecycle.currentStateFlow.collectAsState()
    var busy by remember { mutableStateOf(false) }
    var connected by remember { mutableStateOf(false) }
    var link by remember { mutableStateOf<String?>(null) }
    var code by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf(false) }
    val available = enabled && !busy

    fun perform(action: DeviceLoginAction) {
        if (!enabled || busy || !ticket.pending()) return
        busy = true
        notice = ""
        scope.launch {
            try {
                when (val reply = request(action)) {
                    is DeviceLoginState.Authorization -> { link = reply.url; connected = false }
                    is DeviceLoginState.Challenge -> { code = reply.code; connected = false }
                    DeviceLoginState.Waiting -> notice = if (provider == DeviceLoginProvider.QODER) "等待 Qoder 授权。" else "等待 OpenAI 授权。"
                    DeviceLoginState.Connected -> { code = null; link = null; connected = true; notice = "${provider.label} 已登录" }
                    DeviceLoginState.SignedOut -> { code = null; link = null; connected = false; notice = "未登录或已退出" }
                }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { notice = "暂时无法确认授权，请检查成员状态或稍后重试。" }
            finally { busy = false }
        }
    }
    val checkStatus by rememberUpdatedState { perform(DeviceLoginAction.STATUS) }
    LaunchedEffect(code, link) {
        if (code != null || link != null) {
            delay(600_000)
            code = null
            link = null
            notice = "授权已过期，请检查状态或重新获取。"
        }
    }
    LaunchedEffect(lifecycle, code, link) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (code != null || link != null) {
                checkStatus()
                delay(5_000)
            }
        }
    }
    Text(ticket.description)
    if (link != null) {
        Action("前往 Qoder 授权", enabled = enabled, primary = true) {
            val destination = link ?: return@Action
            try { browser.openUri(destination) }
            catch (_: Exception) { notice = "无法打开浏览器，请检查默认浏览器设置。" }
        }
    } else if (code != null) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val visible = phase == Lifecycle.State.RESUMED
            Text(if (visible) code.orEmpty() else "••••-••••", style = MaterialTheme.typography.titleLarge)
            Action("复制设备码", enabled = visible && enabled) {
                val value = code ?: return@Action
                val clip = ClipData.newPlainText("设备码", value)
                clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
                try {
                    requireNotNull(context.getSystemService(ClipboardManager::class.java)).setPrimaryClip(clip)
                    notice = "已复制，请在 OpenAI 官方页面粘贴。"
                } catch (_: Exception) { notice = "无法复制，请手动输入设备码。" }
            }
        }
        Text("仅在 OpenAI 官方页面输入设备码，请勿转发。完成后返回此卡片。")
        Action("前往 OpenAI 授权", enabled = enabled, primary = true) {
            try { browser.openUri(CODEX_DEVICE_PAGE) }
            catch (_: Exception) { notice = "无法打开浏览器，请检查默认浏览器设置。" }
        }
    } else if (!connected) {
        val label = if (provider == DeviceLoginProvider.QODER) "获取授权链接" else "获取设备码"
        Action(label, enabled = available, primary = true) { perform(DeviceLoginAction.START) }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Action("检查状态", enabled = available) { perform(DeviceLoginAction.STATUS) }
        if (connected) Action("退出登录", enabled = available) { confirm = true }
    }
    if (notice.isNotEmpty()) Text(notice, style = MaterialTheme.typography.bodySmall)
    if (!connected) Action("取消请求", enabled = available, click = cancel)
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false },
        title = { Text("退出 ${provider.label} 账号？") },
        text = { Text("成员 ${ticket.name} 正在使用 ${provider.label} 的任务可能会中断。") },
        confirmButton = { TextButton(onClick = {
            confirm = false
            perform(DeviceLoginAction.LOGOUT)
        }) { Text("确认退出") } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("取消") } },
    )
}
