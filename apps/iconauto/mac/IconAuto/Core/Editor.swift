import AppKit
import Observation
import UniformTypeIdentifiers

/// What the window is working on: the source icon, the chosen mode and settings, the live preview.
@MainActor @Observable
final class Editor {
    private(set) var source: SourceIcon?
    private(set) var preview: CGImage?
    private(set) var rendering = false
    var mode: Mode = .web { didSet { if mode != oldValue { saveSettings(); schedule() } } }
    /// One set of settings per mode, so switching back and forth keeps your tweaks.
    private var recipes: [Mode: Recipe] = [.web: .web, .mac: .mac]
    var recipe: Recipe {
        get { recipes[mode] ?? mode.preset }
        set { recipes[mode] = newValue; saveSettings(); schedule() }
    }
    var isDefault: Bool { recipe == mode.preset }
    var status: Status?

    struct Status: Equatable { let text: String; let file: URL?; let isError: Bool }

    nonisolated static let previewSide = 640
    private var generation = 0

    init() { loadSettings() }

    // MARK: loading

    func open(_ url: URL) {
        do { use(try IconIO.load(url)) } catch { show(error) }
    }

    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .image]
        p.message = "Choose an app icon"
        if p.runModal() == .OK, let url = p.url { open(url) }
    }

    /// Paste an image (or an image file) from the clipboard.
    func paste() {
        let pb = NSPasteboard.general
        if let url = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            open(url); return
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pb.data(forType: type), let icon = try? IconIO.load(data: data, name: "Pasted icon") { use(icon); return }
        }
        status = Status(text: "There's no image on the clipboard.", file: nil, isError: true)
    }

    func use(_ icon: SourceIcon) {
        source = icon; preview = nil; status = nil
        schedule()
    }

    func reset() { recipe = mode.preset }

    // MARK: rendering (latest change wins)

    private func schedule() {
        guard let src = source else { return }
        generation += 1
        let gen = generation, r = recipe
        rendering = true
        Task.detached(priority: .userInitiated) {
            let img = Renderer.render(src.image, box: src.box, side: Self.previewSide, recipe: r, colorSpace: src.colorSpace)
            await MainActor.run {
                guard gen == self.generation else { return }
                self.preview = img; self.rendering = false
            }
        }
    }

    private func full(_ side: Int) async -> CGImage? {
        guard let src = source else { return nil }
        let r = recipe
        return await Task.detached(priority: .userInitiated) {
            Renderer.render(src.image, box: src.box, side: side, recipe: r, colorSpace: src.colorSpace)
        }.value
    }

    // MARK: export

    var baseName: String { source?.name ?? "icon" }

    func exportPNG(side: Int) {
        guard source != nil else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.png]
        p.nameFieldStringValue = "\(baseName)-iconauto-\(side)\(mode == .mac ? "-mac" : "").png"
        guard p.runModal() == .OK, let url = p.url else { return }
        Task {
            guard let img = await full(side) else { return }
            do { try IconIO.writePNG(img, to: url); saved(url) } catch { show(error) }
        }
    }

    func exportICNS() {
        guard let src = source else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "icns") ?? .data]
        p.nameFieldStringValue = "\(baseName).icns"
        guard p.runModal() == .OK, let url = p.url else { return }
        Task {
            guard let img = await full(1024) else { return }
            do { try IconIO.writeICNS(from: img, colorSpace: src.colorSpace, to: url); saved(url) } catch { show(error) }
        }
    }

    /// Put the finished 1024 px icon on the clipboard, for pasting into Icon Composer, Figma or Preview.
    func copy() {
        Task {
            guard let img = await full(1024) else { return }
            let rep = NSBitmapImageRep(cgImage: img)
            guard let png = rep.representation(using: .png, properties: [:]) else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(png, forType: .png)
            status = Status(text: "Copied the 1024 px icon", file: nil, isError: false)
        }
    }

    private func saved(_ url: URL) { status = Status(text: "Saved \(url.lastPathComponent)", file: url, isError: false) }
    private func show(_ error: Error) { status = Status(text: error.localizedDescription, file: nil, isError: true) }

    // MARK: settings that survive a relaunch

    // "recipes.2": the defaults changed on 24 Dec 2026 (bigger Android icon, zoom, no direction),
    // so settings saved before then are left behind rather than hiding the new defaults.
    private let defaults = UserDefaults.standard
    private var loading = false
    private func saveSettings() {
        guard !loading else { return }
        defaults.set(mode.rawValue, forKey: "mode")
        if let data = try? JSONEncoder().encode(recipes.mapKeys(\.rawValue)) { defaults.set(data, forKey: "recipes.2") }
    }
    /// Recipes first, then the mode: setting the mode saves, and saving before the recipes were
    /// read used to overwrite them with the defaults on every launch.
    private func loadSettings() {
        loading = true; defer { loading = false }
        if let data = defaults.data(forKey: "recipes.2"),
           let saved = try? JSONDecoder().decode([String: Recipe].self, from: data) {
            for (k, v) in saved { if let m = Mode(rawValue: k) { recipes[m] = v } }
        }
        if let m = defaults.string(forKey: "mode").flatMap(Mode.init(rawValue:)) { mode = m }
    }
}

private extension Dictionary {
    func mapKeys<K: Hashable>(_ f: (Key) -> K) -> [K: Value] { Dictionary<K, Value>(uniqueKeysWithValues: map { (f($0.key), $0.value) }) }
}
