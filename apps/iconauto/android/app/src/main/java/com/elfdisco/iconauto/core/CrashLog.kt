package com.elfdisco.iconauto.core

import android.content.Context
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Keeps the last few errors in the app's own folder on the phone (Android/data/<app>/files/crashes.txt),
 * so a crash on the phone can be read over USB and fixed. Nothing leaves the phone.
 */
object CrashLog {
    fun file(context: Context) = File(context.getExternalFilesDir(null) ?: context.filesDir, "crashes.txt")

    fun write(context: Context, t: Throwable) = runCatching {
        val f = file(context)
        val old = if (f.exists()) f.readText().takeLast(60_000) else ""
        val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.UK).format(Date())
        f.writeText(old + "\n== $stamp ==\n" + t.stackTraceToString())
    }

    /** Record any crash, then let Android handle it as usual. */
    fun install(context: Context) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, e -> write(context, e); previous?.uncaughtException(thread, e) }
    }
}
