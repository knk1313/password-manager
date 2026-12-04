import Foundation

public struct OnePUXError: Error, Equatable, LocalizedError {
    public let reason: String

    public var errorDescription: String? { reason }
}

public struct OnePUXImportedItem: Equatable, Sendable {
    public var item: Item
    public var vaultName: String?
}

public struct OnePUXImportResult: Equatable, Sendable {
    public var items: [OnePUXImportedItem] = []
    public var skippedFiles: [String] = []
}

public enum OnePUXImporter {
    public static let fileExtension = "1pux"

    static let categories: [String: ItemCategory] = [
        "001": .login, "002": .creditCard, "003": .secureNote, "004": .identity, "005": .password,
        "006": .document, "100": .softwareLicense, "101": .bankAccount, "102": .database,
        "103": .identityDocument, "104": .identityDocument, "105": .membership, "106": .identityDocument,
        "107": .membership, "108": .identityDocument, "109": .wifi, "110": .server, "111": .login,
        "112": .apiCredential, "113": .secureNote, "114": .sshKey, "115": .secureNote,
    ]

    public static func importItems(from data: Data, now: Date = Date()) throws -> OnePUXImportResult {
        var archive: ZipArchive?
        let exportData: Data
        if ZipArchive.isZip(data) {
            do {
                let zip = try ZipArchive(data)
                guard let entry = zip.entry(named: "export.data") else {
                    throw OnePUXError(reason: "export.data が入っていない。1Password の「書き出す」で 1PUX を選んだファイルを渡す")
                }
                exportData = try zip.data(for: entry)
                archive = zip
            } catch let error as ZipError {
                throw OnePUXError(reason: error.localizedDescription)
            }
        } else {
            exportData = data
        }
        guard let root = try? JSONSerialization.jsonObject(with: exportData) as? [String: Any],
              let accounts = root["accounts"] as? [[String: Any]]
        else {
            throw OnePUXError(reason: "1PUX の export.data として読めない")
        }
        var result = OnePUXImportResult()
        var usedFiles = Set<String>()
        for account in accounts {
            for vault in account["vaults"] as? [[String: Any]] ?? [] {
                let attrs = vault["attrs"] as? [String: Any] ?? [:]
                let type = attrs["type"] as? String ?? ""
                let name = (attrs["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let vaultName: String? = (type == "P" || name.isEmpty) ? nil : name
                for raw in vault["items"] as? [[String: Any]] ?? [] {
                    let source = (raw["item"] as? [String: Any]) ?? raw
                    if source["state"] as? String == "deleted" { continue }
                    var item = makeItem(source, now: now)
                    if let archive, let details = source["details"] as? [String: Any],
                       let document = details["documentAttributes"] as? [String: Any],
                       let documentID = document["documentId"] as? String, !documentID.isEmpty {
                        let fileName = document["fileName"] as? String ?? documentID
                        if let entry = archive.entries.first(where: { isFile($0.name, of: documentID) }) {
                            usedFiles.insert(entry.name)
                            if entry.size <= Attachment.maxBytes,
                               let bytes = try? archive.data(for: entry, limit: Attachment.maxBytes),
                               let attachment = try? Attachment(name: fileName, data: bytes, addedAt: item.createdAt) {
                                item.attachments.append(attachment)
                            } else {
                                result.skippedFiles.append(fileName)
                            }
                        } else {
                            result.skippedFiles.append(fileName)
                        }
                    }
                    result.items.append(OnePUXImportedItem(item: item, vaultName: vaultName))
                }
            }
        }
        if let archive {
            for entry in archive.entries where entry.name.hasPrefix("files/") && !entry.name.hasSuffix("/") && !usedFiles.contains(entry.name) {
                result.skippedFiles.append(String(entry.name.dropFirst("files/".count)))
            }
        }
        return result
    }

    static func isFile(_ path: String, of documentID: String) -> Bool {
        guard path.hasPrefix("files/") else { return false }
        let name = path.dropFirst("files/".count)
        return name == documentID || name.hasPrefix(documentID + "_")
    }

    static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as Int: return Double(number)
        case let number as Double: return number
        case let number as NSNumber: return number.doubleValue
        default: return nil
        }
    }

