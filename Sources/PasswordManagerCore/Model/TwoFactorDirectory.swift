import Foundation

public struct TwoFactorDirectoryError: Error, Equatable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public struct TwoFactorDirectory: Equatable, Sendable {
    public static let endpoint = "https://api.2fa.directory/v4/totp.json"
    public static let source = "2fa.directory"
    public static let maxBytes = 16 * 1024 * 1024
    public static let maxAge: TimeInterval = 7 * 24 * 3600

    public var sites: [String: String]

    public init(sites: [String: String]) {
        var cleaned: [String: String] = [:]
        for (domain, documentation) in sites {
            guard let key = TwoFactorDirectory.normalize(domain) else { continue }
            cleaned[key] = documentation
        }
        self.sites = cleaned
    }

    struct Entry: Decodable {
        var documentation: String?
    }

    public init(parsing data: Data) throws {
        guard data.count <= TwoFactorDirectory.maxBytes else {
            throw TwoFactorDirectoryError(reason: "2段階認証の一覧が大きすぎる")
        }
        let entries: [String: Entry]
        do {
            entries = try JSONDecoder().decode([String: Entry].self, from: data)
        } catch {
            throw TwoFactorDirectoryError(reason: "2段階認証の一覧を読めなかった")
        }
        guard !entries.isEmpty else { throw TwoFactorDirectoryError(reason: "2段階認証の一覧が空") }
        self.init(sites: entries.mapValues { entry in
            guard let link = entry.documentation, TwoFactorDirectory.isSafeLink(link) else { return "" }
            return link
        })
    }

    static func normalize(_ domain: String) -> String? {
        var host = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains("."), !host.contains("/"), !host.contains(":"), !host.contains("@") else { return nil }
        return host
    }

    public static func isSafeLink(_ text: String) -> Bool {
        guard let components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil
        else { return false }
        return true
    }

    public func site(forHost host: String) -> String? {
        guard var candidate = TwoFactorDirectory.normalize(host) else { return nil }
        while true {
            if sites[candidate] != nil { return candidate }
            guard let dot = candidate.firstIndex(of: ".") else { return nil }
            let rest = String(candidate[candidate.index(after: dot)...])
            guard rest.contains(".") else { return nil }
            candidate = rest
        }
    }

    public func site(for item: Item) -> String? {
        guard item.category == .login, !item.isArchived,
              item.totp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        for text in item.urls {
            guard let parsed = URLMatcher.parse(text), parsed.scheme == "https" || parsed.scheme == "http" else { continue }
            if let site = site(forHost: parsed.host) { return site }
        }
        return nil
    }

    public func documentation(for site: String) -> URL? {
        guard let link = sites[site], !link.isEmpty else { return nil }
        return URL(string: link)
    }
}
