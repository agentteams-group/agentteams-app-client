package org.agentteams.mobile

import android.annotation.SuppressLint
import android.webkit.*
import androidx.compose.foundation.background
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import java.io.InputStream

private const val origin = "https://preview.invalid"
private const val htmlPage = """<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{margin:0}iframe{display:block;border:0;width:100%;height:460px}</style>
<iframe sandbox title="HTML 预览" src="/document"></iframe>"""
private const val slidesPage = """<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/viewer.css"><style>body,html,#slides{margin:0;height:100%}</style>
<div id="slides"></div><script type="module" src="/viewer.js"></script>"""

@SuppressLint("SetJavaScriptEnabled")
@Composable internal fun DocumentView(file: PreviewFile, slides: Boolean, modifier: Modifier = Modifier) {
    var page by rememberSaveable(file.name) { mutableIntStateOf(0) }
    var count by remember { mutableIntStateOf(0) }
    var zoom by rememberSaveable(file.name) { mutableIntStateOf(0) }
    var readText by remember { mutableStateOf(false) }
    var pageText by remember { mutableStateOf<String?>(null) }
    if (slides && count < 0) {
        Box(modifier) { Text("无法预览幻灯片，可下载原文件") }
        return
    }
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val wide = slides && maxWidth > maxHeight
        Column {
            if (slides && count > 0) Row(Modifier.padding(end = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                var controls by remember { mutableStateOf(false) }
                Box {
                    Action("第 ${page + 1} / $count 页") { controls = true }
                    DropdownMenu(controls, { controls = false }) {
                        DropdownMenuItem(text = { Text("上一页") }, enabled = page > 0, onClick = { page--; controls = false })
                        DropdownMenuItem(text = { Text("下一页") }, enabled = page < count - 1, onClick = { page++; controls = false })
                        DropdownMenuItem(text = { Text("放大") }, enabled = zoom < 200,
                            onClick = { zoom = if (zoom == 0) 125 else zoom + 25; controls = false })
                        DropdownMenuItem(text = { Text("缩小") }, enabled = zoom > 50,
                            onClick = { zoom -= 25; controls = false })
                        DropdownMenuItem(text = { Text("适配页面") }, onClick = { zoom = 0; controls = false })
                        DropdownMenuItem(text = { Text("查看本页文字") }, onClick = { controls = false; readText = true })
                    }
                }
                if (!wide) {
                    Action("上一页", page > 0) { page-- }
                    Action("下一页", page < count - 1) { page++ }
                }
            }
            Row(Modifier.fillMaxWidth()) {
                val pane = if (slides) Modifier.weight(1f).fillMaxHeight() else Modifier.fillMaxWidth().height(460.dp)
                DocumentPane(file, slides, pane, page, count, zoom, readText, onText = {
                    readText = false
                    pageText = it.ifBlank { "本页没有可读取的文字" }
                }, onCount = {
                    count = it
                    if (it > 0 && page >= it) page = it - 1
                })
                if (wide && count > 1) LazyColumn(Modifier.width(48.dp).fillMaxHeight()
                    .semantics { contentDescription = "幻灯片页码" },
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    items((0 until count).toList()) { index ->
                        val selected = index == page
                        Box(Modifier.size(48.dp).selectable(selected, role = Role.Tab) { page = index }
                            .semantics { contentDescription = "第 ${index + 1} 页" }, contentAlignment = Alignment.Center) {
                            Box(Modifier.size(if (selected) 8.dp else 4.dp)
                                .background(MaterialTheme.colorScheme.onSurface.copy(alpha = if (selected) 1f else .45f), CircleShape))
                        }
                    }
                }
            }
        }
    }
    pageText?.let { text ->
        AlertDialog(onDismissRequest = { pageText = null }, title = { Text("第 ${page + 1} 页文字") },
            text = { SelectionContainer { Text(text, Modifier.verticalScroll(rememberScrollState())) } },
            confirmButton = { TextButton(onClick = { pageText = null }) { Text("完成") } })
    }
}

