#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

private func posixWrite(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
    #if canImport(Darwin)
    return Darwin.write(fd, buffer, count)
    #else
    return Glibc.write(fd, buffer, count)
    #endif
}

public struct VaultStore: Sendable {
    public static let snapshotInterval: TimeInterval = 24 * 60 * 60
    public static let snapshotsKept = 30

    public static let fileName = "vault.pmvault"

    public let url: URL
    public let revisions: RevisionStore?
    public let supportDirectory: URL
    public let locationFile: URL?

    public init(url: URL, revisions: RevisionStore? = nil, supportDirectory: URL? = nil, locationFile: URL? = nil) {
        self.url = url
        self.revisions = revisions
        self.supportDirectory = supportDirectory ?? url.deletingLastPathComponent()
        self.locationFile = locationFile
    }

    public static func supportDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        #if os(macOS)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PasswordManager", isDirectory: true)
        #else
        let config = environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return config.appendingPathComponent("password-manager", isDirectory: true)
        #endif
    }

    public static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        revisions: RevisionStore? = nil
    ) -> VaultStore {
        if let path = environment["PM_VAULT"], !path.isEmpty {
            return VaultStore(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), revisions: revisions)
        }
        let support = supportDirectory(environment: environment)
        let pointer = support.appendingPathComponent(VaultLocation.fileName)
        let url = VaultLocation.read(pointer) ?? support.appendingPathComponent(fileName)
        return VaultStore(url: url, revisions: revisions, supportDirectory: support, locationFile: pointer)
    }

    public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        standard(environment: environment).url
    }

    public var isAtDefaultLocation: Bool {
        url.standardizedFileURL == supportDirectory.appendingPathComponent(VaultStore.fileName).standardizedFileURL
    }

    public var canRelocate: Bool { locationFile != nil }

    public func pointing(to vaultURL: URL) throws -> VaultStore {
        guard let locationFile else { throw VaultLocationError.fixedByEnvironment }
        let target = VaultStore(url: vaultURL, revisions: revisions, supportDirectory: supportDirectory, locationFile: locationFile)
        try VaultLocation.write(target.isAtDefaultLocation ? nil : vaultURL, to: locationFile)
        return target
    }

    public func relocated(to directory: URL) throws -> VaultStore {
        guard locationFile != nil else { throw VaultLocationError.fixedByEnvironment }
        let destination = directory.appendingPathComponent(VaultStore.fileName)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return self }
        let target = VaultStore(url: destination, revisions: revisions, supportDirectory: supportDirectory, locationFile: locationFile)
        if target.exists { throw VaultError.alreadyExists(destination.path) }
        try withLock {
            let file = try read()
            try target.ensureDirectory()
            try target.atomicWrite(file.encoded(), to: target.url)
            guard try target.read().vaultID == file.vaultID else { throw VaultLocationError.copyFailed }
            let manager = FileManager.default
            if manager.fileExists(atPath: backupURL.path) {
                try target.atomicWrite(Data(contentsOf: backupURL), to: target.backupURL)
            }
            for snapshot in snapshots() {
                try manager.createDirectory(at: target.snapshotsDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try target.atomicWrite(Data(contentsOf: snapshot.url), to: target.snapshotsDirectory.appendingPathComponent(snapshot.name))
            }
            _ = try pointing(to: destination)
            try? manager.removeItem(at: url)
            try? manager.removeItem(at: backupURL)
            for snapshot in snapshots() { try? manager.removeItem(at: snapshot.url) }
        }
        return target
    }

    public var backupURL: URL { url.appendingPathExtension("bak") }
    var lockURL: URL { url.appendingPathExtension("lock") }
    var directory: URL { url.deletingLastPathComponent() }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public func read() throws -> VaultFile {
        guard exists else { throw VaultError.noVault(url.path) }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        if let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 != 0 {
            throw VaultError.insecurePermissions(url.path)
        }
        return try VaultFile.decode(Data(contentsOf: url))
    }

    public func write(_ file: VaultFile, keepBackup: Bool = true, at date: Date = Date()) throws {
        try ensureDirectory()
        if keepBackup, exists {
            try atomicWrite(Data(contentsOf: url), to: backupURL)
            try? snapshotIfDue(at: date)
        }
        try atomicWrite(file.encoded(), to: url)
    }

    public var snapshotsDirectory: URL { directory.appendingPathComponent("backups", isDirectory: true) }

    public func snapshots() -> [VaultSnapshot] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: snapshotsDirectory.path)) ?? []
        return names
            .compactMap { VaultSnapshot(url: snapshotsDirectory.appendingPathComponent($0)) }
            .sorted { $0.date > $1.date }
    }

    @discardableResult
    public func makeSnapshot(at date: Date = Date()) throws -> VaultSnapshot {
        guard exists else { throw VaultError.noVault(url.path) }
        try FileManager.default.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var stamp = date
        var destination = snapshotsDirectory.appendingPathComponent(VaultSnapshot.fileName(for: stamp))
        while FileManager.default.fileExists(atPath: destination.path) {
            stamp = stamp.addingTimeInterval(0.001)
            destination = snapshotsDirectory.appendingPathComponent(VaultSnapshot.fileName(for: stamp))
        }
        try atomicWrite(Data(contentsOf: url), to: destination)
        for old in snapshots().dropFirst(VaultStore.snapshotsKept) {
            try? FileManager.default.removeItem(at: old.url)
        }
        guard let snapshot = VaultSnapshot(url: destination) else { throw VaultError.unsupportedFormat }
        return snapshot
    }

    func snapshotIfDue(at date: Date) throws {
        if let newest = snapshots().first, date.timeIntervalSince(newest.date) < VaultStore.snapshotInterval {
            return
        }
        try makeSnapshot(at: date)
    }

    public func removeBackup() throws {
        if FileManager.default.fileExists(atPath: backupURL.path) {
            try FileManager.default.removeItem(at: backupURL)
        }
    }

    public var mergedDirectory: URL { snapshotsDirectory.appendingPathComponent("merged", isDirectory: true) }

    public func conflictCopies() -> [URL] {
        let ext = url.pathExtension
        guard !ext.isEmpty else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0 != url.lastPathComponent && !$0.hasPrefix(".") && ($0 as NSString).pathExtension == ext }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    func setAside(_ copy: URL, at date: Date) throws {
        try FileManager.default.createDirectory(at: mergedDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stamp = Int(date.timeIntervalSince1970)
        let destination = mergedDirectory.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(8))-\(copy.lastPathComponent)")
        try FileManager.default.moveItem(at: copy, to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }

    func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func atomicWrite(_ data: Data, to destination: URL) throws {
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var ok = false
        defer {
            if !ok { unlink(temp.path) }
        }
        let written = data.withUnsafeBytes { buffer -> Int in
            var offset = 0
            while offset < buffer.count {
                let n = posixWrite(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n <= 0 { return -1 }
                offset += n
            }
            return offset
        }
        let synced = fsync(fd)
        close(fd)
        guard written == data.count, synced == 0 else { throw POSIXError(.EIO) }
        guard rename(temp.path, destination.path) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        ok = true
    }

    public func withLock<T>(timeout: TimeInterval = 5, _ body: () throws -> T) throws -> T {
        try ensureDirectory()
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        let deadline = Date().addingTimeInterval(timeout)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if Date() >= deadline { throw VaultError.locked }
            usleep(50_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
