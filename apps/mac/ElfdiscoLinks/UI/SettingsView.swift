import SwiftUI
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Shorten whatever link is on the clipboard, and put the short link there instead.
    static let shortenClipboard = Self("shortenClipboard", initial: .init(.l, modifiers: [.control, .option, .command]))
}

struct SettingsView: View {
    let model: AppModel
    @State private var openAtLogin = AppModel.shared.opensAtLogin

    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Shorten clipboard link:", name: .shortenClipboard)
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in model.setOpenAtLogin(on); openAtLogin = model.opensAtLogin }
            }
            Section {
                LabeledContent("Signed in as", value: model.email ?? "Not signed in")
                if let plan = model.account?.plan {
                    LabeledContent("Plan", value: plan.name)
                    if let left = model.account?.linksLeft, let limit = plan.linksPerMonth {
                        LabeledContent("This month", value: "\(limit - left) of \(limit) links")
                    }
                }
                if model.email != nil {
                    Button("Sign Out") { Task { await model.signOut() } }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { openAtLogin = model.opensAtLogin }
    }
}
