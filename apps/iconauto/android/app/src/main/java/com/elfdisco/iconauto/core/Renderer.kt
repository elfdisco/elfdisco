package com.elfdisco.iconauto.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * The IconAuto recipe. Every value is a fraction of the output side. Must match `PRESET` in
 * `icon-auto/index.html` and `icon-auto/design/README.md`; the web tool is the reference.
 */
data class Recipe(
    val size: Float,    // the artwork's own bounds as a fraction of the canvas
    val zoom: Float,    // the picture enlarged inside the icon's outline (1 = as it is)
    val bright: Float, val even: Float,
    val thick: Float, val soft: Float, val shop: Float, val shbl: Float, val shoff: Float,
    val angle: Float = 0f,  // where the light comes from, degrees: 0 top, −45 top-left, 90 right
    val focus: Float = 1f,  // how tightly the light gathers where it lands (1 wide … 4 a tight glint)
    val far: Float = 0f,    // a second highlight on the opposite edge (1 = as bright as the near one)
    val apple: Boolean = true, // cut to Apple's icon outline (iOS and macOS share it); false = keep the picture's own
) {
    /** For saving. New values go on the end, so settings saved by an older version still load. */
    fun values() = listOf(size, zoom, bright, even, thick, soft, shop, shbl, shoff, angle, focus, far, if (apple) 1f else 0f)
    companion object {
        /** Launchers draw other apps' icons edge to edge, so the art is as big as the shadow allows. */
        val WEB = Recipe(0.95f, 1f, 0.30f, 0.70f, 0.006f, 0.004f, 0.30f, 0.016f, 0.005f)
        /** Apple's macOS grid: 824 × 824 body on 1024, shadow black 30%, σ 10 px, 10 px down. */
        val MAC = Recipe(824f / 1024, 1f, 0.26f, 0.75f, 0.006f, 0.004f, 0.30f, 20f / 1024, 10f / 1024)
        fun of(v: List<Float>) = Recipe(v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8],
            v.getOrElse(9) { 0f }, v.getOrElse(10) { 1f }, v.getOrElse(11) { 0f }, v.getOrElse(12) { 1f } > 0.5f)
    }
}

enum class Mode(val title: String, val preset: Recipe) { WEB("Android / Web", Recipe.WEB), MAC("macOS", Recipe.MAC) }

/**
 * Steps 2–8 of the pipeline, on an S×S buffer of premultiplied RGBA bytes that already holds the
 * fitted artwork (step 1 is platform drawing; see [IconRenderer]). Same maths as the Mac app:
 *   edge light: P' = P·(1 − a) + a·α      shadow: α' = α + s·(1 − α), P' = P
 * Kept free of Android classes so it can be tested on the computer against the web tool.
 */
object Pipeline {
    fun apply(px: ByteArray, S: Int, r: Recipe) {
        val n = S * S
        val a = FloatArray(n) { (px[it * 4 + 3].toInt() and 0xFF).toFloat() }

        val er = erode(a, S, S, (r.thick * S).roundToInt())
        var band = FloatArray(n) { max(0f, a[it] - er[it]) }
        band = boxBlur(band, S, S, (r.soft * S).roundToInt())

        // edge light: each edge pixel is lit by how much its outward direction (the slope of the
        // softly blurred shape) faces the light
        val floorV = r.bright * r.even
        val half = (S - 1) / 2f
        val th = r.angle * PI / 180
        val lx = sin(th).toFloat(); val ly = (-cos(th)).toFloat()
        val g = gaussBlur(a, S, S, max(1.5f, r.thick * S))
        for (y in 0 until S) for (x in 0 until S) {
            val i = y * S + x
            if (band[i] <= 0f) continue
            var gx = (if (x > 0) g[i - 1] else g[i]) - (if (x < S - 1) g[i + 1] else g[i])
            var gy = (if (y > 0) g[i - S] else g[i]) - (if (y < S - 1) g[i + S] else g[i])
            var m = sqrt(gx * gx + gy * gy)
            if (m < 1e-3f) { gx = x - half; gy = y - half; m = max(1f, sqrt(gx * gx + gy * gy)) }
            // kept within −1…1: rounding can push it a hair past, and a negative number to a
            // fractional power is not a number, which broke every drawing with Focus above 1
            val d = ((gx * lx + gy * ly) / m).coerceIn(-1f, 1f)
            // the opposite highlight is a tighter glint, as on Apple's icons
            val f = max(((1 + d) / 2).pow(r.focus), r.far * ((1 - d) / 2).pow(3 * r.focus))
            val al = band[i] / 255f * (floorV + (r.bright - floorV) * f)
            if (al <= 0f) continue
            val k = i * 4
            val alpha = (px[k + 3].toInt() and 0xFF).toFloat()
            for (c in 0..2) px[k + c] = clamp((px[k + c].toInt() and 0xFF) * (1 - al) + al * alpha)
        }

        if (r.shop > 0f) {
            val sh = gaussBlur(a, S, S, r.shbl * S / 2f)
            val drop = (r.shoff * S).roundToInt()
            for (y in drop until S) for (x in 0 until S) {
                val sa = sh[(y - drop) * S + x] / 255f * r.shop
                if (sa <= 0f) continue
                val k = (y * S + x) * 4
                val la = (px[k + 3].toInt() and 0xFF) / 255f
                px[k + 3] = clamp((la + sa * (1 - la)) * 255f)
            }
        }
    }

