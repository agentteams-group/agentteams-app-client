package org.agentteams.mobile

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.*
import org.agentteams.mobile.core.*

@Composable internal fun ContextWand() {
    val color = LocalContentColor.current
    Canvas(Modifier.size(16.dp)) {
        scale(size.width / 24f, pivot = Offset.Zero) {
            drawLine(color, Offset(14.4f, 2f), Offset(14.4f, 4f), 1.85f, StrokeCap.Round)
            drawLine(color, Offset(19.1f, 4.9f), Offset(20.8f, 3.2f), 1.85f, StrokeCap.Round)
            drawLine(color, Offset(20f, 9.6f), Offset(22f, 9.6f), 1.85f, StrokeCap.Round)
            translate(15.8f, 8.2f) {
                rotate(45f, pivot = Offset.Zero) {
                    drawRoundRect(color, Offset(-2.05f, 0f), Size(4.1f, 16.1f), CornerRadius(1.05f), style = Stroke(1.7f))
                    drawLine(color, Offset(-2f, 4.65f), Offset(2f, 4.65f), 1.7f)
                }
            }
        }
    }
}

@Composable private fun UsageRing(usage: ChatContextUsage?, group: Boolean, small: Boolean = false) {
    val track = MaterialTheme.colorScheme.outlineVariant
    val color = when (usage?.band) {
        ContextBand.Green -> Color(0xff32835e)
        ContextBand.Yellow -> Color(0xffd5ad05)
        ContextBand.Orange -> Color(0xffe77c17)
        ContextBand.Red -> Color(0xffd33d3d)
        null -> track
    }
    Box(Modifier.size(if (small) 16.dp else 22.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize().padding(1.dp)) {
            val style = Stroke(2.dp.toPx(), cap = StrokeCap.Round)
            drawCircle(if (usage?.band == null) track else color.copy(alpha = 0.22f), style = style)
            usage?.fraction?.takeIf { it > 0 }?.let { drawArc(color, -90f, 360f * minOf(it, 1.0).toFloat(), false, style = style) }
        }
        if (group) Icon(Icons.Filled.Group, null, Modifier.size(14.dp))
    }
}

@Composable internal fun ContextMeter(state: AppState, api: ApiClient, room: String, group: Boolean, messages: List<ChatMessage>) {
    val session = state.session ?: return
    val chat = state.matrix.rooms[room] ?: return
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    if (chat.encrypted || session.userId !in chat.members || !lifecycle.isAtLeast(Lifecycle.State.STARTED)) return
    val ids = chat.members.keys.filter { it != session.userId && it in state.agentIds }.sorted()
    if (ids.isEmpty()) return
    key(session.id, room, ids) {
        ContextControl(state, api, session, room, ids, group || ids.size > 1, messages)
    }
}

