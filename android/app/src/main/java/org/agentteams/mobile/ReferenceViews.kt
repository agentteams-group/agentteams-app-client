package org.agentteams.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.serialization.encodeToString
import org.agentteams.mobile.core.*

internal val referenceSaver = Saver<List<FileReference>, String>(
    save = { json.encodeToString(it) }, restore = { json.decodeFromString(it) },
)

@Composable internal fun ReferenceDraft(refs: List<FileReference>, enabled: Boolean, remove: (FileReference) -> Unit) {
    Column(Modifier.heightIn(max = 116.dp).verticalScroll(rememberScrollState())) {
        refs.forEach { ref ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("引用 · ${ref.name}", Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                Action("移除", enabled) { remove(ref) }
            }
        }
    }
}

@Composable internal fun ReferencedFile(ref: FileReference, team: Team?, preview: (FileReference) -> Unit) {
    var expanded by rememberSaveable(ref.key) { mutableStateOf(false) }
    val scope = ref.workspace?.let { (if (it.kind == "team") "团队" else "Worker") + " · " + it.ownerName }
    OutlinedCard {
        Column(Modifier.padding(horizontal = 9.dp, vertical = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(ref.name, style = MaterialTheme.typography.labelMedium)
                    Text(listOfNotNull(scope ?: "工作空间引用", ref.size?.let { "$it B" }).joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                TextButton(onClick = { expanded = !expanded }) { Text(if (expanded) "收起路径" else "查看路径") }
                if (ref.belongsTo(team)) Action("预览") { preview(ref) }
            }
            if (expanded) SelectionContainer { Text(ref.key, style = MaterialTheme.typography.bodySmall) }
        }
    }
}

// The IME can move the originating lazy row off screen during sign-in.
@Composable internal fun ReferencePreview(
    ref: FileReference, team: Team?, state: AppState, model: AppViewModel, close: () -> Unit,
) {
    val path = ref.pathFor(team)
    if (team == null || path == null) {
        LaunchedEffect(Unit) { close() }
    } else if (state.session?.dashboard == null || state.storageExpired) {
        AlertDialog(onDismissRequest = close, title = { Text("连接团队文件区") },
            text = { Column(Modifier.verticalScroll(rememberScrollState())) { StorageConnection(state, model::loginStorage) } },
            confirmButton = { TextButton(onClick = close) { Text("返回会话") } })
    } else {
        val request = remember(ref.key, team.name) {
            PreviewRequest(ref.name, origin = team.title) { model.workspaceFile(path, team.name) }
        }
        FilePreviewDialog(request, close = close)
    }
}
