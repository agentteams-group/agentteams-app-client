package org.agentteams.mobile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import kotlinx.serialization.json.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.*

@Composable internal fun RunContent(message: ChatMessage, state: AppState, model: AppViewModel, link: TaskLink?, linked: Boolean, review: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        val room = state.selectedRoom?.id
        val execution = room?.let { state.execution(it, message.sender) }
        val active = !message.stopped && (message.streaming || (execution?.agentId == message.sender &&
            execution.status == "running" && state.matrix.rooms[room]?.events?.get(execution.runId)?.origin_server_ts
                ?.let { message.timestamp >= it } == true))
        val pending = mutableListOf<JsonObject>()
        for (block in message.blocks) {
            val type = block.text("type")
            val data = block.obj("payload") ?: block
            if (type == "thinking" || type == "tool_call") {
                pending.add(block)
                continue
            }
            if (pending.isNotEmpty()) {
                RunSteps(pending.toList(), active)
                pending.clear()
            }
            when (type) {
                "text" -> {
                    val text = data.text("text") ?: message.body
                    MarkdownText(if (link == null) text else text.replace(link.markdown, if (linked) "" else "（任务已删除或暂不可访问）"))
                }
                "confirmation" -> {
                    val chat = state.matrix.rooms[room]
                    val user = state.session?.userId.orEmpty()
                    val question = QuestionRequest.parse(message, room.orEmpty()).firstOrNull { it.requestId == data.text("confirmation_id") }
                    if (chat != null && question != null && state.assistants.any { it.matrixUserID == message.sender }) {
                        key(question.id) {
                            val status = requestStatus(question.receipt(chat.messages), question.expiresAt,
                                question.id in state.submitted || question.sentBy(user, chat.messages), state.writable(chat.id))
                                ?: if (!question.allows(user)) "等待 ${question.requestedOf} 答复" else null
                            QuestionCard(question, user, state.sending, status) { selected, custom, txn ->
                                model.answer(question, selected, custom, txn)
                            }
                        }
                    } else Text(when (data.text("status")) {
                        "answered" -> "已答复"
                        "cancelled" -> "已取消"
                        "expired" -> "已失效"
                        else -> message.body
                    })
                }
                "error" -> if (data.text("kind") == "failed") ErrorBanner(data.text("title") ?: message.body)
                    else Text(data.text("title") ?: message.body, style = MaterialTheme.typography.bodySmall)
                "review.report" -> {
                    val issues = data.reviewIssues
                    val editable = room != null && state.writable(room) && !state.sending &&
                        state.assistants.any { it.matrixUserID == message.sender } &&
                        message.sender in state.matrix.rooms[room]?.members.orEmpty()
                    val verdict = when (data.text("verdict")) {
                        "pass" -> "审查通过"
                        "revision_needed" -> "需修订"
                        "blocked" -> "阻塞"
                        else -> "审查报告"
                    }
                    var expanded by rememberSaveable { mutableStateOf(false) }
                    var selected by rememberSaveable(message.revisionId) { mutableStateOf(listOf<String>()) }
                    SectionTitle(data.text("title") ?: "审查报告")
                    Text("第 ${data["round"] ?: "—"} 轮 · $verdict")
                    data.text("summary")?.let { Text(it) }
                    if (issues.isNotEmpty()) Action(if (expanded) "收起问题" else "查看 ${issues.size} 个问题") { expanded = !expanded }
                    if (expanded) {
                        issues.forEach { issue ->
                            val id = requireNotNull(issue.text("id"))
                            val severity = if (issue.text("severity") == "blocker") "阻断" else "建议"
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                if (editable) Checkbox(id in selected, { checked ->
                                    selected = if (checked) selected + id else selected - id
                                })
                                Text(listOfNotNull(severity, issue.text("anchor") ?: id, issue.text("repro"), issue.text("owner_node")).joinToString(" · "))
                            }
                        }
                        val draft = data.reviewDraft(message.id, selected.toSet())
                        if (editable) Action("引用所选问题到输入框", draft != null) { draft?.let(review) }
                    }
                    state.tasks.filter { it.projectId == data.text("project_id") && it.roomId == state.selectedRoom?.id }
                        .forEach { task -> Action(task.title) { model.openRoomTask(task.id) } }
                }
                else -> Text(message.body)
            }
        }
        if (pending.isNotEmpty()) RunSteps(pending, active)
    }
}

private fun toolLabel(tool: String) = when {
    tool.contains("read", true) -> "读取文件"
    tool.contains("write", true) || tool.contains("edit", true) -> "修改文件"
    tool.contains("search", true) || tool.contains("grep", true) -> "搜索"
    tool.contains("exec", true) || tool.contains("shell", true) -> "终端"
    tool.contains("task", true) || tool.contains("delegate", true) -> "派发任务"
    tool.contains("mcp", true) -> "外部工具"
    else -> "工具调用"
}