@Composable private fun ContextControl(state: AppState, api: ApiClient, session: AccountSession,
                                       room: String, ids: List<String>, group: Boolean, messages: List<ChatMessage>) {
    val scope = rememberCoroutineScope()
    val jobs = remember { mutableMapOf<String, Job>() }
    val values = remember { mutableStateMapOf<String, ChatContextUsage>() }
    val writing = remember { mutableStateMapOf<String, Boolean>() }
    val failures = remember { mutableStateMapOf<String, Boolean>() }
    val completed = remember { mutableStateMapOf<String, Boolean>() }
    var opened by remember { mutableStateOf(false) }
    var target by remember { mutableStateOf<String?>(null) }

    fun request(id: String, action: ContextAction? = null, afterReply: Boolean = false) {
        if (id in writing) return
        jobs[id]?.cancel()
        if (action != null) writing[id] = true
        failures.remove(id)
        completed.remove(id)
        jobs[id] = scope.launch {
            try {
                // Never repeat a mutation. Follow pending work only while this chat is visible.
                for (attempt in 0..60) {
                    val next = api.chatContext(session, room, id, action.takeIf { attempt == 0 })
                    ensureActive()
                    writing.remove(id)
                    if (action != ContextAction.Cancel && values[id]?.status == "compacting" && next.status == "ready") {
                        completed[id] = true
                    }
                    values[id] = next
                    if (target == id && !next.canOptimize) target = null
                    if (afterReply && action == null && attempt == 0 && next.status == "unavailable") {
                        delay(1000L)
                        continue
                    }
                    if (!next.pending || attempt == 60) break
                    delay(if (next.status == "queued") 5000L else 2000L)
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                ensureActive()
                writing.remove(id)
                values.remove(id)
                if (target == id) target = null
                failures[id] = true
            }
            jobs.remove(id)
        }
    }

    ids.forEach { id ->
        val latest = messages.lastOrNull { it.sender == id && !it.streaming && it.runId != null }
        LaunchedEffect(id, latest?.id) { request(id, afterReply = latest != null) }
    }
    val ordered = ids.sortedByDescending { values[it]?.fraction }
    val members = state.matrix.rooms[room]?.members.orEmpty()
    fun name(id: String) = members[id]?.takeIf { title ->
        title.isNotBlank() && ids.none { it != id && members[it] == title }
    } ?: id
    fun label(id: String) = name(id) + " · 上下文用量" +
        (values[id]?.summary?.let { " $it" } ?: "暂不可用")

    IconButton(onClick = {
        target = null
        opened = true
        ids.forEach { request(it) }
    }, modifier = Modifier.size(36.dp, 48.dp).semantics { contentDescription = label(ordered.first()) }) {
        UsageRing(values[ordered.first()], group)
    }
    if (opened) Dialog(onDismissRequest = { opened = false }) {
        Surface(shape = MaterialTheme.shapes.large) {
            Column(Modifier.width(308.dp).heightIn(max = 360.dp).verticalScroll(rememberScrollState()).padding(14.dp)) {
                val estimate = "预计用时几秒到几十秒，长对话可能需要几分钟。"
                val id = target
                val selected = id?.let { values[it] }
                if (id != null && selected?.canOptimize == true) {
                    val queue = selected.status == "busy"
                    Text(if (queue) "排队优化上下文？" else "优化上下文？", style = MaterialTheme.typography.titleSmall)
                    Text(name(id), Modifier.padding(vertical = 8.dp), style = MaterialTheme.typography.bodyMedium)
                    Text("较早的对话将整理为摘要。摘要可能省略细节，原始聊天记录会保留。",
                        style = MaterialTheme.typography.bodySmall)
                    Text((if (queue) "本轮结束后开始。" else "") + estimate, Modifier.padding(top = 6.dp),
                        style = MaterialTheme.typography.bodySmall)
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.End) {
                        TextButton(onClick = { target = null }) { Text("取消") }
                        Action(if (queue) "确认排队" else "确认优化", primary = true) {
                            target = null
                            request(id, ContextAction.Compact)
                        }
                    }
                } else {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("上下文用量", style = MaterialTheme.typography.titleSmall)
                            Text("已用 / 总量 · 占用率", style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        IconButton(onClick = { ids.forEach { request(it) } }) {
                            Icon(Icons.Filled.Refresh, "刷新用量", Modifier.size(18.dp))
                        }
                    }
                    for (agent in ordered) key(agent) {
                        val usage = values[agent]
                        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Avatar(name(agent), true, state.avatarKey(agent))
                            UsageRing(usage, false, small = true)
                            Column(Modifier.weight(1f)) {
                                Text(name(agent), maxLines = 2, overflow = TextOverflow.MiddleEllipsis, style = MaterialTheme.typography.bodyMedium)
                                usage?.summary?.let { summary ->
                                    Text(summary, style = MaterialTheme.typography.labelSmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                if (usage?.status == "failed") Text("优化失败", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                                else if (usage?.status == "busy") Text("执行中", style = MaterialTheme.typography.bodySmall)
                                else if (agent in completed) Text("已优化", style = MaterialTheme.typography.bodySmall)
                            }
                            when {
                                agent in failures -> TextButton(onClick = { request(agent) }) { Text("请求失败，重试") }
                                agent in writing || usage == null -> CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                usage.status == "queued" -> if (usage.read_only) Text("已排队") else
                                    TextButton(onClick = { request(agent, ContextAction.Cancel) }) { Text("取消排队") }
                                usage.status == "compacting" -> Text("优化中…")
                                usage.canOptimize -> {
                                    val action = when (usage.status) {
                                        "busy" -> "排队优化"
                                        "failed" -> "重试优化"
                                        else -> "优化上下文"
                                    }
                                    TextButton(onClick = { target = agent }, modifier = Modifier.semantics {
                                        contentDescription = name(agent) + " · " + action
                                    }, contentPadding = PaddingValues(horizontal = 6.dp)) {
                                        ContextWand()
                                        Spacer(Modifier.width(3.dp))
                                        Text(if (usage.status == "failed") "重试" else "优化")
                                    }
                                }
                                usage.status == "unsupported" -> Text("不支持优化")
                                usage.status == "unavailable" && usage.summary == null -> Text("暂无用量")
                                usage.read_only -> Text("只读")
                                else -> if (usage.summary == null) {
                                    TextButton(onClick = { request(agent) }) { Text("暂不可用，重试") }
                                }
                            }
                        }
                    }
                    val active = ids.any { values[it]?.status == "compacting" }
                    if (active || ids.any { values[it]?.status == "queued" }) {
                        Text((if (active) "" else "本轮结束后开始。") + estimate,
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

@Composable internal fun RoomTokenMeter(state: AppState, api: ApiClient, room: String) {
    val session = state.session ?: return
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    key(session.id, room) {
        var usage by remember { mutableStateOf<RoomUsage?>(null) }
        var details by remember { mutableStateOf(false) }
        var failures by remember { mutableIntStateOf(0) }
        var retry by remember { mutableIntStateOf(0) }
        LaunchedEffect(lifecycle, retry) {
            if (!lifecycle.isAtLeast(Lifecycle.State.STARTED)) return@LaunchedEffect
            while (isActive && failures < 3) {
                try {
                    val next = api.roomUsage(session, room)
                    ensureActive()
                    usage = next
                    failures = 0
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    ensureActive()
                    if (e is ApiException && (e.status == 401 || e.status == 403)) {
                        usage = null
                        details = false
                        return@LaunchedEffect
                    }
                    failures++
                }
                delay(RoomUsage.refreshDelayMillis(failures) ?: break)
            }
        }
        if (usage == null && failures >= 3) {
            TextButton(onClick = { failures = 0; retry++ }) { Text("重新加载用量") }
        }
        usage?.let { u ->
            val tint = if (androidx.compose.foundation.isSystemInDarkTheme()) Color(0xffa5b4fc) else Color(0xff4338ca)
            Surface(onClick = {
                if (!details && failures == 0) retry++
                details = true
            }, shape = androidx.compose.foundation.shape.CircleShape,
                color = tint.copy(alpha = .10f), contentColor = tint,
                modifier = Modifier.semantics { contentDescription = "查看 Token 用量，累计 ${u.total}" }) {
                Row(Modifier.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Canvas(Modifier.size(16.dp)) {
                        for (i in 1..3) {
                            val x = size.width * i / 4
                            drawLine(tint, Offset(x, size.height * 0.86f), Offset(x, size.height * (0.86f - i * .22f)), 2.dp.toPx(), StrokeCap.Round)
                        }
                    }
                    Spacer(Modifier.width(4.dp))
                    Text(u.summary, style = MaterialTheme.typography.labelSmall, maxLines = 1)
                }
            }
            if (details) AlertDialog(onDismissRequest = { details = false },
                title = { Text("会话用量 · ${u.turns} 轮") },
                text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    fun percent(value: Double) = "%.1f%%".format(value * 100)
                    val number = java.text.NumberFormat.getIntegerInstance()
                    listOf("总计" to number.format(u.total), "输入" to number.format(u.input), "输出" to number.format(u.output),
                        "缓存命中率" to (u.hitRate?.let(::percent) ?: "—")).forEach { (label,value) ->
                        Row(Modifier.fillMaxWidth(),horizontalArrangement = Arrangement.SpaceBetween) { Text(label); Text(value) }
                    }
                    val shares = u.shares
                    if (shares.isNotEmpty()) {
                        HorizontalDivider()
                        Text("Worker Token 占比",style = MaterialTheme.typography.titleSmall)
                        val colors = listOf(Color(0xff6366f1),Color(0xff0d9488),Color(0xfff59e0b),Color(0xffe45278),Color(0xff469be1),Color(0xffa855f7))
                        fun color(i:Int) = if (i < 0) Color.Gray else colors.getOrElse(i) { Color.hsv((i*137.5f)%360f,0.7f,0.85f) }
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Canvas(Modifier.size(82.dp)) {
                                var start = -90f
                                shares.forEach {
                                    val sweep = (it.fraction * 360).toFloat()
                                    drawArc(color(it.index), start, sweep, true)
                                    start += sweep
                                }
                            }
                            Column(Modifier.weight(1f),verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                shares.forEach { item ->
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Canvas(Modifier.padding(top=4.dp).size(8.dp)) { drawCircle(color(item.index)) }
                                        Column {
                                            Text(item.name, style = MaterialTheme.typography.labelMedium)
                                            Text(number.format(item.tokens) + " · " + percent(item.fraction),style = MaterialTheme.typography.bodySmall)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Text("统计截至 ${java.text.DateFormat.getDateTimeInstance().format(java.util.Date(u.updated * 1000L))}" +
                    when {
                        failures >= 3 -> "\n连续刷新失败，已暂停更新。"
                        failures > 0 -> "\n刷新失败，30 秒后重试。"
                        else -> ""
                    }, style = MaterialTheme.typography.bodySmall) } },
                dismissButton = { if (failures >= 3) TextButton(onClick = { failures = 0; retry++ }) { Text("重新加载") } },
                confirmButton = { TextButton(onClick = { details = false }) { Text("完成") } })
        }
    }
}
