import Foundation

public enum SaveLoginError: Error, Equatable, LocalizedError {
    case badURL
    case emptyPassword
    case tooLong

    public var errorDescription: String? {
        switch self {
        case .badURL: return "このページのログインは保存できない"
        case .emptyPassword: return "パスワード欄が空"
        case .tooLong: return "ユーザー名かパスワードが長すぎる"
        }
    }
}

public enum SaveLoginOutcome: Equatable, Sendable {
    case created(Item)
    case updated(Item)
    case unchanged(Item)

    public var item: Item {
        switch self {
        case .created(let item), .updated(let item), .unchanged(let item): return item
        }
    }

    public var message: String {
        switch self {
        case .created(let item): return "「\(item.title)」を新しく保存した"
        case .updated(let item): return "「\(item.title)」のパスワードを新しくした（前のものは履歴に残る）"
        case .unchanged(let item): return "「\(item.title)」にもう同じパスワードがある"
        }
    }
}

extension VaultContents {
    public static let maxSavedLength = 1024

    public static func siteOrigin(_ pageURL: String) -> (origin: String, title: String)? {
        guard URLMatcher.isFillable(pageURL),
              let components = URLComponents(string: pageURL),
              let scheme = components.scheme?.lowercased(),
              var host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        var origin = "\(scheme)://\(host)"
        if let port = components.port { origin += ":\(port)" }
        let title = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return (origin, title)
    }

    public mutating func saveLogin(pageURL: String, username: String, password: String, at date: Date = Date()) throws -> SaveLoginOutcome {
        guard let site = VaultContents.siteOrigin(pageURL) else { throw SaveLoginError.badURL }
        guard !password.isEmpty else { throw SaveLoginError.emptyPassword }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard user.count <= VaultContents.maxSavedLength, password.count <= VaultContents.maxSavedLength else {
            throw SaveLoginError.tooLong
        }
        let existing = URLMatcher.items(in: self, for: pageURL, forFilling: false).filter {
            $0.category == .login && $0.username.caseInsensitiveCompare(user) == .orderedSame
        }
        if var item = existing.first {
            if item.password == password { return .unchanged(item) }
            item.password = password
            try update(item, at: date)
            return .updated(self.item(id: item.id) ?? item)
        }
        let item = Item(category: .login, title: site.title, username: user, password: password, urls: [site.origin], createdAt: date)
        add(item)
        return .created(item)
    }
}
