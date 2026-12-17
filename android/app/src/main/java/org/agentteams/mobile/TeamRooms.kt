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
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.agentteams.mobile.core.ArchivedRoom
import org.agentteams.mobile.core.AvatarKey
import org.agentteams.mobile.core.Team
import org.agentteams.mobile.core.deletionTasks

@Composable internal fun TeamRoomsScreen(state: AppState, model: AppViewModel, select: (String) -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var archiveOpen by rememberSaveable { mutableStateOf(false) }
    var archiveError by remember { mutableStateOf<String?>(null) }
    var deletion by remember { mutableStateOf<ArchivedRoom?>(null) }
    var result by remember { mutableStateOf<String?>(null) }
    var archiveBusy by remember { mutableStateOf(false) }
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
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            SearchField(query, "搜索团队或房间", Modifier.weight(1f)) { query = it }
            IconButton(onClick = {
                archiveOpen = true
                runArchive { model.loadArchived(); null }
            }) { Icon(Icons.Default.Archive, "已归档房间") }
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 16.dp)) {
            if (rooms.isEmpty() && state.loading) item { LinearProgressIndicator() }
            state.teams.forEach { team ->
                val room = rooms.firstOrNull { it.id == team.teamRoomID } ?: return@forEach
                if (!team.title.contains(query, true) && !room.name.contains(query, true)) return@forEach
                item(key = team.name) {
                    ConversationRow(team.title, room, team.icon, state.groupAvatars(team)) { select(team.name) }
                }
            }
            if (state.teams.isEmpty() && !state.loading) item { Text("暂无已加入的团队") }
            if (state.invites.isNotEmpty()) item { SectionTitle("房间邀请") }
            items(state.invites.entries.sortedBy { it.key }, key = { "invite:${it.key}" }) { (id, name) ->
                ListItem(headlineContent = { Text(name) }, supportingContent = {
                    Row {
                        TextButton(onClick = { model.join(id) }, enabled = !state.busy) { Text("加入") }
                        TextButton(onClick = { model.rejectInvite(id) }, enabled = !state.busy) { Text("拒绝") }
                    }
                })
            }
        }
    }
    if (archiveOpen) ModalBottomSheet(onDismissRequest = { if (!archiveBusy) archiveOpen = false }) {
        val archived = state.archivedRooms
        LazyColumn(contentPadding = PaddingValues(16.dp)) {
            item { SectionTitle("已归档房间") }
            if (archiveBusy) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            result?.let { item { Text(it) } }
            if (!archiveBusy && archived.isEmpty() && archiveError == null) item { Text("暂无已归档房间") }
            archiveError?.let { item { ErrorBanner(it) } }
            items(archived, key = { it.room_id }) { room ->
                ArchiveRow(room, state, archiveBusy,
                    open = { title -> archiveOpen = false; model.openRoom(room.room_id, title) },
                    task = { id -> archiveOpen = false; model.openTask(id) },
                    restore = { runArchive { model.setArchived(listOf(room.room_id), false); "已恢复协作房间" } },
                    delete = { deletion = room })
            }
        }
    }
    deletion?.let { room ->
        DeleteRoomDialog(room, state, { deletion = null }) { runArchive { model.deleteArchived(room.room_id) } }
    }
}

@Composable internal fun DeleteRoomDialog(room: ArchivedRoom, state: AppState, dismiss: () -> Unit, remove: () -> Unit) {
    val tasks = state.tasks.deletionTasks(room.room_id)
    val block = state.deletionBlock(room.room_id)
    AlertDialog(onDismissRequest = { dismiss() }, title = { Text("永久删除协作房间？") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                room.name?.let { Text(it) }
                Text(room.room_id, style = MaterialTheme.typography.bodySmall)
                block?.let { ErrorBanner(it) }
                tasks.forEach { Text("· ${it.title}") }
                Text("所有成员的房间消息和关联任务文件将永久删除，无法恢复。请先将需要的文件保存到个人或团队文件区。")
            }
        }, confirmButton = {
            Action("永久删除", enabled = block == null, danger = true) {
                dismiss()
                remove()
            }
        }, dismissButton = { Action("取消") { dismiss() } })
}

@Composable private fun TeamSection(title: String) {
    Text(title, style = MaterialTheme.typography.titleMedium, fontSize = 16.sp,
        modifier = Modifier.padding(top = 10.dp).semantics { heading() })
}

