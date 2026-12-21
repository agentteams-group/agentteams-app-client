package org.agentteams.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.agentteams.mobile.core.*
import java.time.*
import java.time.format.DateTimeFormatter

internal data class HomeAction(val room: String, val event: String?, val title: String, val approval: Boolean = false)

internal class HomeDigest(state: AppState) {
    private val user = state.session?.userId.orEmpty()
    private val rooms = state.rooms.filterNot { it.encrypted || state.archived(it.id) || it.id in state.deletedRooms }
        .associateBy { it.id }
    private val sent = state.assistantRooms.associateWith { room ->
        rooms[room.id]?.messages?.lastOrNull { it.sender == user }?.timestamp ?: 0L
    }
    val recent = sent.keys.filter { it.id in rooms }.sortedByDescending { sent[it] }
    fun name(id: String) = recent.firstOrNull { it.id == id }?.name ?: rooms[id]?.name.orEmpty()
    fun source(action: HomeAction): String {
        val time = rooms[action.room]?.events?.get(action.event)?.origin_server_ts
        return name(action.room) + (time?.takeIf { it > 0 }?.let { " · " + homeTime(it) } ?: "")
    }
    val actions = buildList {
        state.questions.forEach { add(HomeAction(it.roomId, it.eventId, it.questions.firstOrNull()?.text ?: "待回答")) }
        state.approvals.forEach { add(HomeAction(it.roomId, it.eventId, "审批 · " + it.tool, true)) }
        for (work in state.attention) {
            val room = work.item.room_id
            val event = work.item.event_id.ifBlank { null }
            if (work.item.resolved || room !in rooms || event != null && any { it.room == room && it.event == event }) continue
            add(HomeAction(room, event, work.item.question))
        }
    }
    val reminders = rooms.values.mapNotNull { room ->
        val unread = room.reminders(user)
        val last = unread.maxByOrNull { it.timestamp } ?: return@mapNotNull null
        Triple(room.id, last, unread.size)
    }.sortedByDescending { it.second.timestamp }
    val unread = reminders.sumOf { it.third }
    val received = state.previousLogin?.let { since ->
        rooms.values.sumOf { room -> room.messages.count { it.timestamp > since && it.isReminderFor(user) } }
    }
    private fun date(value: String?) = value?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
    val rows = boardRows(state.tasks, state.archivedRooms.map { it.room_id }.toSet() + state.deletedRooms, "")
        .filterKeys { it.stage != TaskStage.CANCELLED }
    val dates = rows.keys.associateWith { if (it.stage == TaskStage.COMPLETED) date(it.finished) else date(it.created) }
    val tasks = rows.keys.sortedByDescending { dates[it] }
    val completed = state.previousLogin?.let { since ->
        tasks.count { it.stage == TaskStage.COMPLETED && (date(it.finished) ?: 0) > since }
    } ?: 0
}

private val green: Color @Composable get() = if (isSystemInDarkTheme()) actionPrimary else Color(0xff098554)
private val muted: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant

private fun homeTime(timestamp: Long): String {
    val date = Instant.ofEpochMilli(timestamp).atZone(ZoneId.systemDefault())
    return date.format(DateTimeFormatter.ofPattern(if (date.toLocalDate() == LocalDate.now()) "HH:mm" else "MM/dd"))
}

@Composable private fun HomeCard(title: String, all: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface, RoundedCornerShape(15.dp))
        .padding(horizontal = 15.dp).padding(bottom = 6.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f).semantics { heading() }, fontSize = 17.sp)
            Text("全部 ›", Modifier.clickable(onClick = all).semantics { contentDescription = "全部$title" }.padding(vertical = 12.dp), color = muted, fontSize = 13.sp)
        }
        content()
    }
}

@Composable private fun HomeRow(title: String, detail: String, open: () -> Unit,
                                icon: (@Composable () -> Unit)? = null, end: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().clickable(onClick = open).heightIn(min = 56.dp).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        icon?.invoke()
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(detail, fontSize = 13.sp, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        end()
    }
}

