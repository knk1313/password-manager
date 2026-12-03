#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public final class VaultSession {
    public let store: VaultStore
    public let vaultID: String
    private let vaultKey: SymmetricKey
    public private(set) var contents: VaultContents

    init(store: VaultStore, vaultID: String, vaultKey: SymmetricKey, contents: VaultContents) {
        self.store = store
        self.vaultID = vaultID
        self.vaultKey = vaultKey
        self.contents = contents
    }

    public static func create(
        store: VaultStore,
        password: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations
    ) throws -> VaultSession {
        try MasterPassword.validateNew(password)
        return try store.withLock {
            if store.exists { throw VaultError.alreadyExists(store.url.path) }
            let (file, key) = try VaultCrypto.create(password: password, secretKey: secretKey, iterations: iterations)
            try store.write(file, keepBackup: false)
            return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: VaultContents())
        }
    }

    public static func unlock(
        store: VaultStore,
        password: String,
        secretKey: SecretKey,
        minimumIterations: Int = KDFParameters.minimumIterations
    ) throws -> VaultSession {
        let file = try store.read()
        let key = try VaultCrypto.unwrapVaultKey(file, password: password, secretKey: secretKey, minimumIterations: minimumIterations)
        let contents = try VaultCrypto.open(file, vaultKey: key)
        return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: contents)
    }

    public static func unlock(store: VaultStore, vaultKeyData: Data) throws -> VaultSession {
        guard vaultKeyData.count == 32 else { throw VaultError.wrongPasswordOrSecretKey }
        let file = try store.read()
        let key = SymmetricKey(data: vaultKeyData)
        let contents = try VaultCrypto.open(file, vaultKey: key)
        return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: contents)
    }

    public var vaultKeyData: Data { vaultKey.rawData }

    public func reload() throws {
        let file = try store.read()
        guard file.vaultID == vaultID else { throw VaultError.wrongPasswordOrSecretKey }
        contents = try VaultCrypto.open(file, vaultKey: vaultKey)
    }

    public func modify(_ body: (inout VaultContents) throws -> Void) throws {
        try store.withLock {
            let file = try store.read()
            guard file.vaultID == vaultID else { throw VaultError.wrongPasswordOrSecretKey }
            var latest = try VaultCrypto.open(file, vaultKey: vaultKey)
            try body(&latest)
            try store.write(VaultCrypto.seal(latest, into: file, vaultKey: vaultKey))
            contents = latest
        }
    }

    public func changePassword(
        to newPassword: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations
    ) throws {
        try MasterPassword.validateNew(newPassword)
        try store.withLock {
            let file = try store.read()
            guard file.vaultID == vaultID else { throw VaultError.wrongPasswordOrSecretKey }
            let updated = try VaultCrypto.changePassword(
                file, vaultKey: vaultKey, newPassword: newPassword, secretKey: secretKey, iterations: iterations
            )
            try store.write(updated, keepBackup: false)
            try store.removeBackup()
            contents = try VaultCrypto.open(updated, vaultKey: vaultKey)
        }
    }
}
