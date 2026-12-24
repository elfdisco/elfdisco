import Foundation

/// The IconAuto recipe. Every value is a fraction of the output side, so a small preview and a
/// full-size export look the same. Must match `PRESET` in `icon-auto/index.html` and the table in
/// `icon-auto/design/README.md`; the web tool is the reference.
struct Recipe: Codable, Equatable, Sendable {
    var size: Double      // the artwork's own bounds as a fraction of the canvas
    var zoom: Double      // the picture enlarged inside the icon's outline (1 = as it is)
    var apple: Bool       // cut to Apple's icon outline (iOS and macOS share it); false = keep the picture's own
    var bright: Double    // peak edge-light opacity, at the top
    var even: Double      // how lit the unlit side stays: floor = bright × even
    var angle: Double     // where the light comes from, degrees: 0 top, −45 top-left, 90 right
    var focus: Double     // how tightly the light gathers where it lands (1 wide … 4 a tight glint)
    var far: Double       // a second highlight on the opposite edge (1 = as bright as the near one)
    var thick: Double     // edge-light thickness
    var soft: Double      // edge-light softness
    var shop: Double      // shadow strength
    var shbl: Double      // shadow blur (= 2σ, as canvas shadowBlur)
    var shoff: Double     // shadow drop

    /// Settings saved before a control existed still load; the new control takes its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Recipe.web
        func v(_ k: CodingKeys, _ def: Double) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? def }
        size = try v(.size, d.size); zoom = try v(.zoom, 1); apple = try c.decodeIfPresent(Bool.self, forKey: .apple) ?? true; bright = try v(.bright, d.bright); even = try v(.even, d.even)
        angle = try v(.angle, 0); focus = try v(.focus, 1); far = try v(.far, 0)
        thick = try v(.thick, d.thick); soft = try v(.soft, d.soft); shop = try v(.shop, d.shop); shbl = try v(.shbl, d.shbl); shoff = try v(.shoff, d.shoff)
    }
    init(size: Double, zoom: Double, apple: Bool = true, bright: Double, even: Double, angle: Double = 0, focus: Double = 1, far: Double = 0,
         thick: Double, soft: Double, shop: Double, shbl: Double, shoff: Double) {
        self.size = size; self.zoom = zoom; self.apple = apple; self.bright = bright; self.even = even; self.angle = angle; self.focus = focus; self.far = far
        self.thick = thick; self.soft = soft; self.shop = shop; self.shbl = shbl; self.shoff = shoff
    }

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