@Composable internal fun HomeScreen(state: AppState, model: AppViewModel, showInbox: (String) -> Unit, showTasks: () -> Unit) {
    val digest = remember(state) { HomeDigest(state) }
    val hour = LocalTime.now().hour
    val greeting = if (hour < 12) "早上好" else if (hour < 18) "下午好" else "晚上好"
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainer)
        .verticalScroll(rememberScrollState()).padding(horizontal = 10.dp).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.padding(horizontal = 8.dp, vertical = 10.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(greeting + (state.profile?.name?.let { "，$it" } ?: ""), Modifier.weight(1f),
                    fontSize = 21.sp, lineHeight = 27.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                digest.recent.firstOrNull()?.let { room ->
                    Row(Modifier.widthIn(max = 148.dp).heightIn(min = 44.dp).clickable { model.openConversation(room) },
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Avatar(room.name, account = state.assistantAvatar(room), size = 30)
                        Column(Modifier.weight(1f, fill = false)) {
                            Text(room.name, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("继续对话", fontSize = 12.sp, color = muted)
                        }
                        Text("›", color = muted)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            if (digest.completed > 0) Text("上次登录后，助手们完成了 ${digest.completed} 个任务。", fontSize = 15.sp)
            when {
                digest.actions.isNotEmpty() -> Text("有 ${digest.actions.size} 件事等你确认 ›",
                    Modifier.clickable { showInbox("inbox") }, color = green, fontSize = 15.sp)
                digest.unread > 0 -> Text("助手发来的消息还有 ${digest.unread} 条未读。", fontSize = 15.sp)
                !state.syncReady || state.resourceErrors.isNotEmpty() || state.syncError != null ->
                    Text(if (state.loading || state.matrix.nextBatch == null) "正在同步…" else "部分信息暂不可用")
                digest.completed == 0 -> Text("暂时没有需要你处理的事情。", fontSize = 15.sp)
            }
        }
        if (digest.actions.isNotEmpty()) HomeCard("需要你关注", { showInbox("inbox") }) {
            digest.actions.take(2).forEachIndexed { index, action ->
                if (index > 0) HorizontalDivider()
                HomeRow(action.title, digest.source(action), { model.openRoom(action.room, eventId = action.event) }) {
                    val amber = if (isSystemInDarkTheme()) Color(0xfff6c36b) else Color(0xff87510b)
                    Text(if (action.approval) "待审批" else "待回复", Modifier.background(amber.copy(alpha = .10f),
                        RoundedCornerShape(16.dp)).padding(horizontal = 8.dp, vertical = 4.dp), color = amber, fontSize = 13.sp)
                }
            }
        }
        if (digest.unread > 0) HomeCard("助手主动消息", { showInbox("reminders") }) {
            Text((digest.received?.let { "上次登录后收到 $it 条，" } ?: "") + "当前 ${digest.unread} 条未读", color = muted, fontSize = 13.sp)
            digest.reminders.take(2).forEachIndexed { index, (room, msg, count) ->
                if (index > 0) HorizontalDivider()
                HomeRow(digest.name(room), msg.displayBody, { model.openRoom(room, eventId = msg.id) },
                    { Avatar(digest.name(room), account = state.avatarKey(msg.sender, state.matrix.rooms[room])) }) {
                    Column(horizontalAlignment = Alignment.End) {
                        Text(homeTime(msg.timestamp), color = muted, fontSize = 12.sp)
                        Text("$count", Modifier.background(MaterialTheme.colorScheme.onSurface, RoundedCornerShape(14.dp))
                            .padding(horizontal = 6.dp), color = MaterialTheme.colorScheme.surface, fontSize = 12.sp)
                    }
                }
            }
        }
        if (digest.tasks.isNotEmpty()) HomeCard("任务动态", showTasks) {
            digest.tasks.take(3).forEachIndexed { index, task ->
                if (index > 0) HorizontalDivider()
                val children = digest.rows[task].orEmpty()
                val done = children.count { it.stage == TaskStage.COMPLETED }
                val progress = state.taskIndexComplete && children.isNotEmpty() && task.stage != TaskStage.COMPLETED
                val team = state.teams.firstOrNull { it.matches(task.teamId) }?.title ?: task.teamId
                HomeRow(task.title, listOf(team, task.stage.label).filter { it.isNotBlank() }.joinToString(" · "),
                    { model.openTask(task.id) }, {
                        when (task.stage) {
                            TaskStage.COMPLETED -> Icon(Icons.Outlined.CheckCircleOutline, null, Modifier.size(21.dp), tint = green)
                            TaskStage.ACTIVE -> CircularProgressIndicator(progress = { if (progress) done.toFloat()/children.size else 0f },
                                modifier = Modifier.size(19.dp), color = green, trackColor = green.copy(alpha = .25f), strokeWidth = 2.dp)
                            else -> Icon(Icons.Outlined.Schedule, null, Modifier.size(21.dp), tint = muted)
                        }
                    }) {
                    Text(if (progress) "$done/${children.size}" else digest.dates[task]?.let(::homeTime).orEmpty(), color = muted, fontSize = 13.sp)
                }
            }
        } else if (digest.actions.isEmpty() && digest.unread == 0 && state.syncReady) {
            HomeCard("助手", { model.selectTab(0) }) {
                if (digest.recent.isEmpty()) TextButton(onClick = { model.selectTab(1) }) { Text("查看团队") }
                digest.recent.take(4).forEach { room ->
                    HomeRow(room.name, state.matrix.rooms.getValue(room.id).preview, { model.openConversation(room) },
                        { Avatar(room.name, account = state.assistantAvatar(room)) })
                }
            }
        }
    }
}
