import Foundation

public enum ItemSort: String, CaseIterable, Sendable {
    case title
    case recentlyUsed
    case updated
    case created

    public var label: String {
        switch self {
        case .title: return "名前順"
        case .recentlyUsed: return "最近使った順"
        case .updated: return "更新した順"
        case .created: return "作った順"
        }
    }
}

public struct UsageLog: Codable, Equatable, Sendable {
    public static let maxEntries = 500
    public static let maxApps = 200

    public var vaultID: String?
    public var lastUsed: [UUID: Date]
    public var apps: [String: UUID]

    public init(vaultID: String? = nil, lastUsed: [UUID: Date] = [:], apps: [String: UUID] = [:]) {
        self.vaultID = vaultID
        self.lastUsed = lastUsed
        self.apps = apps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        vaultID = try container.decodeIfPresent(String.self, forKey: .vaultID)
        lastUsed = try container.decode([UUID: Date].self, forKey: .lastUsed)
        apps = try container.decodeIfPresent([String: UUID].self, forKey: .apps) ?? [:]
    }

    public mutating func recordApp(_ bundleID: String, item id: UUID, at date: Date) {
        guard !bundleID.isEmpty else { return }
        record(id, at: date)
        apps[bundleID] = id
        guard apps.count > UsageLog.maxApps else { return }
        let keep = apps.sorted { (lastUsed[$0.value] ?? .distantPast) > (lastUsed[$1.value] ?? .distantPast) }.prefix(UsageLog.maxApps)
        apps = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    public func rememberedItem(forApp bundleID: String?) -> UUID? {
        bundleID.flatMap { apps[$0] }
    }

    public mutating func forgetApp(_ bundleID: String) {
        apps.removeValue(forKey: bundleID)
    }

    public mutating func record(_ id: UUID, at date: Date) {
        lastUsed[id] = date
        guard lastUsed.count > UsageLog.maxEntries else { return }
        let keep = lastUsed.sorted { $0.value > $1.value }.prefix(UsageLog.maxEntries)
        lastUsed = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    public mutating func keepOnly(_ ids: Set<UUID>) {
        lastUsed = lastUsed.filter { ids.contains($0.key) }
        apps = apps.filter { ids.contains($0.value) }
    }

    public func sorted(_ items: [Item], by order: ItemSort) -> [Item] {
        items.sorted { a, b in
            switch order {
            case .title:
                break
            case .recentlyUsed:
                let left = lastUsed[a.id] ?? .distantPast
                let right = lastUsed[b.id] ?? .distantPast
                if left != right { return left > right }
            case .updated:
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            case .created:
                if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
            }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    public func quickAccess(_ items: [Item], query: String, app bundleID: String? = nil) -> [Item] {
        let remembered = rememberedItem(forApp: bundleID)
        return items.sorted { a, b in
            if let remembered, (a.id == remembered) != (b.id == remembered) { return a.id == remembered }
            if query.isEmpty {
                let left = lastUsed[a.id] ?? .distantPast
                let right = lastUsed[b.id] ?? .distantPast
                if left != right { return left > right }
                if a.favorite != b.favorite { return a.favorite }
            } else {
                if a.favorite != b.favorite { return a.favorite }
                let left = lastUsed[a.id] ?? .distantPast
                let right = lastUsed[b.id] ?? .distantPast
                if left != right { return left > right }
            }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    public static func load(from url: URL, vaultID: String) -> UsageLog {
        guard let data = try? Data(contentsOf: url),
              let log = try? JSONDecoder.usage.decode(UsageLog.self, from: data),
              log.vaultID == vaultID
        else { return UsageLog(vaultID: vaultID) }
        return log
    }

    public func encoded() throws -> Data {
        try JSONEncoder.usage.encode(self)
    }
}

extension JSONEncoder {
    static var usage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var usage: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
