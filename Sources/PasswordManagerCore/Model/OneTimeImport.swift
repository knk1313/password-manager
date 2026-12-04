import Foundation

public struct OneTimeAccount: Equatable, Sendable {
    public var issuer: String
    public var name: String
    public var uri: String

    public init?(uri text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("otpauth://"),
              TOTPConfiguration(parsing: trimmed) != nil,
              let components = URLComponents(string: trimmed)
        else { return nil }
        var label = components.path
        if label.hasPrefix("/") { label.removeFirst() }
        var issuer = ""
        var name = label
        if let colon = label.firstIndex(of: ":") {
            issuer = String(label[..<colon])
            name = String(label[label.index(after: colon)...])
        }
        if let explicit = components.queryItems?.first(where: { $0.name.lowercased() == "issuer" })?.value, !explicit.isEmpty {
            issuer = explicit
        }
        self.issuer = issuer.trimmingCharacters(in: .whitespaces)
        self.name = name.trimmingCharacters(in: .whitespaces)
        self.uri = trimmed
    }

    public init(secret: Data, issuer: String, name: String, algorithm: TOTPConfiguration.Algorithm = .sha1, digits: Int = 6) {
        var plainName = name.trimmingCharacters(in: .whitespaces)
        let plainIssuer = issuer.trimmingCharacters(in: .whitespaces)
        if !plainIssuer.isEmpty, plainName.hasPrefix(plainIssuer + ":") {
            plainName = String(plainName.dropFirst(plainIssuer.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        var components = URLComponents()
        components.scheme = "otpauth"
        components.host = "totp"
        components.path = "/" + (plainIssuer.isEmpty ? plainName : plainIssuer + ":" + plainName)
        var query = [URLQueryItem(name: "secret", value: Base32.encode(secret, alphabet: Base32.rfc4648))]
        if !plainIssuer.isEmpty { query.append(URLQueryItem(name: "issuer", value: plainIssuer)) }
        if algorithm != .sha1 { query.append(URLQueryItem(name: "algorithm", value: algorithm.rawValue)) }
        if digits != 6 { query.append(URLQueryItem(name: "digits", value: String(digits))) }
        components.queryItems = query
        self.issuer = plainIssuer
        self.name = plainName
        self.uri = components.string ?? ""
    }

    public var displayName: String { issuer.isEmpty ? name : issuer }

    var secret: Data? { TOTPConfiguration(parsing: uri)?.secret }
}

public enum OneTimeImportError: Error, Equatable, LocalizedError {
    case malformedMigration
    case nothingFound

    public var errorDescription: String? {
        switch self {
        case .malformedMigration: return "認証アプリの書き出しを読めない"
        case .nothingFound: return "ワンタイムパスワードの QR コード（otpauth://）が見つからない"
        }
    }
}

public struct OneTimeScan: Equatable, Sendable {
    public var accounts: [OneTimeAccount]
    public var skipped: Int
}

public enum OneTimeImport {
    public static let maxTextBytes = 64 * 1024

    public static func scan(_ texts: [String]) throws -> OneTimeScan {
        var accounts: [OneTimeAccount] = []
        var skipped = 0
        for text in texts {
            for line in text.split(whereSeparator: \.isNewline).map(String.init) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let lowered = trimmed.lowercased()
                if lowered.hasPrefix("otpauth-migration://") {
                    let decoded = try migration(trimmed)
                    accounts += decoded.accounts
                    skipped += decoded.skipped
                } else if lowered.hasPrefix("otpauth://") {
                    if let account = OneTimeAccount(uri: trimmed) { accounts.append(account) } else { skipped += 1 }
                }
            }
        }
        var seen = Set<String>()
        accounts = accounts.filter { seen.insert($0.uri).inserted }
        guard !accounts.isEmpty || skipped > 0 else { throw OneTimeImportError.nothingFound }
        return OneTimeScan(accounts: accounts, skipped: skipped)
    }

    public static func migration(_ text: String) throws -> OneTimeScan {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.host?.lowercased() == "offline",
              let encoded = components.queryItems?.first(where: { $0.name == "data" })?.value,
              let payload = Data(base64Encoded: padded(encoded.replacingOccurrences(of: " ", with: "+")))
        else { throw OneTimeImportError.malformedMigration }
        var reader = ProtoReader(Array(payload))
        var accounts: [OneTimeAccount] = []
        var skipped = 0
        while let field = try reader.field() {
            guard field.0 == 1, field.1 == 2 else {
                try reader.skip(wire: field.1)
                continue
            }
            var entry = ProtoReader(try reader.bytes())
            var secret = Data()
            var name = ""
            var issuer = ""
            var algorithm: UInt64 = 1
            var digits: UInt64 = 1
            var type: UInt64 = 2
            while let next = try entry.field() {
                let entryWire = next.1
                switch (next.0, entryWire) {
                case (1, 2): secret = Data(try entry.bytes())
                case (2, 2): name = String(decoding: try entry.bytes(), as: UTF8.self)
                case (3, 2): issuer = String(decoding: try entry.bytes(), as: UTF8.self)
                case (4, 0): algorithm = try entry.varint()
                case (5, 0): digits = try entry.varint()
                case (6, 0): type = try entry.varint()
                default: try entry.skip(wire: entryWire)
                }
            }
            let algorithms: [UInt64: TOTPConfiguration.Algorithm] = [0: .sha1, 1: .sha1, 2: .sha256, 3: .sha512]
            guard type != 1, !secret.isEmpty, let chosen = algorithms[algorithm], digits <= 2 else {
                skipped += 1
                continue
            }
            accounts.append(OneTimeAccount(secret: secret, issuer: issuer, name: name, algorithm: chosen, digits: digits == 2 ? 8 : 6))
        }
        return OneTimeScan(accounts: accounts, skipped: skipped)
    }

    static func padded(_ base64: String) -> String {
        let remainder = base64.count % 4
        return remainder == 0 ? base64 : base64 + String(repeating: "=", count: 4 - remainder)
    }
}

struct ProtoReader {
    let buffer: [UInt8]
    var index = 0

    init(_ buffer: [UInt8]) {
        self.buffer = buffer
    }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < buffer.count, shift < 64 {
            let byte = buffer[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw OneTimeImportError.malformedMigration
    }

    mutating func field() throws -> (Int, Int)? {
        guard index < buffer.count else { return nil }
        let key = try varint()
        return (Int(key >> 3), Int(key & 0x07))
    }

    mutating func bytes() throws -> [UInt8] {
        let length = try varint()
        guard length <= UInt64(buffer.count - index) else { throw OneTimeImportError.malformedMigration }
        let end = index + Int(length)
        defer { index = end }
        return Array(buffer[index..<end])
    }

    mutating func skip(wire: Int) throws {
        switch wire {
        case 0: _ = try varint()
        case 1: try advance(8)
        case 2: _ = try bytes()
        case 5: try advance(4)
        default: throw OneTimeImportError.malformedMigration
        }
    }

    mutating func advance(_ count: Int) throws {
        guard buffer.count - index >= count else { throw OneTimeImportError.malformedMigration }
        index += count
    }
}

public struct OneTimeImportSummary: Equatable, Sendable {
    public var attached: [String] = []
    public var created: [String] = []
    public var unchanged: [String] = []

    public init() {}
}

extension VaultContents {
    static func oneTimeKey(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public func items(matching account: OneTimeAccount) -> [Item] {
        let key = VaultContents.oneTimeKey(account.displayName)
        guard !key.isEmpty else { return [] }
        let candidates = activeItems.filter { item in
            guard item.category == .login || item.category == .password else { return false }
            if VaultContents.oneTimeKey(item.title).contains(key) { return true }
            return item.urls.contains { url in
                guard let host = URLMatcher.parse(url)?.host else { return false }
                return VaultContents.oneTimeKey(host).contains(key)
            }
        }
        let user = account.name.lowercased()
        return candidates.sorted { left, right in
            let leftSame = !user.isEmpty && left.username.lowercased() == user
            let rightSame = !user.isEmpty && right.username.lowercased() == user
            if leftSame != rightSame { return leftSame }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }

    public mutating func importOneTimeCodes(_ accounts: [OneTimeAccount], at date: Date = Date()) throws -> OneTimeImportSummary {
        var summary = OneTimeImportSummary()
        for account in accounts {
            let matches = items(matching: account)
            if matches.contains(where: { TOTPConfiguration(parsing: $0.totp)?.secret == account.secret }) {
                summary.unchanged.append(account.displayName)
                continue
            }
            if var item = matches.first(where: { $0.totp.trimmingCharacters(in: .whitespaces).isEmpty }) {
                item.totp = account.uri
                try update(item, at: date)
                summary.attached.append(item.title)
                continue
            }
            add(Item(category: .login, title: account.displayName, username: account.name, totp: account.uri, createdAt: date))
            summary.created.append(account.displayName)
        }
        return summary
    }
}
