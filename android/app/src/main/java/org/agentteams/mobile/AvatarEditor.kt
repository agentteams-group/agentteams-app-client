@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.agentteams.mobile

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.graphics.scale
import kotlinx.coroutines.*
import org.agentteams.mobile.core.*
import java.io.ByteArrayOutputStream
import java.io.InputStream

private fun photo(input: InputStream): Pair<Bitmap, AvatarSelection.Photo?> {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        val count = input.read(buffer)
        if (count < 0) break
        require(out.size() + count <= 2097152)
        out.write(buffer, 0, count)
    }
    val data = out.toByteArray()
    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(data, 0, data.size, opts)
    val mime = opts.outMimeType
    require(mime in listOf("image/jpeg", "image/png", "image/webp", "image/gif"))
    opts.inJustDecodeBounds = false
    opts.inSampleSize = 1
    while (maxOf(opts.outWidth, opts.outHeight) / opts.inSampleSize > 1536) opts.inSampleSize *= 2
    val raw = requireNotNull(BitmapFactory.decodeByteArray(data, 0, data.size, opts))
    val animated = mime == "image/gif" || (mime == "image/webp" && data.size > 20 &&
        String(data, 12, 4, Charsets.US_ASCII) == "VP8X" && data[20].toInt() and 2 != 0)
    if (animated) return raw to AvatarSelection.Photo(data, mime)
    val exif = runCatching { ExifInterface(data.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1) }.getOrDefault(1)
    val transform = Matrix().apply {
        if (exif in listOf(2,4,5,7)) postScale(-1f, 1f)
        postRotate(when (exif) { 3,4 -> 180f; 5,8 -> -90f; 6,7 -> 90f; else -> 0f })
    }
    return Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, transform, true) to null
}

@Composable private fun ColumnScope.CropPhoto(image: Bitmap, finish: (Bitmap) -> Unit) {
    var zoom by remember { mutableFloatStateOf(1f) }
    var pan by remember { mutableStateOf(Offset.Zero) }
    val side = (minOf(image.width, image.height) / zoom).toInt().coerceAtLeast(1)
    val x = ((image.width - side) / 2 - pan.x).toInt().coerceIn(0, image.width - side)
    val y = ((image.height - side) / 2 - pan.y).toInt().coerceIn(0, image.height - side)
    val bitmap = remember(image) { image.asImageBitmap() }
    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
        Canvas(Modifier.aspectRatio(1f).clip(RoundedCornerShape(28)).pointerInput(side) {
            detectDragGestures { change, delta ->
                change.consume()
                val next = pan + delta * (side.toFloat() / size.width)
                val dx = (image.width - side) / 2f
                val dy = (image.height - side) / 2f
                pan = Offset(next.x.coerceIn(-dx, dx), next.y.coerceIn(-dy, dy))
            }
        }) {
            drawImage(bitmap, androidx.compose.ui.unit.IntOffset(x,y), androidx.compose.ui.unit.IntSize(side,side),
                dstSize = androidx.compose.ui.unit.IntSize(size.width.toInt(), size.height.toInt()))
        }
    }
    Text("拖动照片调整位置")
    Slider(zoom, { zoom = it }, valueRange = 1f..4f)
    TextButton(onClick = { zoom = 1f; pan = Offset.Zero }) { Text("重置") }
    Button(onClick = {
        finish(Bitmap.createBitmap(image, x, y, side, side).scale(512, 512))
    }, modifier = Modifier.fillMaxWidth()) { Text("使用照片") }
}

