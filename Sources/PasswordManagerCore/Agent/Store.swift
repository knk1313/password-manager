import Foundation

public struct StoredField: Equatable, Sendable {
    public var item: Item
    public var created: Bool
    public var replaced: Bool
}

extension Item {
    public static let builtInFields: Set<String> = ["password", "credential", "username", "notes", "note", "url", "website", "otp", "totp"]

    public func value(forField field: String) -> String? {
        switch field.lowercased() {
        case "password", "credential": return password
        case "username": return username
        case "notes", "note": return notes
        case "url", "website": return urls.first
        case "otp", "totp": return totp
        default: return customFields.first { $0.label.caseInsensitiveCompare(field) == .orderedSame }?.value
        }
    }

    public mutating func setValue(_ value: String, forField field: String) {
        switch field.lowercased() {
        case "password", "credential": password = value
        case "username": username = value
        case "notes", "note": notes = value
        case "url", "website":
            if urls.isEmpty { urls = [value] } else { urls[0] = value }
        case "otp", "totp": totp = value
        default:
            if let index = customFields.firstIndex(where: { $0.label.caseInsensitiveCompare(field) == .orderedSame }) {
                customFields[index].value = value
            } else {
                customFields.append(CustomField(label: field, value: value))
            }
        }
    }
}

extension VaultContents {
    public mutating func store(
        _ value: String, item title: String, field: String, section: String? = nil, create: Bool, at date: Date
    ) throws -> StoredField {
        var item: Item
        var created = false
        do {
            item = try find(title)
        } catch VaultError.itemNotFound {
            guard create else { throw VaultError.itemNotFound(title) }
            let path = splitFolderPath(title)
            item = Item(category: .apiCredential, title: path.title, createdAt: date, folderID: path.folderID)
            add(item)
            created = true
        }
        let old = item.value(forField: field) ?? ""
        item.setValue(value, forField: field)
        if let section, let index = item.customFields.firstIndex(where: { $0.label.caseInsensitiveCompare(field) == .orderedSame }) {
            item.customFields[index].section = section
        }
        try update(item, at: date)
        return StoredField(item: item, created: created, replaced: !old.isEmpty && old != value)
    }

    public func hasValue(at reference: SecretReference) -> Bool {
        guard let item = try? find(reference.item), let value = item.value(forField: reference.field) else { return false }
        return !value.isEmpty
    }
}

extension AgentResponse {
    public static func storing(_ request: AgentRequest, in contents: inout VaultContents, at date: Date = Date()) -> AgentResponse {
        guard request.references.count == 1, let text = request.references.first,
              let reference = try? SecretReference(parsing: text) else {
            return AgentResponse(status: .error, message: "保存する場所を pm://項目/フィールド で1つ渡す")
        }
        guard let value = request.value, !value.isEmpty else {
            return AgentResponse(status: .error, message: "値が空")
        }
        do {
            let stored = try contents.store(value, item: reference.item, field: reference.field, create: request.create ?? true, at: date)
            let message = stored.created ? "\(reference.item) を作って \(reference.field) を保存した" : "\(reference.item) の \(reference.field) を保存した"
            return AgentResponse(status: .ok, values: [reference.description], message: message)
        } catch {
            return AgentResponse(status: .error, message: error.localizedDescription)
        }
    }
}
