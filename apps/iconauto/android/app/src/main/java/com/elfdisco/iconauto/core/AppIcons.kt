package com.elfdisco.iconauto.core

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.LauncherApps
import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Process
import android.util.DisplayMetrics
import android.util.Xml
import androidx.core.graphics.drawable.toBitmap
import org.xmlpull.v1.XmlPullParser

/**
 * Icons to start from: the apps on this phone, and what each installed icon pack draws for them.
 * A launcher's "choose image" doesn't say which app is being changed, so you pick the app here.
 */
object AppIcons {
    class App(val label: String, val component: ComponentName, val icon: () -> Drawable)
    class Variant(val label: String, val drawable: Drawable)
    class Pack(val packageName: String, val label: String)

    /** Every app with a launcher icon, A to Z. */
    fun apps(context: Context): List<App> {
        val la = context.getSystemService(LauncherApps::class.java)
        return la.getActivityList(null, Process.myUserHandle())
            .map { info -> App(info.label.toString(), info.componentName) { info.getIcon(DisplayMetrics.DENSITY_XXXHIGH) } }
            .sortedBy { it.label.lowercase() }
    }

    /** The ways launchers find icon packs (Nova, ADW, Apex, Go and the templates built for them). */
    private val packIntents = listOf(
        Intent("com.novalauncher.THEME"),
        Intent("org.adw.launcher.THEMES"),
        Intent("org.adw.launcher.icons.ACTION_PICK_ICON"),
        Intent("com.gau.go.launcherex.theme"),
        Intent(Intent.ACTION_MAIN).addCategory("com.anddoes.launcher.THEME"),
    )

    fun packs(context: Context): List<Pack> {
        val pm = context.packageManager
        return packIntents.flatMap { pm.queryIntentActivities(it, 0) }
            .distinctBy { it.activityInfo.packageName }
            .filter { it.activityInfo.packageName != context.packageName }
            .map { Pack(it.activityInfo.packageName, it.activityInfo.applicationInfo.loadLabel(pm).toString()) }
            .sortedBy { it.label.lowercase() }
    }

    /** The app's own icon, then each installed pack's version of it. */
    fun variants(context: Context, app: App): List<Variant> {
        val own = Variant("As installed", app.icon())
        return listOf(own) + packs(context).mapNotNull { p ->
            runCatching { packIcon(context, p, app.component)?.let { Variant(p.label, it) } }.getOrNull()
        }
    }

    private val filters = HashMap<String, Map<String, String>>()
    private val lists = HashMap<String, List<String>>()

    /** One icon in a pack, by its drawable name ("google_chrome" reads as "google chrome"). */
    class PackIcon(val pack: Pack, val name: String) { val label = name.replace('_', ' ').trim() }

    /** Every icon in a pack: its drawable.xml (the list a launcher shows), or failing that its appfilter. */
    fun packIcons(context: Context, pack: Pack): List<PackIcon> {
        val names = synchronized(lists) {
            lists.getOrPut(pack.packageName) {
                runCatching {
                    val res = context.packageManager.getResourcesForApplication(pack.packageName)
                    xmlNames(context, pack.packageName, res, "drawable", "drawable")
                        .ifEmpty { appFilter(context, pack.packageName, res).values.toList() }
                        .distinct()
                }.getOrDefault(emptyList())
            }
        }
        return names.map { PackIcon(pack, it) }
    }

    /** Pack icons whose name has every word typed, across all packs. */
    fun search(context: Context, packs: List<Pack>, query: String, limit: Int = 300): List<PackIcon> {
        val words = query.lowercase().split(Regex("\\s+")).filter { it.isNotBlank() }
        if (words.isEmpty()) return emptyList()
        return packs.asSequence().flatMap { packIcons(context, it).asSequence() }
            .filter { i -> val l = i.label.lowercase(); words.all { it in l } }
            .take(limit).toList()
    }

    fun load(context: Context, icon: PackIcon): Drawable? = runCatching {
        val res = context.packageManager.getResourcesForApplication(icon.pack.packageName)
        drawableNamed(res, icon.pack.packageName, icon.name)
    }.getOrNull()