@Composable private fun Tile(images: AccountImages, item: AvatarPreset, selected: Boolean, modifier: Modifier, pick: () -> Unit) {
    val image by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, images, item.id) {
        value = null
        try { value = images.preset(item.id) }
        catch (e: Exception) { if (e is CancellationException) throw e }
    }
    val shape = RoundedCornerShape(26)
    Box(modifier.aspectRatio(1f).clip(shape).background(MaterialTheme.colorScheme.surfaceVariant)
        .then(if (selected) Modifier.border(2.dp, actionPrimary, shape) else Modifier)
        .selectable(selected, onClick = pick), contentAlignment = Alignment.Center) {
        image?.let { Image(it, item.label, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            ?: Text(item.label, maxLines = 1)
        if (selected) Icon(Icons.Default.CheckCircle, null, Modifier.align(Alignment.BottomEnd).size(17.dp), tint = actionPrimary)
    }
}

@Composable internal fun AvatarEditor(state: AppState, model: AppViewModel, close: (Boolean) -> Unit) {
    val session = state.session ?: return
    val name = state.profile?.name ?: return
    val images = LocalImages.current ?: return
    val library = images.library
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var catalog by remember { mutableStateOf(library.cached) }
    var series by remember { mutableStateOf("open-peeps") }
    var retry by remember { mutableIntStateOf(0) }
    var stale by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf<AvatarSelection?>(null) }
    var preview by remember { mutableStateOf<Bitmap?>(null) }
    var crop by remember { mutableStateOf<Bitmap?>(null) }
    val selected = (selection as? AvatarSelection.Preset)?.id
    val options = catalog?.presets.orEmpty().filter { it.series == series }
    fun pick(item: AvatarPreset) {
        if (busy) return
        selection = AvatarSelection.Preset(item.id)
        preview = null
        error = ""
    }
    fun failed(e: Exception) {
        if (e is CancellationException) throw e
        if (!session.unifiedAvatarGateway && e is ApiException && e.status == 401) session.dashboard?.let(model::expireStorage)
    }
    LaunchedEffect(library, retry) {
        stale = false
        try {
            val fresh = library.refresh()
            catalog = fresh
            if (fresh.series.none { it.id == series }) series = fresh.series.first().id
            val id = (selection as? AvatarSelection.Preset)?.id
            if (id != null && fresh.presets.none { it.id == id }) selection = null
        } catch (e: Exception) { failed(e); stale = true }
    }
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            try {
                val (bitmap, original) = withContext(Dispatchers.IO) {
                    requireNotNull(context.contentResolver.openInputStream(uri)).use(::photo)
                }
                if (original == null) crop = bitmap else { preview = bitmap; selection = original }
                error = ""
            } catch (e: Exception) {
                failed(e)
                error = "请选择 2 MB 以内的 PNG、JPEG、WebP 或 GIF 图片"
            }
        }
    }
    ModalBottomSheet(onDismissRequest = { if (!busy) close(false) },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { !busy || it != SheetValue.Hidden })) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(.92f).padding(horizontal = 20.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Text(if (crop == null) "更换头像" else "调整照片", style = MaterialTheme.typography.titleLarge)
                TextButton({ if (crop != null) crop = null else close(false) }, Modifier.align(Alignment.CenterStart), enabled = !busy) {
                    Text(if (crop == null) "取消" else "返回")
                }
            }
            val source = crop
            if (source != null) {
                CropPhoto(source) { result ->
                    preview = result
                    val out = ByteArrayOutputStream()
                    result.compress(Bitmap.CompressFormat.PNG, 100, out)
                    selection = AvatarSelection.Photo(out.toByteArray(), "image/png")
                    crop = null
                }
                return@Column
            }
            LazyColumn(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item {
                    val item = catalog?.presets?.find { it.id == selected }
                    val image = preview
                    when {
                        item != null -> Tile(images, item, false, Modifier.width(78.dp)) {}
                        image != null -> Image(image.asImageBitmap(), "头像预览", Modifier.size(78.dp).clip(RoundedCornerShape(28)), contentScale = ContentScale.Crop)
                        else -> Avatar("我", account = state.avatarKey(session.userId), size = 78)
                    }
                    Text(name, style = MaterialTheme.typography.titleMedium)
                }
                item {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton({ picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) }, enabled = !busy) { Text("从相册选择") }
                        OutlinedButton({ options.filter { it.id != selected }.randomOrNull()?.let(::pick) }, enabled = options.isNotEmpty() && !busy) { Text("随机换一个") }
                    }
                }
                item {
                    val tabs = catalog?.series.orEmpty()
                    if (tabs.isNotEmpty()) ScrollableTabRow(tabs.indexOfFirst { it.id == series }.coerceAtLeast(0), edgePadding = 0.dp) {
                        tabs.forEach { tab -> Tab(series == tab.id, { series = tab.id }, enabled = !busy, text = { Text(tab.label) }) }
                    } else if (!stale) LinearProgressIndicator()
                }
                val portraits = series == "open-peeps"
                val rows = if (portraits) {
                    item { Row(Modifier.fillMaxWidth()) { Text("男生", Modifier.weight(1f)); Text("女生", Modifier.weight(1f)) } }
                    val men = options.filter { it.male }
                    val women = options.filterNot { it.male }
                    List((maxOf(men.size,women.size)+2)/3) { row ->
                        List(6) { i -> (if (i < 3) men else women).getOrNull(row*3 + i%3) }
                    }
                } else List((options.size+4)/5) { row -> List(5) { options.getOrNull(row*5+it) } }
                items(rows.size) { index ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        rows[index].forEach { preset ->
                            if (preset == null) Spacer(Modifier.weight(1f))
                            else Tile(images, preset, preset.id == selected, Modifier.weight(1f)) { pick(preset) }
                        }
                    }
                }
                if (stale) item { TextButton({ retry++ }) { Text(if (catalog == null) "头像库加载失败，点击重试" else "正在显示缓存，点击重试") } }
            }
            if (error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.error)
            Button(onClick = {
                val choice = selection ?: return@Button
                busy = true
                scope.launch {
                    try {
                        val synced = library.save(name, choice)
                        images.invalidatePortraits()
                        if (!synced) error = "网页头像已保存，聊天头像同步失败，请重新保存。"
                        else { model.avatarSaved(session); close(true) }
                    } catch (e: Exception) { failed(e); error = "头像保存失败，请重试。" }
                    finally { busy = false }
                }
            }, enabled = selection != null && !busy, modifier = Modifier.fillMaxWidth().height(48.dp),
                colors = ButtonDefaults.buttonColors(containerColor = actionPrimary, contentColor = actionPrimaryInk)) {
                Text(if (busy) "保存中…" else "保存头像")
            }
        }
    }
}
