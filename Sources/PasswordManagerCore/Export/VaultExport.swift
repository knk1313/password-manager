import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case csv
    case json

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .csv: return "CSV（ほかのパスワードマネージャーへ）"
        case .json: return "JSON（添付も含めてすべて）"
        }
    }

    public var fileExtension: String { rawValue }
}

public struct VaultExportResult: Equatable, Sendable {
    public var data: Data
    public var itemCount: Int
    public var attachmentsLeftOut: Int

    public var summary: String {
        var text = "\(itemCount)件を書き出した"
        if attachmentsLeftOut > 0 {
            text += "（添付ファイル \(attachmentsLeftOut)個は CSV に入らないので、JSON で書き出す）"
        }
        return text + "。パスワードが平文で入っているので、使い終わったら消す"
    }
}

public struct ExportFileError: Error, Equatable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { reason }
}

public enum VaultExport {
    public static let jsonFormatName = "password-manager-export"
    public static let csvHeader = ["title", "url", "username", "password", "otpauth", "notes", "tags", "favorite", "archived", "type"]

    public static func export(_ contents: VaultContents, as format: ExportFormat, at date: Date = Date()) throws -> VaultExportResult {
        switch format {
        case .csv: return csv(contents)
        case .json: return try json(contents, at: date)
        }
    }

    static func csvType(_ category: ItemCategory) -> String {
        category == .secureNote ? "note" : category.rawValue
    }

    static func csvNotes(_ item: Item) -> String {
        guard !item.customFields.isEmpty else { return item.notes }
        let fields = item.customFields.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
        return item.notes.isEmpty ? fields : item.notes + "\n\n" + fields
    }

    static func quote(_ field: String) -> String {
        "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func csv(_ contents: VaultContents) -> VaultExportResult {
        var lines = [csvHeader.map(quote).joined(separator: ",")]
        var leftOut = 0
        let exported = contents.items.filter { !$0.isDeleted }
        for item in exported {
            leftOut += item.attachments.count
            let row = [
                item.title,
                item.urls.joined(separator: ","),
                item.username,
                item.password,
                item.totp,
                csvNotes(item),
                item.tags.joined(separator: ","),
                item.favorite ? "true" : "false",
                item.isArchived ? "true" : "false",
                csvType(item.category),
            ]
            lines.append(row.map(quote).joined(separator: ","))
        }
        let text = lines.joined(separator: "\n") + "\n"
        return VaultExportResult(data: Data(text.utf8), itemCount: exported.count, attachmentsLeftOut: leftOut)
    }

    struct Envelope: Codable {
        var format: String
        var version: Int
        var exportedAt: Date
        var items: [Item]
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func json(_ contents: VaultContents, at date: Date = Date()) throws -> VaultExportResult {
        let exported = contents.items.filter { !$0.isDeleted }
        let envelope = Envelope(format: jsonFormatName, version: 1, exportedAt: date, items: exported)
        let data = try encoder().encode(envelope)
        return VaultExportResult(data: data, itemCount: exported.count, attachmentsLeftOut: 0)
    }

    public static func items(fromJSON data: Data) throws -> [Item] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: Envelope
        do {
            envelope = try decoder.decode(Envelope.self, from: data)
        } catch {
            throw ExportFileError(reason: "このアプリが書き出した JSON ではない")
        }
        guard envelope.format == jsonFormatName else { throw ExportFileError(reason: "このアプリが書き出した JSON ではない") }
        guard envelope.version == 1 else { throw ExportFileError(reason: "新しい版のアプリが書き出した JSON なので読めない") }
        return envelope.items
    }

    @discardableResult
    public static func merge(_ items: [Item], into contents: inout VaultContents) throws -> (added: Int, existing: Int) {
        var next = contents
        var added = 0
        var existing = 0
        for item in items {
            if next.item(id: item.id) != nil {
                existing += 1
            } else {
                next.add(item)
                added += 1
            }
        }
        try next.checkAttachmentLimits()
        contents = next
        return (added, existing)
    }
}
