import AppKit
import Observation
import Network
import ServiceManagement
import Supabase

/// The app's state, shared by the panel, the shortcut, the Services menu and Shortcuts.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Status: Equatable { case starting, signedOut, noAccess, ready, offline, failed(String) }

    let api = LinksAPI()
    private(set) var status: Status = .starting
    private(set) var email: String?
    private(set) var account: Account?
    private(set) var recents: [ShortLink] = []
    private var hosts: [UUID: String] = [:]
    /// set briefly after a link is made, so the list can highlight it
    var justMade: UUID?

    static let recentCount = 8
    private var lastSeenSent: Date?

    private init() {
        Task { await watchSignIn() }
        watchConnectivity()
    }

    // MARK: sign-in

    /// Reload only when the signed-in person changes. Token refreshes happen quietly in the background.
    /// (A stored session may have an expired token; the first request refreshes it, and if the
    /// account was signed out elsewhere that request fails and we show sign-in.)
    private func watchSignIn() async {
        var loaded: UUID?
        for await (event, session) in api.client.auth.authStateChanges {
            guard [.initialSession, .signedIn, .signedOut, .userUpdated].contains(event) else { continue }
            email = session?.user.email
            guard let user = session?.user.id else { loaded = nil; status = .signedOut; clear(); continue }
            if user != loaded { loaded = user; status = .starting; await refresh() }
        }
    }

    func signIn(email: String, password: String, openAtLogin: Bool) async throws {
        try await api.signIn(email: email, password: password)
        if openAtLogin { setOpenAtLogin(true) }
    }

    func signOut() async {
        await api.signOut()
        status = .signedOut
        clear()
    }

    private func clear() { account = nil; recents = []; hosts = [:] }

    // MARK: data

    func refresh() async {
        do {
            async let a = api.account()
            async let d = api.domains()
            async let r = api.recentLinks(limit: Self.recentCount)
            let (acct, doms, recent) = try await (a, d, r)
            account = acct; hosts = doms; recents = recent
            status = (acct?.plan?.canShorten == true) ? .ready : .noAccess
            if lastSeenSent.map({ Date().timeIntervalSince($0) > 30 * 60 }) ?? true {
                lastSeenSent = Date()
                Task { await api.recordSeen() }
            }
        } catch {
            // Signed out only if the stored sign-in is really gone (the server rejected it and the
            // library deleted it). Failing to *reach* the server, e.g. at startup before Wi-Fi is up,
            // leaves it in place: show "offline" and try again when the network comes back.
            if api.client.auth.currentSession == nil { status = .signedOut; clear(); return }
            if status != .ready { status = .offline }   // keep what's shown if a background refresh fails
        }
    }

    // MARK: reconnecting

    private let network = NWPathMonitor()

    /// Retry whenever the network comes back or the Mac wakes, if we couldn't load before.
    private func watchConnectivity() {
        network.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in await AppModel.shared.retryIfOffline() }
        }
        network.start(queue: .global(qos: .utility))
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))   // Wi-Fi takes a moment to rejoin after sleep
                await AppModel.shared.retryIfOffline()
            }
        }
    }

    func retryIfOffline() async {
        if status == .offline { await refresh() }
    }

    var defaultHost: String {
        account?.domains?.first(where: \.isDefault)?.hostname ?? account?.domains?.first?.hostname ?? Config.fallbackHost
    }
    var canChooseName: Bool { account?.plan?.customSlugs == true }

    func host(of link: ShortLink) -> String { hosts[link.domainId] ?? defaultHost }
    func shortURL(_ link: ShortLink) -> String { "https://\(host(of: link))/\(link.slug)" }
    func shortLabel(_ link: ShortLink) -> String { "\(host(of: link))/\(link.slug)" }

    // MARK: shortening

    struct Result { let link: ShortLink; let reused: Bool }

    /// Make a short link. Without a chosen name, a link already made for the same address is reused,
    /// so pressing the shortcut twice doesn't leave duplicates behind.
    func shorten(_ destination: String, name: String? = nil) async throws -> Result {
        switch status {
        case .signedOut: throw LinksError.signedOut
        case .noAccess: throw LinksError(message: "Short links aren't switched on for this account.")
        case .offline: throw LinksError(message: "Can't reach elfdisco. Check your connection.")
        default: break
        }
        let name = name?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        if name == nil, let existing = recents.first(where: {
            $0.isActive && $0.slugKind == "random" && Self.sameAddress($0.destination, destination)
        }) {
            return Result(link: existing, reused: true)
        }
        let link = try await api.create(destination: destination, slug: name)
        recents.removeAll { $0.id == link.id }
        recents.insert(link, at: 0)
        if recents.count > Self.recentCount { recents.removeLast(recents.count - Self.recentCount) }
        if let a = account {
            account = Account(plan: a.plan, linksThisMonth: (a.linksThisMonth ?? 0) + 1, domains: a.domains)
        }
        justMade = link.id
        Task { try? await Task.sleep(for: .seconds(3)); if justMade == link.id { justMade = nil } }
        return Result(link: link, reused: false)
    }

    /// Shorten and copy in one go (the shortcut, Services menu and Shortcuts all end up here).
    @discardableResult
    func shortenAndCopy(_ destination: String, name: String? = nil) async throws -> Result {
        let r = try await shorten(destination, name: name)
        Clipboard.write(shortURL(r.link))
        return r
    }

    func slugStatus(_ slug: String) async -> SlugStatus? { try? await api.slugStatus(slug) }

    static func sameAddress(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) == nil { t = "https://" + t }
            return t
        }
        return norm(a) == norm(b)
    }

    /// Lower-case, spaces to dashes: the same tidying the website does as you type.
    static func tidyName(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[\\s_]+", with: "-", options: .regularExpression)
    }

    // MARK: open at login

    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setOpenAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { NSLog("open at login: \(error)") }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
