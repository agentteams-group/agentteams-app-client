@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Forum
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.ArchivedRoom
import org.agentteams.mobile.core.text
import org.agentteams.mobile.core.AvatarKey
import org.agentteams.mobile.core.Team

@Composable internal fun TeamRoomsScreen(state: AppState, model: AppViewModel) {
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    androidx.activity.compose.BackHandler(selected != null) { selected = null }
    var query by rememberSaveable { mutableStateOf("") }
    var archiveOpen by rememberSaveable { mutableStateOf(false) }
    var archiveError by remember { mutableStateOf<String?>(null) }
    var deletion by remember { mutableStateOf<ArchivedRoom?>(null) }
    var result by remember { mutableStateOf<String?>(null) }
    var archiveBusy by remember { mutableStateOf(false) }
    var topology by remember { mutableStateOf<Team?>(null) }
    val scope = rememberCoroutineScope()
    fun runArchive(action: suspend () -> String?) {
        archiveBusy = true
        archiveError = null
        result = null
        scope.launch {
            try { result = action() }
            catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                archiveError = failure.localizedMessage
                model.refresh()
            } finally { archiveBusy = false }
        }
    }
    val archiveIds = state.archivedRooms.map { it.room_id }.toSet()
    val assistantIds = (state.teams.map { it.leaderDMRoomID } + state.managers.map { it.roomID }).toSet()
    val rooms = state.rooms.filter { it.id !in archiveIds && it.id !in assistantIds }
    val byTeam = state.teams.associateWith { team ->
        (state.tasks.filter { team.matches(it.teamId) }.flatMap { listOfNotNull(it.roomId, it.sourceRoomId) } + team.teamRoomID).toSet()
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(query, { query = it }, label = { Text("搜索团队或房间") }, modifier = Modifier.weight(1f), singleLine = true)
            IconButton(onClick = {
                archiveOpen = true
                runArchive { model.loadArchived(); null }
            }) { Icon(Icons.Default.Archive, "已归档房间") }
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 16.dp)) {
            if (rooms.isEmpty() && state.loading) item { LinearProgressIndicator() }
            byTeam.forEach { (team, ids) ->
                val visible = rooms.filter { it.id in ids && (team.title.contains(query, true) || it.name.contains(query, true)) }
                if ((selected == null && visible.isEmpty()) || (selected != null && selected != team.name)) return@forEach
                if (selected == null) {
                    val recent = visible.first()
                    val role = if (team.isAdmin(state.profile, state.session?.userId)) "管理员" else "成员"
                    item(key = team.name) {
                        SummaryRow(team.title, "$role · ${visible.size} 个房间 · ${recent.preview}",
                            recent.activityLabel, visible.sumOf { it.unread }, team.leaderName.takeIf { it.isNotBlank() }?.let { AvatarKey("agent", it) }) { selected = team.name; query = "" }
                    }
                } else {
                    item {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            TextButton(onClick = { selected = null }) { Text("返回团队列表") }
                            SectionTitle(team.title)
                            TextButton(onClick = { topology = team }) { Text("成员与角色") }
                        }
                    }
                    if (visible.isEmpty()) item { Text("暂无匹配房间") }
                    visible.groupBy { if (it.id == team.teamRoomID) "团队群聊" else "任务协作房间" }.forEach { (label, group) ->
                        item { SectionTitle(label) }
                        items(group, key = { it.id }) { room ->
                            val title = state.tasks.firstOrNull { it.executionRoomId == room.id && team.matches(it.teamId) }?.title ?: room.name
                            val icon = team.leaderName.takeIf { it.isNotBlank() && room.id == team.teamRoomID }?.let { AvatarKey("agent", it) }
                            ConversationRow(title, room, icon) { model.openRoom(room.id, title) }
                        }
                    }
                }
            }
            if (selected == null && byTeam.isEmpty() && !state.loading) item { Text("暂无已加入的团队") }
            if (state.matrix.invites.isNotEmpty()) item { SectionTitle("房间邀请") }
            items(state.matrix.invites.entries.sortedBy { it.key }, key = { "invite:${it.key}" }) { (id, name) ->
                ListItem(headlineContent = { Text(name) }, supportingContent = {
                    Row {
                        TextButton(onClick = { model.join(id) }, enabled = !state.busy) { Text("加入") }
                        TextButton(onClick = { model.rejectInvite(id) }, enabled = !state.busy) { Text("拒绝") }
                    }
                })
            }
        }
    }
    topology?.let { team ->
        AlertDialog(onDismissRequest = { topology = null }, title = { Text(team.title) }, text = {
            TeamRoles(team)
        }, confirmButton = { TextButton(onClick = { topology = null }) { Text("完成") } })
    }
    if (archiveOpen) ModalBottomSheet(onDismissRequest = { if (!archiveBusy) archiveOpen = false }) {
        val team = state.teams.find { it.name == selected }
        val archived = state.archivedRooms.filter { room ->
            team == null || team.matches(room.room_meta?.text("teamName")) || room.room_id in byTeam[team].orEmpty()
        }
        LazyColumn(contentPadding = PaddingValues(16.dp)) {
            item { SectionTitle(team?.let { "${it.title} · 已归档房间" } ?: "已归档房间") }
            if (archiveBusy) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            result?.let { item { Text(it) } }
            if (!archiveBusy && archived.isEmpty() && archiveError == null) item { Text("暂无已归档房间") }
            archiveError?.let { item { ErrorBanner(it) } }
            items(archived, key = { it.room_id }) { room ->
                ListItem(headlineContent = { Text(room.name ?: room.room_id) },
                    modifier = Modifier.clickable(enabled = !archiveBusy) { archiveOpen = false; model.openRoom(room.room_id, room.name) },
                    trailingContent = {
                        Row {
                            if (room.can_archive) Action("恢复", !archiveBusy) {
                                runArchive { model.setArchived(listOf(room.room_id), false); "已恢复协作房间" }
                            }
                            if (room.can_delete) Action("删除", !archiveBusy, danger = true) { deletion = room }
                        }
                    })
            }
        }
    }
    deletion?.let { room ->
        val tasks = state.tasks.filter { it.executionRoomId == room.room_id }
        AlertDialog(onDismissRequest = { deletion = null }, title = { Text("永久删除协作房间？") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Text(room.name ?: room.room_id)
                    tasks.forEach { Text("· ${it.title}") }
                    Text("所有成员的房间消息和关联任务文件将永久删除，无法恢复。请先将需要的文件保存到个人或团队文件区。")
                }
            }, confirmButton = {
                Action("永久删除", danger = true) {
                    deletion = null
                    runArchive { model.deleteArchived(room.room_id); "已永久删除房间和关联任务文件" }
                }
            }, dismissButton = { Action("取消") { deletion = null } })
    }
}

@Composable internal fun TeamRoles(team: Team) {
    val members = team.members.ifEmpty { team.workerMembers }
    val humans = (team.humanMembers + members.filter { it.role == "human" })
        .distinctBy { it.name }.filter { it.name != team.admin?.name }
    Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        team.admin?.let { RoleRow(it.name, "管理员", "human") }
        if (team.leaderName.isNotBlank()) RoleRow(team.leaderName, "Leader", "agent", 12)
        members.filter { it.name != team.leaderName && it.role != "human" }.forEach {
            RoleRow(it.name, "Worker", "agent", 24)
        }
        if (humans.isNotEmpty()) {
            HorizontalDivider()
            humans.forEach { RoleRow(it.name, "成员", "human") }
        }
    }
}

@Composable private fun RoleRow(name: String, role: String, kind: String, indent: Int = 0) {
    if (name.isBlank() || name == "." || name == "..") return
    Row(Modifier.fillMaxWidth().padding(start = indent.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Avatar(name, small = true, account = AvatarKey(kind, name))
        Text(name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface)
        Text(role, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
