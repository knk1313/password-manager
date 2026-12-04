import Foundation

public enum ItemCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case login
    case password
    case apiCredential
    case secureNote
    case sshKey
    case document
    case creditCard
    case identity
    case database
    case server
    case wifi
    case bankAccount
    case softwareLicense
    case membership
    case identityDocument

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .login: return "ログイン"
        case .password: return "パスワード"
        case .apiCredential: return "APIクレデンシャル"
        case .secureNote: return "セキュアノート"
        case .sshKey: return "SSH キー"
        case .document: return "書類"
        case .creditCard: return "クレジットカード"
        case .identity: return "個人情報"
        case .database: return "データベース"
        case .server: return "サーバー"
        case .wifi: return "Wi-Fi"
        case .bankAccount: return "銀行口座"
        case .softwareLicense: return "ソフトウェアライセンス"
        case .membership: return "会員証"
        case .identityDocument: return "身分証"
        }
    }

    public var symbolName: String {
        switch self {
        case .login: return "person.crop.circle"
        case .password: return "key"
        case .apiCredential: return "chevron.left.forwardslash.chevron.right"
        case .secureNote: return "note.text"
        case .sshKey: return "terminal"
        case .document: return "doc"
        case .creditCard: return "creditcard"
        case .identity: return "person.text.rectangle"
        case .database: return "cylinder.split.1x2"
        case .server: return "server.rack"
        case .wifi: return "wifi"
        case .bankAccount: return "building.columns"
        case .softwareLicense: return "shippingbox"
        case .membership: return "wallet.pass"
        case .identityDocument: return "person.crop.rectangle"
        }
    }

    public var usesPIN: Bool {
        self == .bankAccount || self == .membership
    }

    public var passwordLabel: String {
        switch self {
        case .apiCredential: return "認証情報"
        case .bankAccount, .membership: return "暗証番号"
        default: return "パスワード"
        }
    }
}

public struct CustomField: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var value: String
    public var concealed: Bool
    public var section: String

    public init(id: UUID = UUID(), label: String, value: String, concealed: Bool = true, section: String = "") {
        self.id = id
        self.label = label
        self.value = value
        self.concealed = concealed
        self.section = section
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        value = try container.decode(String.self, forKey: .value)
        concealed = try container.decode(Bool.self, forKey: .concealed)
        section = try container.decodeIfPresent(String.self, forKey: .section) ?? ""
    }
}

public struct FieldGroup: Equatable, Sendable {
    public var section: String
    public var fields: [CustomField]
}

extension Item {
    public var fieldGroups: [FieldGroup] {
        var groups: [FieldGroup] = []
        for field in customFields {
            let name = field.section.trimmingCharacters(in: .whitespaces)
            if let index = groups.firstIndex(where: { $0.section == name }) {
                groups[index].fields.append(field)
            } else if name.isEmpty {
                groups.insert(FieldGroup(section: name, fields: [field]), at: 0)
            } else {
                groups.append(FieldGroup(section: name, fields: [field]))
            }
        }
        return groups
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
    public var expiresAt: Date?
    public var attachments: [Attachment]
    public var signInWith: SignInWith?
    public var passkey: Passkey?
    public var deletedAt: Date?
    public var folderID: UUID?
    public var fieldHistory: [FieldHistoryEntry]
    public var versions: [ItemVersion]
    public var relatedIDs: [UUID]
    public var watchtowerIgnored: [WatchtowerIssue]
    public var autofill: AutofillBehavior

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
        archivedAt: Date? = nil,
        expiresAt: Date? = nil,
        attachments: [Attachment] = [],
        signInWith: SignInWith? = nil,
        passkey: Passkey? = nil,
        deletedAt: Date? = nil,
        folderID: UUID? = nil,
        fieldHistory: [FieldHistoryEntry] = [],
        relatedIDs: [UUID] = [],
        watchtowerIgnored: [WatchtowerIssue] = [],
        autofill: AutofillBehavior = .anywhere,
        versions: [ItemVersion] = []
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
        self.expiresAt = expiresAt
        self.attachments = attachments
        self.signInWith = signInWith
        self.passkey = passkey
        self.deletedAt = deletedAt
        self.folderID = folderID
        self.fieldHistory = fieldHistory
        self.relatedIDs = relatedIDs
        self.watchtowerIgnored = watchtowerIgnored
        self.autofill = autofill
        self.versions = versions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        category = try container.decode(ItemCategory.self, forKey: .category)
        title = try container.decode(String.self, forKey: .title)
        username = try container.decode(String.self, forKey: .username)
        password = try container.decode(String.self, forKey: .password)
        urls = try container.decode([String].self, forKey: .urls)
        notes = try container.decode(String.self, forKey: .notes)
        totp = try container.decode(String.self, forKey: .totp)
        customFields = try container.decode([CustomField].self, forKey: .customFields)
        tags = try container.decode([String].self, forKey: .tags)
        favorite = try container.decode(Bool.self, forKey: .favorite)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        passwordChangedAt = try container.decodeIfPresent(Date.self, forKey: .passwordChangedAt)
        passwordHistory = try container.decode([PasswordHistoryEntry].self, forKey: .passwordHistory)
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        attachments = try container.decodeIfPresent([Attachment].self, forKey: .attachments) ?? []
        signInWith = try container.decodeIfPresent(SignInWith.self, forKey: .signInWith)
        passkey = try container.decodeIfPresent(Passkey.self, forKey: .passkey)
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        fieldHistory = try container.decodeIfPresent([FieldHistoryEntry].self, forKey: .fieldHistory) ?? []
        relatedIDs = try container.decodeIfPresent([UUID].self, forKey: .relatedIDs) ?? []
        let ignored = try container.decodeIfPresent([String].self, forKey: .watchtowerIgnored) ?? []
        watchtowerIgnored = ignored.compactMap(WatchtowerIssue.init(rawValue:))
        let behavior = try container.decodeIfPresent(String.self, forKey: .autofill) ?? ""
        autofill = AutofillBehavior(rawValue: behavior) ?? .anywhere
        versions = try container.decodeIfPresent([ItemVersion].self, forKey: .versions) ?? []
    }

