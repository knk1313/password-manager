import Foundation

public struct ReferenceField: Equatable, Sendable {
    public var label: String
    public var field: String

    public init(label: String, field: String) {
        self.label = label
        self.field = field
    }
}

extension VaultContents {
    public func referenceFields(for item: Item) -> [ReferenceField] {
        let customLabels = Set(item.customFields.map(\.label))
        var fields: [ReferenceField] = []
        func builtIn(_ label: String, _ field: String, _ present: Bool) {
            if present && !customLabels.contains(field) { fields.append(ReferenceField(label: label, field: field)) }
        }
        builtIn("ユーザー名", "username", !item.username.isEmpty)
        builtIn(item.category == .sshKey ? "秘密鍵" : "パスワード", "password", !item.password.isEmpty)
        builtIn("ワンタイムパスワード", "otp", TOTPConfiguration(parsing: item.totp) != nil)
        var seen = Set<String>()
        for custom in item.customFields where !custom.label.isEmpty && !custom.value.isEmpty && !seen.contains(custom.label) {
            seen.insert(custom.label)
            fields.append(ReferenceField(label: custom.label, field: custom.label))
        }
        return fields
    }

    public func reference(for item: Item, field: String) -> SecretReference {
        let names = [item.title, "\(folderName(of: item))/\(item.title)"]
        let name = names.first { (try? find($0))?.id == item.id } ?? item.id.uuidString
        return SecretReference(item: name, field: field)
    }
}
