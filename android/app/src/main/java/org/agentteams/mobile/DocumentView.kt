package org.agentteams.mobile

import android.annotation.SuppressLint
import android.webkit.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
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
@Composable internal fun DocumentView(file: PreviewFile, slides: Boolean) {
    var page by remember { mutableIntStateOf(0) }
    var count by remember { mutableIntStateOf(0) }
    var zoom by remember { mutableIntStateOf(0) }
    if (slides && count < 0) {
        Text("无法预览幻灯片，可下载原文件")
        return
    }
    if (slides && count > 0) {
        Text("第 ${page + 1} / $count 页")
        Row {
            Action("上一页", page > 0) { page-- }
            Action("下一页", page < count - 1) { page++ }
            Action("适配") { zoom = 0 }
            Action("放大", zoom < 200) { zoom += 50 }
        }
    }
    AndroidView(modifier = Modifier.fillMaxWidth().height(if (slides) 340.dp else 460.dp), factory = { context ->
        WebView(context).apply {
            settings.apply {
                allowFileAccess = false
                allowContentAccess = false
                javaScriptEnabled = slides
                setSupportMultipleWindows(false)
                builtInZoomControls = true
                displayZoomControls = false
            }
            if (slides) webChromeClient = object : WebChromeClient() {
                override fun onReceivedTitle(view: WebView, title: String?) {
                    if (title == "error") count = -1 else title?.toIntOrNull()?.let { count = it }
                }
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                    request.isForMainFrame || request.url.toString() != "$origin/document"
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                    fun reply(type: String, data: InputStream?) = WebResourceResponse(type, null, data)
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
    }, onRelease = { it.destroy() }, update = {
        if (slides && count > 0) it.evaluateJavascript("window.showPage($page,$zoom)", null)
    })
}