    public var isArchived: Bool { archivedAt != nil }
    public var isDeleted: Bool { deletedAt != nil }
    public var isActive: Bool { archivedAt == nil && deletedAt == nil }

    public var purgeDate: Date? {
        deletedAt.map { $0.addingTimeInterval(VaultContents.trashRetention) }
    }

    public var primaryURL: URL? {
        urls.lazy.compactMap { URL(string: $0) }.first
    }

    public var subtitle: String {
        if let summary = formSummary { return summary }
        if let signInWith { return signInWith.displayText }
        if !username.isEmpty { return username }
        if let host = primaryURL?.host { return host }
        return category.displayName
    }

    public func matches(_ query: String) -> Bool {
        SearchQuery(query).matches(self)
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
        case "connection-url", "接続url":
            return databaseURL
        default:
            return customFields.first { $0.label.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    public mutating func applyEdit(from edited: Item, at date: Date) {
        let before = ItemVersion(of: self, replacedAt: date)
        if edited.password != password {
            if !password.isEmpty {
                passwordHistory.insert(PasswordHistoryEntry(value: password, replacedAt: date), at: 0)
                if passwordHistory.count > Item.maxHistory {
                    passwordHistory.removeLast(passwordHistory.count - Item.maxHistory)
                }
            }
            passwordChangedAt = edited.password.isEmpty ? nil : date
        }
        recordReplacedValues(comparedWith: edited, at: date)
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
        attachments = edited.attachments
        passkey = edited.passkey
        folderID = edited.folderID
        signInWith = edited.signInWith.flatMap { $0.account.isEmpty && $0.provider == .other ? nil : $0 }
        expiresAt = edited.expiresAt
        watchtowerIgnored = edited.watchtowerIgnored
        autofill = edited.autofill
        if category == .creditCard, let expiry = CardExpiry(parsing: value(forField: ItemTemplate.cardExpiry) ?? "") {
            expiresAt = expiry.firstDayAfter
        }
        if category == .identityDocument, let expiry = Expiry.parse(templateValue(ItemTemplate.documentExpiry)) {
            expiresAt = expiry
        }
        recordVersion(before)
        updatedAt = date
    }
}

public struct VaultContents: Codable, Equatable, Sendable {
    public var items: [Item]
    public var revision: Int
    public var envMounts: [EnvMount]
    public var folders: [Folder]
    public var removed: [Tombstone]
    public var generated: [GeneratedPassword]

    public init(items: [Item] = [], revision: Int = 0, envMounts: [EnvMount] = [], folders: [Folder] = [], removed: [Tombstone] = [], generated: [GeneratedPassword] = []) {
        self.items = items
        self.revision = revision
        self.envMounts = envMounts
        self.folders = folders
        self.removed = removed
        self.generated = generated
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([Item].self, forKey: .items)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        envMounts = try container.decodeIfPresent([EnvMount].self, forKey: .envMounts) ?? []
        folders = try container.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        removed = try container.decodeIfPresent([Tombstone].self, forKey: .removed) ?? []
        generated = try container.decodeIfPresent([GeneratedPassword].self, forKey: .generated) ?? []
    }

    public static let trashRetention: TimeInterval = 30 * 24 * 60 * 60

    public var activeItems: [Item] { items.filter(\.isActive) }
    public var archivedItems: [Item] { items.filter { $0.isArchived && !$0.isDeleted } }
    public var deletedItems: [Item] {
        items.filter(\.isDeleted).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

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
        var updated = items[index]
        updated.applyEdit(from: edited, at: date)
        var next = self
        next.items[index] = updated
        try next.checkAttachmentLimits()
        items[index] = updated
    }

    public var attachmentBytes: Int {
        items.reduce(0) { total, item in total + item.attachments.reduce(0) { $0 + $1.data.count } }
    }

    public func checkAttachmentLimits() throws {
        for item in items {
            for attachment in item.attachments where attachment.data.count > Attachment.maxBytes {
                throw AttachmentError.tooLarge(attachment.name)
            }
        }
        if attachmentBytes > Attachment.maxTotalBytes { throw AttachmentError.vaultFull }
    }

    public mutating func attach(name: String, data: Data, to id: UUID, at date: Date = Date()) throws -> Attachment {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        let attachment = try Attachment(name: name, data: data, addedAt: date)
        guard !items[index].attachments.contains(where: { $0.name == attachment.name }) else {
            throw AttachmentError.duplicate(attachment.name)
        }
        var next = self
        next.items[index].attachments.append(attachment)
        next.items[index].updatedAt = date
        try next.checkAttachmentLimits()
        self = next
        return attachment
    }

    public mutating func detach(named name: String, from id: UUID, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        guard let position = items[index].attachments.firstIndex(where: { $0.name == name }) else {
            throw AttachmentError.notFound(name)
        }
        items[index].attachments.remove(at: position)
        items[index].updatedAt = date
    }

    public mutating func setArchived(_ id: UUID, _ archived: Bool, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        items[index].archivedAt = archived ? date : nil
        items[index].updatedAt = date
    }

    public mutating func deletePermanently(_ id: UUID, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        items.remove(at: index)
        recordRemoval([id], at: date)
    }

    public mutating func moveToTrash(_ id: UUID, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        guard !items[index].isDeleted else { return }
        items[index].deletedAt = date
        items[index].favorite = false
        purgeTrash(at: date)
    }

    public mutating func restoreFromTrash(_ id: UUID, at date: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id && $0.isDeleted }) else {
            throw VaultError.itemNotFound(id.uuidString)
        }
        items[index].deletedAt = nil
        items[index].updatedAt = date
    }

