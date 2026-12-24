package com.elfdisco.iconauto.core

import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.provider.Settings
import java.io.File

/**
 * The icon an app or folder uses now, caught from Nova's Edit shortcut box by
 * [com.elfdisco.iconauto.access.CurrentIconService] just before Nova opens IconAuto. Only the
 * latest one is kept, on this phone.
 */
object CurrentIcon {
    class Caught(val bitmap: Bitmap, val label: String)

    private fun dir(context: Context) = File(context.filesDir, "current").apply { mkdirs() }

    fun save(context: Context, bitmap: Bitmap, label: String) {
        val d = dir(context)
        File(d, "icon.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(d, "label.txt").writeText(label)
    }

    /** The last one caught, if it was in the last few minutes (so it belongs to what you're editing now). */
    fun latest(context: Context, maxAgeMs: Long = 5 * 60_000): Caught? {
        val f = File(dir(context), "icon.png")
        if (!f.exists() || System.currentTimeMillis() - f.lastModified() > maxAgeMs) return null
        val bmp = BitmapFactory.decodeFile(f.path) ?: return null
        return Caught(bmp, runCatching { File(dir(context), "label.txt").readText() }.getOrDefault(""))
    }

    fun serviceOn(context: Context): Boolean {
        val me = ComponentName(context, "com.elfdisco.iconauto.access.CurrentIconService").flattenToString()
        val on = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return on.split(':').any { it.equals(me, ignoreCase = true) || ComponentName.unflattenFromString(it)?.flattenToString() == me }
    }

    /**
     * Lift the icon off Nova's grey tile: everything joined to the edge of the picture that is the
     * tile's (or the dialog's) colour becomes see-through, and the soft pixels along the icon's edge
     * get the tile's grey taken back out of them.
     */
    fun liftOffTile(src: Bitmap): Bitmap {
        val w = src.width; val h = src.height
        val p = IntArray(w * h); src.getPixels(p, 0, w, 0, 0, w, h)
        val tile = p[(h / 2) * w + 4]; val outside = p[0]
        fun dist(a: Int, b: Int) = maxOf(kotlin.math.abs((a shr 16 and 255) - (b shr 16 and 255)),
            kotlin.math.abs((a shr 8 and 255) - (b shr 8 and 255)), kotlin.math.abs((a and 255) - (b and 255)))
        val bg = BooleanArray(w * h)
        val stack = ArrayDeque<Int>()
        for (x in 0 until w) { stack += x; stack += (h - 1) * w + x }
        for (y in 0 until h) { stack += y * w; stack += y * w + w - 1 }
        while (stack.isNotEmpty()) {
            val i = stack.removeLast()
            if (bg[i] || minOf(dist(p[i], tile), dist(p[i], outside)) > 10) continue
            bg[i] = true
            val x = i % w; val y = i / w
            if (x > 0) stack += i - 1; if (x < w - 1) stack += i + 1; if (y > 0) stack += i - w; if (y < h - 1) stack += i + w
        }
        val out = IntArray(w * h)
        for (i in 0 until w * h) {
            if (bg[i]) continue
            val x = i % w; val y = i / w
            val nearBg = (x > 0 && bg[i - 1]) || (x < w - 1 && bg[i + 1]) || (y > 0 && bg[i - w]) || (y < h - 1 && bg[i + w])
            if (!nearBg) { out[i] = p[i] or (0xFF shl 24); continue }
            val a = (dist(p[i], tile) / 48f).coerceIn(0.15f, 1f)   // an edge pixel: part icon, part grey
            fun ch(s: Int) = (((p[i] shr s and 255) - (tile shr s and 255) * (1 - a)) / a).toInt().coerceIn(0, 255)
            out[i] = ((a * 255).toInt() shl 24) or (ch(16) shl 16) or (ch(8) shl 8) or ch(0)
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }
}
