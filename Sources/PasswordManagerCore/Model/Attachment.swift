import Foundation

public enum AttachmentError: Error, Equatable, LocalizedError {
    case badName(String)
    case empty(String)
    case tooLarge(String)
    case vaultFull
    case duplicate(String)
    case notFound(String)
    case ambiguous([String])

    public var errorDescription: String? {
        switch self {
        case .badName(let name): return "ファイル名に使えない: \(name)"
        case .empty(let name): return "空のファイルは入れない: \(name)"
        case .tooLarge(let name): return "\(name) は大きすぎる（1つ\(Attachment.maxBytes / 1024 / 1024) MB まで）"
        case .vaultFull: return "ファイルは保管庫全体で\(Attachment.maxTotalBytes / 1024 / 1024) MB まで"
        case .duplicate(let name): return "同じ名前のファイルがもうある: \(name)"
        case .notFound(let name): return "ファイルが見つからない: \(name)"
        case .ambiguous(let names): return "ファイルが複数ある。名前を渡す: \(names.joined(separator: ", "))"
        }
    }
}

public struct Attachment: Codable, Hashable, Identifiable, Sendable {
    public static let maxBytes = 2 * 1024 * 1024
    public static let maxTotalBytes = 10 * 1024 * 1024

    public var id: UUID
    public var name: String
    public var data: Data
    public var addedAt: Date

    public init(id: UUID = UUID(), name: String, data: Data, addedAt: Date = Date()) throws {
        let cleaned = try Attachment.cleanName(name)
        guard !data.isEmpty else { throw AttachmentError.empty(cleaned) }
        guard data.count <= Attachment.maxBytes else { throw AttachmentError.tooLarge(cleaned) }
        self.id = id
        self.name = cleaned
        self.data = data
        self.addedAt = addedAt
    }

    public static func cleanName(_ name: String) throws -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? ""
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", trimmed.utf8.count <= 255,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == "\\" })
        else { throw AttachmentError.badName(name) }
        return trimmed
    }

    public var sizeText: String { Attachment.sizeText(data.count) }

    public static func sizeText(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        if bytes < 1_000_000 { return String(format: "%.1f KB", Double(bytes) / 1000) }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }
}

extension Item {
    public func attachment(named name: String?) throws -> Attachment {
        guard let name else {
            guard attachments.count == 1 else {
                if attachments.isEmpty { throw AttachmentError.notFound(title) }
                throw AttachmentError.ambiguous(attachments.map(\.name))
            }
            return attachments[0]
        }
        if let exact = attachments.first(where: { $0.name == name }) { return exact }
        let folded = attachments.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard folded.count == 1 else { throw AttachmentError.notFound(name) }
        return folded[0]
    }
}
