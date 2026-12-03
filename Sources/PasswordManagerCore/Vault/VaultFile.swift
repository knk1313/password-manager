#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum VaultError: Error, Equatable, LocalizedError {
    case wrongPasswordOrSecretKey
    case unsupportedFormat
    case weakKeyDerivation
    case noVault(String)
    case alreadyExists(String)
    case insecurePermissions(String)
    case locked
    case itemNotFound(String)
    case ambiguousItem(String, [String])
    case invalidMasterPassword(String)
    case olderThanSeen(seen: Int, found: Int)
    case snapshotMismatch

    public var errorDescription: String? {
        switch self {
        case .wrongPasswordOrSecretKey:
            return "マスターパスワードかSecret Keyが違うか、ファイルが改ざん・破損している"
        case .unsupportedFormat:
            return "対応していない形式のファイル"
        case .weakKeyDerivation:
            return "鍵導出の反復回数が下限を下回っている"
        case .noVault(let path):
            return "保管庫がない: \(path)"
        case .alreadyExists(let path):
            return "保管庫はすでにある: \(path)"
        case .insecurePermissions(let path):
            return "\(path) を本人以外も読める（chmod 600 で直す）"
        case .locked:
            return "ほかのプロセスが保管庫を書き換えている。少し待ってからやり直す"
        case .itemNotFound(let ref):
            return "項目が見つからない: \(ref)"
        case .ambiguousItem(let ref, let ids):
            return "同じ名前の項目が複数ある: \(ref)（IDで指定する: \(ids.joined(separator: ", "))）"
        case .invalidMasterPassword(let reason):
            return reason
        case .olderThanSeen(let seen, let found):
            return "保管庫が、この Mac で前に開いたものより古い（前は\(seen)回目、今は\(found)回目の保存）。バックアップや同期で古いファイルに戻った可能性がある。自分で戻したのなら、アプリで「この版を使う」を押すか pm accept-older を実行する"
        case .snapshotMismatch:
            return "このバックアップは別の保管庫のもの"
        }
    }
}

public struct KDFParameters: Codable, Equatable, Sendable {
    public static let algorithm = "pbkdf2-hmac-sha256+secret-key"
    public static let defaultIterations = 650_000
    public static let minimumIterations = 100_000
    public static let maximumIterations = 100_000_000

    public var algorithm: String
    public var iterations: Int
    public var salt: Data

    public init(iterations: Int = KDFParameters.defaultIterations, salt: Data = SecureRandom.bytes(16)) {
        self.algorithm = KDFParameters.algorithm
        self.iterations = iterations
        self.salt = salt
    }
}

public struct VaultFile: Codable, Equatable {
    public static let formatName = "password-manager-vault"
    public static let formatVersion = 1

    public var format: String
    public var version: Int
    public var vaultID: String
    public var kdf: KDFParameters
    public var wrappedVaultKey: SealedData
    public var payload: SealedData

    var header: Data {
        Data([format, String(version), vaultID, kdf.algorithm, String(kdf.iterations), kdf.salt.base64EncodedString()]
            .joined(separator: "|").utf8)
    }

    func aad(_ purpose: String) -> Data {
        Data((purpose + "|").utf8) + header
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> VaultFile {
        guard let file = try? JSONDecoder().decode(VaultFile.self, from: data),
              file.format == formatName,
              file.version == formatVersion,
              file.kdf.algorithm == KDFParameters.algorithm,
              file.kdf.salt.count == 16,
              UUID(uuidString: file.vaultID) != nil
        else {
            throw VaultError.unsupportedFormat
        }
        return file
    }
}

public enum MasterPassword {
    public static let minimumLength = 10

    public static func normalize(_ password: String) -> Data {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(trimmed.decomposedStringWithCompatibilityMapping.utf8)
    }

