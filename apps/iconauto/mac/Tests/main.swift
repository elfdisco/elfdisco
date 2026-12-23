// Command-line check that the Mac renderer matches the web tool.
// Built and run by ../test.sh: renders the test icon in both modes and writes PNGs for comparison.
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else { print("usage: parity <input.png> <outdir>"); exit(2) }
let src = try IconIO.load(URL(fileURLWithPath: args[1]))
let out = URL(fileURLWithPath: args[2])
for mode in Mode.allCases {
    let t = Date()
    guard let img = Renderer.render(src.image, box: src.box, side: 1024, recipe: mode.preset, colorSpace: src.colorSpace) else { exit(1) }
    try IconIO.writePNG(img, to: out.appendingPathComponent("mac-\(mode.rawValue)-1024.png"))
    print("\(mode.rawValue): \(String(format: "%.2f", Date().timeIntervalSince(t)))s")
    if mode == .mac { try IconIO.writeICNS(from: img, colorSpace: src.colorSpace, to: out.appendingPathComponent("test.icns")) }
}
