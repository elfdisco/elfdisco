import AppKit
import SwiftUI

/// The finished icon at real Dock size between real system icons, so you can see whether it
/// sits at the same size as its neighbours. This is the check macOS mode exists for.
struct DockStrip: View {
    let icon: CGImage?
    @State private var tile: CGFloat = 64

    /// Real apps, found by bundle ID (paths move between macOS versions, and some are aliases).
    private static let neighbours = ["com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.apple.Notes", "com.apple.systempreferences"]
    private var others: [NSImage] {
        Self.neighbours.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.resolvingSymlinksInPath().path) }
        }
    }

    var body: some View {
        let list = others
        let left = Array(list.prefix(list.count / 2)), right = Array(list.dropFirst(list.count / 2))
        VStack(spacing: 22) {
            Spacer()
            HStack(spacing: tile * 0.12) {
                ForEach(left.indices, id: \.self) { Image(nsImage: left[$0]).resizable().frame(width: tile, height: tile) }
                Group {
                    if let icon { Image(decorative: icon, scale: 1).resizable().interpolation(.high) } else { Color.clear }
                }
                .frame(width: tile, height: tile)
                .overlay(alignment: .bottom) { Circle().fill(.white.opacity(0.75)).frame(width: 4, height: 4).offset(y: tile * 0.12) }
                ForEach(right.indices, id: \.self) { Image(nsImage: right[$0]).resizable().frame(width: tile, height: tile) }
            }
            .padding(.horizontal, tile * 0.16).padding(.vertical, tile * 0.14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: tile * 0.36, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: tile * 0.36, style: .continuous).strokeBorder(.white.opacity(0.18)))

            HStack(spacing: 10) {
                Text("Dock size").foregroundStyle(.white.opacity(0.8))
                Slider(value: $tile, in: 32...128).frame(width: 180).controlSize(.small)
                Text("\(Int(tile)) pt").monospacedDigit().foregroundStyle(.white.opacity(0.8)).frame(width: 48, alignment: .leading)
            }
            .font(.callout)
            .padding(.bottom, 26)
        }
    }
}
