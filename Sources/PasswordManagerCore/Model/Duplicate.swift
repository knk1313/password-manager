import Foundation

public enum DuplicateError: Error, Equatable, LocalizedError {
    case titleTaken(String)
    case deleted(String)
    case emptyTitle

    public var errorDescription: String? {
        switch self {
        case .titleTaken(let title): return "同じフォルダに \(title) がもうある"
        case .deleted(let title): return "\(title) は最近削除した項目にある。元に戻してから複製する"
        case .emptyTitle: return "タイトルが空"
        }
    }
}

extension VaultContents {
    func titleIsTaken(_ title: String, inFolder folderID: UUID?) -> Bool {
        items(inFolder: folderID).contains { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    public func copyTitle(for title: String, inFolder folderID: UUID?) -> String {
        let base = "\(title) のコピー"
        if !titleIsTaken(base, inFolder: folderID) { return base }
        var number = 2
        while titleIsTaken("\(base) \(number)", inFolder: folderID) { number += 1 }
        return "\(base) \(number)"
    }

    @discardableResult
    public mutating func duplicate(_ id: UUID, title: String? = nil, at date: Date = Date()) throws -> Item {
        guard let original = item(id: id) else { throw VaultError.itemNotFound(id.uuidString) }
        guard !original.isDeleted else { throw DuplicateError.deleted(original.title) }
        let folderID = normalizedFolderID(original.folderID)
        let newTitle = title?.trimmingCharacters(in: .whitespaces) ?? copyTitle(for: original.title, inFolder: folderID)
        guard !newTitle.isEmpty else { throw DuplicateError.emptyTitle }
        guard !titleIsTaken(newTitle, inFolder: folderID) else { throw DuplicateError.titleTaken(newTitle) }
        var copy = original
        copy.id = UUID()
        copy.title = newTitle
        copy.folderID = folderID
        copy.favorite = false
        copy.createdAt = date
        copy.updatedAt = date
        copy.passwordChangedAt = original.password.isEmpty ? nil : date
        copy.passwordHistory = []
        copy.fieldHistory = []
        copy.versions = []
        copy.archivedAt = nil
        copy.deletedAt = nil
        copy.passkey = nil
        copy.relatedIDs = []
        copy.watchtowerIgnored = []
        copy.customFields = original.customFields.map { field in
            var field = field
            field.id = UUID()
            return field
        }
        copy.attachments = original.attachments.map { attachment in
            var attachment = attachment
            attachment.id = UUID()
            attachment.addedAt = date
            return attachment
        }
        var next = self
        next.items.append(copy)
        try next.checkAttachmentLimits()
        self = next
        return copy
    }
}
