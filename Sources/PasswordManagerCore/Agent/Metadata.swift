import Foundation

extension VaultContents {
    public static let concealedValue = "<concealed by pm>"
    public static let concealedTOTP = "otpauth://totp/concealed?secret=AAAAAAAAAAAAAAAA"

    public func withoutSecrets() -> VaultContents {
        var copy = self
        copy.items = items.map { $0.withoutSecrets() }
        copy.generated = []
        return copy
    }
}

extension Item {
    public func withoutSecrets() -> Item {
        func conceal(_ value: String) -> String { value.isEmpty ? "" : VaultContents.concealedValue }
        var item = self
        item.password = conceal(password)
        item.notes = conceal(notes)
        item.totp = totp.isEmpty ? "" : (TOTPConfiguration(parsing: totp) == nil ? VaultContents.concealedValue : VaultContents.concealedTOTP)
        item.customFields = customFields.map { field in
            var field = field
            field.value = conceal(field.value)
            return field
        }
        item.attachments = attachments.map { attachment in
            var attachment = attachment
            attachment.data = Data()
            return attachment
        }
        item.passwordHistory = []
        item.fieldHistory = []
        item.versions = []
        item.passkey = nil
        return item
    }
}
