package org.agentteams.mobile

import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import org.agentteams.mobile.core.*

@Composable internal fun ArtifactLocationButton(model: AppViewModel, session: AccountSession, task: BoardTask,
                                                file: TaskFile, found: ArtifactLocations,
                                                update: (ArtifactLocations) -> Unit, open: (PreviewRequest) -> Unit) {
    var showing by remember { mutableStateOf(false) }
    if (found.matches.isNotEmpty()) {
        Icon(Icons.Filled.CheckCircle, "已保存，查看文件位置",
            Modifier.clickable { showing = true }.padding(horizontal = 6.dp, vertical = 2.dp).size(15.dp),
            tint = if (isSystemInDarkTheme()) actionPrimary else Color(0xff098554))
    }
    if (!showing) return
    var retry by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(retry) {
        if (retry == 0) return@LaunchedEffect
        loading = true
        error = null
        try {
            update(model.artifactLocations(session, task, listOf(file)).getValue(file))
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            error = refreshError("查找失败", e)
        } finally { loading = false }
    }
    AlertDialog(onDismissRequest = { showing = false }, title = { Text("文件位置") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(file.name, style = MaterialTheme.typography.titleSmall)
            when {
                error != null -> ErrorBanner(error.orEmpty())
                loading -> {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text("正在比对个人和团队文件…")
                }
                else -> {
                    if (found.matches.isEmpty() && found.incomplete.isEmpty()) Text("未找到相同文件")
                    if (found.incomplete.isNotEmpty()) {
                        Text("未完整查询：" + found.incomplete.joinToString("、") + "。请检查文件区连接后重试。")
                    }
                    found.matches.forEach { match ->
                        HorizontalDivider()
                        val path = match.path.joinToString(" / ")
                        Row(Modifier.fillMaxWidth().clickable {
                            showing = false
                            open(PreviewRequest(match.path.last(), needsConfirmation = { model.api.taskFileSensitive(session, task, file) },
                                origin = match.space + " / " + path) {
                                check(model.state.value.session?.id == session.id)
                                model.workspaceFile(match.path, match.team?.name)
                            })
                        }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(match.space, style = MaterialTheme.typography.labelMedium)
                                Text(path, style = MaterialTheme.typography.bodySmall)
                            }
                            Icon(Icons.Outlined.ChevronRight, null, Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }, confirmButton = { TextButton({ showing = false }) { Text("完成") } },
        dismissButton = { if (!loading) TextButton({ retry++ }) { Text("重新查找") } })
}
