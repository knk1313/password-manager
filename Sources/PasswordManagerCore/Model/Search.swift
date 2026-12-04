import Foundation

public struct SearchQuery: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(String)
        case tag(String)
        case category(ItemCategory)
        case site(String)
        case favorite
        case has(Feature)
    }

    public enum Feature: String, CaseIterable, Sendable {
        case otp, file, passkey, url, expiry
    }

    public struct Term: Equatable, Sendable {
        public var kind: Kind
        public var negated: Bool
    }

    public var terms: [Term]

    public var isEmpty: Bool { terms.isEmpty }

    static let categoryAliases: [String: ItemCategory] = [
        "api": .apiCredential, "token": .apiCredential, "note": .secureNote, "ssh": .sshKey, "doc": .document,
        "card": .creditCard, "address": .identity, "db": .database, "wi-fi": .wifi, "bank": .bankAccount,
        "license": .softwareLicense, "id": .identityDocument,
    ]

    static let featureAliases: [String: Feature] = [
        "totp": .otp, "files": .file, "attachment": .file, "expires": .expiry,
    ]

    public init(_ text: String) {
        terms = SearchQuery.tokens(text).compactMap(SearchQuery.term)
    }

    public static func category(named name: String) -> ItemCategory? {
        let lowered = name.lowercased()
        if let alias = categoryAliases[lowered] { return alias }
        return ItemCategory.allCases.first { $0.rawValue.lowercased() == lowered || $0.displayName.lowercased() == lowered }
    }

    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quoted = false
        for character in text {
            if character == "\"" {
                quoted.toggle()
                continue
            }
            if !quoted && (character == " " || character == "\u{3000}" || character == "\t") {
                if !current.isEmpty { tokens.append(current) }
                current = ""
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    static func term(_ token: String) -> Term? {
        var body = token
        var negated = false
        if body.count > 1, body.hasPrefix("-") {
            negated = true
            body.removeFirst()
        }
        guard let colon = body.firstIndex(of: ":") else {
            return Term(kind: .text(body), negated: negated)
        }
        let key = body[..<colon].lowercased()
        let value = String(body[body.index(after: colon)...])
        let lowered = value.lowercased()
        let kind: Kind?
        switch key {
        case "tag", "タグ":
            kind = value.isEmpty ? nil : .tag(value)
        case "type", "category", "種類":
            kind = category(named: value).map { .category($0) }
        case "url", "site", "サイト":
            kind = value.isEmpty ? nil : .site(value)
        case "is":
            kind = lowered == "favorite" || lowered == "fav" ? .favorite : nil
        case "has":
            kind = (Feature(rawValue: lowered) ?? featureAliases[lowered]).map { .has($0) }
        default:
            kind = nil
        }
        return Term(kind: kind ?? .text(body), negated: negated)
    }

    public func matches(_ item: Item) -> Bool {
        terms.allSatisfy { term in SearchQuery.matches(term.kind, item) != term.negated }
    }

    static func matches(_ kind: Kind, _ item: Item) -> Bool {
        switch kind {
        case .text(let text):
            let haystacks = [item.title, item.username, item.signInWith?.account ?? ""] + item.urls + item.tags
                + item.customFields.map(\.label) + item.attachments.map(\.name)
            return haystacks.contains { $0.localizedCaseInsensitiveContains(text) }
        case .tag(let tag):
            return item.tags.contains { existing in
                existing.caseInsensitiveCompare(tag) == .orderedSame || existing.lowercased().hasPrefix(tag.lowercased() + "/")
            }
        case .category(let category):
            return item.category == category
        case .site(let site):
            return item.urls.contains { $0.localizedCaseInsensitiveContains(site) }
        case .favorite:
            return item.favorite
        case .has(let feature):
            switch feature {
            case .otp: return !item.totp.isEmpty
            case .file: return !item.attachments.isEmpty
            case .passkey: return item.passkey != nil
            case .url: return !item.urls.isEmpty
            case .expiry: return item.expiresAt != nil
            }
        }
    }
}

extension Item {
    public func matches(_ query: SearchQuery) -> Bool {
        query.matches(self)
    }
}
