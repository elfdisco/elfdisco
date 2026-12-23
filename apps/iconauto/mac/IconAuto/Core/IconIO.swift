import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A loaded source icon, plus the colour space the work happens in.
struct SourceIcon: @unchecked Sendable {
    let image: CGImage
    let name: String           // file name without extension, for export names
    let colorSpace: CGColorSpace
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
        return SourceIcon(image: img, name: name, colorSpace: cs)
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
