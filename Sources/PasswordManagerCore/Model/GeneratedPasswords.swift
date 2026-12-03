import Foundation

public struct GeneratedPassword: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var value: String
    public var createdAt: Date
    public var site: String?

    public init(id: UUID = UUID(), value: String, createdAt: Date, site: String? = nil) {
        self.id = id
        self.value = value
        self.createdAt = createdAt
        self.site = site
    }

    public static func siteName(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        if let host = URL(string: withScheme)?.host, !host.isEmpty {
            return host.lowercased()
        }
        return trimmed
    }
}

extension VaultContents {
    public static let generatedLimit = 50
    public static let generatedRetention: TimeInterval = 30 * 24 * 60 * 60

    @discardableResult
    public mutating func rememberGenerated(_ value: String, site: String? = nil, now: Date = Date()) -> GeneratedPassword? {
        guard !value.isEmpty else { return nil }
        let name = site.flatMap(GeneratedPassword.siteName)
        if let index = generated.firstIndex(where: { $0.value == value }) {
            if generated[index].site == nil { generated[index].site = name }
            let entry = generated[index]
            pruneGenerated(now: now)
            return entry
        }
        let entry = GeneratedPassword(value: value, createdAt: now, site: name)
        generated.insert(entry, at: 0)
        pruneGenerated(now: now)
        return entry
    }

    public mutating func pruneGenerated(now: Date = Date()) {
        generated.removeAll { $0.createdAt < now.addingTimeInterval(-Self.generatedRetention) }
        sortAndTrimGenerated()
    }

    mutating func sortAndTrimGenerated() {
        generated.sort { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
        if generated.count > Self.generatedLimit {
            generated.removeLast(generated.count - Self.generatedLimit)
        }
    }

    public mutating func forgetGenerated(_ ids: [UUID], at date: Date = Date()) {
        let gone = Set(ids).intersection(generated.map(\.id))
        guard !gone.isEmpty else { return }
        generated.removeAll { gone.contains($0.id) }
        recordRemoval(Array(gone), at: date)
    }

    public mutating func forgetAllGenerated(at date: Date = Date()) {
        forgetGenerated(generated.map(\.id), at: date)
    }

    public func isSaved(_ entry: GeneratedPassword) -> Bool {
        items.contains { item in
            !item.isDeleted && (item.password == entry.value || item.passwordHistory.contains { $0.value == entry.value })
        }
    }

    public func loginDraft(from entry: GeneratedPassword, now: Date = Date()) -> Item {
        Item(
            category: .login,
            title: entry.site ?? "新しいログイン",
            password: entry.value,
            urls: entry.site.map { ["https://\($0)"] } ?? [],
            createdAt: now
        )
    }
}
