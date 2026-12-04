import Foundation

public enum ItemCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case login
    case password
    case apiCredential
    case secureNote
    case sshKey

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .login: return "ログイン"
        case .password: return "パスワード"
        case .apiCredential: return "APIクレデンシャル"
        case .secureNote: return "セキュアノート"
        case .sshKey: return "SSH キー"
        }
    }

    public var symbolName: String {
        switch self {
        case .login: return "person.crop.circle"
        case .password: return "key"
        case .apiCredential: return "chevron.left.forwardslash.chevron.right"
        case .secureNote: return "note.text"
        case .sshKey: return "terminal"
        }
    }
}

public struct CustomField: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var value: String
    public var concealed: Bool

    public init(id: UUID = UUID(), label: String, value: String, concealed: Bool = true) {
        self.id = id
        self.label = label
        self.value = value
        self.concealed = concealed
    }
}

public struct PasswordHistoryEntry: Codable, Hashable, Sendable {
    public var value: String
    public var replacedAt: Date

    public init(value: String, replacedAt: Date) {
        self.value = value
        self.replacedAt = replacedAt
    }
}

public struct Item: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var category: ItemCategory
    public var title: String
    public var username: String
    public var password: String
    public var urls: [String]
    public var notes: String
    public var totp: String
    public var customFields: [CustomField]
    public var tags: [String]
    public var favorite: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var passwordChangedAt: Date?
    public var passwordHistory: [PasswordHistoryEntry]
    public var archivedAt: Date?

    public static let maxHistory = 20

    public init(
        id: UUID = UUID(),
        category: ItemCategory,
        title: String,
        username: String = "",
        password: String = "",
        urls: [String] = [],
        notes: String = "",
        totp: String = "",
        customFields: [CustomField] = [],
        tags: [String] = [],
        favorite: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        passwordChangedAt: Date? = nil,
        passwordHistory: [PasswordHistoryEntry] = [],
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.username = username
        self.password = password
        self.urls = urls
        self.notes = notes
        self.totp = totp
        self.customFields = customFields
        self.tags = tags
        self.favorite = favorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.passwordChangedAt = passwordChangedAt ?? (password.isEmpty ? nil : createdAt)
        self.passwordHistory = passwordHistory
        self.archivedAt = archivedAt
    }

    public var isArchived: Bool { archivedAt != nil }

    public var primaryURL: URL? {
        urls.lazy.compactMap { URL(string: $0) }.first
    }

    public var subtitle: String {
        if !username.isEmpty { return username }
        if let host = primaryURL?.host { return host }
        return category.displayName
    }

    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        let haystacks = [title, username] + urls + tags + customFields.map(\.label)
        return haystacks.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    public func value(forField name: String) -> String? {
        if let exact = customFields.first(where: { $0.label == name }) {
            return exact.value
        }
        switch name.lowercased() {
        case "password", "credential", "private-key", "private key", "private_key":
            return password
        case "public-key", "public key", "public_key", "publickey":
            return sshKey?.authorizedKey
        case "username":
            return username
        case "notes", "note":
            return notes
        case "url", "website":
            return urls.first ?? ""
        default:
            return customFields.first { $0.label.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    public mutating func applyEdit(from edited: Item, at date: Date) {
        if edited.password != password {
            if !password.isEmpty {
                passwordHistory.insert(PasswordHistoryEntry(value: password, replacedAt: date), at: 0)
                if passwordHistory.count > Item.maxHistory {
                    passwordHistory.removeLast(passwordHistory.count - Item.maxHistory)
                }
            }
            passwordChangedAt = edited.password.isEmpty ? nil : date
        }
        category = edited.category
        title = edited.title
        username = edited.username
        password = edited.password
        urls = edited.urls.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        notes = edited.notes
        totp = edited.totp
        customFields = edited.customFields
        tags = Array(Set(edited.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()
        favorite = edited.favorite
        updatedAt = date
    }
}

public struct VaultContents: Codable, Equatable, Sendable {
    public var items: [Item]
    public var revision: Int

    public init(items: [Item] = [], revision: Int = 0) {
        self.items = items
        self.revision = revision
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([Item].self, forKey: .items)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }

    public var activeItems: [Item] { items.filter { !$0.isArchived } }
    public var archivedItems: [Item] { items.filter { $0.isArchived } }

    public var allTags: [String] {
        Array(Set(activeItems.flatMap(\.tags))).sorted()
    }

    public func item(id: UUID) -> Item? {
        items.first { $0.id == id }
    }

    public mutating func add(_ item: Item) {
        items.append(item)
    }

    public mutating func update(_ edited: Item, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == edited.id }) else {
            throw VaultError.itemNotFound(edited.id.uuidString)
        }
        items[index].applyEdit(from: edited, at: date)
    }

    public mutating func setArchived(_ id: UUID, _ archived: Bool, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        items[index].archivedAt = archived ? date : nil
        items[index].updatedAt = date
    }

    public mutating func deletePermanently(_ id: UUID) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        items.remove(at: index)
    }

    public func find(_ reference: String) throws -> Item {
        if let uuid = UUID(uuidString: reference), let item = activeItems.first(where: { $0.id == uuid }) {
            return item
        }
        let matches = activeItems.filter { $0.title.caseInsensitiveCompare(reference) == .orderedSame }
        if matches.count > 1 {
            throw VaultError.ambiguousItem(reference, matches.map(\.id.uuidString))
        }
        guard let item = matches.first else {
            throw VaultError.itemNotFound(reference)
        }
        return item
    }
}
