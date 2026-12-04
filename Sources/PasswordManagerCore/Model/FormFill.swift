import Foundation

public struct TemplateField: Equatable, Sendable {
    public let label: String
    public let autocomplete: String
    public let concealed: Bool
}

public enum ItemTemplate {
    public static let cardholder = "名義"
    public static let cardNumber = "カード番号"
    public static let cardExpiry = "有効期限"
    public static let cardCode = "セキュリティコード"

    public static func fields(for category: ItemCategory) -> [TemplateField] {
        switch category {
        case .creditCard:
            return [
                TemplateField(label: cardholder, autocomplete: "cc-name", concealed: false),
                TemplateField(label: cardNumber, autocomplete: "cc-number", concealed: true),
                TemplateField(label: cardExpiry, autocomplete: "cc-exp", concealed: false),
                TemplateField(label: cardCode, autocomplete: "cc-csc", concealed: true),
            ]
        case .identity:
            return [
                TemplateField(label: "姓", autocomplete: "family-name", concealed: false),
                TemplateField(label: "名", autocomplete: "given-name", concealed: false),
                TemplateField(label: "メール", autocomplete: "email", concealed: false),
                TemplateField(label: "電話", autocomplete: "tel", concealed: false),
                TemplateField(label: "郵便番号", autocomplete: "postal-code", concealed: false),
                TemplateField(label: "都道府県", autocomplete: "address-level1", concealed: false),
                TemplateField(label: "市区町村", autocomplete: "address-level2", concealed: false),
                TemplateField(label: "番地", autocomplete: "address-line1", concealed: false),
                TemplateField(label: "建物", autocomplete: "address-line2", concealed: false),
            ]
        case .database:
            return [
                TemplateField(label: databaseKind, autocomplete: "", concealed: false),
                TemplateField(label: host, autocomplete: "", concealed: false),
                TemplateField(label: port, autocomplete: "", concealed: false),
                TemplateField(label: databaseName, autocomplete: "", concealed: false),
            ]
        case .server:
            return [
                TemplateField(label: host, autocomplete: "", concealed: false),
                TemplateField(label: port, autocomplete: "", concealed: false),
            ]
        case .wifi:
            return [
                TemplateField(label: networkName, autocomplete: "", concealed: false),
                TemplateField(label: wifiSecurity, autocomplete: "", concealed: false),
            ]
        case .bankAccount:
            return [
                TemplateField(label: bankName, autocomplete: "", concealed: false),
                TemplateField(label: branchName, autocomplete: "", concealed: false),
                TemplateField(label: accountType, autocomplete: "", concealed: false),
                TemplateField(label: accountNumber, autocomplete: "", concealed: true),
                TemplateField(label: accountHolder, autocomplete: "", concealed: false),
            ]
        case .softwareLicense:
            return [
                TemplateField(label: licenseKey, autocomplete: "", concealed: true),
                TemplateField(label: licensedTo, autocomplete: "", concealed: false),
                TemplateField(label: version, autocomplete: "", concealed: false),
            ]
        case .membership:
            return [
                TemplateField(label: organization, autocomplete: "", concealed: false),
                TemplateField(label: memberNumber, autocomplete: "", concealed: false),
            ]
        case .identityDocument:
            return [
                TemplateField(label: documentKind, autocomplete: "", concealed: false),
                TemplateField(label: fullName, autocomplete: "", concealed: false),
                TemplateField(label: documentNumber, autocomplete: "", concealed: true),
                TemplateField(label: documentExpiry, autocomplete: "", concealed: false),
            ]
        default:
            return []
        }
    }

