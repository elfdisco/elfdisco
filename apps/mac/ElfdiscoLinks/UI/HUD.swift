import AppKit
import SwiftUI

/// A small confirmation that drops down from the menu bar icon ("Copied elfdisco.com/x9q23d") and fades.
/// Needs no notification permission and doesn't take focus from whatever you're doing.
@MainActor
final class HUD {
    enum Kind { case success, info, failure }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ title: String, detail: String? = nil, kind: Kind, below anchor: NSRect?) {
        hideTask?.cancel()
        panel?.orderOut(nil)

        let host = NSHostingView(rootView: HUDView(title: title, detail: detail, kind: kind))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        p.contentView = host

        // under the icon if it's on screen; otherwise top-centre of the screen with the mouse
        let screen = anchor.flatMap { a in NSScreen.screens.first { $0.frame.intersects(a) } }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let vf = screen.visibleFrame
        var x = (anchor?.midX ?? vf.midX) - size.width / 2
        x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
        let y = (anchor.map { $0.minY } ?? vf.maxY) - size.height - 6
        p.setFrameOrigin(NSPoint(x: x, y: y))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 }
        panel = p

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(kind == .failure ? 3.5 : 2.2))
            guard !Task.isCancelled, let self, let p = self.panel else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.3; p.animator().alphaValue = 0 }
            if self.panel === p { p.orderOut(nil); self.panel = nil }
        }
    }
}

private struct HUDView: View {
    let title: String
    let detail: String?
    let kind: HUD.Kind

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 320, alignment: .leading)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
        .padding(10)   // room for the shadow
    }

    private var icon: String {
        switch kind { case .success: "checkmark.circle.fill"; case .info: "link.circle.fill"; case .failure: "exclamationmark.circle.fill" }
    }
    private var color: Color {
        switch kind { case .success: .green; case .info: .accentColor; case .failure: .orange }
    }
}
