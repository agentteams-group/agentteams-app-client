package org.agentteams.mobile

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.agentteams.mobile.core.*
import java.io.File
import java.util.UUID

internal data class PreviewFile(val name: String, val payload: FilePayload)

@Composable internal fun WorkspaceFilesScreen(model: AppViewModel, select: (suspend (List<String>) -> Unit)? = null) {
    var directory by remember { mutableStateOf(emptyList<String>()) }
    var entries by remember { mutableStateOf<List<WorkspaceFile>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var pending by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PreviewFile?>(null) }
    var generation by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(directory, generation) {
        entries = null
        error = null
        try { entries = model.workspaceFiles(directory) }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; error = failure.localizedMessage }
    }
    LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(12.dp)) {
        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(if (directory.isEmpty()) "我的文件" else directory.joinToString(" / "), modifier = Modifier.weight(1f).padding(12.dp))
                TextButton(onClick = { generation++ }, enabled = pending == null) { Text("刷新") }
            }
        }
        if (directory.isNotEmpty()) item { TextButton(onClick = { directory = directory.dropLast(1) }, enabled = pending == null) { Text("上一级") } }
        if (entries == null && error == null) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
        if (entries?.isEmpty() == true) item { Text("文件夹为空", modifier = Modifier.padding(12.dp)) }
        error?.let { item { ErrorBanner(it) } }
        items(entries.orEmpty(), key = { it.name }) { entry ->
            ListItem(headlineContent = { Text(entry.name) }, leadingContent = {
                Icon(if (entry.isDirectory) Icons.Default.Folder else Icons.AutoMirrored.Filled.InsertDriveFile, null)
            }, trailingContent = { if (pending == entry.name) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) },
                modifier = Modifier.clickable(enabled = pending == null) {
                    if (entry.name == "." || entry.name == ".." || '/' in entry.name) return@clickable
                    val path = directory + entry.name
                    if (entry.isDirectory) directory = path
                    else {
                        pending = entry.name; error = null
                        scope.launch {
                            try {
                                if (select == null) preview = PreviewFile(entry.name, model.workspaceFile(path))
                                else select(path)
                            } catch (failure: Exception) {
                                if (failure is CancellationException) throw failure
                                error = failure.localizedMessage
                            } finally { pending = null }
                        }
                    }
                })
        }
    }
    preview?.let { FilePreviewDialog(it) { preview = null } }
}

@Composable internal fun FilePreviewDialog(file: PreviewFile, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember(file) { mutableStateOf<String?>(null) }
    var busy by remember(file) { mutableStateOf(false) }
    val safe = safeFilename(file.name)
    val mime = file.payload.mime.substringBefore(';')
    val isPdf = mime == "application/pdf" || safe.endsWith(".pdf", ignoreCase = true)
    val isImage = mime.startsWith("image/")
    val text = remember(file) {
        if (file.payload.mime.startsWith("text/") || safe.substringAfterLast('.').lowercase() in setOf("md", "txt", "json", "csv", "log")) {
            val bytes = file.payload.bytes
            bytes.decodeToString(endIndex = minOf(bytes.size, 128 * 1024)) + if (bytes.size > 128 * 1024) "\n… 可导出查看全文" else ""
        } else null
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(file.payload.mime.substringBefore(';'))) { uri ->
        if (uri != null) scope.launch {
            busy = true
            try {
                withContext(Dispatchers.IO) {
                    val output = context.contentResolver.openOutputStream(uri) ?: error("无法打开目标文件")
                    output.use { it.write(file.payload.bytes) }
                }
                status = "文件已导出"
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                status = failure.localizedMessage
            } finally { busy = false }
        }
    }
    AlertDialog(onDismissRequest = { if (!busy) close() }, title = { Text(safe) },
        text = {
            Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (text != null) Text(text, fontFamily = FontFamily.Monospace)
                else if (isPdf || isImage) InlinePreview(file, isPdf)
                else Button(enabled = !busy, onClick = {
                    scope.launch {
                        busy = true
                        try {
                            val saved = withContext(Dispatchers.IO) {
                                val directory = File(context.cacheDir, "previews/${UUID.randomUUID()}")
                                check(directory.mkdirs()) { "无法创建预览目录" }
                                File(directory, safe).apply { writeBytes(file.payload.bytes) }
                            }
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", saved)
                            context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        } catch (failure: Exception) {
                            if (failure is CancellationException) throw failure
                            status = if (failure is android.content.ActivityNotFoundException) "设备没有可打开此文件的应用，可以先导出文件。" else failure.localizedMessage
                        } finally { busy = false }
                    }
                }) { Text("用系统应用预览") }
                status?.let { Text(it) }
            }
        }, confirmButton = { TextButton(onClick = { save.launch(safe) }, enabled = !busy) { Text("导出文件") } },
        dismissButton = { TextButton(onClick = close, enabled = !busy) { Text("完成") } })
}

@Composable private fun InlinePreview(file: PreviewFile, pdf: Boolean) {
    val cache = LocalContext.current.cacheDir
    var page by remember(file) { mutableIntStateOf(0) }
    val preview by produceState<Result<Pair<Bitmap, Int>>?>(initialValue = null, file, page) {
        value = null
        value = withContext(Dispatchers.IO) {
            runCatching {
                if (!pdf) {
                    val bytes = file.payload.bytes
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                    val scaled = BitmapFactory.Options().apply {
                        while (maxOf(bounds.outWidth, bounds.outHeight) / inSampleSize.coerceAtLeast(1) > 1600) {
                            inSampleSize = inSampleSize.coerceAtLeast(1) * 2
                        }
                    }
                    (BitmapFactory.decodeByteArray(bytes, 0, bytes.size, scaled) ?: error("无法预览图片")) to 1
                } else {
                    val temporary = File.createTempFile("preview-", ".pdf", cache)
                    try {
                        temporary.writeBytes(file.payload.bytes)
                        val descriptor = ParcelFileDescriptor.open(temporary, ParcelFileDescriptor.MODE_READ_ONLY)
                        val renderer = try { PdfRenderer(descriptor) } catch (failure: Exception) { descriptor.close(); throw failure }
                        renderer.use {
                            it.openPage(page).use { current ->
                                val ratio = minOf(1f, 1600f / maxOf(current.width, current.height).coerceAtLeast(1))
                                val bitmap = Bitmap.createBitmap((current.width * ratio).toInt().coerceAtLeast(1),
                                    (current.height * ratio).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
                                bitmap.eraseColor(android.graphics.Color.WHITE)
                                current.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                bitmap to it.pageCount
                            }
                        }
                    } finally { temporary.delete() }
                }
            }
        }
    }
    when (val current = preview) {
        null -> LinearProgressIndicator(Modifier.fillMaxWidth())
        else -> current.fold(onSuccess = { (bitmap, pages) ->
            Image(bitmap.asImageBitmap(), contentDescription = file.name, modifier = Modifier.fillMaxWidth())
            if (pages > 1) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    TextButton(enabled = page > 0, onClick = { page-- }) { Text("上一页") }
                    Text("${page + 1} / $pages", Modifier.padding(top = 13.dp))
                    TextButton(enabled = page + 1 < pages, onClick = { page++ }) { Text("下一页") }
                }
            }
        }, onFailure = { Text("无法预览，可导出文件后打开。") })
    }
}