    public static let bankName = "銀行名"
    public static let branchName = "支店名"
    public static let accountType = "口座種別"
    public static let accountNumber = "口座番号"
    public static let accountHolder = "口座名義"
    public static let licenseKey = "ライセンスキー"
    public static let licensedTo = "登録メール"
    public static let version = "バージョン"
    public static let organization = "団体名"
    public static let memberNumber = "会員番号"
    public static let documentKind = "書類の種類"
    public static let fullName = "氏名"
    public static let documentNumber = "番号"
    public static let documentExpiry = "有効期限"
    public static let databaseKind = "種類"
    public static let host = "ホスト"
    public static let port = "ポート"
    public static let databaseName = "データベース名"
    public static let networkName = "ネットワーク名"
    public static let wifiSecurity = "セキュリティ"

    public static func customFields(for category: ItemCategory) -> [CustomField] {
        fields(for: category).map { CustomField(label: $0.label, value: "", concealed: $0.concealed) }
    }

    public static func isForm(_ category: ItemCategory) -> Bool {
        category == .creditCard || category == .identity
    }
}

public enum CardBrand: String, Equatable, Sendable {
    case visa = "Visa"
    case mastercard = "Mastercard"
    case amex = "American Express"
    case jcb = "JCB"
    case diners = "Diners Club"
    case discover = "Discover"
}

public struct CardNumber: Equatable, Sendable {
    public let digits: String

    public init?(_ text: String) {
        let stripped = text.filter { $0 != " " && $0 != "-" }
        guard (12...19).contains(stripped.count), stripped.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        digits = stripped
    }

    public var passesLuhn: Bool {
        var sum = 0
        for (index, character) in digits.reversed().enumerated() {
            var value = Int(String(character))!
            if index % 2 == 1 {
                value *= 2
                if value > 9 { value -= 9 }
            }
            sum += value
        }
        return sum % 10 == 0
    }

    public var brand: CardBrand? {
        func prefix(_ count: Int) -> Int { Int(digits.prefix(count)) ?? -1 }
        if digits.hasPrefix("4") { return .visa }
        if (51...55).contains(prefix(2)) || (2221...2720).contains(prefix(4)) { return .mastercard }
        if [34, 37].contains(prefix(2)) { return .amex }
        if (3528...3589).contains(prefix(4)) { return .jcb }
        if [36, 38, 39].contains(prefix(2)) || (300...305).contains(prefix(3)) { return .diners }
        if prefix(4) == 6011 || prefix(2) == 65 || (644...649).contains(prefix(3)) { return .discover }
        return nil
    }

    public var lastFour: String { String(digits.suffix(4)) }

    public var masked: String {
        ([brand?.rawValue].compactMap { $0 } + ["•••• " + lastFour]).joined(separator: " ")
    }
}

public struct CardExpiry: Equatable, Sendable {
    public let month: Int
    public let year: Int

    public init?(parsing text: String) {
        let parts = text.split(whereSeparator: { $0 == "/" || $0 == "-" || $0 == " " }).map(String.init)
        guard parts.count == 2, let month = Int(parts[0]), (1...12).contains(month), let rawYear = Int(parts[1]) else { return nil }
        switch parts[1].count {
        case 2: year = 2000 + rawYear
        case 4 where (2000...2099).contains(rawYear): year = rawYear
        default: return nil
        }
        self.month = month
    }

    public var firstDayAfter: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let next = month == 12 ? DateComponents(year: year + 1, month: 1, day: 1) : DateComponents(year: year, month: month + 1, day: 1)
        return calendar.date(from: next)!
    }

    public var monthText: String { String(format: "%02d", month) }
    public var shortText: String { "\(monthText)/\(String(format: "%02d", year % 100))" }
}

