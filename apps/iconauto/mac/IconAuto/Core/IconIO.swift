import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A loaded source icon, plus the colour space the work happens in.
struct SourceIcon: @unchecked Sendable {
    let image: CGImage
    let name: String           // file name without extension, for export names
    let colorSpace: CGColorSpace
    let box: CGRect            // the artwork's own bounds, top-down pixels (see IconIO.artBox)
    var isP3: Bool { colorSpace.name == CGColorSpace.displayP3 }
    var pixelSize: Int { min(image.width, image.height) }
}

enum IconIOError: LocalizedError {
    case unreadable, writeFailed, iconutil(String)
    var errorDescription: String? {
        switch self {
        case .unreadable: "That file isn't an image IconAuto can read."
        case .writeFailed: "Couldn't save the file."
        case .iconutil(let msg): "Couldn't make the .icns file. \(msg)"
        }
    }
}

enum IconIO {
    /// Read an image. A Display P3 source stays P3 (as Icon Composer exports are); anything else
    /// is worked on in sRGB, the same rule as the web tool.
    static func load(_ url: URL) throws -> SourceIcon {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw IconIOError.unreadable }
        return make(img, name: url.deletingPathExtension().lastPathComponent)
    }

    static func load(data: Data, name: String) throws -> SourceIcon {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw IconIOError.unreadable }
        return make(img, name: name)
    }

    static func make(_ img: CGImage, name: String) -> SourceIcon {
        let p3 = img.colorSpace?.name == CGColorSpace.displayP3
        let cs = CGColorSpace(name: p3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        return SourceIcon(image: img, name: name, colorSpace: cs, box: artBox(img))
    }

    /// The box around pixels at least half opaque. Transparent margins and faint shadows (an icon
    /// that was already padded, or already through IconAuto) don't count, so "Icon size" is the
    /// size of the icon itself. Same rule as `artBox` in the web tool.
    static func artBox(_ img: CGImage) -> CGRect {
        let w = img.width, h = img.height, all = CGRect(x: 0, y: 0, width: w, height: h)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = ctx.data else { return all }
        ctx.draw(img, in: all)   // memory rows are top-down
        let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where p[(y * w + x) * 4 + 3] >= 128 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? all : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    static func writePNG(_ img: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw IconIOError.writeFailed }
        CGImageDestinationAddImage(dest, img, nil)   // the image's colour space is embedded as its ICC profile
        guard CGImageDestinationFinalize(dest) else { throw IconIOError.writeFailed }
    }

    /// The sizes a macOS .icns holds: 16–512 points at 1x and 2x.
    static let iconsetSizes: [(name: String, px: Int)] = [16, 32, 128, 256, 512].flatMap { pt in
        [("icon_\(pt)x\(pt).png", pt), ("icon_\(pt)x\(pt)@2x.png", pt * 2)]
    }

    /// Render once at 1024 and resample down, so the edge light keeps its proportions at every size.
    static func writeICNS(from icon1024: CGImage, colorSpace cs: CGColorSpace, to url: URL) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("iconauto-\(UUID().uuidString).iconset")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for s in iconsetSizes {
            let img = s.px == 1024 ? icon1024 : (Renderer.scaled(icon1024, to: s.px, colorSpace: cs) ?? icon1024)
            try writePNG(img, to: dir.appendingPathComponent(s.name))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        p.arguments = ["--convert", "icns", "--output", url.path, dir.path]
        let err = Pipe(); p.standardError = err
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw IconIOError.iconutil(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
