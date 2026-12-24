import SwiftUI

/// The same controls, ranges and groups as the web tool.
struct SettingsPanel: View {
    @Bindable var editor: Editor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(editor.mode == .mac
                     ? "Fits the artwork to Apple's macOS grid (824 of 1024) with the standard shadow, so it matches the icons next to it in the Dock."
                     : "As big as the apps around it on a phone, with an edge light so dark icons hold their shape.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                SettingsGroup("Layout") {
                    SliderRow("Icon size", value: $editor.recipe.size, in: 0.6...1.0) { "\(fmt($0 * 100, 1))%" }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shape").font(.callout).foregroundStyle(.secondary)
                        Picker("Shape", selection: $editor.recipe.apple) {
                            Text("Apple icon").tag(true)
                            Text("As it comes").tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                    SliderRow("Zoom artwork", value: $editor.recipe.zoom, in: 1...1.6, help: "Enlarges the picture inside the icon's outline") { "\(Int(($0 * 100).rounded()))%" }
                }
                SettingsGroup("Edge light") {
                    SliderRow("Brightness", value: $editor.recipe.bright, in: 0...0.7) { "\(Int(($0 * 100).rounded()))%" }
                    SliderRow("Evenness", value: $editor.recipe.even, in: 0...1, help: "How lit the side away from the light stays") { "\(Int(($0 * 100).rounded()))%" }
                    SliderRow("Light angle", value: $editor.recipe.angle, in: -180...180, help: "Where the light comes from: 0° top, −45° top-left, +90° right") { angleLabel($0) }
                    SliderRow("Focus", value: $editor.recipe.focus, in: 1...4, help: "How tightly the light gathers where it lands") { "\(fmt($0, 1))×" }
                    SliderRow("Opposite edge", value: $editor.recipe.far, in: 0...1, help: "A second highlight on the far side, as on Apple's icons") { "\(Int(($0 * 100).rounded()))%" }
                    SliderRow("Thickness", value: $editor.recipe.thick, in: 0.002...0.03) { fmt($0 * 1000, 1) }
                    SliderRow("Softness", value: $editor.recipe.soft, in: 0...0.02) { fmt($0 * 1000, 1) }
                }
                SettingsGroup("Shadow") {
                    SliderRow("Strength", value: $editor.recipe.shop, in: 0...0.6) { "\(Int(($0 * 100).rounded()))%" }
                    SliderRow("Blur", value: $editor.recipe.shbl, in: 0...0.08) { fmt($0 * 1000, 0) }
                    SliderRow("Drop", value: $editor.recipe.shoff, in: 0...0.04) { fmt($0 * 1000, 0) }
                }

                Button("Reset to \(editor.mode == .mac ? "macOS" : "Android / Web") defaults") { editor.reset() }
                    .disabled(editor.isDefault)
                    .frame(maxWidth: .infinity)
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func fmt(_ v: Double, _ places: Int) -> String { String(format: "%.\(places)f", v) }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(.caption.weight(.bold)).tracking(0.8).foregroundStyle(Color.accentColor)
            content
        }
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let help: String?
    let label: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, help: String? = nil,
         label: @escaping (Double) -> String) {
        self.title = title; _value = value; self.range = range; self.help = help; self.label = label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(label(value)).monospacedDigit().fontWeight(.medium)
            }
            .font(.callout)
            Slider(value: $value, in: range).controlSize(.small)
        }
        .help(help ?? title)
    }
}

/// Where the light comes from, in words: "−45° · top-left".
func angleLabel(_ x: Double) -> String {
    let names = ["top", "top-right", "right", "bottom-right", "bottom", "bottom-left", "left", "top-left"]
    let a = Int(x.rounded()), i = ((Int((Double(a) / 45).rounded()) % 8) + 8) % 8
    return "\(a > 0 ? "+" : "")\(a)° · \(names[i])\(a % 45 == 0 ? "" : "-ish")"
}
