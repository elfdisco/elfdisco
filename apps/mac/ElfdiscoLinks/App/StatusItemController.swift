import AppKit
import SwiftUI
import KeyboardShortcuts

/// The menu bar icon and everything that hangs off it:
/// click → panel, right-click → quick menu, drop a link on it → panel with that link ready to shorten.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let state = PanelState()
    private let hud = HUD()
    private var detachedPanel: NSPanel?
    private var settingsWindow: NSWindow?
    private lazy var hosting = NSHostingController(rootView: PanelView(state: state, model: model, actions: actions))

    init(model: AppModel) {
        self.model = model
        super.init()

        if let button = item.button {
            button.image = NSImage(systemSymbolName: "link", accessibilityDescription: "elfdisco Links")
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "elfdisco Links"
            // links dropped on the icon land on a transparent view laid over the button
            let drop = DropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.controller = self
            button.addSubview(drop)
        }
        item.autosaveName = "elfdisco-links"

        popover.behavior = .transient
        popover.animates = true
        Self.fitToContent(hosting)
        popover.contentViewController = hosting

        KeyboardShortcuts.onKeyUp(for: .shortenClipboard) { [weak self] in self?.shortenClipboard() }
    }

    /// Size the popover/window to the SwiftUI content. Safe areas are switched off: otherwise resizing
    /// changes the insets, which changes the size again, and AppKit gives up with an exception.
    private static func fitToContent(_ host: NSHostingController<PanelView>) {
        host.sizingOptions = .preferredContentSize
        host.safeAreaRegions = []
    }

    private var actions: PanelActions {
        PanelActions(
            shorten: { [weak self] in self?.shortenFromPanel() },
            pasteFromClipboard: { [weak self] in
                guard let self else { return }
                if let l = Clipboard.readLink() { state.destination = l; state.openCount += 1 }
                else { state.error = "There's no link on the clipboard." }
            },
            copy: { [weak self] link in
                guard let self else { return }
                Clipboard.write(model.shortURL(link))
            },
            openDashboard: { [weak self] link in self?.openDashboard(link) },
            openSettings: { [weak self] in self?.openSettings() },
            quit: { NSApp.terminate(nil) }
        )
    }

    // MARK: icon

    /// Where the icon is on screen, if it's actually visible (it may be hidden behind the notch or by a menu bar manager).
    private var iconFrame: NSRect? {
        guard let w = item.button?.window, w.occlusionState.contains(.visible), w.screen != nil else { return nil }
        return w.frame
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { showMenu() } else { togglePanel() }
    }

    // MARK: panel

    func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        showPanel()
    }

    /// Open the panel, optionally with a link already in it (dropped on the icon, or from Services).
    func showPanel(with link: String? = nil) {
        if let link { state.reset(); state.destination = link }
        else if !popover.isShown && detachedPanel?.isVisible != true { state.error = nil }
        state.openCount += 1
        Task { await prefillFromClipboard(skip: link != nil) }
        Task { if model.status == .ready || model.status == .offline { await model.refresh() } }   // fresh click counts

        NSApp.activate()
        if let button = item.button, iconFrame != nil {
            detachedPanel?.orderOut(nil)
            if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
            popover.contentViewController?.view.window?.makeKey()
        } else {
            showDetachedPanel()
        }
    }

    /// When the icon can't be seen (hidden by the notch or a menu bar manager), the panel opens as a small
    /// floating window instead. It has its own copy of the view; both show the same state.
    private func showDetachedPanel() {
        if detachedPanel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
            p.title = "elfdisco Links"
            p.level = .floating
            p.hidesOnDeactivate = false   // macOS may not hand focus to an app launched in the background; stay up anyway
            p.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: PanelView(state: state, model: model, actions: actions))
            Self.fitToContent(host)
            p.contentViewController = host
            detachedPanel = p
        }
        guard let p = detachedPanel else { return }
        if !p.isVisible { p.center() }
        p.makeKeyAndOrderFront(nil)
    }

    func closePanel() {
        popover.performClose(nil)
        detachedPanel?.orderOut(nil)
    }

    private func prefillFromClipboard(skip: Bool) async {
        let peek = await Clipboard.peek()
        if case .link(let l) = peek, isShortLink(l) { state.clipboard = .none; return }
        state.clipboard = peek
        if !skip, state.destination.isEmpty, case .link(let l) = peek {
            state.destination = l
            state.openCount += 1
        }
    }

    /// Our own short links aren't worth offering again (the server would refuse them anyway).
    private func isShortLink(_ s: String) -> Bool {
        let t = s.contains("://") ? s : "https://" + s
        guard let u = URL(string: t), let h = u.host()?.lowercased().replacingOccurrences(of: "www.", with: "") else { return false }
        let path = u.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return h == model.defaultHost && !path.isEmpty && !path.contains("/")
    }

    private func shortenFromPanel() {
        let dest = state.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty, !state.busy else { return }
        state.busy = true; state.error = nil
        let name = model.canChooseName ? state.name : ""
        Task {
            do {
                let r = try await model.shortenAndCopy(dest, name: name)
                state.reset()
                closePanel()
                confirm(r)
            } catch {
                state.busy = false
                state.error = LinksError(error).message
            }
        }
    }

    // MARK: the shortcut: shorten what's on the clipboard, no panel

    func shortenClipboard() {
        switch model.status {
        case .ready: break
        case .starting: return
        case .offline:
            // try once more right now (the network may just have come back), then carry on
            Task {
                await model.refresh()
                if model.status == .ready { shortenClipboard() }
                else { hud.show("Can't reach elfdisco", detail: "Check your connection and try again.", kind: .failure, below: iconFrame) }
            }
            return
        default: showPanel(); return
        }
        guard let link = Clipboard.readLink() else {
            hud.show("No link on the clipboard", detail: "Copy a link, then press the shortcut again.", kind: .info, below: iconFrame)
            return
        }
        if isShortLink(link) {
            hud.show("That's already a short link", detail: link, kind: .info, below: iconFrame)
            return
        }
        shorten(link)
    }

    /// Shorten a link from anywhere (shortcut, Services menu) and say what happened.
    func shorten(_ link: String) {
        guard model.status == .ready else { showPanel(with: link); return }
        Task {
            do { confirm(try await model.shortenAndCopy(link)) }
            catch { hud.show("Couldn't shorten that", detail: LinksError(error).message, kind: .failure, below: iconFrame) }
        }
    }

    private func confirm(_ r: AppModel.Result) {
        hud.show(r.reused ? "Copied your existing link" : "Copied", detail: model.shortLabel(r.link), kind: .success, below: iconFrame)
    }

    // MARK: right-click menu

    private func showMenu() {
        let menu = NSMenu()
        menu.delegate = self
        let shortenItem = NSMenuItem(title: "Shorten Clipboard Link", action: #selector(menuShortenClipboard), keyEquivalent: "")
        shortenItem.setShortcut(for: .shortenClipboard)
        shortenItem.target = self
        menu.addItem(shortenItem)

        if !model.recents.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Recent"))
            for link in model.recents.prefix(5) {
                let mi = NSMenuItem(title: model.shortLabel(link), action: #selector(menuCopy(_:)), keyEquivalent: "")
                if #available(macOS 14.4, *) { mi.subtitle = RecentTitle.of(link) } else { mi.toolTip = RecentTitle.of(link) }
                mi.representedObject = link
                mi.target = self
                menu.addItem(mi)
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Dashboard", action: #selector(menuDashboard), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit elfdisco Links", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        item.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) { item.menu = nil }   // so a normal click opens the panel again

    @objc private func menuShortenClipboard() { shortenClipboard() }
    @objc private func menuCopy(_ sender: NSMenuItem) {
        guard let link = sender.representedObject as? ShortLink else { return }
        Clipboard.write(model.shortURL(link))
        hud.show("Copied", detail: model.shortLabel(link), kind: .success, below: iconFrame)
    }
    @objc private func menuDashboard() { openDashboard(nil) }
    @objc private func menuSettings() { openSettings() }

    // MARK: dashboard & settings

    private func openDashboard(_ link: ShortLink?) {
        closePanel()
        var url = Config.dashboardURL
        if let link { url.append(queryItems: [URLQueryItem(name: "open", value: link.id.uuidString.lowercased())]) }
        NSWorkspace.shared.open(url)
    }

    func openSettings() {
        closePanel()
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "elfdisco Links Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: drag and drop onto the icon

    fileprivate func dropHover(_ on: Bool) { item.button?.highlight(on) }
    fileprivate func dropped(_ link: String) {
        // come forward now, while the drop counts as the person's action; later, macOS may refuse
        NSApp.activate()
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        DispatchQueue.main.async { self.showPanel(with: link) }
    }
}

/// Sits over the menu bar button. Takes drops of links; lets every click through to the button.
private final class DropView: NSView {
    weak var controller: StatusItemController?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.URL, .string])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the button underneath

    private func link(_ info: NSDraggingInfo) -> String? { MainActor.assumeIsolated { Clipboard.link(from: info.draggingPasteboard) } }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard link(sender) != nil else { return [] }
        controller?.dropHover(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { link(sender) != nil ? .copy : [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { controller?.dropHover(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        controller?.dropHover(false)
        guard let l = link(sender) else { return false }
        controller?.dropped(l)
        return true
    }
}

enum RecentTitle {
    /// One line in a menu: long addresses lose their middle rather than wrapping across the screen.
    static func of(_ link: ShortLink, max: Int = 36) -> String {
        let s = link.title ?? link.destination.replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression)
        guard s.count > max else { return s }
        let head = s.prefix(max * 2 / 3), tail = s.suffix(max - head.count - 1)
        return head + "…" + tail
    }
}
