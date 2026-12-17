package org.agentteams.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import org.agentteams.mobile.core.AvatarKey
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val lime = Color(0xffdaee7b)
internal val actionPrimary = Color(0xff1bc67b)
internal val actionPrimaryInk = Color(0xff092b20)
private val actionPrimaryPressed = Color(0xff16a868)
private val ink = Color(0xff22252a)
private val compact = TextStyle(fontSize = 12.sp, lineHeight = 18.sp)
private val caption = TextStyle(fontSize = 11.sp, lineHeight = 16.sp)
internal val chatBody = TextStyle(fontSize = 16.sp, lineHeight = 23.sp)
private val label = compact.copy(fontWeight = FontWeight.Medium)
private val title = TextStyle(fontSize = 19.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold)
private val type = Typography(
    headlineLarge = title, headlineMedium = title, headlineSmall = title, titleLarge = title,
    titleMedium = label.copy(fontSize = 14.sp, lineHeight = 20.sp), titleSmall = label.copy(fontSize = 13.sp),
    bodyLarge = compact, bodyMedium = compact, bodySmall = caption,
    labelLarge = label, labelMedium = label, labelSmall = caption,
)

@Composable internal fun AppTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val canvas = if (dark) Color(0xff1b1d22) else Color(0xfff1f2f4)
    val surface = if (dark) Color(0xff22252b) else Color.White
    val text = if (dark) Color(0xffeeeff3) else ink
    val selected = if (dark) Color(0xff2d3037) else Color(0xffeceef1)
    val colors = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        background = surface, surface = surface, onSurface = text, onBackground = text,
        primary = text, onPrimary = surface, primaryContainer = selected, onPrimaryContainer = text,
        secondaryContainer = selected, onSecondaryContainer = text, surfaceContainer = canvas,
        surfaceContainerLow = surface, surfaceContainerHigh = canvas, surfaceVariant = canvas,
        outlineVariant = if (dark) Color(0xff34373e) else Color(0xffe5e7eb),
        onSurfaceVariant = if (dark) Color(0xffa5aab4) else Color(0xff5e646d),
        error = if (dark) Color(0xffff696d) else Color(0xffac0216),
        tertiary = if (dark) Color(0xff62e89a) else Color(0xff007833),
    )
    MaterialTheme(colorScheme = colors, typography = type, content = content)
}

@Composable internal fun Action(text: String, enabled: Boolean = true, primary: Boolean = false, danger: Boolean = false, click: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val focused by interaction.collectIsFocusedAsState()
    val bg = when {
        !enabled -> colors.primaryContainer
        primary -> if (pressed) actionPrimaryPressed else actionPrimary
        pressed -> colors.surfaceContainer
        else -> colors.surface
    }
    val fg = when {
        !enabled -> colors.onSurfaceVariant
        danger -> colors.error
        primary -> actionPrimaryInk
        else -> colors.onSurface
    }
    val shape = RoundedCornerShape(6.dp)
    Box(Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
        .then(if (focused) Modifier.border(2.dp, colors.onSurface, shape) else Modifier)
        .clickable(interaction, null, enabled, role = Role.Button, onClick = click), contentAlignment = Alignment.Center) {
        Box(Modifier.heightIn(min = 28.dp).background(bg, shape)
            .then(if (!primary && !danger) Modifier.border(1.dp, colors.outlineVariant, shape) else Modifier)
            .padding(horizontal = 8.dp, vertical = 4.dp), contentAlignment = Alignment.Center) {
            Text(text, color = fg, style = if (primary) label else compact)
        }
    }
}