@Composable private fun DocumentPane(file: PreviewFile, slides: Boolean, modifier: Modifier,
    page: Int, count: Int, zoom: Int, readText: Boolean, onText: (String) -> Unit, onCount: (Int) -> Unit) {
    val received by rememberUpdatedState(onCount)
    AndroidView(modifier = modifier, factory = { context ->
        documentBrowser(context, file, slides, { received(it) })
    }, onRelease = { it.destroy() }, update = {
        if (slides && count > 0) {
            it.evaluateJavascript("window.showPage($page,$zoom)", null)
            if (readText) it.evaluateJavascript("window.readSlideText($page)") { value ->
                onText(runCatching { org.json.JSONTokener(value).nextValue() as? String }.getOrNull().orEmpty())
            }
        }
    })
}

@SuppressLint("SetJavaScriptEnabled")
private fun documentBrowser(context: android.content.Context, file: PreviewFile, slides: Boolean,
                            received: (Int) -> Unit, cover: Boolean = false): WebView =
        WebView(context).apply {
            settings.apply {
                allowFileAccess = false
                allowContentAccess = false
                javaScriptEnabled = slides
                if (cover) {
                    useWideViewPort = true
                    loadWithOverviewMode = true
                }
                setSupportMultipleWindows(false)
                builtInZoomControls = true
                displayZoomControls = false
            }
            if (slides) webChromeClient = object : WebChromeClient() {
                override fun onReceivedTitle(view: WebView, title: String?) {
                    if (title == "error") received(-1) else title?.toIntOrNull()?.let(received)
                }
            }
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) {
                    if (cover && !slides && url == "$origin/") received(1)
                }
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                    request.isForMainFrame || request.url.toString() != "$origin/document"
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                    fun reply(type: String, data: InputStream?) = WebResourceResponse(type, null, data)
                    if (cover && !slides && request.url.toString() == "$origin/") {
                        val policy = """<meta name="viewport" content="width=800"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">"""
                        return WebResourceResponse("text/html", "UTF-8", java.io.SequenceInputStream(policy.byteInputStream(), file.payload.bytes.inputStream()))
                    }
                    if (!slides) return when (request.url.toString()) {
                        "$origin/" -> WebResourceResponse("text/html", "UTF-8", htmlPage.byteInputStream())
                        "$origin/document" -> WebResourceResponse("text/html", "UTF-8", file.payload.bytes.inputStream())
                        else -> reply("text/plain", null)
                    }
                    return when (request.url.toString()) {
                        "$origin/" -> reply("text/html", slidesPage.byteInputStream())
                        "$origin/document" -> reply("application/octet-stream", file.payload.bytes.inputStream())
                        "$origin/viewer.js" -> reply("application/javascript", context.assets.open("viewer.js"))
                        "$origin/viewer.css" -> reply("text/css", context.assets.open("viewer.css"))
                        "$origin/pptx_wasm_bg.wasm" -> reply("application/wasm", context.assets.open("pptx_wasm_bg.wasm"))
                        else -> reply("text/plain", null)
                    }
                }
            }
            loadUrl("$origin/")
        }

// Use the same offline renderer as the full viewer. Only its bitmap stays in the chat cache.
internal suspend fun documentCover(context: android.content.Context, file: PreviewFile, slides: Boolean) =
    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main.immediate) {
        val ready = kotlinx.coroutines.CompletableDeferred<Int>()
        val view = documentBrowser(context, file, slides, { ready.complete(it) }, cover = true)
        try {
            val height = if (slides) 450 else 800
            view.measure(android.view.View.MeasureSpec.makeMeasureSpec(800, android.view.View.MeasureSpec.EXACTLY),
                android.view.View.MeasureSpec.makeMeasureSpec(height, android.view.View.MeasureSpec.EXACTLY))
            view.layout(0, 0, 800, height)
            require((kotlinx.coroutines.withTimeoutOrNull(6000) { ready.await() } ?: 0) > 0)
            val bitmap = android.graphics.Bitmap.createBitmap(240, height * 3 / 10, android.graphics.Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bitmap).apply { scale(.3f, .3f) }
            val pixels = IntArray(bitmap.width * bitmap.height)
            for (attempt in 1..12) {
                kotlinx.coroutines.delay(100)
                view.draw(canvas)
                bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                if (pixels.any { it != pixels[0] }) return@withContext bitmap
            }
            error("封面为空")
        } finally {
            view.destroy()
        }
    }