    private fun clamp(v: Float): Byte = min(255, max(0, v.roundToInt())).toByte()

    fun erode(a: FloatArray, w: Int, h: Int, r: Int): FloatArray {
        if (r <= 0) return a.copyOf()
        val tmp = FloatArray(w * h); val out = FloatArray(w * h)
        for (y in 0 until h) { val row = y * w
            for (x in 0 until w) { var m = 255f
                for (k in max(0, x - r)..min(w - 1, x + r)) if (a[row + k] < m) m = a[row + k]
                tmp[row + x] = m } }
        for (x in 0 until w) for (y in 0 until h) { var m = 255f
            for (k in max(0, y - r)..min(h - 1, y + r)) if (tmp[k * w + x] < m) m = tmp[k * w + x]
            out[y * w + x] = m }
        return out
    }

    fun boxBlur(a: FloatArray, w: Int, h: Int, r: Int): FloatArray {
        if (r <= 0) return a.copyOf()
        fun pass(src: FloatArray): FloatArray {
            val tmp = FloatArray(w * h); val out = FloatArray(w * h)
            for (y in 0 until h) { val row = y * w
                for (x in 0 until w) { val x0 = max(0, x - r); val x1 = min(w - 1, x + r); var sum = 0f
                    for (k in x0..x1) sum += src[row + k]
                    tmp[row + x] = sum / (x1 - x0 + 1) } }
            for (x in 0 until w) for (y in 0 until h) { val y0 = max(0, y - r); val y1 = min(h - 1, y + r); var sum = 0f
                for (k in y0..y1) sum += tmp[k * w + x]
                out[y * w + x] = sum / (y1 - y0 + 1) }
            return out
        }
        return pass(pass(a))
    }

    /** Box sizes for a gaussian of this sigma made from three box blurs (as `gaussBoxes` on the web). */
    fun gaussBoxes(sigma: Float): IntArray {
        val n = 3f
        val wIdeal = sqrt(12 * sigma * sigma / n + 1)
        var wl = floor(wIdeal).toInt(); if (wl % 2 == 0) wl--
        val wu = wl + 2
        val m = ((12 * sigma * sigma - n * wl * wl - 4 * n * wl - 3 * n) / (-4 * wl - 4)).roundToInt()
        return IntArray(3) { ((if (it < m) wl else wu) - 1) / 2 }
    }

    private fun boxPass(src: FloatArray, dst: FloatArray, w: Int, h: Int, r: Int, horizontal: Boolean) {
        val lenA = if (horizontal) h else w; val lenB = if (horizontal) w else h
        for (a in 0 until lenA) {
            fun idx(t: Int) = if (horizontal) a * w + t else t * w + a
            var sum = 0f; var lo = 0; var hi = min(lenB - 1, r)
            for (k in 0..hi) sum += src[idx(k)]
            for (b in 0 until lenB) {
                dst[idx(b)] = sum / (hi - lo + 1)
                if (b + r + 1 <= lenB - 1) { hi = b + r + 1; sum += src[idx(hi)] }
                if (b - r >= 0) { sum -= src[idx(lo)]; lo = b - r + 1 } else lo = 0
            }
        }
    }

