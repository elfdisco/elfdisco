import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private(set) static var controller: StatusItemController?
    private let services = ServicesProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenu()
        let controller = StatusItemController(model: .shared)
        Self.controller = controller

        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        // first run (or signed out): open the panel so it's clear where the app lives
        Task {
            while AppModel.shared.status == .starting { try? await Task.sleep(for: .milliseconds(100)) }
            // give the menu bar a moment to place the new icon before deciding whether it can be seen
            try? await Task.sleep(for: .milliseconds(600))
            if AppModel.shared.status == .signedOut { controller.showPanel() }
        }
    }

    /// Opening the app again from Finder or Spotlight shows the panel, instead of doing nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.controller?.showPanel()
        return false
    }

    /// A menu bar app has no visible menus, but text fields still need ⌘C, ⌘V, ⌘A and undo.
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

/// Services menu: select a link in any app → right-click → Services → "Shorten Link with elfdisco".
@MainActor
final class ServicesProvider: NSObject {
    @objc func shortenLink(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let link = Clipboard.link(from: pboard) else {
            error.pointee = "There's no web link in the selection." as NSString
            return
        }
        AppDelegate.controller?.shorten(link)
    }
}
