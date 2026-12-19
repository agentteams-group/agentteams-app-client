package org.agentteams.mobile

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.google.zxing.BinaryBitmap
import com.google.zxing.NotFoundException
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader

internal fun readAddressPhoto(resolver: ContentResolver, uri: Uri): String? {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    options.inJustDecodeBounds = false
    options.inSampleSize = 1
    while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 2560) {
        options.inSampleSize *= 2
    }
    val bitmap = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        ?: return null
    return try { addressQRCode(bitmap) } finally { bitmap.recycle() }
}

internal fun addressQRCode(image: Bitmap): String? {
    val pixels = IntArray(image.width * image.height)
    image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
    val source = RGBLuminanceSource(image.width, image.height, pixels)
    return try {
        QRCodeMultiReader().decodeMultiple(BinaryBitmap(HybridBinarizer(source))).singleOrNull()?.text
    } catch (_: NotFoundException) {
        null
    }
}