@Composable internal fun TeamPage(state: AppState, model: AppViewModel, team: Team?, back: () -> Unit) {
    androidx.activity.compose.BackHandler(onBack = back)
    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        Box(Modifier.fillMaxWidth().heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
            IconButton(onClick = back, modifier = Modifier.align(Alignment.CenterStart)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回")
            }
            Text("我的团队", style = MaterialTheme.typography.titleMedium, fontSize = 17.sp)
        }
        val room = team?.let { state.matrix.rooms[it.teamRoomID] }
        if (team == null || room == null || !state.canAccessRoom(room.id) || state.archived(room.id)) {
            Text("团队已不可访问", Modifier.padding(16.dp))
            return@Column
        }
        LaunchedEffect(room.id) {
            try { model.loadRoom(room.id) }
            catch (failure: CancellationException) { throw failure }
            catch (_: Exception) { /* Keep the last synced roster available offline. */ }
        }
        val admin = team.isAdmin(state.profile, state.session?.userId)
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item {
                Text(if (admin) "团队管理员" else "成员", style = chatBody, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            item { Text(team.title, style = MaterialTheme.typography.titleLarge) }
            item { TeamSection("团队群聊") }
            item {
                ConversationRow(team.title, room, team.icon, state.groupAvatars(team)) { model.openRoom(room.id, team.title) }
            }
            item { TeamSection("成员") }
            if (room.members.isEmpty() && !room.fullMembership) item { TeamRoles(team) }
            items(room.members.keys.sorted(), key = { it }) { id ->
                val agent = state.assistants.firstOrNull { it.matrixUserID == id }
                val name = agent?.name ?: room.members[id]?.takeIf { it.isNotBlank() } ?: id
                val role = when {
                    id == (team.admin?.matrixUserId ?: team.admin?.matrixUserID) || (admin && id == state.session?.userId) -> "团队管理员"
                    agent == null -> "成员"
                    agent.role == "team_leader" || agent.name == team.leaderName -> "团队负责人"
                    agent in state.managers -> "Manager"
                    else -> "Worker"
                }
                RoleRow(name, role, state.avatarKey(id))
            }
        }
    }
}

@Composable internal fun TeamRoles(team: Team) {
    val members = team.members.ifEmpty { team.workerMembers }
    val humans = (team.humanMembers + members.filter { it.role == "human" })
        .distinctBy { it.name }.filter { it.name != team.admin?.name }
    fun avatar(kind: String, name: String) = name.takeIf { it.isNotBlank() && it != "." && it != ".." }?.let { AvatarKey(kind, it) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        team.admin?.let { RoleRow(it.name, "团队管理员", avatar("human", it.name)) }
        if (team.leaderName.isNotBlank()) RoleRow(team.leaderName, "团队负责人", team.icon)
        members.filter { it.name != team.leaderName && it.role != "human" }.forEach {
            RoleRow(it.name, "Worker", avatar("agent", it.name))
        }
        humans.forEach { RoleRow(it.name, "成员", avatar("human", it.name)) }
    }
}

@Composable private fun RoleRow(name: String, role: String, account: AvatarKey?) {
    if (name.isBlank() || name == "." || name == "..") return
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Avatar(name, small = true, account = account)
        val muted = MaterialTheme.colorScheme.onSurfaceVariant
        if (LocalDensity.current.fontScale >= 1.3f) {
            Column {
                Text(name, style = chatBody)
                Text(role, fontSize = 12.sp, color = muted)
            }
        } else {
            Text(name, Modifier.weight(1f), style = chatBody)
            Text(role, fontSize = 12.sp, color = muted)
        }
    }
}

@Composable internal fun ArchiveRow(room: ArchivedRoom, state: AppState, busy: Boolean,
    open: (String) -> Unit, task: (String) -> Unit, restore: () -> Unit, delete: () -> Unit) {
    val main = state.tasks.singleOrNull { it.executionRoomId == room.room_id && it.kind != "execution" && it.parentTaskId == null }
    val title = main?.title ?: room.name ?: room.room_id
    val block = if (room.can_delete) state.deletionBlock(room.room_id) else null
    ListItem(headlineContent = { Text(title) },
        supportingContent = {
            Column {
                block?.let { Text(it) }
                if (main != null) Action("任务与产物", !busy) { task(main.id) }
            }
        },
        modifier = Modifier.clickable(enabled = !busy) { open(title) },
        trailingContent = {
            Row {
                if (room.can_archive) Action("恢复", !busy, click = restore)
                if (room.can_delete) Action("删除", !busy && block == null, danger = true, click = delete)
            }
        })
}
