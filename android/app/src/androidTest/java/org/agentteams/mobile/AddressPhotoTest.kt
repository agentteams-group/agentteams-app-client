package org.agentteams.mobile

import android.graphics.Bitmap
import android.graphics.Color
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import org.agentteams.mobile.core.LoginEntry
import org.agentteams.mobile.core.loginEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AddressPhotoTest {
    @Test fun readsPinnedAddressFromImage() {
        val pin = "AB".repeat(32)
        val address = "https://192.168.1.2:19443"
        val qr = QRCodeWriter().encode("$address#at-ca-sha256=$pin", BarcodeFormat.QR_CODE, 300, 300)
        val image = Bitmap.createBitmap(600, 900, Bitmap.Config.ARGB_8888)
        image.eraseColor(Color.WHITE)
        assertNull(addressQRCode(image))
        for (y in 0 until qr.height) for (x in 0 until qr.width) {
            if (qr[x, y]) image.setPixel(x + 200, y + 250, Color.BLACK)
        }
        assertEquals(LoginEntry(address, pin), addressQRCode(image)?.let(::loginEntry))
    }
}
