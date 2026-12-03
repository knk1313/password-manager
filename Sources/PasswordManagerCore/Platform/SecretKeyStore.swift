import Foundation
#if canImport(Security)
import Security
#endif

public protocol SecretKeyStore {
    func load(vaultID: String) throws -> SecretKey?
    func save(_ key: SecretKey, vaultID: String) throws
    func delete(vaultID: String) throws
}

public final class InMemorySecretKeyStore: SecretKeyStore {
    private var keys: [String: SecretKey] = [:]

    public init() {}

    public func load(vaultID: String) throws -> SecretKey? { keys[vaultID] }
    public func save(_ key: SecretKey, vaultID: String) throws { keys[vaultID] = key }
    public func delete(vaultID: String) throws { keys[vaultID] = nil }
}

public struct SecretKeyStoreError: Error, LocalizedError {
    public let status: Int32
    public var errorDescription: String? { "キーチェーンの操作に失敗した（\(status)）" }
}

#if canImport(Security)
public struct KeychainSecretKeyStore: SecretKeyStore {
    public static let service = "com.knk1313.password-manager.secret-key"

    public init() {}

    func baseQuery(vaultID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainSecretKeyStore.service,
            kSecAttrAccount as String: vaultID,
        ]
    }

    public func load(vaultID: String) throws -> SecretKey? {
        var query = baseQuery(vaultID: vaultID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SecretKeyStoreError(status: status)
        }
        return try SecretKey(bytes: data)
    }

    public func save(_ key: SecretKey, vaultID: String) throws {
        try delete(vaultID: vaultID)
        var query = baseQuery(vaultID: vaultID)
        query[kSecValueData as String] = key.bytes
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecAttrLabel as String] = "Password Manager Secret Key"
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretKeyStoreError(status: status) }
    }

    public func delete(vaultID: String) throws {
        let status = SecItemDelete(baseQuery(vaultID: vaultID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretKeyStoreError(status: status)
        }
    }
}
#endif

public struct FileSecretKeyStore: SecretKeyStore {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    func url(vaultID: String) -> URL {
        directory.appendingPathComponent("secret-key-\(vaultID)")
    }

    public func load(vaultID: String) throws -> SecretKey? {
        let path = url(vaultID: vaultID)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        return try SecretKey(parsing: String(decoding: Data(contentsOf: path), as: UTF8.self))
    }

    public func save(_ key: SecretKey, vaultID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = url(vaultID: vaultID)
        FileManager.default.createFile(atPath: path.path, contents: nil, attributes: [.posixPermissions: 0o600])
        try Data(key.formatted.utf8).write(to: path)
    }

    public func delete(vaultID: String) throws {
        let path = url(vaultID: vaultID)
        if FileManager.default.fileExists(atPath: path.path) {
            try FileManager.default.removeItem(at: path)
        }
    }
}

public enum SecretKeyStores {
    public static func platformDefault(environment: [String: String] = ProcessInfo.processInfo.environment) -> SecretKeyStore {
        #if canImport(Security)
        return KeychainSecretKeyStore()
        #else
        let config = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return FileSecretKeyStore(directory: config.appendingPathComponent("password-manager", isDirectory: true))
        #endif
    }
}
