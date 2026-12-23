// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.graphics.Bitmap
import android.graphics.Color

/** Un QR code net à dessiner : l'adresse de Music Assistant sur la télé ([MaQrActivity]). */
object QrCode {
    /** La zone de silence blanche autour du code, en modules (la norme du QR). */
    const val SILENCE = 4

    /** Le code à un pixel par module (zone de silence comprise), noir sur blanc ; null si [contenu] ne s'encode pas. */
    fun matrice(contenu: String): Bitmap? = try {
        val m = com.google.zxing.qrcode.QRCodeWriter().encode(contenu, com.google.zxing.BarcodeFormat.QR_CODE, 0, 0,
            mapOf(com.google.zxing.EncodeHintType.MARGIN to SILENCE))
        val l = m.width; val h = m.height
        val pts = IntArray(l * h)
        for (y in 0 until h) for (x in 0 until l) pts[y * l + x] = if (m[x, y]) Color.BLACK else Color.WHITE
        Bitmap.createBitmap(pts, l, h, Bitmap.Config.RGB_565)
    } catch (_: Exception) { null }
}
