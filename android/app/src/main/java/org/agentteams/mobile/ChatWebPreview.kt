package org.agentteams.mobile

import android.content.Intent
import android.net.Uri
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.CancellationException
import org.agentteams.mobile.core.ChatWebLink

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ChatWebPreview(link: ChatWebLink, close: () -> Unit) {
    val context = LocalContext.current
    var reload by remember { mutableIntStateOf(0) }
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(.9f)) {
            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(link.host, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                IconButton(onClick = { reload++ }) { Icon(Icons.Default.Refresh, "重新加载") }
                TextButton(onClick = {
                    try {
                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link.url)))
                    } catch (_: android.content.ActivityNotFoundException) {
                        android.widget.Toast.makeText(context, "没有可用的浏览器", android.widget.Toast.LENGTH_SHORT).show()
                    }
                }) { Text("打开原文") }
                IconButton(onClick = close) { Icon(Icons.Default.Close, "关闭网页") }
            }
            HorizontalDivider()
            key(link, reload) {
                var failed by remember { mutableStateOf(false) }
                var paper by remember { mutableStateOf<ChatWebLink.Paper?>(null) }
                val result = paper
                when {
                    failed -> Text("暂时无法预览，请重试或打开原文。", Modifier.padding(16.dp))
                    link.doi == null -> AndroidView(modifier = Modifier.fillMaxSize(), factory = {
                        WebView(it).apply {
                            settings.allowFileAccess = false
                            settings.allowContentAccess = false
                            webViewClient = object : WebViewClient() {
                                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                                    ChatWebLink.parse(request.url.toString()) == null
                                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                                    if (request.isForMainFrame) failed = true
                                }
                            }
                            loadUrl(link.url)
                        }
                    }, onRelease = { it.destroy() })
                    result == null -> {
                        Text("正在加载论文信息…", Modifier.padding(16.dp))
                        LaunchedEffect(link) {
                            try { paper = link.paper() }
                            catch (e: CancellationException) { throw e }
                            catch (_: Exception) { failed = true }
                        }
                    }
                    else -> SelectionContainer {
                        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text("论文 · " + result.publication, style = MaterialTheme.typography.labelMedium)
                            Text(result.title, style = MaterialTheme.typography.titleLarge)
                            Text(result.authors)
                            Text("DOI " + link.doi)
                            HorizontalDivider()
                            if (result.summary != null) Text("摘要", style = MaterialTheme.typography.titleSmall)
                            Text(result.summary ?: "未提供公开摘要，可打开原文查看。")
                            Text("来源 · Crossref", style = MaterialTheme.typography.labelMedium)
                        }
                    }
                }
            }
        }
    }
}
