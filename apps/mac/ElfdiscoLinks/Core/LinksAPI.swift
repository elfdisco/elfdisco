import Foundation
import Supabase

/// Everything the app knows about the server lives here. Moving the shortener to its own domain later
/// only changes `dashboardURL`; short-link hostnames always come from the server.
enum Config {
    static let supabaseURL = URL(string: "https://lypbillwjaeghfpjrgnt.supabase.co")!
    static let supabaseKey = "sb_publishable_E8x3dkAa6ewCg78hkrYT0w_S8K7mvb1" // publishable: safe to ship
    static let dashboardURL = URL(string: "https://elfdisco.com/links/")!
    static let fallbackHost = "elfdisco.com"
}

// MARK: - What the server sends back

struct ShortLink: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let domainId: UUID
    let slug: String
    let slugKind: String
    let destination: String
    let title: String?
    let isActive: Bool
    let clickCount: Int
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, slug, destination, title
        case domainId = "domain_id", slugKind = "slug_kind", isActive = "is_active"
        case clickCount = "click_count", createdAt = "created_at"
    }
}

struct Plan: Codable, Sendable, Equatable {
    let id: String
    let name: String
    let canShorten: Bool
    let customSlugs: Bool
    let minCustomSlugLength: Int
    let linksPerMonth: Int?

    enum CodingKeys: String, CodingKey {
        case id, name
        case canShorten = "can_shorten", customSlugs = "custom_slugs"
        case minCustomSlugLength = "min_custom_slug_length", linksPerMonth = "links_per_month"
    }
}

struct Account: Codable, Sendable, Equatable {
    struct Domain: Codable, Sendable, Equatable {
        let hostname: String
        let isDefault: Bool
        enum CodingKeys: String, CodingKey { case hostname, isDefault = "is_default" }
    }
    let plan: Plan?
    let linksThisMonth: Int?
    let domains: [Domain]?
    enum CodingKeys: String, CodingKey { case plan, domains, linksThisMonth = "links_this_month" }

    var linksLeft: Int? {
        guard let limit = plan?.linksPerMonth else { return nil }
        return max(0, limit - (linksThisMonth ?? 0))
    }
}

struct SlugStatus: Codable, Sendable, Equatable {
    let ok: Bool
    let slug: String?
    let problem: String?
    let message: String
}

private struct DomainRow: Codable, Sendable {
    let id: UUID
    let hostname: String
}

// MARK: - Errors people can read

struct LinksError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }

    static let signedOut = LinksError(message: "Sign in to elfdisco Links first.")

    /// Turn whatever went wrong into one sentence. The server's own messages are already written for people.
    init(_ error: Error) {
        if let e = error as? LinksError { self = e; return }
        if let e = error as? PostgrestError { message = e.message; return }
        if error is URLError { message = "Can't reach elfdisco. Check your connection."; return }
        if let e = error as? AuthError {
            switch e {
            case .sessionMissing: message = LinksError.signedOut.message
            case .api(let msg, _, _, _):
                message = msg.localizedCaseInsensitiveContains("invalid login") ? "That email and password don't match." : msg
            default: message = e.localizedDescription
            }
            return
        }
        message = error.localizedDescription
    }
    init(message: String) { self.message = message }
}

// MARK: - The API every surface of the app uses (panel, hotkey, Services menu, Shortcuts)

final class LinksAPI: Sendable {
    let client = SupabaseClient(
        supabaseURL: Config.supabaseURL,
        supabaseKey: Config.supabaseKey,
        options: SupabaseClientOptions(
            auth: .init(
                storage: KeychainLocalStorage(service: "com.elfdisco.links.auth"),
                autoRefreshToken: true,
                emitLocalSessionAsInitialSession: true
            )
        )
    )

    func signIn(email: String, password: String) async throws {
        do { try await client.auth.signIn(email: email, password: password) } catch { throw LinksError(error) }
    }

    func signOut() async {
        try? await client.auth.signOut()
    }

    func account() async throws -> Account? {
        do { return try await client.rpc("shortlink_account").execute().value } catch { throw LinksError(error) }
    }

    func domains() async throws -> [UUID: String] {
        do {
            let rows: [DomainRow] = try await client.from("short_domains").select("id,hostname").execute().value
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.hostname) })
        } catch { throw LinksError(error) }
    }

    func recentLinks(limit: Int) async throws -> [ShortLink] {
        do {
            return try await client.from("short_links").select()
                .order("created_at", ascending: false).limit(limit).execute().value
        } catch { throw LinksError(error) }
    }

    func create(destination: String, slug: String?) async throws -> ShortLink {
        struct Params: Encodable { let p_destination: String; let p_slug: String? }
        do {
            return try await client.rpc("shortlink_create", params: Params(p_destination: destination, p_slug: slug))
                .single().execute().value
        } catch { throw LinksError(error) }
    }

    /// Tells the admin page this account used the Mac app. Failures don't matter.
    func recordSeen() async {
        struct Params: Encodable { let p_app: String }
        _ = try? await client.rpc("record_seen", params: Params(p_app: "mac")).execute()
    }

    func slugStatus(_ slug: String) async throws -> SlugStatus {
        struct Params: Encodable { let p_slug: String }
        do { return try await client.rpc("shortlink_slug_status", params: Params(p_slug: slug)).execute().value }
        catch { throw LinksError(error) }
    }
}
