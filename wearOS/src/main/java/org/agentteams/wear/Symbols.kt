package org.agentteams.wear

import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.*
import androidx.compose.ui.unit.dp

private fun glyph(name: String, draw: PathBuilder.() -> Unit) =
    ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f).apply {
        path(stroke = SolidColor(Color.White), strokeLineWidth = 1.6f,
            strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round, pathBuilder = draw)
    }.build()

val Wave = glyph("Wave") {
    listOf(3, 7, 10, 5, 8, 3).forEachIndexed { i, length ->
        moveTo(2f + 4 * i, 12f - length)
        lineTo(2f + 4 * i, 12f + length)
    }
}
val Bolt = glyph("Bolt") {
    moveTo(14f, 2f); lineTo(5f, 14f); lineTo(11f, 14f); lineTo(10f, 22f)
    lineTo(19f, 10f); lineTo(13f, 10f); close()
}
val Stop = glyph("Stop") {
    moveTo(5f, 5f); lineTo(19f, 5f); lineTo(19f, 19f); lineTo(5f, 19f); close()
}
val Ring = glyph("Ring") {
    moveTo(12f, 3f)
    arcTo(9f, 9f, 0f, true, false, 12f, 21f)
    arcTo(9f, 9f, 0f, true, false, 12f, 3f)
}
val Mic = glyph("Mic") {
    moveTo(9f, 5f); arcTo(3f, 3f, 0f, true, true, 15f, 5f)
    lineTo(15f, 11f); arcTo(3f, 3f, 0f, true, true, 9f, 11f); close()
    moveTo(5f, 10f); arcTo(7f, 7f, 0f, true, false, 19f, 10f)
    moveTo(12f, 17f); lineTo(12f, 22f)
    moveTo(9f, 22f); lineTo(15f, 22f)
}
