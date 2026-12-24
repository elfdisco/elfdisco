import CoreGraphics
import Foundation
import ImageIO

/// The IconAuto pipeline, step for step the same as `render()` in `icon-auto/index.html`
/// (see `icon-auto/design/README.md`). It works on premultiplied pixels, which gives the same
/// result as the web tool's unpremultiplied maths:
///   rim:    P' = P·(1 − a) + a·α          (white over the art, alpha unchanged)
///   shadow: α' = α + s·(1 − α), P' = P    (black underneath)
enum Renderer {
    /// `box` is the artwork's own bounds in the source (top-down pixels); see `IconIO.artBox`.
    static func render(_ src: CGImage, box: CGRect, side S: Int, recipe r: Recipe, colorSpace cs: CGColorSpace) -> CGImage? {
        guard S > 1, let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: cs,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = ctx.data else { return nil }

        // 1. fit: the artwork's box becomes size × S, centred. Rows in memory run top-down, like
        //    canvas; CG draws bottom-up.
        ctx.interpolationQuality = .high
        func draw(zoom: Double) {
            let q = place(src, box: box, side: S, size: r.size, zoom: zoom)
            ctx.clear(CGRect(x: 0, y: 0, width: S, height: S))
            ctx.draw(src, in: CGRect(x: q.x, y: Double(S) - q.y - q.h, width: q.w, height: q.h))
        }
        draw(zoom: 1)
        let px = data.bindMemory(to: UInt8.self, capacity: S * S * 4)
        let N = S * S

        // zoom: the picture grows inside the icon's own outline, which stays where it was
        if r.zoom > 1.0005 {
            let outline = (0..<N).map { Float(px[$0 * 4 + 3]) / 255 }
            draw(zoom: r.zoom)
            for i in 0..<N where outline[i] < 1 {
                for c in 0..<4 { px[i * 4 + c] = clamp(Float(px[i * 4 + c]) * outline[i]) }
            }
        }

        // Apple shape: cut to the iOS / macOS icon outline, sized to the artwork's square
        if r.apple, let mask = AppleShape.mask {
            let cw = (Double(S) * r.size + 0.5).rounded(.down), o = ((Double(S) - cw) / 2 + 0.5).rounded(.down)
            for y in 0..<S {
                for x in 0..<S where px[(y * S + x) * 4 + 3] > 0 {
                    let m = AppleShape.at(mask, x, y, o, cw)
                    guard m < 1 else { continue }
                    let k = (y * S + x) * 4
                    for c in 0..<4 { px[k + c] = clamp(Float(px[k + c]) * m) }
                }
            }
        }

        // 2. shape
        var A = [Float](repeating: 0, count: N)
        for i in 0..<N { A[i] = Float(px[i * 4 + 3]) }

        // 3–5. band = A − eroded(A), softened
        let er = erode(A, S, S, Int((r.thick * Double(S)).rounded()))
        var band = [Float](repeating: 0, count: N)
        for i in 0..<N { band[i] = max(0, A[i] - er[i]) }
        band = boxBlur(band, S, S, Int((r.soft * Double(S)).rounded()))

        // 6–7. directional edge light: each edge pixel is lit by how much its outward direction
        //      (the slope of the softly blurred shape) faces the light
        let bright = Float(r.bright), floor = Float(r.bright * r.even), half = Float(S - 1) / 2
        let th = r.angle * .pi / 180, Lx = Float(sin(th)), Ly = Float(-cos(th)), focus = Float(r.focus), far = Float(r.far)
        let G = gaussBlur(A, S, S, max(1.5, Float(r.thick * Double(S))))
        for y in 0..<S {
            for x in 0..<S {
                let i = y * S + x
                guard band[i] > 0 else { continue }
                var gx = (x > 0 ? G[i - 1] : G[i]) - (x < S - 1 ? G[i + 1] : G[i])
                var gy = (y > 0 ? G[i - S] : G[i]) - (y < S - 1 ? G[i + S] : G[i])
                var m = (gx * gx + gy * gy).squareRoot()
                if m < 1e-3 { gx = Float(x) - half; gy = Float(y) - half; m = max(1, (gx * gx + gy * gy).squareRoot()) }
                // kept within −1…1: rounding can push it a hair past, and pow of a negative number is NaN
                let d = min(1, max(-1, (gx * Lx + gy * Ly) / m))
                // the opposite highlight is a tighter glint, as on Apple's icons
                let f = max(pow((1 + d) / 2, focus), far * pow((1 - d) / 2, 3 * focus))
                let a = band[i] / 255 * (floor + (bright - floor) * f)
                guard a > 0 else { continue }
                let k = i * 4, al = Float(px[k + 3])
                for c in 0..<3 { px[k + c] = clamp(Float(px[k + c]) * (1 - a) + a * al) }
            }
        }

        // 8. shadow from the fitted shape, blurred, moved down, laid underneath
        if r.shop > 0 {
            let sh = gaussBlur(A, S, S, Float(r.shbl * Double(S) / 2))
            let drop = Int((r.shoff * Double(S)).rounded()), op = Float(r.shop)
            for y in 0..<S where y - drop >= 0 {
                for x in 0..<S {
                    let sa = sh[(y - drop) * S + x] / 255 * op
                    guard sa > 0 else { continue }
                    let k = (y * S + x) * 4, la = Float(px[k + 3]) / 255
                    px[k + 3] = clamp((la + sa * (1 - la)) * 255)
                }
            }
        }
        return ctx.makeImage()
    }

