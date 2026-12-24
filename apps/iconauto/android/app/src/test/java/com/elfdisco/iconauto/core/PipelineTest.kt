package com.elfdisco.iconauto.core

import java.awt.RenderingHints
import java.awt.image.BufferedImage
import javax.imageio.ImageIO
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Runs the Android pipeline on the computer (with Java's own image scaling standing in for
 * Android's for step 1) and compares it with the web tool's output for the test icon, the same
 * way the Mac app's test.sh does: laid on a dark background, overall difference and share of
 * pixels more than 2% off. The only expected differences are on the outline's anti-aliasing.
 */
class PipelineTest {
    private fun res(name: String) = ImageIO.read(javaClass.classLoader!!.getResourceAsStream(name))
    private val shape: ByteArray by lazy {
        val img = res("apple-shape.png"); ByteArray(1024 * 1024) { (img.raster.getSample(it % 1024, it / 1024, 0)).toByte() }
    }

    private fun render(src: BufferedImage, r: Recipe, S: Int = 1024): ByteArray {
        val argb = IntArray(src.width * src.height).also { src.getRGB(0, 0, src.width, src.height, it, 0, src.width) }
        val box = Pipeline.artBox(argb, src.width, src.height)
        val (dx, dy, dw, dh) = Pipeline.place(src.width, src.height, box, S, r.size).toList()
        val canvas = BufferedImage(S, S, BufferedImage.TYPE_INT_ARGB_PRE)
        canvas.createGraphics().apply {
            setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC)
            setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY)
            drawImage(src, dx, dy, dw, dh, null); dispose()
        }
        val px = ByteArray(S * S * 4)
        val raster = canvas.raster
        val p = IntArray(4)
        for (y in 0 until S) for (x in 0 until S) {
            raster.getPixel(x, y, p)                      // premultiplied R, G, B, A
            val k = (y * S + x) * 4
            for (c in 0..3) px[k + c] = p[c].toByte()
        }
        if (r.apple) Pipeline.applyShape(px, S, r.size, shape)
        Pipeline.apply(px, S, r)
        return px
    }

    /** Lay premultiplied RGBA over a solid colour; returns RGB in 0–255. */
    private fun overDark(px: ByteArray, i: Int): FloatArray {
        val bg = floatArrayOf(0x15.toFloat(), 0x15.toFloat(), 0x1a.toFloat())
        val a = (px[i * 4 + 3].toInt() and 0xFF) / 255f
        return FloatArray(3) { c -> (px[i * 4 + c].toInt() and 0xFF) + bg[c] * (1 - a) }
    }

    private fun overDark(img: BufferedImage, x: Int, y: Int): FloatArray {
        val argb = img.getRGB(x, y)
        val a = (argb ushr 24) / 255f
        val bg = floatArrayOf(0x15.toFloat(), 0x15.toFloat(), 0x1a.toFloat())
        val rgb = intArrayOf((argb shr 16) and 0xFF, (argb shr 8) and 0xFF, argb and 0xFF)
        return FloatArray(3) { c -> rgb[c] * a + bg[c] * (1 - a) }
    }

    private fun check(mode: Mode, expected: String, recipe: Recipe = mode.preset) {
        val src = res("fixture-dark.png")
        val exp = res(expected)
        val got = render(src, recipe)
        val S = 1024
        var sq = 0.0; var off = 0
        for (y in 0 until S) for (x in 0 until S) {
            val a = overDark(exp, x, y); val b = overDark(got, y * S + x)
            var worst = 0f
            for (c in 0..2) { val d = abs(a[c] - b[c]) / 255f; sq += d * d; worst = max(worst, d) }
            if (worst > 0.02f) off++
        }
        val rmse = sqrt(sq / (S * S * 3)); val share = off.toDouble() / (S * S)
        println("$expected: overall %.3f%%, off by >2%%: %.3f%% of pixels".format(rmse * 100, share * 100))
        assertTrue("overall difference too large: $rmse", rmse <= 0.003)
        assertTrue("too many pixels differ: $share", share <= 0.005)
    }

    @Test fun webModeMatchesWebTool() = check(Mode.WEB, "expected-web-1024.png")
    @Test fun macModeMatchesWebTool() = check(Mode.MAC, "expected-mac-1024.png")
    /** The light turned to the top-left, focused, with a glint on the opposite edge. */
    @Test fun turnedLightMatchesWebTool() = check(Mode.WEB, "expected-web-light-1024.png",
        Recipe.WEB.copy(angle = -45f, focus = 3f, far = 0.8f, even = 0.15f, bright = 0.45f))

    @Test fun edgeLightBandIsNotEmpty() {   // the original bug: a reversed subtraction left the band empty
        val S = 64
        val a = FloatArray(S * S) { i -> val x = i % S; val y = i / S; if (x in 8..55 && y in 8..55) 255f else 0f }
        val er = Pipeline.erode(a, S, S, 2)
        val band = FloatArray(S * S) { max(0f, a[it] - er[it]) }
        assertTrue(band[8 * S + 32] == 255f && band[32 * S + 32] == 0f)
    }
}