@Composable private fun RunSteps(blocks: List<JsonObject>, streaming: Boolean) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val calls = blocks.filter { it.text("type") == "tool_call" }.map { it.obj("payload") ?: it }
    val failed = calls.count { it.text("status") == "failed" }
    val current = calls.lastOrNull()
    val title = current?.text("tool_name")?.let { "${toolLabel(it)} · $it" } ?: "思考摘要"
    val status = when (current?.text("status")) {
        "succeeded" -> "已完成"
        "failed" -> "失败"
        "running", "pending" -> if (streaming) "进行中" else "结果未确认"
        else -> if (streaming) "正在输出…" else if (current == null) "查看" else "结果未确认"
    }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }.heightIn(min = 48.dp).padding(horizontal = 10.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Icon(Icons.Outlined.Build, null, Modifier.size(15.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.labelMedium)
                if (calls.isNotEmpty()) Text("${calls.size} 次调用 · $failed 次失败", style = MaterialTheme.typography.bodySmall,
                    color = if (failed > 0) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(status, style = MaterialTheme.typography.bodySmall)
            Icon(Icons.Outlined.ExpandMore, if (expanded) "收起" else "展开", Modifier.size(16.dp))
        }
        if (expanded) blocks.forEach { block ->
            val data = block.obj("payload") ?: block
            HorizontalDivider()
            if (block.text("type") == "thinking") {
                SelectionContainer { Text(data.text("content").orEmpty(), Modifier.padding(9.dp)) }
            } else {
                var details by rememberSaveable(data.text("tool_call_id")) { mutableStateOf(false) }
                val start = (data["started_at"] as? JsonPrimitive)?.longOrNull
                val finish = (data["finished_at"] as? JsonPrimitive)?.longOrNull
                val duration = if (start != null && finish != null && finish >= start) " · ${finish - start} ms" else ""
                Text("${data.text("tool_name")} · ${data.text("status") ?: "结果未确认"}$duration",
                    Modifier.fillMaxWidth().clickable { details = !details }.heightIn(min = 48.dp).padding(10.dp))
                if (details) SelectionContainer {
                    Column(Modifier.padding(10.dp)) {
                        listOf("arguments" to "参数", "result" to "结果", "error" to "错误").forEach { (field, name) ->
                            data[field]?.let { value -> Text("$name\n" + ((value as? JsonPrimitive)?.content ?: value.toString())) }
                        }
                    }
                }
            }
        }
    }
}

@Composable internal fun ReminderPanel(room: String, state: AppState, model: AppViewModel, locate: (String) -> Unit) {
    val team = state.teams.find { it.leaderDMRoomID == room }
    val manager = state.managers.find { it.roomID == room }
    val scope = when {
        team != null && team.isAdmin(state.profile, state.session?.userId) -> mapOf("team" to team.name)
        manager != null && state.profile?.isPlatformAdmin == true -> mapOf("manager" to manager.name)
        else -> return
    }
    var view by remember { mutableStateOf<ReminderSettings?>(null) }
    var enabled by remember { mutableStateOf(false) }
    var minutes by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val coroutine = rememberCoroutineScope()
    val seconds = minutes.toDoubleOrNull()?.takeIf { it.isFinite() }?.times(60)?.roundToInt() ?: 0
    fun request(save: Boolean) {
        busy = true
        coroutine.launch {
            try {
                if (save) model.saveReminder(scope, requireNotNull(view), enabled, seconds)
                val current = model.reminder(scope, room)
                enabled = current.context.enabled
                minutes = (current.context.everySeconds / 60.0).toString()
                view = current
                error = null
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                error = if ((e as? ApiException)?.status == 409) "配置已变化，请重新读取" else e.localizedMessage
            } finally { busy = false }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Action(if (view == null) "助手提醒设置" else "重新读取", !busy) { request(false) }
        view?.context?.lastMessageId?.takeIf { it.isNotBlank() }?.let { id ->
            Action("查看最近提醒", !busy) { locate(id) }
        }
    }
    error?.let { ErrorBanner(it) }
    if (view != null) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Switch(enabled, { enabled = it }, enabled = !busy)
            Text("定时提醒")
            Spacer(Modifier.weight(1f))
            Action("保存", !busy && seconds in 30..31536000, primary = true) { request(true) }
        }
        OutlinedTextField(minutes, { minutes = it }, enabled = enabled && !busy, label = { Text("提醒间隔（分钟）") }, singleLine = true)
    }
}