    /// Apple's icon outline at 1024 px (`icon-auto/shape/apple-shape.png`, taken from Apple's own icons).
    enum AppleShape {
        nonisolated(unsafe) static var url: URL? = Bundle.main.url(forResource: "apple-shape", withExtension: "png")
        static let mask: [UInt8]? = {
            guard let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 1024,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = ctx.data else { return nil }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
            return Array(UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: 1024 * 1024), count: 1024 * 1024))
        }()
        /// Bilinear sample for output pixel (x, y) when the outline fills the square at o…o+cw (as the web tool's shapeAt).
        static func at(_ m: [UInt8], _ x: Int, _ y: Int, _ o: Double, _ cw: Double) -> Float {
            let u = (Double(x) + 0.5 - o) / cw * 1024 - 0.5, v = (Double(y) + 0.5 - o) / cw * 1024 - 0.5
            if u <= -1 || v <= -1 || u >= 1024 || v >= 1024 { return 0 }
            let x0 = Int(u.rounded(.down)), y0 = Int(v.rounded(.down)), fx = Float(u - Double(x0)), fy = Float(v - Double(y0))
            func g(_ a: Int, _ b: Int) -> Float { (a < 0 || b < 0 || a > 1023 || b > 1023) ? 0 : Float(m[b * 1024 + a]) }
            return ((g(x0, y0) * (1 - fx) + g(x0 + 1, y0) * fx) * (1 - fy) + (g(x0, y0 + 1) * (1 - fx) + g(x0 + 1, y0 + 1) * fx) * fy) / 255
        }
    }

    /// Where the whole source goes so its artwork box is size × S, centred, enlarged by zoom.
    /// Rounds halves up, as JavaScript's Math.round does, so placement matches the web tool.
    static func place(_ src: CGImage, box: CGRect, side S: Int, size: Double, zoom: Double) -> (x: Double, y: Double, w: Double, h: Double) {
        func round(_ v: Double) -> Double { (v + 0.5).rounded(.down) }
        let cw = round(Double(S) * size)
        let s = min(cw / box.width, cw / box.height) * zoom
        return (round(Double(S) / 2 - box.midX * s), round(Double(S) / 2 - box.midY * s),
                round(Double(src.width) * s), round(Double(src.height) * s))
    }

    /// Resample a finished icon to another size (for the .icns sizes).
    static func scaled(_ img: CGImage, to side: Int, colorSpace cs: CGColorSpace) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }

    // MARK: - filters (same edge handling as the web tool)

    @inline(__always) private static func clamp(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }

    /// Separable min filter with a square element of radius r.
    static func erode(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        guard r > 0 else { return a }
        var tmp = [Float](repeating: 0, count: w * h), out = tmp
        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                var m: Float = 255
                for k in max(0, x - r)...min(w - 1, x + r) where a[row + k] < m { m = a[row + k] }
                tmp[row + x] = m
            }
        }
        for x in 0..<w {
            for y in 0..<h {
                var m: Float = 255
                for k in max(0, y - r)...min(h - 1, y + r) where tmp[k * w + x] < m { m = tmp[k * w + x] }
                out[y * w + x] = m
            }
        }
        return out
    }

    /// Two passes of a separable box blur (the web tool's softening).
    static func boxBlur(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        guard r > 0 else { return a }
        func pass(_ src: [Float]) -> [Float] {
            var tmp = [Float](repeating: 0, count: w * h), out = tmp
            for y in 0..<h {
                let row = y * w
                for x in 0..<w {
                    let x0 = max(0, x - r), x1 = min(w - 1, x + r)
                    var sum: Float = 0
                    for k in x0...x1 { sum += src[row + k] }
                    tmp[row + x] = sum / Float(x1 - x0 + 1)
                }
            }
            for x in 0..<w {
                for y in 0..<h {
                    let y0 = max(0, y - r), y1 = min(h - 1, y + r)
                    var sum: Float = 0
                    for k in y0...y1 { sum += tmp[k * w + x] }
                    out[y * w + x] = sum / Float(y1 - y0 + 1)
                }
            }
            return out
        }
        return pass(pass(a))
    }

    /// Box sizes for a gaussian of this sigma made from three box blurs (as `gaussBoxes` on the web).
    static func gaussBoxes(_ sigma: Float) -> [Int] {
        let n: Float = 3
        let wIdeal = (12 * sigma * sigma / n + 1).squareRoot()
        var wl = Int(wIdeal.rounded(.down)); if wl % 2 == 0 { wl -= 1 }
        let wu = wl + 2
        let m = ((12 * sigma * sigma - n * Float(wl * wl) - 4 * n * Float(wl) - 3 * n) / (-4 * Float(wl) - 4)).rounded()
        return (0..<3).map { (Float($0) < m ? wl - 1 : wu - 1) / 2 }
    }

    /// Sliding-window box blur along rows or columns (as `boxPass` on the web).
    private static func boxPass(_ src: [Float], _ dst: inout [Float], _ w: Int, _ h: Int, _ r: Int, horizontal: Bool) {
        let lenA = horizontal ? h : w, lenB = horizontal ? w : h
        for a in 0..<lenA {
            @inline(__always) func idx(_ t: Int) -> Int { horizontal ? a * w + t : t * w + a }
            var sum: Float = 0, lo = 0, hi = min(lenB - 1, r)
            for k in 0...hi { sum += src[idx(k)] }
            for b in 0..<lenB {
                dst[idx(b)] = sum / Float(hi - lo + 1)
                if b + r + 1 <= lenB - 1 { hi = b + r + 1; sum += src[idx(hi)] }
                if b - r >= 0 { sum -= src[idx(lo)]; lo = b - r + 1 } else { lo = 0 }
            }
        }
    }

    static func gaussBlur(_ a: [Float], _ w: Int, _ h: Int, _ sigma: Float) -> [Float] {
        guard sigma > 0 else { return a }
        var x = a, t = [Float](repeating: 0, count: w * h)
        for r in gaussBoxes(sigma) where r > 0 {
            boxPass(x, &t, w, h, r, horizontal: true)
            boxPass(t, &x, w, h, r, horizontal: false)
        }
        return x
    }
}
