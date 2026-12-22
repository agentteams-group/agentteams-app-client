package org.agentteams.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import org.agentteams.mobile.core.AssistantTopic
import java.util.UUID

@Composable
internal fun TopicBrowser(state: AppState, model: AppViewModel, parent: RoomDestination?, dismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val parents = parent?.let { listOf(it) } ?: state.assistantRooms
    var archived by remember { mutableStateOf(parent == null) }
    var filter by remember { mutableStateOf("") }
    var text by remember { mutableStateOf("") }
    val draft = remember { UUID.randomUUID().toString() }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var edit by remember { mutableStateOf<Pair<RoomDestination,AssistantTopic>?>(null) }
    var deleting by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = ""
        scope.launch {
            try { action() }
            catch (e: Exception) {
                if (e is CancellationException) throw e
                error = "操作失败，请检查连接和权限后重试"
            } finally { busy = false }
        }
    }
    LaunchedEffect(state.session?.id, parents) {
        for (room in parents) {
            try { model.loadTopics(room) }
            catch (e: Exception) {
                if (e is CancellationException) throw e
                error = "部分会话未加载，请重新打开"
            }
        }
    }
    AlertDialog(onDismissRequest = { if (!busy) dismiss() },
        title = { Text(parent?.name ?: "已归档会话",maxLines = 1,overflow = TextOverflow.Ellipsis) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (parent != null) Row {
                    TextButton(onClick = { model.openConversation(parent); dismiss() },enabled = !busy) { Text("主会话") }
                    TextButton(onClick = { archived = !archived; filter = "" },enabled = !busy) { Text(if (archived) "最近会话" else "已归档") }
                }
                OutlinedTextField(filter,{ filter = it },singleLine = true,placeholder = { Text("搜索会话") })
                LazyColumn(Modifier.weight(1f,fill = false).heightIn(max = 360.dp)) {
                    parents.forEach { room ->
                        val rows = state.topics[room.id].orEmpty().filter { it.archived == archived && it.title.contains(filter,true) }
                        if (parent == null) item { SectionTitle(room.name) }
                        if (rows.isEmpty()) item { Text("暂无匹配会话",Modifier.padding(8.dp)) }
                        items(rows,key = { it.roomId }) { topic ->
                            var menu by remember { mutableStateOf(false) }
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                TextButton(modifier = Modifier.weight(1f),enabled = !busy && !archived,
                                    onClick = { run { model.openTopic(room,topic,draft,""); dismiss() } }) {
                                    Text(topic.title,maxLines = 1,overflow = TextOverflow.Ellipsis)
                                }
                                Box {
                                    IconButton(onClick = { menu = true },enabled = !busy) {
                                        Icon(Icons.Outlined.MoreHoriz,"更多会话操作")
                                    }
                                    DropdownMenu(menu,{ menu = false }) {
                                        if (!archived) DropdownMenuItem(text = { Text("重命名") }, onClick = {
                                            menu = false; name = topic.title; deleting = false; edit = room to topic
                                        })
                                        if (!topic.deleting) DropdownMenuItem(text = { Text(if (archived) "恢复" else "归档") },onClick = {
                                            menu = false
                                            run { model.changeTopic(room,topic,buildJsonObject { put("archived",!topic.archived) }) }
                                        })
                                        if (archived) DropdownMenuItem(text = { Text(if (topic.deleting) "重试删除" else "永久删除") },onClick = {
                                            menu = false; deleting = true; edit = room to topic
                                        })
                                    }
                                }
                            }
                        }
                    }
                }
                if (!archived) OutlinedTextField(text,{ text = it },enabled = !busy,maxLines = 3,placeholder = { Text("输入第一条消息") })
                if (error.isNotEmpty()) ErrorBanner(error)
            }
        },
        confirmButton = {
            if (parent != null && !archived) TextButton(enabled = !busy && text.isNotBlank(),
                onClick = { run { model.openTopic(parent,null,draft,text); dismiss() } }) { Text("新建并发送") }
        },
        dismissButton = { TextButton(onClick = dismiss,enabled = !busy) { Text("关闭") } })
    edit?.let { (room,topic) ->
        AlertDialog(onDismissRequest = { edit = null },
            title = { Text(if (deleting) "永久删除会话？" else "重命名会话") },
            text = {
                if (deleting) Text("将删除「" + topic.title + "」的 Matrix 房间、聊天记录和助手会话数据，无法恢复。")
                else OutlinedTextField(name,{ name = it },singleLine = true)
            },
            confirmButton = {
                TextButton(enabled = deleting || (name.isNotBlank() && name.trim().length <= 64),onClick = {
                    edit = null
                    run { model.changeTopic(room,topic,if (deleting) null else buildJsonObject { put("title",name.trim()) }) }
                }) { Text(if (deleting) "永久删除" else "保存") }
            },
            dismissButton = { TextButton(onClick = { edit = null }) { Text("取消") } })
    }
}