    static func date(_ value: Any?) -> Date? {
        guard let number = number(value), number > 0 else { return nil }
        return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
    }

    static func makeItem(_ source: [String: Any], now: Date) -> Item {
        let overview = source["overview"] as? [String: Any] ?? [:]
        let details = source["details"] as? [String: Any] ?? [:]
        let code = source["categoryUuid"] as? String ?? ""
        var username = ""
        var password = ""
        for field in details["loginFields"] as? [[String: Any]] ?? [] {
            let value = field["value"] as? String ?? ""
            switch field["designation"] as? String {
            case "username" where username.isEmpty: username = value
            case "password" where password.isEmpty: password = value
            default: break
            }
        }
        if password.isEmpty, let value = details["password"] as? String { password = value }
        var urls: [String] = []
        for entry in overview["urls"] as? [[String: Any]] ?? [] {
            if let url = entry["url"] as? String, !url.isEmpty, !urls.contains(url) { urls.append(url) }
        }
        if let url = overview["url"] as? String, !url.isEmpty, !urls.contains(url) { urls.insert(url, at: 0) }
        let category = categories[code] ?? (password.isEmpty && username.isEmpty ? .secureNote : (urls.isEmpty && username.isEmpty ? .password : .login))
        let created = date(source["createdAt"]) ?? now
        let updated = date(source["updatedAt"]) ?? created
        var title = (overview["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            title = urls.first.flatMap { URL(string: $0)?.host } ?? (username.isEmpty ? "無題" : username)
        }
        var item = Item(
            category: category,
            title: title,
            username: username,
            password: password,
            urls: urls,
            notes: details["notesPlain"] as? String ?? "",
            tags: (overview["tags"] as? [String] ?? []).filter { !$0.isEmpty },
            favorite: (number(source["favIndex"]) ?? 0) > 0,
            createdAt: created,
            updatedAt: updated,
            archivedAt: source["state"] as? String == "archived" ? now : nil
        )
        item.passwordHistory = (details["passwordHistory"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let value = entry["value"] as? String, !value.isEmpty else { return nil }
            return PasswordHistoryEntry(value: value, replacedAt: date(entry["time"]) ?? created)
        }
        .sorted { $0.replacedAt > $1.replacedAt }
        .prefix(Item.maxHistory)
        .map { $0 }
        for section in details["sections"] as? [[String: Any]] ?? [] {
            let name = (section["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            for field in section["fields"] as? [[String: Any]] ?? [] {
                apply(field, to: &item, section: name)
            }
        }
        return item
    }

    struct FieldValue {
        var kind: String
        var text: String
        var parts: [String: String] = [:]
    }

    static func fieldValue(_ raw: Any?) -> FieldValue? {
        guard let object = raw as? [String: Any], let pair = object.first else { return nil }
        let kind = pair.key
        let value = pair.value
        if let text = value as? String {
            return FieldValue(kind: kind, text: text)
        }
        if let amount = number(value) {
            if kind == "monthYear" {
                let raw = Int(amount)
                guard raw > 99999 else { return FieldValue(kind: kind, text: "\(raw)") }
                return FieldValue(kind: kind, text: String(format: "%02d/%04d", raw % 100, raw / 100))
            }
            if kind == "date", let day = date(amount) {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateFormat = "yyyy-MM-dd"
                return FieldValue(kind: kind, text: formatter.string(from: day))
            }
            return FieldValue(kind: kind, text: amount == amount.rounded() ? String(Int(amount)) : String(amount))
        }
        if let nested = value as? [String: Any] {
            var parts: [String: String] = [:]
            for (key, part) in nested {
                if let text = part as? String { parts[key] = text }
            }
            let text: String
            switch kind {
            case "email": text = parts["email_address"] ?? parts["address"] ?? ""
            case "sshKey": text = parts["privateKey"] ?? ""
            case "address":
                text = ["street", "city", "state", "zip", "country"].compactMap { parts[$0] }.filter { !$0.isEmpty }.joined(separator: " ")
            default: text = parts.values.sorted().joined(separator: " ")
            }
            return FieldValue(kind: kind, text: text, parts: parts)
        }
        return nil
    }

    static func apply(_ field: [String: Any], to item: inout Item, section: String = "") {
        guard let value = fieldValue(field["value"]) else { return }
        let text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let id = (field["id"] as? String ?? "").lowercased()
        let title = (field["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        func set(_ label: String, _ content: String, concealed: Bool) {
            guard !content.isEmpty, item.value(forField: label)?.isEmpty ?? true else { return }
            item.customFields.removeAll { $0.label == label }
            item.customFields.append(CustomField(label: label, value: content, concealed: concealed))
        }
        switch value.kind {
        case "totp" where item.totp.isEmpty:
            item.totp = text
            return
        case "sshKey" where item.category == .sshKey && item.password.isEmpty:
            if (try? SSHKey(parsing: text)) != nil {
                item.password = text
                return
            }
        default:
            break
        }
        switch item.category {
        case .creditCard:
            if value.kind == "creditCardNumber" || id == "ccnum" { return set(ItemTemplate.cardNumber, text, concealed: true) }
            if id == "cardholder" { return set(ItemTemplate.cardholder, text, concealed: false) }
            if id == "cvv" { return set(ItemTemplate.cardCode, text, concealed: true) }
            if id == "expiry" || (value.kind == "monthYear" && item.value(forField: ItemTemplate.cardExpiry) == nil) {
                return set(ItemTemplate.cardExpiry, text, concealed: false)
            }
        case .identity:
            switch id {
            case "firstname": return set("名", text, concealed: false)
            case "lastname": return set("姓", text, concealed: false)
            default: break
            }
            if value.kind == "email" { return set("メール", text, concealed: false) }
            if value.kind == "phone" { return set("電話", text, concealed: false) }
            if value.kind == "address" {
                set("郵便番号", value.parts["zip"] ?? "", concealed: false)
                set("都道府県", value.parts["state"] ?? "", concealed: false)
                set("市区町村", value.parts["city"] ?? "", concealed: false)
                set("番地", value.parts["street"] ?? "", concealed: false)
                return
            }
        default:
            break
        }
        if item.password.isEmpty, value.kind == "concealed", ["password", "credential", "pin"].contains(id) {
            item.password = text
            return
        }
        let concealed = ["concealed", "creditCardNumber", "sshKey"].contains(value.kind)
        let label = title.isEmpty ? (id.isEmpty ? value.kind : id) : title
        var unique = label
        var number = 2
        while item.customFields.contains(where: { $0.label == unique }) {
            unique = "\(label) \(number)"
            number += 1
        }
        item.customFields.append(CustomField(label: unique, value: text, concealed: concealed, section: section))
    }

    @discardableResult
    public static func merge(_ imported: [OnePUXImportedItem], into contents: inout VaultContents, at date: Date = Date()) throws -> (added: Int, duplicates: Int, skippedFiles: [String]) {
        var added = 0
        var duplicates = 0
        var skipped: [String] = []
        var folders: [String: UUID] = [:]
        for entry in imported {
            var item = entry.item
            if contents.items.contains(where: { !$0.isDeleted && CSVImporter.isDuplicate(item, of: $0) }) {
                duplicates += 1
                continue
            }
            if let name = entry.vaultName {
                let clipped = String(name.replacingOccurrences(of: "/", with: "-").prefix(Folder.maxNameLength))
                if let id = folders[clipped] ?? contents.folder(named: clipped)?.id {
                    folders[clipped] = id
                    item.folderID = id
                } else if let folder = try? contents.createFolder(named: clipped, at: date) {
                    folders[clipped] = folder.id
                    item.folderID = folder.id
                }
            }
            item.folderID = contents.normalizedFolderID(item.folderID)
            if !item.attachments.isEmpty {
                let extra = item.attachments.reduce(0) { $0 + $1.data.count }
                if contents.attachmentBytes + extra > Attachment.maxTotalBytes {
                    skipped.append(contentsOf: item.attachments.map(\.name))
                    item.attachments = []
                }
            }
            contents.add(item)
            added += 1
        }
        return (added, duplicates, skipped)
    }
}