    fun gaussBlur(a: FloatArray, w: Int, h: Int, sigma: Float): FloatArray {
        if (sigma <= 0f) return a.copyOf()
        val x = a.copyOf(); val t = FloatArray(w * h)
        for (r in gaussBoxes(sigma)) if (r > 0) { boxPass(x, t, w, h, r, true); boxPass(t, x, w, h, r, false) }
        return x
    }

    /**
     * Step 1's placement: where the whole source goes (x, y, w, h) so its artwork [box]
     * (x, y, w, h) becomes size × S, centred, enlarged by [zoom]. Same sums as `place` on the web.
     */
    fun place(srcW: Int, srcH: Int, box: IntArray, S: Int, size: Float, zoom: Float = 1f): IntArray {
        val cw = (S * size.toDouble()).roundToInt().toDouble()
        val s = min(cw / box[2], cw / box[3]) * zoom
        return intArrayOf((S / 2.0 - (box[0] + box[2] / 2.0) * s).roundToInt(), (S / 2.0 - (box[1] + box[3] / 2.0) * s).roundToInt(),
            (srcW * s).roundToInt(), (srcH * s).roundToInt())
    }

    /**
     * The box around pixels at least half opaque, from ARGB pixels. Transparent margins and faint
     * shadows (an icon already padded, or already through IconAuto) don't count, so "Icon size"
     * is the size of the icon itself.
     */
    fun artBox(argb: IntArray, w: Int, h: Int): IntArray {
        var x0 = w; var y0 = h; var x1 = -1; var y1 = -1
        for (y in 0 until h) for (x in 0 until w) if ((argb[y * w + x] ushr 24) >= 128) {
            if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y }
        return if (x1 < 0) intArrayOf(0, 0, w, h) else intArrayOf(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }

    /**
     * Apple shape: cut the fitted art (premultiplied RGBA) to Apple's icon outline, sized to the
     * artwork's square. [mask] is `apple-shape.png`, 1024 × 1024 grey. Same sums as `shapeAt` on the web.
     */
    fun applyShape(px: ByteArray, S: Int, size: Float, mask: ByteArray) {
        val cw = (S * size.toDouble()).roundToInt().toDouble(); val o = ((S - cw) / 2).roundToInt().toDouble()
        fun g(a: Int, b: Int) = if (a < 0 || b < 0 || a > 1023 || b > 1023) 0f else (mask[b * 1024 + a].toInt() and 0xFF).toFloat()
        for (y in 0 until S) for (x in 0 until S) {
            val k = (y * S + x) * 4
            if (px[k + 3].toInt() == 0) continue
            val u = (x + 0.5 - o) / cw * 1024 - 0.5; val v = (y + 0.5 - o) / cw * 1024 - 0.5
            val m = if (u <= -1 || v <= -1 || u >= 1024 || v >= 1024) 0f else {
                val x0 = floor(u).toInt(); val y0 = floor(v).toInt(); val fx = (u - x0).toFloat(); val fy = (v - y0).toFloat()
                ((g(x0, y0) * (1 - fx) + g(x0 + 1, y0) * fx) * (1 - fy) + (g(x0, y0 + 1) * (1 - fx) + g(x0 + 1, y0 + 1) * fx) * fy) / 255f
            }
            if (m >= 1f) continue
            for (c in 0..3) px[k + c] = clamp((px[k + c].toInt() and 0xFF) * m)
        }
    }

    /** Zoom: keep the zoomed picture only inside the outline of the unzoomed one (premultiplied RGBA). */
    fun clipToOutline(outline: ByteArray, zoomed: ByteArray) {
        for (i in 0 until outline.size / 4) {
            val a = (outline[i * 4 + 3].toInt() and 0xFF) / 255f
            if (a >= 1f) continue
            for (c in 0..3) zoomed[i * 4 + c] = clamp((zoomed[i * 4 + c].toInt() and 0xFF) * a)
        }
    }
}