@Composable internal fun SearchField(query: String, hint: String, modifier: Modifier = Modifier, change: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val shape = RoundedCornerShape(9.dp)
    BasicTextField(query, change, modifier.heightIn(min = 48.dp).semantics { contentDescription = hint },
        singleLine = true, interactionSource = interaction, cursorBrush = SolidColor(colors.onSurface),
        textStyle = compact.copy(color = colors.onSurface)) { input ->
        Box(contentAlignment = Alignment.CenterStart) {
            Row(Modifier.fillMaxWidth().heightIn(min = 36.dp).background(colors.surfaceContainer, shape)
                .then(if (focused) Modifier.border(1.dp, colors.onSurface, shape) else Modifier)
                .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Outlined.Search, null, Modifier.size(17.dp), tint = colors.onSurfaceVariant)
                Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                    if (query.isEmpty()) Text(hint, Modifier.clearAndSetSemantics {}, color = colors.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    input()
                }
            }
        }
    }
}

@Composable internal fun Tabs(names: List<String>, selected: Int, divider: Boolean = true, select: (Int) -> Unit) {
    // The primary fill is too light for a thin selection indicator on white.
    val indicator = if (isSystemInDarkTheme()) actionPrimary else Color(0xff098554)
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        names.forEachIndexed { index, name ->
            Column(Modifier.selectable(index == selected, role = Role.Tab) { select(index) }.widthIn(min = 48.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.heightIn(min = 46.dp).padding(horizontal = 10.dp), contentAlignment = Alignment.Center) {
                    Text(name, style = if (index == selected) label else compact,
                        color = if (index == selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Spacer(Modifier.width(40.dp).height(2.dp).background(if (index == selected) indicator else Color.Transparent))
            }
        }
    }
    if (divider) HorizontalDivider()
}

@Composable internal fun Avatar(name: String, small: Boolean = false, account: AvatarKey? = null) {
    val images = LocalImages.current
    val picture by key(images, account) {
        produceState<androidx.compose.ui.graphics.ImageBitmap?>(null) {
            if (images != null && account != null) value = images.get(account)
        }
    }
    Box(Modifier.size(if (small) 28.dp else 34.dp).clip(RoundedCornerShape(8.dp))
        .background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
        val bitmap = picture
        if (bitmap != null) Image(bitmap, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Text(if (name.startsWith("AgentTeams")) "AT" else name.removePrefix("@").take(1), Modifier.clearAndSetSemantics {}, style = label)
    }
}

@Composable internal fun GroupAvatar(group: List<AvatarKey>) {
    Box(Modifier.size(34.dp).clip(RoundedCornerShape(8.dp)).background(MaterialTheme.colorScheme.primaryContainer)) {
        group.take(4).forEachIndexed { index, key ->
            val offsets = when (group.size) {
                2 -> listOf(0 to 0, 12 to 12)
                3 -> listOf(9 to 0, 0 to 17, 17 to 17)
                else -> listOf(0 to 0, 17 to 0, 0 to 17, 17 to 17)
            }
            val (x, y) = offsets[index]
            Box(Modifier.offset(x.dp, y.dp).size(if (group.size == 2) 22.dp else 17.dp)) {
                Avatar(key.name, true, key)
            }
        }
    }
}

@Composable internal fun SummaryRow(name: String, summary: String, meta: String = "", unread: Int = 0, account: AvatarKey? = null, group: List<AvatarKey> = emptyList(), conversation: Boolean = false, open: () -> Unit) {
    Row(Modifier.fillMaxWidth().semantics {
        if (unread > 0) stateDescription = "$unread 条未读消息"
    }.clickable(onClick = open).heightIn(min = 54.dp).padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(11.dp), verticalAlignment = Alignment.CenterVertically) {
        if (group.size > 1) GroupAvatar(group) else Avatar(name, account = account)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(if (conversation) 3.dp else 0.dp)) {
            Text(name, style = if (conversation) label.copy(fontSize = 16.sp, lineHeight = 21.sp) else label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(summary, style = if (conversation) caption.copy(fontSize = 13.sp, lineHeight = 18.sp) else caption, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Column(horizontalAlignment = Alignment.End) {
            if (meta.isNotEmpty()) Text(meta, style = if (conversation) compact else caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (unread > 0) Badge(containerColor = MaterialTheme.colorScheme.onSurface, contentColor = MaterialTheme.colorScheme.surface) { Text("$unread", Modifier.clearAndSetSemantics {}) }
        }
    }
    HorizontalDivider()
}
