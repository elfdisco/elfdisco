import AppKit
import SwiftUI

@main
struct IconAutoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("IconAuto", id: "main") {
            ContentView(editor: delegate.editor)
                .frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 720)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { delegate.editor.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(after: .newItem) { ExportCommands(editor: delegate.editor) }
            CommandGroup(replacing: .pasteboard) { PasteCommands(editor: delegate.editor) }
        }
    }
}

/// Files dropped on the Dock icon, or opened with "Open With" in Finder, arrive here.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let editor = Editor()

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { editor.open(url) }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// Menu items as views, so they update when an icon is opened (the scene body itself isn't re-read).
private struct ExportCommands: View {
    let editor: Editor
    var body: some View {
        Divider()
        Button("Export PNG…") { editor.exportPNG(side: 1024) }
            .keyboardShortcut("e").disabled(editor.source == nil)
        Button("Export macOS Icon (.icns)…") { editor.exportICNS() }
            .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(editor.source == nil)
    }
}

private struct PasteCommands: View {
    let editor: Editor
    var body: some View {
        Button("Copy Icon") { editor.copy() }.keyboardShortcut("c").disabled(editor.source == nil)
        Button("Paste Icon") { editor.paste() }.keyboardShortcut("v")
    }
}
