import Foundation

/// The IconAuto recipe. Every value is a fraction of the output side, so a small preview and a
/// full-size export look the same. Must match `PRESET` in `icon-auto/index.html` and the table in
/// `icon-auto/design/README.md`; the web tool is the reference.
struct Recipe: Codable, Equatable, Sendable {
    var size: Double      // the artwork's own bounds as a fraction of the canvas
    var zoom: Double      // the picture enlarged inside the icon's outline (1 = as it is)
    var bright: Double    // peak edge-light opacity, at the top
    var even: Double      // how lit the bottom stays: floor = bright × even
    var thick: Double     // edge-light thickness
    var soft: Double      // edge-light softness
    var shop: Double      // shadow strength
    var shbl: Double      // shadow blur (= 2σ, as canvas shadowBlur)
    var shoff: Double     // shadow drop

    /// Android launchers draw other apps' icons edge to edge, so the art is as big as the shadow
    /// allows (about 25 px of margin at 1024, so the shadow fades out before the edge).
    static let web = Recipe(size: 0.95, zoom: 1, bright: 0.30, even: 0.70,
                            thick: 0.006, soft: 0.004, shop: 0.30, shbl: 0.016, shoff: 0.005)
    /// Apple's macOS grid: 824 × 824 body on 1024, standard shadow black 30%, σ 10 px, 10 px down.
    static let mac = Recipe(size: 824.0 / 1024, zoom: 1, bright: 0.26, even: 0.75,
                            thick: 0.006, soft: 0.004, shop: 0.30, shbl: 20.0 / 1024, shoff: 10.0 / 1024)
}

enum Mode: String, Codable, CaseIterable, Identifiable, Sendable {
    case web, mac
    var id: String { rawValue }
    var title: String { self == .web ? "Android / Web" : "macOS" }
    var preset: Recipe { self == .web ? .web : .mac }
}
