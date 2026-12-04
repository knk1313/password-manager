import Foundation

public struct WatchtowerReport: Equatable, Sendable {
    public var weak: [UUID] = []
    public var reused: [[UUID]] = []
    public var unsecuredWebsites: [UUID] = []
    public var compromised: [UUID] = []
    public var expired: [UUID] = []
    public var expiringSoon: [UUID] = []
    public var expiryText: [UUID: String] = [:]
    public var twoFactorAvailable: [UUID] = []
    public var twoFactorSite: [UUID: String] = [:]
    public var breachedSites: [UUID] = []
    public var siteBreach: [UUID: SiteBreach] = [:]

    public var issueCount: Int {
        Set(weak + reused.flatMap { $0 } + unsecuredWebsites + compromised + expired + expiringSoon + twoFactorAvailable + breachedSites).count
    }

    public func issues(for id: UUID) -> [String] {
        var out: [String] = []
        if expired.contains(id) { out.append("期限切れ" + (expiryText[id].map { "（\($0)）" } ?? "")) }
        if expiringSoon.contains(id) { out.append("期限が近い" + (expiryText[id].map { "（\($0)）" } ?? "")) }
        if compromised.contains(id) { out.append("漏えいしたパスワード") }
        if let breach = siteBreach[id] { out.append("漏えいのあとで変えていない（\(breach.domain)、\(breach.dateText)）") }
        if reused.contains(where: { $0.contains(id) }) { out.append("使い回し") }
        if weak.contains(id) { out.append("弱いパスワード") }
        if unsecuredWebsites.contains(id) { out.append("http のサイト") }
        if let site = twoFactorSite[id] { out.append("2段階認証を使える（\(site)）") }
        return out
    }
}

public enum Watchtower {
    public static func analyze(
        _ items: [Item],
        compromisedPasswords: Set<String> = [],
        twoFactor: TwoFactorDirectory? = nil,
        breaches: BreachedSites? = nil,
        now: Date = Date()
    ) -> WatchtowerReport {
        var report = WatchtowerReport()
        let active = items.filter(\.isActive)
        for item in active.sorted(by: { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }) {
            guard let expiry = item.expiresAt else { continue }
            switch Expiry.status(of: expiry, at: now) {
            case .expired:
                report.expired.append(item.id)
            case .soon(let days):
                report.expiringSoon.append(item.id)
                report.expiryText[item.id] = "あと\(days)日"
            default:
                continue
            }
            if report.expiryText[item.id] == nil { report.expiryText[item.id] = Expiry.format(expiry) }
        }
        var byPassword: [String: [UUID]] = [:]
        for item in active where !item.password.isEmpty && item.category != .secureNote && item.category != .sshKey {
            byPassword[item.password, default: []].append(item.id)
            if item.category.usesPIN { continue }
            if item.category != .apiCredential && PasswordStrength.evaluate(item.password).score < 2 {
                report.weak.append(item.id)
            }
            if compromisedPasswords.contains(item.password) {
                report.compromised.append(item.id)
            }
        }
        report.reused = byPassword.values.filter { $0.count > 1 }.map { $0.sorted { $0.uuidString < $1.uuidString } }
            .sorted { $0[0].uuidString < $1[0].uuidString }
        report.unsecuredWebsites = active.filter { item in
            item.urls.contains { $0.lowercased().hasPrefix("http://") }
        }.map(\.id)
        if let twoFactor {
            for item in active {
                guard let site = twoFactor.site(for: item) else { continue }
                report.twoFactorAvailable.append(item.id)
                report.twoFactorSite[item.id] = site
            }
        }
        if let breaches {
            for item in active {
                guard let breach = breaches.breach(for: item) else { continue }
                report.breachedSites.append(item.id)
                report.siteBreach[item.id] = breach
            }
        }
        return report
    }
}

public enum PwnedPasswords {
    public static let endpoint = "https://api.pwnedpasswords.com/range/"

    public static func rangeRequest(for password: String) -> (prefix: String, suffix: String) {
        let hash = Digest.sha1Hex(Data(password.utf8))
        return (String(hash.prefix(5)), String(hash.dropFirst(5)))
    }

    public static func count(suffix: String, inResponse body: String) -> Int {
        for line in body.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            if parts[0].trimmingCharacters(in: .whitespaces).uppercased() == suffix.uppercased() {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    #if !os(Linux)
    public static func check(_ password: String, session: URLSession = .shared) async throws -> Int {
        let (prefix, suffix) = rangeRequest(for: password)
        var request = URLRequest(url: URL(string: endpoint + prefix)!)
        request.setValue("true", forHTTPHeaderField: "Add-Padding")
        request.setValue("password-manager", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return count(suffix: suffix, inResponse: String(decoding: data, as: UTF8.self))
    }
    #endif
}
