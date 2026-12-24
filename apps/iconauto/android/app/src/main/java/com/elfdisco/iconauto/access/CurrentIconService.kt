package com.elfdisco.iconauto.access

import android.accessibilityservice.AccessibilityService
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import com.elfdisco.iconauto.core.CrashLog
import com.elfdisco.iconauto.core.CurrentIcon

/**
 * When Nova shows its Edit shortcut box (for an app or a folder), this takes the icon shown in it,
 * so IconAuto can offer the icon in use now. It only receives events from Nova (see
 * res/xml/current_icon_service.xml), keeps just the icon (the rest of the screen is thrown away
 * at once), and sends nothing anywhere.
 */
class CurrentIconService : AccessibilityService() {
    private val main = Handler(Looper.getMainLooper())
    private var lastKey = ""
    private var lastAt = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (Build.VERSION.SDK_INT < 30) return
        // the Edit shortcut box is its own window, so look through all of Nova's windows
        val roots = windows.mapNotNull { it.root }.filter { it.packageName == NOVA }.ifEmpty { listOfNotNull(rootInActiveWindow) }
        var icon: AccessibilityNodeInfo? = null; var label: String? = null
        for (root in roots) {
            val i = find(root) { it.contentDescription?.toString() == "Icon" } ?: continue
            icon = i; label = find(root) { it.isEditable }?.text?.toString(); break
        }
        if (icon == null || label == null) return
        val r = Rect().also { icon.getBoundsInScreen(it) }
        // the box animates in and out; only take it once the icon area is square (it has settled)
        if (r.width() < 48 || r.height() < 48 || kotlin.math.abs(r.width() - r.height()) > maxOf(r.width(), r.height()) / 10) return
        val key = "$label@$r"
        val now = System.currentTimeMillis()
        if (key == lastKey && now - lastAt < 4000) return
        lastKey = key; lastAt = now
        // wait for the box to finish appearing before taking the picture
        main.postDelayed({ capture(r, label) }, 450)
    }

    private fun capture(r: Rect, label: String, retry: Boolean = true) {
        if (Build.VERSION.SDK_INT < 30) return
        takeScreenshot(Display.DEFAULT_DISPLAY, mainExecutor, object : TakeScreenshotCallback {
            override fun onSuccess(shot: ScreenshotResult) {
                runCatching {
                    val hw = Bitmap.wrapHardwareBuffer(shot.hardwareBuffer, shot.colorSpace) ?: return
                    val screen = hw.copy(Bitmap.Config.ARGB_8888, false)
                    shot.hardwareBuffer.close(); hw.recycle()
                    val box = Rect(r).apply { intersect(0, 0, screen.width, screen.height) }
                    val tile = Bitmap.createBitmap(screen, box.left, box.top, box.width(), box.height())
                    screen.recycle()
                    CurrentIcon.save(this@CurrentIconService, CurrentIcon.liftOffTile(tile), label)
                    Log.i("IconAuto", "caught the icon in use for \"$label\" (${box.width()}×${box.height()})")
                }.onFailure { CrashLog.write(this@CurrentIconService, it) }
            }
            override fun onFailure(errorCode: Int) {
                // Android allows one picture a second; try once more just after that
                if (retry && errorCode == ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT) main.postDelayed({ capture(r, label, retry = false) }, 1100)
                else Log.w("IconAuto", "couldn't take the icon: $errorCode")
            }
        })
    }

    private fun find(n: AccessibilityNodeInfo, test: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
        if (test(n)) return n
        for (i in 0 until n.childCount) { n.getChild(i)?.let { c -> find(c, test)?.let { return it } } }
        return null
    }

    override fun onInterrupt() {}

    private companion object { const val NOVA = "com.teslacoilsw.launcher" }
}
