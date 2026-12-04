import Foundation

public enum RelatedItemsError: Error, Equatable, LocalizedError {
    case sameItem
    case tooMany(String)

    public var errorDescription: String? {
        switch self {
        case .sameItem: return "同じ項目どうしはつなげない"
        case .tooMany(let title): return "\(title) につなげる項目は\(Item.maxRelated)個まで"
        }
    }
}

extension Item {
    public static let maxRelated = 20
}

extension VaultContents {
    public func relatedItems(of id: UUID) -> [Item] {
        guard let item = item(id: id) else { return [] }
        return item.relatedIDs.compactMap { self.item(id: $0) }.filter { !$0.isDeleted }
    }

    public mutating func link(_ first: UUID, _ second: UUID, at date: Date = Date()) throws {
        guard first != second else { throw RelatedItemsError.sameItem }
        guard let a = items.firstIndex(where: { $0.id == first }) else { throw VaultError.itemNotFound(first.uuidString) }
        guard let b = items.firstIndex(where: { $0.id == second }) else { throw VaultError.itemNotFound(second.uuidString) }
        for (index, other) in [(a, second), (b, first)] where !items[index].relatedIDs.contains(other) {
            let live = items[index].relatedIDs.filter { item(id: $0) != nil }
            guard live.count < Item.maxRelated else { throw RelatedItemsError.tooMany(items[index].title) }
        }
        for (index, other) in [(a, second), (b, first)] where !items[index].relatedIDs.contains(other) {
            items[index].relatedIDs = items[index].relatedIDs.filter { item(id: $0) != nil } + [other]
            items[index].updatedAt = date
        }
    }

    public mutating func unlink(_ first: UUID, _ second: UUID, at date: Date = Date()) throws {
        guard let a = items.firstIndex(where: { $0.id == first }) else { throw VaultError.itemNotFound(first.uuidString) }
        guard let b = items.firstIndex(where: { $0.id == second }) else { throw VaultError.itemNotFound(second.uuidString) }
        for (index, other) in [(a, second), (b, first)] where items[index].relatedIDs.contains(other) {
            items[index].relatedIDs.removeAll { $0 == other }
            items[index].updatedAt = date
        }
    }
}
