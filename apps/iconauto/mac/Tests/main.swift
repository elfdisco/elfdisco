// Command-line check that the Mac renderer matches the web tool.
// Built and run by ../test.sh: renders the test icon in both modes and writes PNGs for comparison.
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: parity <input.png> <outdir>"); exit(2) }
let src = try IconIO.load(URL(fileURLWithPath: args[1]))
Renderer.AppleShape.url = URL(fileURLWithPath: args[1]).deletingLastPathComponent().appendingPathComponent("../../shape/apple-shape.png")
guard Renderer.AppleShape.mask != nil else { print("apple-shape.png not found"); exit(1) }
let out = URL(fileURLWithPath: args[2])
for mode in Mode.allCases {
    let t = Date()
    guard let img = Renderer.render(src.image, box: src.box, side: 1024, recipe: mode.preset, colorSpace: src.colorSpace) else { exit(1) }
    try IconIO.writePNG(img, to: out.appendingPathComponent("mac-\(mode.rawValue)-1024.png"))
    print("\(mode.rawValue): \(String(format: "%.2f", Date().timeIntervalSince(t)))s")
    if mode == .mac { try IconIO.writeICNS(from: img, colorSpace: src.colorSpace, to: out.appendingPathComponent("test.icns")) }
}
// the light turned to the top-left, focused, with a glint on the opposite edge
var light = Recipe.web
light.angle = -45; light.focus = 3; light.far = 0.8; light.even = 0.15; light.bright = 0.45
try IconIO.writePNG(Renderer.render(src.image, box: src.box, side: 1024, recipe: light, colorSpace: src.colorSpace)!,
                    to: out.appendingPathComponent("mac-web-light-1024.png"))
