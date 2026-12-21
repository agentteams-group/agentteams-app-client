package org.agentteams.mobile

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import org.agentteams.mobile.core.*

@Composable internal fun AssistantPortrait(api: ApiClient, session: AccountSession?, name: String?,
                                          mode: AssistantMotion, fallback: @Composable () -> Unit) {
    if (mode == AssistantMotion.STILL || session == null || name == null) {
        fallback()
        return
    }
    key(session, name) {
        val atlas by produceState<ImageBitmap?>(null) {
            while (isActive) {
                try {
                    val bytes = api.assistantPoses(session, name)
                    if (bytes != null) value = withContext(Dispatchers.Default) {
                        val info = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, info)
                        if (info.outWidth == 384 && info.outHeight == 480)
                            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() else null
                    }
                } catch (error: Exception) {
                    if (error is CancellationException) throw error
                    if (error is ApiException && error.status == 401) value = null
                }
                delay(60_000)
            }
        }
        val image = atlas
        if (image == null) fallback()
        else key(mode) {
            var frame by remember { mutableIntStateOf(mode.step(0).first) }
            LaunchedEffect(Unit) {
                var tick = 0
                while (isActive) {
                    val step = mode.step(tick++)
                    frame = step.first
                    delay(step.second)
                }
            }
            Canvas(Modifier.size(32.dp).clip(RoundedCornerShape(8.dp))) {
                drawImage(image, IntOffset(frame % 4 * 96, frame / 4 * 96), IntSize(96, 96),
                    dstSize = IntSize(size.width.toInt(), size.height.toInt()))
            }
        }
    }
}
