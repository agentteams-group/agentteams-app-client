package org.agentteams.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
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

@Composable internal fun ReferenceList(refs: List<FileReference>, team: Team?, state: AppState, model: AppViewModel,
    thumbnails: ChatThumbnails, preview: (FileReference) -> Unit) {
    val canLoad = state.session?.dashboard != null && !state.storageExpired
    val media = refs.filter { canLoad && it.belongsTo(team) }
    val images = media.filter { it.name.substringAfterLast('.').lowercase() in setOf("jpg","jpeg","png","webp","gif") && (it.size ?: 0) in 1L..16_777_216L }
    val videos = media.filter { isVideoFile(it.name) }
    val files = refs.filter { it !in images && it !in videos }
    if (team != null && images.isNotEmpty()) {
        var selected by rememberSaveable(images.map { it.key }) { mutableIntStateOf(0) }
        val current = images.getOrElse(selected) { images.first() }
        @Composable fun photo(ref: FileReference, modifier: Modifier) {
            val bitmap = thumbnails.image("image:" + ref.key) {
                val payload = model.workspaceFile(requireNotNull(ref.pathFor(team)), team.name)
                withContext(Dispatchers.IO) { decodeImage(payload.bytes, 800) }
            }
            Box(modifier.clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) {
                if (bitmap != null) Image(bitmap.asImageBitmap(), ref.name, Modifier.fillMaxSize())
                else Text(ref.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Box(Modifier.pointerInput(images, selected) {
            if (images.size > 1) {
                var drag = 0f
                detectHorizontalDragGestures(
                    onDragStart = { drag = 0f },
                    onDragEnd = {
                        if (kotlin.math.abs(drag) > 40.dp.toPx()) {
                            selected = (selected + if (drag < 0) 1 else -1).coerceIn(images.indices)
                        }
                    },
                ) { _, delta -> drag += delta }
            }
        }) {
            photo(current, Modifier.widthIn(max = 320.dp).fillMaxWidth().aspectRatio(16f/9).clickable { preview(current) })
            if (images.size > 1) Text("${selected+1} / ${images.size}", Modifier.padding(8.dp)
                .background(Color.Black.copy(alpha=.6f), RoundedCornerShape(12.dp)).padding(horizontal=8.dp,vertical=3.dp),
                style=MaterialTheme.typography.labelSmall,color=Color.White)
        }
        if (images.size > 1) LazyRow(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            itemsIndexed(images) { index, ref ->
                photo(ref, Modifier.size(48.dp).clickable { selected = index }.then(if (index == selected)
                    Modifier.border(2.dp, MaterialTheme.colorScheme.primary, RoundedCornerShape(10.dp)) else Modifier).padding(3.dp))
            }
        }
    }
    if (team != null) videos.forEach { ref ->
        key(ref.key) {
            ChatVideoAttachment(ref.name,ref.size,actions = { Action("预览") { preview(ref) } }) {
                model.workspaceFile(requireNotNull(ref.pathFor(team)),team.name)
            }
        }
    }
    var expanded by rememberSaveable { mutableStateOf(false) }
    (if (expanded) files else files.take(3)).forEach { ref ->
        ReferencedFile(ref,team,preview,thumbnails) {
            require(canLoad && team != null)
            model.workspaceFile(requireNotNull(ref.pathFor(team)), team.name).bytes
        }
    }
    if (files.size > 3) Action(if (expanded) "收起文件" else "展开其余 ${files.size-3} 个文件") { expanded = !expanded }
}

@Composable internal fun FileThumbnail(name: String, size: Long?, thumbnails: ChatThumbnails, key: String, grid: Boolean = false, load: suspend () -> ByteArray) {
    val ext = name.substringAfterLast('.', "").uppercase()
    val cache = LocalContext.current.cacheDir
    val context = LocalContext.current
    val html = ext in setOf("HTML", "HTM")
    val limit = if (html) 8_388_608L else 16_777_216L
    val video = isVideoFile(name)
    val image = ext in setOf("PNG","JPG","JPEG","GIF","WEBP")
    val cover = if ((image || video || html || ext in setOf("PDF","PPTX","PPT")) && (size ?: 0L) in 1L..limit) thumbnails.image("cover:$key") {
        val bytes = load()
        require(bytes.size <= limit)
        if (html || ext == "PPT") return@image documentCover(context, PreviewFile(name, FilePayload(bytes, if (html) "text/html" else "application/vnd.ms-powerpoint")), !html)
        withContext(Dispatchers.IO) {
            if (image) decodeImage(bytes, 400)
            else if (video) {
                val file = File.createTempFile("poster", ".mp4", cache)
                try {
                    file.writeBytes(bytes)
                    requireNotNull(videoPoster(file).first)
                } finally { file.delete() }
            } else if (ext == "PDF") {
                val file = File.createTempFile("cover", ".pdf", cache)
                try {
                    file.writeBytes(bytes)
                    android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
                        android.graphics.pdf.PdfRenderer(descriptor).use { pdf ->
                            pdf.openPage(0).use { page ->
                                val bitmap = android.graphics.Bitmap.createBitmap(180, (180L * page.height / page.width).coerceIn(1,600).toInt(), android.graphics.Bitmap.Config.ARGB_8888)
                                bitmap.eraseColor(android.graphics.Color.WHITE)
                                page.render(bitmap,null,null,android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                bitmap
                            }
                        }
                    }
                } finally { file.delete() }
            } else {
                // Read only an embedded cover. Skipping arbitrary ZIP entries by inflating them can be expensive.
                val file = File.createTempFile("cover", ".pptx", cache)
                try {
                    file.writeBytes(bytes)
                    runCatching { java.util.zip.ZipFile(file).use { zip ->
                        val entry = requireNotNull(zip.getEntry("docProps/thumbnail.jpeg") ?: zip.getEntry("docProps/thumbnail.png"))
                        require(entry.size in 1L..1_048_576L)
                        val buffer = ByteArray(entry.size.toInt())
                        java.io.DataInputStream(zip.getInputStream(entry)).use { it.readFully(buffer) }
                        // Some exporters embed a solid white placeholder instead of the first slide.
                        decodeImage(buffer, 240).also { bitmap ->
                            val pixels = IntArray(bitmap.width * bitmap.height)
                            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                            require(pixels.any { it != pixels[0] }) { "封面为空" }
                        }
                    } }.getOrElse {
                        documentCover(context, PreviewFile(name, FilePayload(bytes, "application/vnd.openxmlformats-officedocument.presentationml.presentation")), true)
                    }
                } finally { file.delete() }
            }
        }
    } else null
    val dark = MaterialTheme.colorScheme.surface.luminance() < .5f
    val (icon, tint) = when(ext) {
        "XLS","XLSX","CSV" -> Icons.Outlined.GridOn to if (dark) Color(0xffaaeaca) else Color(0xff18603e)
        "MD" -> Icons.Outlined.Code to if (dark) Color(0xffa7cbff) else Color(0xff2466ca)
        "PPT","PPTX" -> Icons.Outlined.Slideshow to if (dark) Color(0xffffb37e) else Color(0xffb64b16)
        "PDF" -> Icons.Outlined.Description to MaterialTheme.colorScheme.error
        else -> Icons.Outlined.Description to MaterialTheme.colorScheme.onSurfaceVariant
    }
    val frame = if (grid) Modifier.fillMaxWidth().aspectRatio(16f/10) else Modifier.size(44.dp)
    Box(frame.clip(RoundedCornerShape(8.dp)).background(tint.copy(alpha=.1f)),contentAlignment=Alignment.Center) {
        if (cover != null) Image(cover.asImageBitmap(),null,Modifier.fillMaxSize(),
            contentScale = if (grid && !image && !video) androidx.compose.ui.layout.ContentScale.Fit else androidx.compose.ui.layout.ContentScale.Crop)
        else if (video) Spacer(Modifier.fillMaxSize().background(Color.DarkGray))
        else Column(horizontalAlignment=Alignment.CenterHorizontally) {
            Icon(icon,null,Modifier.size(18.dp),tint=tint)
            if (ext.length in 1..4) Text(ext,style=MaterialTheme.typography.labelSmall,color=tint,maxLines=1)
        }
        if (video) Icon(Icons.Outlined.PlayCircleFilled, null, Modifier.size(if (grid) 32.dp else 20.dp), tint = Color.White)
    }
}

@Composable internal fun ReferencedFile(ref: FileReference, team: Team?, preview: (FileReference) -> Unit, thumbnails: ChatThumbnails, load: suspend () -> ByteArray) {
    var expanded by rememberSaveable(ref.key) { mutableStateOf(false) }
    val scope = ref.workspace?.let { (if (it.kind == "team") "团队" else "Worker") + " · " + it.ownerName }
    OutlinedCard {
        Column(Modifier.padding(horizontal = 9.dp, vertical = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                FileThumbnail(ref.name, ref.size, thumbnails, ref.key, load = load)
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text(ref.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, style = MaterialTheme.typography.labelMedium)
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
