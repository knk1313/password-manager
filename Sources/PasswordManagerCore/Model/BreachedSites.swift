import Foundation

public struct SiteBreach: Equatable, Sendable {
    public var name: String
    public var title: String
    public var domain: String
    public var breachDate: Date
    public var includesPasswords: Bool

    public init(name: String, title: String, domain: String, breachDate: Date, includesPasswords: Bool) {
        self.name = name
        self.title = title
        self.domain = domain
        self.breachDate = breachDate
        self.includesPasswords = includesPasswords
    }

    public var dateText: String { BreachedSites.dayFormatter.string(from: breachDate) }

    public var summary: String {
        "\(title) で \(dateText) に漏えい" + (includesPasswords ? "（パスワードも）" : "")
    }

    public var page: URL? {
        guard name.allSatisfy({ $0.isLetter || $0.isNumber }) else { return URL(string: BreachedSites.homepage) }
        return URL(string: "\(BreachedSites.homepage)/PwnedWebsites#\(name)")
    }
}

public struct BreachedSitesError: Error, Equatable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public struct BreachedSites: Equatable, Sendable {
    public static let endpoint = "https://haveibeenpwned.com/api/v3/breaches"
    public static let homepage = "https://haveibeenpwned.com"
    public static let source = "Have I Been Pwned"
    public static let license = "CC BY 4.0"
    public static let maxBytes = 32 * 1024 * 1024
    public static let maxAge: TimeInterval = 7 * 24 * 3600

    public var sites: [String: SiteBreach]

    public init(breaches: [SiteBreach]) {
        var sites: [String: SiteBreach] = [:]
        for breach in breaches {
            guard let key = TwoFactorDirectory.normalize(breach.domain) else { continue }
            if let existing = sites[key], existing.breachDate >= breach.breachDate { continue }
            sites[key] = breach
        }
        self.sites = sites
    }

    struct Entry: Decodable {
        var Name: String?
        var Title: String?
        var Domain: String?
        var BreachDate: String?
        var DataClasses: [String]?
        var IsVerified: Bool?
        var IsFabricated: Bool?
        var IsSpamList: Bool?
        var IsRetired: Bool?
        var IsMalware: Bool?
        var IsStealerLog: Bool?
    }

    static var dayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    public init(parsing data: Data) throws {
        guard data.count <= BreachedSites.maxBytes else {
            throw BreachedSitesError(reason: "漏えいしたサイトの一覧が大きすぎる")
        }
        let entries: [Entry]
        do {
            entries = try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            throw BreachedSitesError(reason: "漏えいしたサイトの一覧を読めなかった")
        }
        guard !entries.isEmpty else { throw BreachedSitesError(reason: "漏えいしたサイトの一覧が空") }
        let formatter = BreachedSites.dayFormatter
        self.init(breaches: entries.compactMap { entry in
            guard entry.IsVerified == true,
                  entry.IsFabricated != true, entry.IsSpamList != true, entry.IsRetired != true,
                  entry.IsMalware != true, entry.IsStealerLog != true,
                  let name = entry.Name, let domain = entry.Domain, !domain.isEmpty,
                  let dateText = entry.BreachDate, let date = formatter.date(from: String(dateText.prefix(10)))
            else { return nil }
            return SiteBreach(
                name: name,
                title: entry.Title ?? name,
                domain: domain,
                breachDate: date,
                includesPasswords: entry.DataClasses?.contains("Passwords") ?? false
            )
        })
    }

    public func breach(forHost host: String) -> SiteBreach? {
        guard var candidate = TwoFactorDirectory.normalize(host) else { return nil }
        while true {
            if let breach = sites[candidate] { return breach }
            guard let dot = candidate.firstIndex(of: ".") else { return nil }
            let rest = String(candidate[candidate.index(after: dot)...])
            guard rest.contains(".") else { return nil }
            candidate = rest
        }
    }

    public func breach(for item: Item) -> SiteBreach? {
        guard item.category == .login, item.isActive, !item.password.isEmpty else { return nil }
        let changed = item.passwordChangedAt ?? item.createdAt
        for text in item.urls {
            guard let parsed = URLMatcher.parse(text), parsed.scheme == "https" || parsed.scheme == "http" else { continue }
            if let breach = breach(forHost: parsed.host), changed < breach.breachDate { return breach }
        }
        return nil
    }
}
