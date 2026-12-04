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

    static func checkRevision(_ contents: VaultContents, vaultID: String, store: VaultStore, allowOlder: Bool) throws {
        guard let revisions = store.revisions else { return }
        if !allowOlder, let seen = revisions.lastSeen(vaultID: vaultID), contents.revision < seen {
            throw VaultError.olderThanSeen(seen: seen, found: contents.revision)
        }
        revisions.record(contents.revision, vaultID: vaultID)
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
            store.revisions?.record(0, vaultID: file.vaultID)
            return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: VaultContents())
        }
    }

    public static func unlock(
        store: VaultStore,
        password: String,
        secretKey: SecretKey,
        minimumIterations: Int = KDFParameters.minimumIterations,
        allowOlder: Bool = false
    ) throws -> VaultSession {
        let file = try store.read()
        let key = try VaultCrypto.unwrapVaultKey(file, password: password, secretKey: secretKey, minimumIterations: minimumIterations)
        let contents = try VaultCrypto.open(file, vaultKey: key)
        try checkRevision(contents, vaultID: file.vaultID, store: store, allowOlder: allowOlder)
        return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: contents)
    }

    public static func unlock(store: VaultStore, vaultKeyData: Data, allowOlder: Bool = false) throws -> VaultSession {
        guard vaultKeyData.count == 32 else { throw VaultError.wrongPasswordOrSecretKey }
        let file = try store.read()
        let key = SymmetricKey(data: vaultKeyData)
        let contents = try VaultCrypto.open(file, vaultKey: key)
        try checkRevision(contents, vaultID: file.vaultID, store: store, allowOlder: allowOlder)
        return VaultSession(store: store, vaultID: file.vaultID, vaultKey: key, contents: contents)
    }

    public var vaultKeyData: Data { vaultKey.rawData }

    func openLatest() throws -> (VaultFile, VaultContents) {
        let file = try store.read()
        guard file.vaultID == vaultID else { throw VaultError.wrongPasswordOrSecretKey }
        return (file, try VaultCrypto.open(file, vaultKey: vaultKey))
    }

    public func reload() throws {
        let (_, latest) = try openLatest()
        try VaultSession.checkRevision(latest, vaultID: vaultID, store: store, allowOlder: false)
        contents = latest
    }

    public func modify(_ body: (inout VaultContents) throws -> Void) throws {
        try store.withLock {
            let (file, opened) = try openLatest()
            try VaultSession.checkRevision(opened, vaultID: vaultID, store: store, allowOlder: false)
            var latest = opened
            try body(&latest)
            latest.revision = opened.revision + 1
            try store.write(VaultCrypto.seal(latest, into: file, vaultKey: vaultKey))
            store.revisions?.record(latest.revision, vaultID: vaultID)
            contents = latest
        }
    }

    public func mergeConflictCopies(at date: Date = Date()) throws -> SyncReport {
        try store.withLock {
            let copies = store.conflictCopies()
            guard !copies.isEmpty else { return SyncReport() }
            let (file, opened) = try openLatest()
            try VaultSession.checkRevision(opened, vaultID: vaultID, store: store, allowOlder: false)
            var latest = opened
            var report = SyncReport()
            var highest = opened.revision
            var merged: [URL] = []
            for copy in copies {
                guard let data = try? Data(contentsOf: copy),
                      let other = try? VaultFile.decode(data), other.vaultID == vaultID,
                      let theirs = try? VaultCrypto.open(other, vaultKey: vaultKey) else { continue }
                report.summary = report.summary + latest.merge(theirs)
                highest = max(highest, theirs.revision)
                merged.append(copy)
            }
            guard !merged.isEmpty else { return report }
            latest.revision = max(highest, store.revisions?.lastSeen(vaultID: vaultID) ?? 0) + 1
            try store.write(VaultCrypto.seal(latest, into: file, vaultKey: vaultKey), at: date)
            store.revisions?.record(latest.revision, vaultID: vaultID)
            contents = latest
            for copy in merged {
                try store.setAside(copy, at: date)
            }
            report.copies = merged.map(\.lastPathComponent)
            return report
        }
    }

    public func adoptCurrentFile() throws {
        try store.withLock {
            let (file, opened) = try openLatest()
            var latest = opened
            latest.revision = max(opened.revision, store.revisions?.lastSeen(vaultID: vaultID) ?? 0) + 1
            try store.write(VaultCrypto.seal(latest, into: file, vaultKey: vaultKey))
            store.revisions?.record(latest.revision, vaultID: vaultID)
            contents = latest
        }
    }

    public func restore(_ snapshot: VaultSnapshot) throws {
        let snapshotFile = try VaultFile.decode(Data(contentsOf: snapshot.url))
        guard snapshotFile.vaultID == vaultID else { throw VaultError.snapshotMismatch }
        let restored = try VaultCrypto.open(snapshotFile, vaultKey: vaultKey)
        try store.withLock {
            let (file, current) = try openLatest()
            try store.makeSnapshot()
            var latest = restored
            latest.revision = max(current.revision, store.revisions?.lastSeen(vaultID: vaultID) ?? 0) + 1
            try store.write(VaultCrypto.seal(latest, into: file, vaultKey: vaultKey))
            store.revisions?.record(latest.revision, vaultID: vaultID)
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
            for snapshot in store.snapshots() {
                guard let old = try? VaultFile.decode(Data(contentsOf: snapshot.url)), old.vaultID == vaultID,
                      let snapshotContents = try? VaultCrypto.open(old, vaultKey: vaultKey)
                else { continue }
                try store.atomicWrite(VaultCrypto.seal(snapshotContents, into: updated, vaultKey: vaultKey).encoded(), to: snapshot.url)
            }
            contents = try VaultCrypto.open(updated, vaultKey: vaultKey)
        }
    }
}