    private fun xmlNames(context: Context, pkg: String, res: Resources, file: String, attr: String): List<String> {
        val parser: XmlPullParser = res.getIdentifier(file, "xml", pkg).takeIf { it != 0 }?.let { res.getXml(it) }
            ?: runCatching { Xml.newPullParser().apply { setInput(context.createPackageContext(pkg, 0).assets.open("$file.xml"), null) } }.getOrNull()
            ?: return emptyList()
        val out = ArrayList<String>()
        while (parser.next() != XmlPullParser.END_DOCUMENT) {
            if (parser.eventType == XmlPullParser.START_TAG && parser.name == "item") parser.getAttributeValue(null, attr)?.let { out += it }
        }
        return out
    }

    /** What this pack draws for this app, from its appfilter (component → drawable name). */
    private fun packIcon(context: Context, pack: Pack, cn: ComponentName): Drawable? {
        val res = context.packageManager.getResourcesForApplication(pack.packageName)
        val map = synchronized(filters) { filters.getOrPut(pack.packageName) { appFilter(context, pack.packageName, res) } }
        val name = map["${cn.packageName}/${cn.className}"]
            ?: map.entries.firstOrNull { it.key.startsWith(cn.packageName + "/") }?.value
            ?: return null
        return drawableNamed(res, pack.packageName, name)
    }

    private fun drawableNamed(res: Resources, pkg: String, name: String): Drawable? {
        val id = res.getIdentifier(name, "drawable", pkg).takeIf { it != 0 }
            ?: res.getIdentifier(name, "mipmap", pkg).takeIf { it != 0 } ?: return null
        // A pack picture at its own pixel size. Asking for it at the phone's density would blow a
        // 1024 px icon kept in a low-density folder up to 4096 px (64 MB), enough to crash the app.
        BitmapFactory.decodeResource(res, id, BitmapFactory.Options().apply { inScaled = false })?.let { return BitmapDrawable(res, capped(it)) }
        return res.getDrawableForDensity(id, DisplayMetrics.DENSITY_XXXHIGH, null)   // vector or adaptive drawing
    }

    /** No source bigger than 1024 px: nothing is made bigger than that, and big pictures use a lot of memory. */
    private fun capped(b: Bitmap): Bitmap {
        val m = maxOf(b.width, b.height)
        return if (m <= 1024) b else Bitmap.createScaledBitmap(b, b.width * 1024 / m, b.height * 1024 / m, true).also { b.recycle() }
    }

    private fun appFilter(context: Context, pkg: String, res: Resources): Map<String, String> {
        val parser: XmlPullParser = res.getIdentifier("appfilter", "xml", pkg).takeIf { it != 0 }?.let { res.getXml(it) }
            ?: runCatching {
                Xml.newPullParser().apply { setInput(context.createPackageContext(pkg, 0).assets.open("appfilter.xml"), null) }
            }.getOrNull() ?: return emptyMap()
        val out = HashMap<String, String>()
        while (parser.next() != XmlPullParser.END_DOCUMENT) {
            if (parser.eventType != XmlPullParser.START_TAG || parser.name != "item") continue
            val comp = parser.getAttributeValue(null, "component") ?: continue
            val drawable = parser.getAttributeValue(null, "drawable") ?: continue
            val key = comp.removePrefix("ComponentInfo{").removeSuffix("}")
            out.putIfAbsent(key, drawable)
        }
        return out
    }

    /**
     * A picture to edit. An app's own (adaptive) icon is drawn at 1024 px as a full square, without
     * the phone's mask, so the Apple shape can be cut from it cleanly. A pack's bitmap is used at its
     * own size (so a small one is flagged as soft).
     */
    fun bitmap(d: Drawable): Bitmap {
        if (d is BitmapDrawable && d.bitmap != null) return capped(d.bitmap.copy(Bitmap.Config.ARGB_8888, false))
        val side = 1024
        return Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888).also { b ->
            val c = Canvas(b)
            if (d is AdaptiveIconDrawable) {
                // the layers are 108 dp; the icon you see is the middle 72 dp, so draw them half as big again, centred
                val pad = side / 4
                for (layer in listOfNotNull(d.background, d.foreground)) { layer.setBounds(-pad, -pad, side + pad, side + pad); layer.draw(c) }
            } else { d.setBounds(0, 0, side, side); d.draw(c) }
        }
    }

    /** A small picture for the chooser, the way it will start out: an adaptive icon as a full square. */
    fun thumbnail(d: Drawable, side: Int = 192): Bitmap = if (d is AdaptiveIconDrawable)
        Bitmap.createScaledBitmap(bitmap(d), side, side, true) else d.toBitmap(side, side)
}
