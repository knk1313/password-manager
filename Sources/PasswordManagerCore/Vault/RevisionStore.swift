import Foundation

public protocol RevisionStore: Sendable {
    func lastSeen(vaultID: String) -> Int?
    func record(_ revision: Int, vaultID: String)
}

public final class InMemoryRevisionStore: RevisionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var revisions: [String: Int] = [:]

    public init() {}

    public func lastSeen(vaultID: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return revisions[vaultID]
    }

    public func record(_ revision: Int, vaultID: String) {
        lock.lock()
        defer { lock.unlock() }
        revisions[vaultID] = max(revisions[vaultID] ?? revision, revision)
    }
}

public struct FileRevisionStore: RevisionStore {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    func url(vaultID: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard !vaultID.isEmpty, vaultID.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return directory.appendingPathComponent("revision-\(vaultID)")
    }

    public func lastSeen(vaultID: String) -> Int? {
        guard let path = url(vaultID: vaultID), let data = try? Data(contentsOf: path) else { return nil }
        return Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func record(_ revision: Int, vaultID: String) {
        guard let path = url(vaultID: vaultID) else { return }
        if let seen = lastSeen(vaultID: vaultID), seen >= revision { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data("\(revision)\n".utf8).write(to: path, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }
}

public enum RevisionStores {
    public static func platformDefault(environment: [String: String] = ProcessInfo.processInfo.environment) -> RevisionStore {
        if let path = environment["PM_STATE_DIR"], !path.isEmpty {
            return FileRevisionStore(directory: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        #if os(macOS)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileRevisionStore(directory: base.appendingPathComponent("com.knk1313.password-manager", isDirectory: true))
        #else
        let state = environment["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
        return FileRevisionStore(directory: state.appendingPathComponent("password-manager", isDirectory: true))
        #endif
    }
}

public struct VaultSnapshot: Equatable, Sendable {
    public let url: URL
    public let date: Date

    public var name: String { url.lastPathComponent }

    static let prefix = "vault-"
    static let suffix = ".pmvault"

    static var formatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }

    static func fileName(for date: Date) -> String {
        prefix + formatter.string(from: date) + suffix
    }

    init?(url: URL) {
        let name = url.lastPathComponent
        guard name.hasPrefix(VaultSnapshot.prefix), name.hasSuffix(VaultSnapshot.suffix) else { return nil }
        let stamp = String(name.dropFirst(VaultSnapshot.prefix.count).dropLast(VaultSnapshot.suffix.count))
        guard let date = VaultSnapshot.formatter.date(from: stamp) else { return nil }
        self.url = url
        self.date = date
    }
}
