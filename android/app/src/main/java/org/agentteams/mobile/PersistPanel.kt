package org.agentteams.mobile

import androidx.compose.animation.core.*
import androidx.compose.ui.draw.rotate
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.agentteams.mobile.core.PersistWatch

@Composable internal fun PersistPanel(watch: PersistWatch?, paused: Boolean, editable: Boolean, save: (String, String) -> Unit) {
    var show by rememberSaveable(watch?.generation) { mutableStateOf(false) }
    var target by rememberSaveable(watch?.generation) { mutableStateOf("") }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (watch != null) {
                    val angle = if (paused || watch.state == "unavailable") 0f else
                        rememberInfiniteTransition(label = "persist").animateFloat(
                            0f, 360f, infiniteRepeatable(tween(5000, easing = LinearEasing)), label = "rotation"
                        ).value
                    Icon(Icons.Outlined.Sync, null, Modifier.size(20.dp).rotate(angle), tint = MaterialTheme.colorScheme.onSurface)
                    Spacer(Modifier.width(6.dp))
                }
                Text("持续模式", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                if (editable) TextButton(onClick = { if (watch == null) show = !show else save("off", "") }) {
                    Text(if (watch != null) "关闭" else if (show) "收起" else "设置")
                }
            }
            Text(if (paused && watch != null) "已暂停" else watch?.label ?: "未开启")
            if (watch != null) {
                if (watch.goal.isNotEmpty()) Text(watch.goal, style = MaterialTheme.typography.bodySmall)
                watch.checkedAt?.let { Text("最近回报 " + (taskStamp(it) ?: it), style = MaterialTheme.typography.bodySmall) }
            } else if (show && editable) {
                Text("Leader 持续跟进，达标后停止巡检。", style = MaterialTheme.typography.bodySmall)
                OutlinedTextField(target, { target = it }, maxLines = 4, label = { Text("目标与验收条件（可选）") })
                Button(onClick = { save("follow_up", target.trim()) }) {
                    Text("开启持续模式")
                }
            }
        }
    }
}
