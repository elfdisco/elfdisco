package com.elfdisco.iconauto.core

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorSpace
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File
import java.nio.ByteBuffer

/** A loaded icon. A Display P3 source stays P3 (as Icon Composer exports are); anything else is sRGB. */
class Source(val bitmap: Bitmap, val name: String) {
    /** The artwork's own bounds (x, y, w, h); see [Pipeline.artBox]. */
    val box: IntArray = IntArray(bitmap.width * bitmap.height).let { px ->
        bitmap.getPixels(px, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        Pipeline.artBox(px, bitmap.width, bitmap.height)
    }
    val colorSpace: ColorSpace = if (bitmap.colorSpace?.name == ColorSpace.get(ColorSpace.Named.DISPLAY_P3).name)
        ColorSpace.get(ColorSpace.Named.DISPLAY_P3) else ColorSpace.get(ColorSpace.Named.SRGB)
    val isP3 get() = colorSpace == ColorSpace.get(ColorSpace.Named.DISPLAY_P3)
}

object IconRenderer {
    /** Apple's icon outline, from the app's assets (shared with the web tool and the Mac app). */
    @Volatile private var mask: ByteArray? = null
    fun shape(context: Context): ByteArray = mask ?: context.assets.open("apple-shape.png").use { BitmapFactory.decodeStream(it) }!!.let { b ->
        val p = IntArray(1024 * 1024); b.getPixels(p, 0, 1024, 0, 0, 1024, 1024)
        ByteArray(p.size) { ((p[it] shr 16) and 0xFF).toByte() }
    }.also { mask = it }

    fun render(src: Source, side: Int, recipe: Recipe, shape: ByteArray): Bitmap {
        val out = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888, true, src.colorSpace)
        fun draw(zoom: Float): ByteArray {
            val (dx, dy, dw, dh) = Pipeline.place(src.bitmap.width, src.bitmap.height, src.box, side, recipe.size, zoom).toList()
            out.eraseColor(0)
            Canvas(out).drawBitmap(src.bitmap, null, Rect(dx, dy, dx + dw, dy + dh), Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
            // raw premultiplied RGBA in the bitmap's own colour space (getPixels would convert to sRGB)
            return ByteBuffer.allocate(side * side * 4).also { out.copyPixelsToBuffer(it) }.array()
        }
        var px = draw(1f)
        if (recipe.zoom > 1.0005f) px = draw(recipe.zoom).also { Pipeline.clipToOutline(px, it) }
        if (recipe.apple) Pipeline.applyShape(px, side, recipe.size, shape)
        Pipeline.apply(px, side, recipe)
        out.copyPixelsFromBuffer(ByteBuffer.wrap(px))
        return out
    }

    fun load(context: Context, uri: Uri): Source {
        val cr = context.contentResolver
        val opts = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
        val bmp = cr.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, opts) }
            ?: throw IllegalArgumentException("That file isn't an image IconAuto can read.")
        val src = Source(bmp, displayName(cr, uri))
        // decode once more into the working colour space if the file used something else (Adobe RGB, grey…)
        if (bmp.colorSpace != src.colorSpace) {
            val again = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888; inPreferredColorSpace = src.colorSpace }
            cr.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, again) }?.let { return Source(it, src.name) }
        }
        return src
    }

    private fun displayName(cr: ContentResolver, uri: Uri): String {
        val raw = runCatching {
            cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment ?: "icon"
        // the photo picker hides file names and gives a number instead; a number makes a poor file name
        val base = raw.substringAfterLast('/').substringBeforeLast('.')
        return if (base.isBlank() || base.all { it.isDigit() }) "icon" else base
    }

    /** Saves to Pictures/IconAuto, where launchers' "choose from gallery" will find it. */
    fun saveToPictures(context: Context, bmp: Bitmap, fileName: String): Uri {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/IconAuto")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val cr = context.contentResolver
        val uri = cr.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("Couldn't save the picture.")
        cr.openOutputStream(uri).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it!!) }
        if (Build.VERSION.SDK_INT >= 29) cr.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        return uri
    }

    /** A private copy to share or hand back to a launcher, exposed through the FileProvider. */
    fun cacheFile(context: Context, bmp: Bitmap, fileName: String): File {
        val dir = File(context.cacheDir, "out").apply { mkdirs() }
        dir.listFiles()?.forEach { if (it.lastModified() < System.currentTimeMillis() - 86_400_000) it.delete() }
        return File(dir, fileName).also { f -> f.outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) } }
    }
}