extension Item {
    var formSummary: String? {
        switch category {
        case .creditCard:
            return CardNumber(value(forField: ItemTemplate.cardNumber) ?? "")?.masked
        case .identity:
            let name = [value(forField: "姓") ?? "", value(forField: "名") ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            return name.isEmpty ? nil : name
        case .database:
            let summary = [templateValue(ItemTemplate.databaseKind), templateValue(ItemTemplate.host)].filter { !$0.isEmpty }.joined(separator: " ")
            return summary.isEmpty ? nil : summary
        case .server:
            let host = templateValue(ItemTemplate.host)
            return host.isEmpty ? nil : host
        case .wifi:
            let network = templateValue(ItemTemplate.networkName)
            return network.isEmpty ? nil : network
        case .bankAccount:
            let summary = [templateValue(ItemTemplate.bankName), templateValue(ItemTemplate.branchName)].filter { !$0.isEmpty }.joined(separator: " ")
            guard !summary.isEmpty else { return nil }
            let number = templateValue(ItemTemplate.accountNumber).filter { $0.isNumber }
            return number.count >= 4 ? summary + " •••• " + String(number.suffix(4)) : summary
        case .softwareLicense:
            let summary = [templateValue(ItemTemplate.version), templateValue(ItemTemplate.licensedTo)].filter { !$0.isEmpty }.joined(separator: "・")
            return summary.isEmpty ? nil : summary
        case .membership:
            let organization = templateValue(ItemTemplate.organization)
            return organization.isEmpty ? nil : organization
        case .identityDocument:
            let kind = templateValue(ItemTemplate.documentKind)
            return kind.isEmpty ? nil : kind
        default:
            return nil
        }
    }

    func templateValue(_ label: String) -> String {
        (customFields.first { $0.label == label }?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var databaseURL: String? {
        guard category == .database else { return nil }
        let host = templateValue(ItemTemplate.host)
        guard !host.isEmpty else { return nil }
        let schemes = [
            "postgresql": "postgres", "postgres": "postgres", "mysql": "mysql", "mariadb": "mysql",
            "mongodb": "mongodb", "redis": "redis", "sqlserver": "sqlserver", "mssql": "sqlserver",
        ]
        let kind = templateValue(ItemTemplate.databaseKind).lowercased().filter { !$0.isWhitespace }
        let scheme = schemes[kind] ?? (kind.isEmpty ? "postgres" : kind.filter { $0.isLetter || $0.isNumber || $0 == "+" })
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        var text = scheme + "://"
        if !username.isEmpty {
            text += encode(username)
            if !password.isEmpty { text += ":" + encode(password) }
            text += "@"
        }
        text += host
        let port = templateValue(ItemTemplate.port)
        if !port.isEmpty, port.allSatisfy(\.isNumber) { text += ":" + port }
        let name = templateValue(ItemTemplate.databaseName)
        if !name.isEmpty { text += "/" + encode(name) }
        return text
    }

    public var wifiQRPayload: String? {
        guard category == .wifi else { return nil }
        let network = templateValue(ItemTemplate.networkName)
        guard !network.isEmpty else { return nil }
        func escape(_ text: String) -> String {
            var out = ""
            for character in text {
                if "\\;,:\"".contains(character) { out.append("\\") }
                out.append(character)
            }
            return out
        }
        let declared = templateValue(ItemTemplate.wifiSecurity).uppercased()
        let security: String
        if password.isEmpty {
            security = "nopass"
        } else if declared.contains("WEP") {
            security = "WEP"
        } else {
            security = "WPA"
        }
        var payload = "WIFI:T:\(security);S:\(escape(network));"
        if !password.isEmpty { payload += "P:\(escape(password));" }
        return payload + ";"
    }

    public var autofillFields: [String: String] {
        guard ItemTemplate.isForm(category) else { return [:] }
        var fields: [String: String] = [:]
        for template in ItemTemplate.fields(for: category) {
            guard let value = customFields.first(where: { $0.label == template.label })?.value
                .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
            fields[template.autocomplete] = value
        }
        if let number = fields["cc-number"].flatMap(CardNumber.init) {
            fields["cc-number"] = number.digits
        }
        if let expiry = fields["cc-exp"].flatMap(CardExpiry.init(parsing:)) {
            fields["cc-exp"] = expiry.shortText
            fields["cc-exp-month"] = expiry.monthText
            fields["cc-exp-year"] = String(expiry.year)
        }
        let name = [fields["family-name"], fields["given-name"]].compactMap { $0 }.joined(separator: " ")
        if !name.isEmpty { fields["name"] = name }
        return fields
    }
}
