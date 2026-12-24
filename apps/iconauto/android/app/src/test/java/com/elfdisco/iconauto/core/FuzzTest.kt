package com.elfdisco.iconauto.core

import org.junit.Test
import kotlin.random.Random

/** Every control across its whole range, on pictures of odd sizes: nothing may throw. */
class FuzzTest {
    @Test fun everySettingDraws() {
        val rnd = Random(7)
        val mask = ByteArray(1024 * 1024) { 255.toByte() }
        var fails = 0
        repeat(400) { n ->
            val S = if (rnd.nextBoolean()) 512 else 1024
            val r = Recipe(size = rnd.nextFloat() * 0.4f + 0.6f, zoom = 1f + rnd.nextFloat() * 0.6f, bright = rnd.nextFloat() * 0.7f, even = rnd.nextFloat(),
                thick = 0.002f + rnd.nextFloat() * 0.028f, soft = rnd.nextFloat() * 0.02f, shop = rnd.nextFloat() * 0.6f, shbl = rnd.nextFloat() * 0.08f,
                shoff = rnd.nextFloat() * 0.04f, angle = rnd.nextFloat() * 360 - 180, focus = 1 + rnd.nextFloat() * 3, far = rnd.nextFloat(), apple = rnd.nextBoolean())
            val w = listOf(16, 48, 192, 256, 1024, 2048, 300).random(rnd); val h = listOf(w, w, 100, 512).random(rnd)
            try {
                val box = intArrayOf(rnd.nextInt(w / 4 + 1), rnd.nextInt(h / 4 + 1), maxOf(1, w / 2), maxOf(1, h / 2))
                val q = Pipeline.place(w, h, box, S, r.size, r.zoom)
                val px = ByteArray(S * S * 4)
                for (y in maxOf(0, q[1]) until minOf(S, q[1] + q[3])) for (x in maxOf(0, q[0]) until minOf(S, q[0] + q[2])) { val k = (y * S + x) * 4; px[k] = 40; px[k + 1] = 60; px[k + 2] = 80; px[k + 3] = -1 }
                if (r.apple) Pipeline.applyShape(px, S, r.size, mask)
                Pipeline.apply(px, S, r)
            } catch (t: Throwable) {
                fails++; if (fails < 6) { println("FAIL #$n S=$S src=${w}x$h $r"); t.printStackTrace(System.out) }
            }
        }
        println("fuzz: $fails of 400 failed")
        assert(fails == 0)
    }
}
