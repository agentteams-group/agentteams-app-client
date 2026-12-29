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
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import org.agentteams.mobile.core.PersistLimits
import org.agentteams.mobile.core.PersistWatch
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime

@Composable internal fun PersistPanel(
    watch: PersistWatch?, blocked: Boolean, editable: Boolean,
    save: (String, String, String?, String?, Long?) -> Unit,
) {
    val paused = !blocked && watch?.paused == true
    val context = LocalContext.current
    var deadline by rememberSaveable(watch?.generation) { mutableStateOf<String?>(null) }
    var budget by rememberSaveable(watch?.generation) { mutableStateOf("") }
    var confirmOff by remember(watch?.generation) { mutableStateOf(false) }
    if (confirmOff && editable && watch != null) AlertDialog(
        onDismissRequest = { confirmOff = false },
        title = { Text(if (paused) "关闭持续模式并恢复任务？" else "关闭持续模式？") },
        text = { Text(if (paused) "将解除暂停，任务可继续调度，原截止时间和 Token 预算不再生效。"
            else "将停止巡检并解除持续模式的限制，任务不会被取消。") },
        confirmButton = {
            TextButton(onClick = {
                confirmOff = false
                save("off", "", watch.generation, null, null)
            }) { Text(if (paused) "关闭并恢复" else "确认关闭") }
        },
        dismissButton = { TextButton(onClick = { confirmOff = false }) { Text("返回") } },
    )
    var show by rememberSaveable(watch?.generation) { mutableStateOf(false) }
    var target by rememberSaveable(watch?.generation) { mutableStateOf("") }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (watch != null) {
                    val angle = if (blocked || paused || watch.state in setOf("unavailable", "usage_unavailable")) 0f else
                        rememberInfiniteTransition(label = "persist").animateFloat(
                            0f, 360f, infiniteRepeatable(tween(5000, easing = LinearEasing)), label = "rotation"
                        ).value
                    Icon(Icons.Outlined.Sync, null, Modifier.size(20.dp).rotate(angle), tint = MaterialTheme.colorScheme.onSurface)
                    Spacer(Modifier.width(6.dp))
                }
                Text("持续模式", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                if (editable && !blocked && (!paused || watch?.canResume == true)) {
                    TextButton(onClick = { show = !show }) {
                        Text(if (show) "收起" else if (paused) "恢复" else "设置")
                    }
                }
                if (editable && watch != null) TextButton(onClick = { confirmOff = true }) {
                    Text(if (paused) "关闭并恢复" else "关闭")
                }
            }
            Text(when {
                paused -> "已暂停 · ${watch?.reason}"
                blocked -> "任务受阻"
                else -> watch?.label ?: "未开启"
            })
            if (watch != null) {
                if (watch.goal.isNotEmpty()) Text(watch.goal, style = MaterialTheme.typography.bodySmall)
                if (watch.limitSummary.isNotEmpty()) Text(watch.limitSummary, style = MaterialTheme.typography.bodySmall)
                if (paused) Text("延长截止时间或提高总预算可继续原目标。关闭持续模式也会解除暂停，不会取消任务。", style = MaterialTheme.typography.bodySmall)
                watch.checkedAt?.let { Text("最近回报 " + (taskStamp(it) ?: it), style = MaterialTheme.typography.bodySmall) }
            }
            if (show && editable && !blocked) {
                if (watch == null) {
                    Text("Leader 持续跟进，达标后停止巡检。", style = MaterialTheme.typography.bodySmall)
                    OutlinedTextField(target, { target = it }, maxLines = 4, label = { Text("目标与验收条件（可选）") })
                } else Text("留空保留原限制，已用 Token 会累计。", style = MaterialTheme.typography.bodySmall)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = {
                        val zone = ZoneId.systemDefault()
                        val initial = runCatching { Instant.parse(deadline ?: watch?.deadline).atZone(zone) }
                            .getOrNull()?.takeIf { it.isAfter(ZonedDateTime.now()) } ?: ZonedDateTime.now().plusHours(1)
                        DatePickerDialog(context, { _, year, month, day ->
                            TimePickerDialog(context, { _, hour, minute ->
                                deadline = LocalDateTime.of(year, month + 1, day, hour, minute)
                                    .atZone(zone).toInstant().toString()
                            }, initial.hour, initial.minute, true).show()
                        }, initial.year, initial.monthValue - 1, initial.dayOfMonth).show()
                    }) { Text(deadline?.let { "截止 " + (taskStamp(it) ?: it) } ?: "选择截止时间（本地时间）") }
                    if (deadline != null) TextButton(onClick = { deadline = null }) { Text("重置") }
                }
                OutlinedTextField(budget, { budget = it }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    label = { Text("Token 总预算") })
                val total = budget.toLongOrNull()
                val error = if (budget.isNotEmpty() && (total == null || !budget.all { it in '0'..'9' }))
                    "请输入正整数 Token 总预算" else PersistLimits.validate(watch, deadline, total)
                if (error != null) Text(error, color = MaterialTheme.colorScheme.error)
                Button(enabled = error == null, onClick = {
                    save("follow_up", watch?.goal ?: target.trim(), watch?.generation, deadline, total)
                }) { Text(if (paused) "按原目标恢复" else if (watch == null) "开启持续模式" else "保存限制") }
            }
        }
    }
}
