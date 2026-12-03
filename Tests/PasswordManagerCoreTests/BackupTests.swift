import XCTest
@testable import PasswordManagerCore

final class BackupTests: XCTestCase {
    var directory: URL!
    var revisions: InMemoryRevisionStore!
    var store: VaultStore!

    override func setUpWithError() throws {
        directory = try temporaryDirectory()
        revisions = InMemoryRevisionStore()
        store = VaultStore(url: directory.appendingPathComponent("vault/vault.pmvault"), revisions: revisions)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeSession() throws -> (VaultSession, SecretKey) {
        let key = SecretKey.generate()
        return (try VaultSession.create(store: store, password: dummyPassword, secretKey: key, iterations: 1000), key)
    }

    func add(_ title: String, to session: VaultSession) throws {
        try session.modify { $0.add(Item(category: .password, title: title, password: "dummy-\(title)")) }
    }

    func testEachSaveCountsUp() throws {
        let (session, key) = try makeSession()
        try add("a", to: session)
        try add("b", to: session)
        XCTAssertEqual(session.contents.revision, 2)
        XCTAssertEqual(revisions.lastSeen(vaultID: session.vaultID), 2)
        let reopened = try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1)
        XCTAssertEqual(reopened.contents.revision, 2)
    }

    func testOlderFileIsRefusedUntilAccepted() throws {
        let (session, key) = try makeSession()
        try add("a", to: session)
        let older = try Data(contentsOf: store.url)
        try add("b", to: session)
        try older.write(to: store.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)

        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1)) { error in
            XCTAssertEqual(error as? VaultError, .olderThanSeen(seen: 2, found: 1))
        }
        XCTAssertThrowsError(try session.reload())
        XCTAssertThrowsError(try add("c", to: session))

        let accepted = try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1, allowOlder: true)
        try accepted.adoptCurrentFile()
        XCTAssertEqual(accepted.contents.items.map(\.title), ["a"])
        XCTAssertEqual(accepted.contents.revision, 3)
        XCTAssertNoThrow(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1))
    }

    func testVaultsWithoutRevisionsStillOpen() throws {
        let (session, key) = try makeSession()
        try add("a", to: session)
        let plain = VaultStore(url: store.url)
        XCTAssertNoThrow(try VaultSession.unlock(store: plain, password: dummyPassword, secretKey: key, minimumIterations: 1))
        let legacy = try JSONDecoder().decode(VaultContents.self, from: Data(#"{"items":[]}"#.utf8))
        XCTAssertEqual(legacy.revision, 0)
    }

    func testSnapshotsAreTakenOncePerDayAndPruned() throws {
        let (session, _) = try makeSession()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try store.write(try store.read(), at: start)
        try store.write(try store.read(), at: start.addingTimeInterval(3600))
        XCTAssertEqual(store.snapshots().count, 1)
        try store.write(try store.read(), at: start.addingTimeInterval(VaultStore.snapshotInterval + 1))
        XCTAssertEqual(store.snapshots().count, 2)

        for day in 2...40 {
            try store.makeSnapshot(at: start.addingTimeInterval(Double(day) * VaultStore.snapshotInterval))
        }
        let snapshots = store.snapshots()
        XCTAssertEqual(snapshots.count, VaultStore.snapshotsKept)
        XCTAssertEqual(snapshots.first?.date, start.addingTimeInterval(40 * VaultStore.snapshotInterval))
        let attributes = try FileManager.default.attributesOfItem(atPath: try XCTUnwrap(snapshots.first).url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(session.contents.items.count, 0)
    }

    func testRestoreBringsBackItemsAsANewSave() throws {
        let (session, key) = try makeSession()
        try add("a", to: session)
        let snapshot = try store.makeSnapshot()
        try session.modify { $0.items.removeAll() }
        try add("b", to: session)

        try session.restore(snapshot)
        XCTAssertEqual(session.contents.items.map(\.title), ["a"])
        XCTAssertEqual(session.contents.revision, 4)
        XCTAssertEqual(store.snapshots().count, 3)

        let reopened = try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1)
        XCTAssertEqual(reopened.contents.items.map(\.title), ["a"])
    }

    func testRestoreRefusesAnotherVault() throws {
        let (session, _) = try makeSession()
        let otherStore = VaultStore(url: directory.appendingPathComponent("other/vault.pmvault"))
        _ = try VaultSession.create(store: otherStore, password: dummyPassword, secretKey: SecretKey.generate(), iterations: 1000)
        let foreign = try otherStore.makeSnapshot()
        XCTAssertThrowsError(try session.restore(foreign)) { error in
            XCTAssertEqual(error as? VaultError, .snapshotMismatch)
        }
    }

    func testChangingPasswordRewrapsSnapshots() throws {
        let (session, key) = try makeSession()
        try add("a", to: session)
        let snapshot = try store.makeSnapshot()
        try session.changePassword(to: "dummy-new-kettle-77", secretKey: key, iterations: 1000)

        let oldFile = try VaultFile.decode(Data(contentsOf: snapshot.url))
        XCTAssertThrowsError(try VaultCrypto.unwrapVaultKey(oldFile, password: dummyPassword, secretKey: key, minimumIterations: 1))
        let vaultKey = try VaultCrypto.unwrapVaultKey(oldFile, password: "dummy-new-kettle-77", secretKey: key, minimumIterations: 1)
        XCTAssertEqual(try VaultCrypto.open(oldFile, vaultKey: vaultKey).items.map(\.title), ["a"])
    }

    func testFileRevisionStoreOnlyMovesForward() throws {
        let revisionStore = FileRevisionStore(directory: directory.appendingPathComponent("state"))
        XCTAssertNil(revisionStore.lastSeen(vaultID: "abc-123"))
        revisionStore.record(5, vaultID: "abc-123")
        revisionStore.record(3, vaultID: "abc-123")
        XCTAssertEqual(revisionStore.lastSeen(vaultID: "abc-123"), 5)
        revisionStore.record(1, vaultID: "../escape")
        XCTAssertNil(revisionStore.lastSeen(vaultID: "../escape"))
    }
}
