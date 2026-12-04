import Foundation

public struct ItemVersion: Codable, Hashable, Sendable {
    public var title: String
    public var username: String
    public var urls: [String]
    public var notes: String
    public var tags: [String]
    public var replacedAt: Date

    public init(title: String, username: String = "", urls: [String] = [], notes: String = "", tags: [String] = [], replacedAt: Date) {
        self.title = title
        self.username = username
        self.urls = urls
        self.notes = notes
        self.tags = tags
        self.replacedAt = replacedAt
    }

    public init(of item: Item, replacedAt: Date) {
        self.init(title: item.title, username: item.username, urls: item.urls, notes: item.notes, tags: item.tags, replacedAt: replacedAt)
    }

    public func sameDetails(as other: ItemVersion) -> Bool {
        title == other.title && username == other.username && urls == other.urls && notes == other.notes && tags == other.tags
    }

    public func changes(comparedWith item: Item) -> [String] {
        var labels: [String] = []
        if title != item.title { labels.append("タイトル") }
        if username != item.username { labels.append("ユーザー名") }
        if urls != item.urls { labels.append("URL") }
        if notes != item.notes { labels.append("メモ") }
        if tags != item.tags { labels.append("タグ") }
        return labels
    }
}

extension Item {
    public static let maxVersions = 20

    mutating func recordVersion(_ before: ItemVersion) {
        guard !before.sameDetails(as: ItemVersion(of: self, replacedAt: before.replacedAt)) else { return }
        versions.insert(before, at: 0)
        if versions.count > Item.maxVersions {
            versions.removeLast(versions.count - Item.maxVersions)
        }
    }

    public func restoring(_ version: ItemVersion) -> Item {
        var edited = self
        edited.title = version.title
        edited.username = version.username
        edited.urls = version.urls
        edited.notes = version.notes
        edited.tags = version.tags
        return edited
    }

    mutating func keepLosingVersions(of loser: Item) {
        let current = ItemVersion(of: self, replacedAt: lastChange)
        var added: [ItemVersion] = []
        for version in [ItemVersion(of: loser, replacedAt: lastChange)] + loser.versions
        where !version.sameDetails(as: current) && !(added + versions).contains(where: { $0.sameDetails(as: version) }) {
            added.append(version)
        }
        let ordered: [(offset: Int, element: ItemVersion)] = Array((added + versions).enumerated())
        let sorted: [(offset: Int, element: ItemVersion)] = ordered.sorted { a, b in
            a.element.replacedAt != b.element.replacedAt ? a.element.replacedAt > b.element.replacedAt : a.offset < b.offset
        }
        versions = sorted.map { $0.element }
        if versions.count > Item.maxVersions {
            versions.removeLast(versions.count - Item.maxVersions)
        }
    }
}
