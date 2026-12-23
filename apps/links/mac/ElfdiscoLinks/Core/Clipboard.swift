import AppKit

/// Reading and writing links on the clipboard, respecting macOS's clipboard privacy rules (macOS 15.4+):
/// apps may be asked permission before they *read* the clipboard, but can always check *whether* it holds
/// a link without reading it. So the panel only reads when that's already allowed, and otherwise offers
/// a button; reading then happens because the person asked for it.
@MainActor
enum Clipboard {
    enum Peek: Equatable {
        case link(String)        // allowed to read, and there's a link
        case hasLinkUnread       // there's a link, but reading would ask permission
        case none
    }

    private static var pb: NSPasteboard { .general }

    /// Whether reading needs no permission prompt (older macOS, or the person chose "Always allow").
    static var canReadSilently: Bool {
        if #available(macOS 15.4, *) { return pb.accessBehavior == .alwaysAllow }
        return true
    }

    /// What's on the clipboard, without causing a permission prompt.
    static func peek() async -> Peek {
        if canReadSilently { return readLink().map(Peek.link) ?? .none }
        if #available(macOS 15.4, *) {
            // a detection-only request: the system answers without handing over the contents
            nonisolated(unsafe) let board = NSPasteboard.general
            if (try? await board.detectedPatterns(for: [\.probableWebURL]))?.contains(\.probableWebURL) == true { return .hasLinkUnread }
            return .none
        }
        return .none
    }

    /// Read a link from the clipboard. Only call this in direct response to the person (a click, the shortcut).
    static func readLink() -> String? { link(from: pb) }

    /// The first web link in a pasteboard: a real URL if there is one, otherwise one found inside text.
    static func link(from pboard: NSPasteboard) -> String? {
        if let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: false]) as? [URL],
           let u = urls.first(where: { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }) {
            return u.absoluteString
        }
        if let s = pboard.string(forType: .string) { return firstLink(in: s) }
        return nil
    }

    /// Finds a web link in text such as "have a look: bbc.co.uk/news". Returns it as written, so the server
    /// adds https:// itself rather than the http:// the system would guess.
    static func firstLink(in text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 8000,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for m in detector.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            guard let url = m.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let r = Range(m.range, in: t) else { continue }
            return String(t[r])
        }
        return nil
    }

    /// Put a short link on the clipboard as both a URL and plain text, so it pastes well everywhere.
    static func write(_ url: String) {
        let item = NSPasteboardItem()
        item.setString(url, forType: .URL)
        item.setString(url, forType: .string)
        pb.clearContents()
        pb.writeObjects([item])
    }
}
