import Foundation

public struct Tombstone: Codable, Hashable, Sendable {
    public var id: UUID
    public var removedAt: Date

    public init(id: UUID, removedAt: Date) {
        self.id = id
        self.removedAt = removedAt
    }
}

public struct MergeSummary: Equatable, Sendable {
    public var added = 0
    public var updated = 0
    public var removed = 0

    public init(added: Int = 0, updated: Int = 0, removed: Int = 0) {
        self.added = added
        self.updated = updated
        self.removed = removed
    }

    public var isEmpty: Bool { added + updated + removed == 0 }

    public static func + (lhs: MergeSummary, rhs: MergeSummary) -> MergeSummary {
        MergeSummary(added: lhs.added + rhs.added, updated: lhs.updated + rhs.updated, removed: lhs.removed + rhs.removed)
    }

    public var text: String {
        isEmpty ? "変わった項目はない" : "足した項目 \(added)・変わった項目 \(updated)・消した項目 \(removed)"
    }
}

public struct SyncReport: Equatable, Sendable {
    public var copies: [String] = []
    public var summary = MergeSummary()

    public init(copies: [String] = [], summary: MergeSummary = MergeSummary()) {
        self.copies = copies
        self.summary = summary
    }

    public var text: String {
        "別の Mac で保存された版を \(copies.count) 個まとめた（\(summary.text)）"
    }
}

extension Item {
    public var lastChange: Date {
        [updatedAt, deletedAt, archivedAt].compactMap { $0 }.max() ?? updatedAt
    }
}

extension VaultContents {
    public static let tombstoneRetention: TimeInterval = 180 * 24 * 60 * 60

    mutating func recordRemoval(_ ids: [UUID], at date: Date) {
        guard !ids.isEmpty else { return }
        let gone = Set(ids)
        removed.removeAll { gone.contains($0.id) }
        removed += ids.map { Tombstone(id: $0, removedAt: date) }
        removed.removeAll { $0.removedAt < date.addingTimeInterval(-VaultContents.tombstoneRetention) }
    }

    func removal(of id: UUID) -> Date? {
        removed.first { $0.id == id }?.removedAt
    }

    @discardableResult
    public mutating func merge(_ other: VaultContents) -> MergeSummary {
        var summary = MergeSummary()
        var tombstones: [UUID: Date] = [:]
        for stone in removed + other.removed {
            tombstones[stone.id] = max(tombstones[stone.id] ?? .distantPast, stone.removedAt)
        }

        for incoming in other.items {
            if let index = items.firstIndex(where: { $0.id == incoming.id }) {
                let local = items[index]
                guard incoming != local, incoming.lastChange > local.lastChange else { continue }
                var winner = incoming
                winner.keepLosingValues(of: local)
                items[index] = winner
                summary.updated += 1
            } else if let gone = tombstones[incoming.id], gone >= incoming.lastChange {
                continue
            } else {
                items.append(incoming)
                summary.added += 1
            }
        }
        let before = items.count
        items.removeAll { item in tombstones[item.id].map { $0 >= item.lastChange } ?? false }
        summary.removed = before - items.count

        for folder in other.folders where !folders.contains(where: { $0.id == folder.id }) {
            if let gone = tombstones[folder.id], gone >= folder.createdAt { continue }
            folders.append(folder)
        }
        folders.removeAll { folder in
            guard let gone = tombstones[folder.id], gone >= folder.createdAt else { return false }
            return !items.contains { $0.folderID == folder.id && !$0.isDeleted }
        }
        for mount in other.envMounts where !envMounts.contains(where: { $0.path == mount.path }) {
            envMounts.append(mount)
        }
        for entry in other.generated where !generated.contains(where: { $0.id == entry.id }) {
            if tombstones[entry.id] != nil { continue }
            generated.append(entry)
        }
        generated.removeAll { tombstones[$0.id] != nil }
        sortAndTrimGenerated()
        let newest = tombstones.map(\.value).max() ?? .distantPast
        let present = Set(items.map(\.id) + folders.map(\.id))
        removed = tombstones
            .filter { !present.contains($0.key) && $0.value >= newest.addingTimeInterval(-VaultContents.tombstoneRetention) }
            .map { Tombstone(id: $0.key, removedAt: $0.value) }
            .sorted { ($0.removedAt, $0.id.uuidString) < ($1.removedAt, $1.id.uuidString) }
        return summary
    }
}

extension Item {
    mutating func keepLosingValues(of loser: Item) {
        let date = lastChange
        if !loser.password.isEmpty, loser.password != password,
           !passwordHistory.contains(where: { $0.value == loser.password }) {
            passwordHistory.insert(PasswordHistoryEntry(value: loser.password, replacedAt: date), at: 0)
            if passwordHistory.count > Item.maxHistory {
                passwordHistory.removeLast(passwordHistory.count - Item.maxHistory)
            }
        }
        var losing = loser
        losing.fieldHistory = []
        losing.recordReplacedValues(comparedWith: self, at: date)
        for entry in losing.fieldHistory.reversed() where !fieldHistory.contains(where: { $0.label == entry.label && $0.value == entry.value }) {
            fieldHistory.insert(entry, at: 0)
        }
        if fieldHistory.count > Item.maxFieldHistory {
            fieldHistory.removeLast(fieldHistory.count - Item.maxFieldHistory)
        }
        keepLosingVersions(of: loser)
    }
}