    public static func validateNew(_ password: String) throws {
        let normalized = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.count < minimumLength {
            throw VaultError.invalidMasterPassword("マスターパスワードは\(minimumLength)文字以上にする")
        }
        if PasswordStrength.evaluate(normalized).score < 2 {
            throw VaultError.invalidMasterPassword("マスターパスワードが推測されやすい。単語をいくつか組み合わせるなど、長く予測しにくいものにする")
        }
    }
}

public enum VaultCrypto {
    static func accountUnlockKey(password: String, secretKey: SecretKey, vaultID: String, kdf: KDFParameters) -> SymmetricKey {
        let vaultIDData = Data(vaultID.lowercased().utf8)
        let pbkdfSalt = HKDFSHA256.derive(inputKeyMaterial: kdf.salt, salt: vaultIDData, info: "password-manager/v1/password-salt")
        let passwordKey = PBKDF2.sha256(
            password: MasterPassword.normalize(password),
            salt: pbkdfSalt,
            iterations: kdf.iterations,
            length: 32
        )
        let secretKeyPart = HKDFSHA256.derive(inputKeyMaterial: secretKey.bytes, salt: vaultIDData, info: "password-manager/v1/secret-key")
        return SymmetricKey(data: xor(passwordKey, secretKeyPart))
    }

    public static func create(
        password: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations,
        contents: VaultContents = VaultContents()
    ) throws -> (VaultFile, SymmetricKey) {
        let vaultKey = SymmetricKey(size: .bits256)
        let vaultID = UUID().uuidString.lowercased()
        let kdf = KDFParameters(iterations: iterations)
        let placeholder = SealedData(nonce: Data(), ciphertext: Data(), tag: Data())
        var file = VaultFile(
            format: VaultFile.formatName,
            version: VaultFile.formatVersion,
            vaultID: vaultID,
            kdf: kdf,
            wrappedVaultKey: placeholder,
            payload: placeholder
        )
        let auk = accountUnlockKey(password: password, secretKey: secretKey, vaultID: vaultID, kdf: kdf)
        file.wrappedVaultKey = try AEAD.seal(vaultKey.rawData, key: auk, aad: file.aad("vault-key"))
        file = try seal(contents, into: file, vaultKey: vaultKey)
        return (file, vaultKey)
    }

    public static func unwrapVaultKey(
        _ file: VaultFile,
        password: String,
        secretKey: SecretKey,
        minimumIterations: Int = KDFParameters.minimumIterations
    ) throws -> SymmetricKey {
        guard file.kdf.iterations >= minimumIterations else { throw VaultError.weakKeyDerivation }
        guard file.kdf.iterations <= KDFParameters.maximumIterations else { throw VaultError.unsupportedFormat }
        let auk = accountUnlockKey(password: password, secretKey: secretKey, vaultID: file.vaultID, kdf: file.kdf)
        do {
            let raw = try AEAD.open(file.wrappedVaultKey, key: auk, aad: file.aad("vault-key"))
            guard raw.count == 32 else { throw VaultError.unsupportedFormat }
            return SymmetricKey(data: raw)
        } catch CryptoError.authenticationFailed {
            throw VaultError.wrongPasswordOrSecretKey
        } catch CryptoError.invalidInput {
            throw VaultError.unsupportedFormat
        }
    }

    public static func open(_ file: VaultFile, vaultKey: SymmetricKey) throws -> VaultContents {
        do {
            let plaintext = try AEAD.open(file.payload, key: vaultKey, aad: file.aad("payload"))
            let decoder = JSONDecoder()
            guard let contents = try? decoder.decode(VaultContents.self, from: plaintext) else {
                throw VaultError.unsupportedFormat
            }
            return contents
        } catch CryptoError.authenticationFailed {
            throw VaultError.wrongPasswordOrSecretKey
        } catch CryptoError.invalidInput {
            throw VaultError.unsupportedFormat
        }
    }

    public static func seal(_ contents: VaultContents, into file: VaultFile, vaultKey: SymmetricKey) throws -> VaultFile {
        let encoder = JSONEncoder()
        let plaintext = try encoder.encode(contents)
        var out = file
        out.payload = try AEAD.seal(plaintext, key: vaultKey, aad: file.aad("payload"))
        return out
    }

    public static func changePassword(
        _ file: VaultFile,
        vaultKey: SymmetricKey,
        newPassword: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations
    ) throws -> VaultFile {
        let contents = try open(file, vaultKey: vaultKey)
        var out = file
        out.kdf = KDFParameters(iterations: iterations)
        let auk = accountUnlockKey(password: newPassword, secretKey: secretKey, vaultID: out.vaultID, kdf: out.kdf)
        out.wrappedVaultKey = try AEAD.seal(vaultKey.rawData, key: auk, aad: out.aad("vault-key"))
        return try seal(contents, into: out, vaultKey: vaultKey)
    }
}
