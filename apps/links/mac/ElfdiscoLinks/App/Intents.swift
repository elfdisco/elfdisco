import AppIntents
import Foundation

/// "Shorten Link" for the Shortcuts app and Spotlight, so links can be shortened from automations
/// (e.g. a Shortcut that shortens the current Safari tab).
struct ShortenLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Shorten Link"
    static let description = IntentDescription("Makes an elfdisco short link and copies it to the clipboard.")
    static let openAppWhenRun = false

    @Parameter(title: "Link", inputConnectionBehavior: .connectToPreviousIntentResult)
    var link: URL

    @Parameter(title: "Name", description: "Leave empty for a random name.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Shorten \(\.$link)") { \.$name }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let model = AppModel.shared
        while model.status == .starting { try await Task.sleep(for: .milliseconds(100)) }
        do {
            let r = try await model.shortenAndCopy(link.absoluteString, name: name)
            let url = URL(string: model.shortURL(r.link))!
            return .result(value: url, dialog: "Copied \(model.shortLabel(r.link))")
        } catch {
            throw LinksError(error)
        }
    }
}

struct LinksShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShortenLinkIntent(),
                    phrases: ["Shorten a link with \(.applicationName)", "Make a short link with \(.applicationName)"],
                    shortTitle: "Shorten Link",
                    systemImageName: "link")
    }
}
