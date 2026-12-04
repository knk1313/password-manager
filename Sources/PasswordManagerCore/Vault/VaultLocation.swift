import Foundation

public enum VaultLocationError: Error, Equatable, LocalizedError {
    case fixedByEnvironment
    case copyFailed
    case notAVault(String)

    public var errorDescription: String? {
        switch self {
        case .fixedByEnvironment: return "PM_VAULT で保管庫の場所を決めているので、ここでは変えられない"
        case .copyFailed: return "保管庫を新しい場所に写せなかった。元の場所の保管庫はそのまま"
        case .notAVault(let path): return "\(path) は保管庫のファイルではない"
        }
    }
}

public enum VaultLocation {
    public static let fileName = "location"

    public static func read(_ pointer: URL) -> URL? {
        guard let text = try? String(contentsOf: pointer, encoding: .utf8) else { return nil }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }

    public static func write(_ vaultURL: URL?, to pointer: URL) throws {
        guard let vaultURL else {
            if FileManager.default.fileExists(atPath: pointer.path) {
                try FileManager.default.removeItem(at: pointer)
            }
            return
        }
        let directory = pointer.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let store = VaultStore(url: pointer)
        try store.atomicWrite(Data((vaultURL.standardizedFileURL.path + "\n").utf8), to: pointer)
    }

    public static func check(_ vaultURL: URL) throws -> VaultFile {
        guard let data = try? Data(contentsOf: vaultURL), let file = try? VaultFile.decode(data) else {
            throw VaultLocationError.notAVault(vaultURL.path)
        }
        return file
    }
}
