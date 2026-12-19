package org.agentteams.mobile

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.google.zxing.BarcodeFormat
import com.journeyapps.barcodescanner.DecoratedBarcodeView
import com.journeyapps.barcodescanner.DefaultDecoderFactory
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun AddressScanner(onDismiss: () -> Unit, onResult: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var camera by remember { mutableStateOf(context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var choosing by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    val permission = rememberLauncherForActivityResult(RequestPermission()) { camera = it }
    LaunchedEffect(Unit) { if (!camera) permission.launch(Manifest.permission.CAMERA) }
    val photos = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        if (uri == null) {
            choosing = false
        } else scope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { readAddressPhoto(context.contentResolver, uri) } }
            choosing = false
            result.onSuccess { raw ->
                if (raw == null) message = "请选择只包含一个清晰地址二维码的照片。"
                else onResult(raw)
            }.onFailure { message = "无法读取照片，请重新选择。" }
        }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("扫描局域网地址", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    TextButton(onClick = onDismiss) { Text("取消") }
                }
                Box(Modifier.weight(1f).fillMaxWidth().background(Color.Black), contentAlignment = Alignment.Center) {
                    when {
                        choosing -> CircularProgressIndicator()
                        !camera -> Text("相机不可用，请从相册选择二维码。", color = Color.White)
                        else -> {
                            val scanner = remember(context) {
                                DecoratedBarcodeView(context).apply {
                                    barcodeView.decoderFactory = DefaultDecoderFactory(listOf(BarcodeFormat.QR_CODE))
                                    setStatusText("扫描 Dashboard 中的局域网地址")
                                }
                            }
                            AndroidView(factory = { scanner }, modifier = Modifier.fillMaxSize())
                            LifecycleResumeEffect(scanner) {
                                scanner.decodeSingle { if (!choosing) onResult(it.text) }
                                scanner.resume()
                                onPauseOrDispose { scanner.pause() }
                            }
                        }
                    }
                }
                message?.let { Text(it, Modifier.padding(top = 12.dp)) }
                TextButton(enabled = !choosing, modifier = Modifier.fillMaxWidth().padding(8.dp), onClick = {
                    choosing = true
                    message = null
                    photos.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly))
                }) { Text("从相册选择") }
            }
        }
    }
}
