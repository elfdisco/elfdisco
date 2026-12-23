import SwiftUI

/// The same controls, ranges and groups as the web tool.
struct SettingsPanel: View {
    @Bindable var editor: Editor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(editor.mode == .mac
                     ? "Fits the artwork to Apple's macOS grid (824 of 1024) with the standard shadow, so it matches the icons next to it in the Dock."
                     : "Light padding plus an edge light, so dark icons hold their shape on any launcher.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                SettingsGroup("Layout") {
                    SliderRow("Icon size", value: $editor.recipe.size, in: 0.6...1.0) { "\(fmt($0 * 100, 1))%" }
                }
                SettingsGroup("Edge light") {
                    SliderRow("Brightness", value: $editor.recipe.bright, in: 0...0.7) { "\(Int(($0 * 100).rounded()))%" }
                    SliderRow("Evenness", value: $editor.recipe.even, in: 0...1, help: "How lit the dimmer side stays") { "\(Int(($0 * 100).rounded()))%" }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Direction").font(.callout).foregroundStyle(.secondary)
                        Picker("Direction", selection: $editor.recipe.diagonal) {
                            Text("From top").tag(false)
                            Text("Diagonal").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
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
