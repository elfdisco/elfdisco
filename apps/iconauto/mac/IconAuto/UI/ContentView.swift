import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var editor: Editor
    @AppStorage("backdrop") private var background: Backdrop = .both

    var body: some View {
        HStack(spacing: 0) {
            PreviewArea(editor: editor, background: $background)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            SettingsPanel(editor: editor)
                .frame(width: 300)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { editor.openPanel() } label: { Label("Open", systemImage: "folder") }
                    .help("Open an icon (⌘O)")
            }
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $editor.mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
                .help("Android / Web: light padding for launchers. macOS: Apple's Dock grid and shadow.")
            }
            ToolbarItem(placement: .primaryAction) {
                ExportMenu(editor: editor)
            }
        }
        .navigationTitle(editor.source?.name ?? "IconAuto")
    }
}

/// The main export is what the mode is for (a .icns in macOS mode, a PNG otherwise);
/// the arrow lists the rest.
struct ExportMenu: View {
    let editor: Editor
    var body: some View {
        Menu {
            Button("PNG, 1024 px…") { editor.exportPNG(side: 1024) }
            Button("PNG, 512 px…") { editor.exportPNG(side: 512) }
            Button("macOS icon (.icns)…") { editor.exportICNS() }
            Divider()
            Button("Copy icon") { editor.copy() }
        } label: {
            Label(editor.mode == .mac ? "Export .icns" : "Export PNG", systemImage: "square.and.arrow.up")
        } primaryAction: {
            editor.mode == .mac ? editor.exportICNS() : editor.exportPNG(side: 1024)
        }
        .menuStyle(.button)
        .disabled(editor.source == nil)
        .help(editor.mode == .mac ? "Save a macOS icon file (⇧⌘E)" : "Save a 1024 px PNG (⌘E)")
    }
}

// MARK: - preview

enum Backdrop: String, CaseIterable, Identifiable {
    case both, dark, light, wallpaper, checker, dock
    var id: String { rawValue }
    var title: String {
        switch self {
        case .both: "Dark and light (edge light shows on the dark half, shadow on the light half)"
        case .dark: "Dark"; case .light: "Light"; case .wallpaper: "Wallpaper"; case .checker: "Transparency"; case .dock: "In the Dock"
        }
    }
}

struct PreviewArea: View {
    let editor: Editor
    @Binding var background: Backdrop
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BackdropView(kind: background == .dock ? .wallpaper : background)
                if editor.source != nil {
                    if background == .dock {
                        DockStrip(icon: editor.preview)
                    } else if let img = editor.preview {
                        Image(decorative: img, scale: 1)
                            .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 420, maxHeight: 420).padding(40)
                    } else {
                        ProgressView().controlSize(.large)
                    }
                } else {
                    EmptyDrop(editor: editor)
                }
                if dropping {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                        .padding(12)
                }
            }
            .clipped()
            .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { providers in drop(providers) }

            Divider()
            HStack(spacing: 10) {
                ForEach(Backdrop.allCases) { b in
                    Swatch(kind: b, selected: background == b) { background = b }
                }
                if let src = editor.source {
                    Text(info(src)).font(.callout).foregroundStyle(.secondary).monospacedDigit().padding(.leading, 6)
                }
                Spacer()
                StatusLine(editor: editor)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(.bar)
        }
    }

    private func info(_ s: SourceIcon) -> String {
        var t = "\(s.image.width) × \(s.image.height)"
        if s.isP3 { t += " · Display P3" }
        if s.pixelSize < 1024 { t += " · small: exports will be soft" }
        return t
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in editor.open(url) } }
            }
            return true
        }
        p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data else { return }
            Task { @MainActor in
                if let icon = try? IconIO.load(data: data, name: "Dropped icon") { editor.use(icon) }
            }
        }
        return true
    }
}

struct EmptyDrop: View {
    let editor: Editor
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "app.dashed").font(.system(size: 54, weight: .light)).foregroundStyle(.white.opacity(0.55))
            Text("Drop an app icon here").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
            Text("PNG, ideally 1024 × 1024. Or paste one with ⌘V.").foregroundStyle(.white.opacity(0.55))
            Button("Open…") { editor.openPanel() }.controlSize(.large).padding(.top, 4)
        }
    }
}

struct BackdropView: View {
    let kind: Backdrop
    var body: some View {
        switch kind {
        case .both: HStack(spacing: 0) { BackdropView(kind: .dark); BackdropView(kind: .light) }
        case .dark, .dock: Color(red: 0.08, green: 0.08, blue: 0.10)
        case .light: Color(red: 0.925, green: 0.918, blue: 0.94)
        case .wallpaper:
            LinearGradient(colors: [Color(red: 0.29, green: 0.42, blue: 0.72), Color(red: 0.09, green: 0.16, blue: 0.28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .checker: Checkerboard()
        }
    }
}

struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.82)))
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: 0.68)))
                }
            }
        }
    }
}

struct Swatch: View {
    let kind: Backdrop
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if kind == .dock {
                    ZStack { BackdropView(kind: .wallpaper); Image(systemName: "dock.rectangle").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white) }
                } else { BackdropView(kind: kind) }
            }
            .frame(width: 24, height: 24)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
            .padding(2)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(kind.title)
        .accessibilityLabel(kind.title)
    }
}

struct StatusLine: View {
    let editor: Editor
    var body: some View {
        if let s = editor.status {
            HStack(spacing: 8) {
                Image(systemName: s.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(s.isError ? Color.orange : Color.green)
                Text(s.text).lineLimit(1).truncationMode(.middle)
                if let url = s.file {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.link)
                }
            }
            .font(.callout)
            .transition(.opacity)
        }
    }
}
