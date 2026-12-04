#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum ItemShareError: Error, Equatable, LocalizedError {
    case notAShare
    case wrongPassphrase
    case expired(Date)
    case cannotShare
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .notAShare: return "共有ファイルではない"
        case .wrongPassphrase: return "合言葉が違うか、ファイルが壊れている"
        case .expired(let date): return "共有の期限（\(ItemShare.dateText(date))）を過ぎている"
        case .cannotShare: return "パスキーと SSH キーの項目は共有できない"
        case .tooLarge: return "ファイルを入れると大きすぎる（\(ItemShare.maxBytes / 1024 / 1024) MB まで）。--no-files で外す"
        }
    }
}

public struct ItemSharePackage: Codable, Equatable, Sendable {
    public static let format = "password-manager-share"
    public var format: String
    public var version: Int
    public var iterations: Int
    public var salt: Data
    public var sealed: SealedData
}

public struct SharedItem: Codable, Equatable, Sendable {
    public var item: Item
    public var sharedAt: Date
    public var expiresAt: Date
}

public enum ItemShare {
    public static let fileExtension = "pmshare"
    public static let defaultDays = 7
    public static let dayRange = 1...30
    public static let maxBytes = 12 * 1024 * 1024
    public static let passphraseWords = 5

    public static func newPassphrase() -> String {
        PasswordGenerator.generate(GeneratorOptions(kind: .memorable, digits: false, wordCount: passphraseWords, separator: "-", capitalize: false))
    }

    public static func canShare(_ item: Item) -> Bool {
        item.passkey == nil && item.category != .sshKey
    }

    public static func sanitized(_ item: Item, includeFiles: Bool) -> Item {
        var copy = item
        copy.passwordHistory = []
        copy.fieldHistory = []
        copy.versions = []
        copy.relatedIDs = []
        copy.watchtowerIgnored = []
        copy.folderID = nil
        copy.deletedAt = nil
        copy.archivedAt = nil
        copy.favorite = false
        if !includeFiles { copy.attachments = [] }
        return copy
    }

    public static func make(
        _ item: Item,
        passphrase: String,
        days: Int = defaultDays,
        includeFiles: Bool = true,
        now: Date = Date(),
        iterations: Int = KDFParameters.defaultIterations
    ) throws -> Data {
        guard canShare(item) else { throw ItemShareError.cannotShare }
        let shared = SharedItem(
            item: sanitized(item, includeFiles: includeFiles),
            sharedAt: now,
            expiresAt: now.addingTimeInterval(TimeInterval(days.clamped(to: dayRange)) * 24 * 60 * 60)
        )
        let plain = try encoder().encode(shared)
        let salt = SecureRandom.bytes(16)
        let key = deriveKey(passphrase, salt: salt, iterations: iterations)
        let package = ItemSharePackage(
            format: ItemSharePackage.format,
            version: 1,
            iterations: iterations,
            salt: salt,
            sealed: try AEAD.seal(plain, key: key, aad: aad(iterations: iterations, salt: salt))
        )
        let data = try encoder().encode(package)
        guard data.count <= maxBytes else { throw ItemShareError.tooLarge }
        return data
    }

    public static func open(_ data: Data, passphrase: String, now: Date = Date()) throws -> SharedItem {
        guard data.count <= maxBytes,
              let package = try? decoder().decode(ItemSharePackage.self, from: data),
              package.format == ItemSharePackage.format, package.version == 1,
              (testIterations...KDFParameters.maximumIterations).contains(package.iterations)
        else { throw ItemShareError.notAShare }
        let key = deriveKey(passphrase, salt: package.salt, iterations: package.iterations)
        guard let plain = try? AEAD.open(package.sealed, key: key, aad: aad(iterations: package.iterations, salt: package.salt)),
              let shared = try? decoder().decode(SharedItem.self, from: plain)
        else { throw ItemShareError.wrongPassphrase }
        guard now < shared.expiresAt else { throw ItemShareError.expired(shared.expiresAt) }
        return shared
    }

    public static func received(_ shared: SharedItem, now: Date = Date()) -> Item {
        var item = sanitized(shared.item, includeFiles: true)
        item.id = UUID()
        item.createdAt = now
        item.updatedAt = now
        return item
    }

    public static let testIterations = 1_000

    static func deriveKey(_ passphrase: String, salt: Data, iterations: Int) -> SymmetricKey {
        let normalized = passphrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return SymmetricKey(data: PBKDF2.sha256(password: Data(normalized.utf8), salt: salt, iterations: iterations, length: 32))
    }

    static func aad(iterations: Int, salt: Data) -> Data {
        Data("\(ItemSharePackage.format)/1/\(iterations)/".utf8) + salt
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    public static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