    @discardableResult
    public mutating func emptyTrash(at date: Date = Date()) -> Int {
        let gone = items.filter(\.isDeleted).map(\.id)
        items.removeAll(where: \.isDeleted)
        recordRemoval(gone, at: date)
        return gone.count
    }

    public func expiredTrash(at date: Date) -> [Item] {
        items.filter { item in item.purgeDate.map { $0 <= date } ?? false }
    }

    @discardableResult
    public mutating func purgeTrash(at date: Date) -> Int {
        let expired = Set(expiredTrash(at: date).map(\.id))
        items.removeAll { expired.contains($0.id) }
        recordRemoval(Array(expired), at: date)
        return expired.count
    }

    public func findInTrash(_ reference: String) throws -> Item {
        try lookup(reference, in: deletedItems)
    }

    public func find(_ reference: String) throws -> Item {
        try lookup(reference, in: activeItems)
    }

    func lookup(_ reference: String, in pool: [Item]) throws -> Item {
        if let uuid = UUID(uuidString: reference), let item = pool.first(where: { $0.id == uuid }) {
            return item
        }
        var matches = pool.filter { $0.title.caseInsensitiveCompare(reference) == .orderedSame }
        if matches.isEmpty, let path = folderPath(reference) {
            matches = pool.filter { normalizedFolderID($0.folderID) == path.folderID && $0.title.caseInsensitiveCompare(path.title) == .orderedSame }
        }
        if matches.count > 1 {
            throw VaultError.ambiguousItem(reference, matches.map { folders.isEmpty ? $0.id.uuidString : "\(folderName(of: $0))/\($0.title) \($0.id.uuidString)" })
        }
        guard let item = matches.first else {
            throw VaultError.itemNotFound(reference)
        }
        return item
    }
}
