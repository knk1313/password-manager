import Foundation

public struct FieldHistoryEntry: Codable, Hashable, Sendable {
    public var label: String
    public var value: String
    public var replacedAt: Date

    public init(label: String, value: String, replacedAt: Date) {
        self.label = label
        self.value = value
        self.replacedAt = replacedAt
    }

    public var isPassword: Bool { label == Item.passwordLabel }
    public var isOneTimeCode: Bool { label == Item.oneTimeCodeLabel }

    public var displayLabel: String {
        if isPassword { return "パスワード" }
        if isOneTimeCode { return "ワンタイムパスワード" }
        return label
    }
}

extension Item {
    public static let passwordLabel = "password"
    public static let oneTimeCodeLabel = "otp"
    public static let maxFieldHistory = 50

    public var valueHistory: [FieldHistoryEntry] {
        let passwords = passwordHistory.map { FieldHistoryEntry(label: Item.passwordLabel, value: $0.value, replacedAt: $0.replacedAt) }
        return (passwords + fieldHistory).enumerated()
            .sorted { $0.element.replacedAt != $1.element.replacedAt ? $0.element.replacedAt > $1.element.replacedAt : $0.offset < $1.offset }
            .map(\.element)
    }

    public func restoring(_ entry: FieldHistoryEntry) -> Item {
        var edited = self
        if entry.isPassword {
            edited.password = entry.value
        } else if entry.isOneTimeCode {
            edited.totp = entry.value
        } else if let index = edited.customFields.firstIndex(where: { $0.label.caseInsensitiveCompare(entry.label) == .orderedSame }) {
            edited.customFields[index].value = entry.value
        } else {
            edited.customFields.append(CustomField(label: entry.label, value: entry.value, concealed: true))
        }
        return edited
    }

    mutating func recordReplacedValues(comparedWith edited: Item, at date: Date) {
        var replaced: [FieldHistoryEntry] = []
        if !totp.isEmpty && edited.totp != totp {
            replaced.append(FieldHistoryEntry(label: Item.oneTimeCodeLabel, value: totp, replacedAt: date))
        }
        for field in customFields where field.concealed && !field.value.isEmpty {
            let next = edited.customFields.first { $0.id == field.id }
            if next?.value != field.value {
                replaced.append(FieldHistoryEntry(label: field.label, value: field.value, replacedAt: date))
            }
        }
        guard !replaced.isEmpty else { return }
        fieldHistory.insert(contentsOf: replaced, at: 0)
        if fieldHistory.count > Item.maxFieldHistory {
            fieldHistory.removeLast(fieldHistory.count - Item.maxFieldHistory)
        }
    }
}
