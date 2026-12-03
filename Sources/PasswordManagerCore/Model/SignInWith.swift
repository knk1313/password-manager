import Foundation

public enum SignInProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case google
    case apple
    case microsoft
    case github
    case facebook
    case x
    case line
    case yahooJapan
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .google: return "Google"
        case .apple: return "Apple"
        case .microsoft: return "Microsoft"
        case .github: return "GitHub"
        case .facebook: return "Facebook"
        case .x: return "X"
        case .line: return "LINE"
        case .yahooJapan: return "Yahoo! JAPAN"
        case .other: return "ほかのアカウント"
        }
    }

    public var domains: [String] {
        switch self {
        case .google: return ["google.com", "gmail.com", "youtube.com"]
        case .apple: return ["apple.com", "icloud.com"]
        case .microsoft: return ["microsoft.com", "live.com", "outlook.com", "microsoftonline.com"]
        case .github: return ["github.com"]
        case .facebook: return ["facebook.com"]
        case .x: return ["x.com", "twitter.com"]
        case .line: return ["line.me"]
        case .yahooJapan: return ["yahoo.co.jp"]
        case .other: return []
        }
    }

    public init?(parsing text: String) {
        let key = text.lowercased().filter { $0.isLetter || $0.isNumber }
        switch key {
        case "google", "gmail": self = .google
        case "apple", "appleid", "icloud": self = .apple
        case "microsoft", "ms", "outlook": self = .microsoft
        case "github": self = .github
        case "facebook", "meta": self = .facebook
        case "x", "twitter": self = .x
        case "line": self = .line
        case "yahoo", "yahoojapan", "yahoojp": self = .yahooJapan
        case "other": self = .other
        default: return nil
        }
    }
}

public struct SignInWith: Codable, Hashable, Sendable {
    public var provider: SignInProvider
    public var account: String

    public init(provider: SignInProvider, account: String = "") {
        self.provider = provider
        self.account = account.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init?(parsing text: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard let first = parts.first, let provider = SignInProvider(parsing: first) else { return nil }
        self.init(provider: provider, account: parts.count > 1 ? parts[1] : "")
    }

    public var displayText: String {
        account.isEmpty ? "\(provider.displayName) でサインイン" : "\(provider.displayName)（\(account)）"
    }

    func isProviderLogin(_ item: Item) -> Bool {
        guard item.category == .login, !item.isArchived, item.signInWith == nil, !account.isEmpty,
              item.username.caseInsensitiveCompare(account) == .orderedSame else { return false }
        return item.urls.contains { url in
            guard let host = URL(string: url)?.host?.lowercased() else { return false }
            return provider.domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

public struct SignInAccount: Hashable, Sendable {
    public var signIn: SignInWith
    public var items: [Item]
}

extension VaultContents {
    public func providerLogin(for item: Item) -> Item? {
        guard let signIn = item.signInWith else { return nil }
        return activeItems.first { signIn.isProviderLogin($0) }
    }

    public func itemsSigningIn(with login: Item) -> [Item] {
        activeItems.filter { candidate in
            guard let signIn = candidate.signInWith else { return false }
            return signIn.isProviderLogin(login)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public var signInAccounts: [SignInAccount] {
        var groups: [SignInWith: [Item]] = [:]
        for item in activeItems {
            guard let signIn = item.signInWith else { continue }
            let key = SignInWith(provider: signIn.provider, account: signIn.account.lowercased())
            groups[key, default: []].append(item)
        }
        return groups.map { key, items in
            SignInAccount(signIn: key, items: items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }.sorted { ($0.signIn.provider.displayName, $0.signIn.account) < ($1.signIn.provider.displayName, $1.signIn.account) }
    }

    public func accountSuggestions(for provider: SignInProvider) -> [String] {
        let known = activeItems.compactMap { $0.signInWith?.provider == provider ? $0.signInWith?.account : nil }
        let logins = activeItems.filter { item in
            item.category == .login && item.signInWith == nil && item.urls.contains { url in
                guard let host = URL(string: url)?.host?.lowercased() else { return false }
                return provider.domains.contains { host == $0 || host.hasSuffix("." + $0) }
            }
        }.map(\.username)
        var seen = Set<String>()
        return (logins + known).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
