package com.elfdisco.iconauto.core

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File

/**
 * Every icon you've made, newest first: the finished icon, the picture it started from and the
 * settings. A launcher doesn't hand over the icon an app is using now, so this is how an icon you
 * made earlier (for an app or a folder) comes back: reopened from its original picture and
 * settings, so editing it again doesn't add a second edge light on top of the first.
 */
object History {
    class Entry(val dir: File, val name: String, val mode: Mode, val recipe: Recipe) {
        val result get() = File(dir, "result.png")
        fun source(): Bitmap? = BitmapFactory.decodeFile(File(dir, "source.png").path)
    }

    private const val KEEP = 40
    private fun root(context: Context) = File(context.filesDir, "history").apply { mkdirs() }

    fun add(context: Context, source: Source, mode: Mode, recipe: Recipe, result: Bitmap) {
        val dir = File(root(context), System.currentTimeMillis().toString()).apply { mkdirs() }
        File(dir, "source.png").outputStream().use { source.bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(dir, "result.png").outputStream().use { Bitmap.createScaledBitmap(result, 256, 256, true).compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(dir, "info.txt").writeText(listOf(source.name, mode.name, recipe.values().joinToString(",")).joinToString("\n"))
        list(context).drop(KEEP).forEach { it.dir.deleteRecursively() }
    }

    fun list(context: Context): List<Entry> = (root(context).listFiles() ?: emptyArray())
        .sortedByDescending { it.name }
        .mapNotNull { dir ->
            runCatching {
                val (name, mode, values) = File(dir, "info.txt").readLines()
                Entry(dir, name, Mode.valueOf(mode), Recipe.of(values.split(",").map { it.toFloat() }))
            }.getOrNull()
        }
}
