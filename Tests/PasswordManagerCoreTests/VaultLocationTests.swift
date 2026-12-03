import XCTest
@testable import PasswordManagerCore

final class VaultLocationTests: XCTestCase {
    var directory: URL!
    var support: URL!
    var store: VaultStore!

    override func setUpWithError() throws {
        directory = try temporaryDirectory()
        support = directory.appendingPathComponent("support", isDirectory: true)
        store = VaultStore(
            url: support.appendingPathComponent(VaultStore.fileName),
            revisions: InMemoryRevisionStore(),
            supportDirectory: support,
            locationFile: support.appendingPathComponent(VaultLocation.fileName)
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeSession() throws -> (VaultSession, SecretKey) {
        let key = SecretKey.generate()
        let session = try VaultSession.create(store: store, password: dummyPassword, secretKey: key, iterations: 1000)
        try session.modify { $0.add(Item(category: .password, title: "GitHub", password: "dummy-github")) }
        return (session, key)
    }

    func testMovingCopiesTheVaultAndPointsToIt() throws {
        let (session, key) = try makeSession()
        try store.makeSnapshot(at: Date(timeIntervalSince1970: 0))
        let snapshotCount = store.snapshots().count
        XCTAssertGreaterThanOrEqual(snapshotCount, 1)
        let cloud = directory.appendingPathComponent("cloud", isDirectory: true)

        let moved = try store.relocated(to: cloud)

        XCTAssertEqual(moved.url.path, cloud.appendingPathComponent(VaultStore.fileName).path)
        XCTAssertFalse(moved.isAtDefaultLocation)
        XCTAssertFalse(store.exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
        XCTAssertTrue(store.snapshots().isEmpty)
        XCTAssertEqual(moved.snapshots().count, snapshotCount)
        XCTAssertEqual(VaultLocation.read(support.appendingPathComponent(VaultLocation.fileName))?.path, moved.url.standardizedFileURL.path)
        let attributes = try FileManager.default.attributesOfItem(atPath: moved.url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let reopened = try VaultSession.unlock(store: moved, password: dummyPassword, secretKey: key, minimumIterations: 1)
        XCTAssertEqual(reopened.vaultID, session.vaultID)
        XCTAssertEqual(reopened.contents.items.map(\.title), ["GitHub"])
    }

    func testStandardFollowsThePointer() throws {
        _ = try makeSession()
        let cloud = directory.appendingPathComponent("cloud", isDirectory: true)
        let moved = try store.relocated(to: cloud)
        let environment = ["XDG_CONFIG_HOME": directory.path, "HOME": directory.path]
        #if !os(macOS)
        let pointer = directory.appendingPathComponent("password-manager/\(VaultLocation.fileName)")
        try VaultLocation.write(moved.url, to: pointer)
        let found = VaultStore.standard(environment: environment)
        XCTAssertEqual(found.url.standardizedFileURL.path, moved.url.standardizedFileURL.path)
        XCTAssertEqual(found.supportDirectory.path, directory.appendingPathComponent("password-manager").path)
        XCTAssertTrue(found.canRelocate)
        #endif
        let fixed = VaultStore.standard(environment: ["PM_VAULT": moved.url.path])
        XCTAssertEqual(fixed.url.path, moved.url.path)
        XCTAssertFalse(fixed.canRelocate)
        XCTAssertThrowsError(try fixed.relocated(to: directory)) { error in
            XCTAssertEqual(error as? VaultLocationError, .fixedByEnvironment)
        }
    }

    func testMovingBackHomeRemovesThePointer() throws {
        _ = try makeSession()
        let moved = try store.relocated(to: directory.appendingPathComponent("cloud", isDirectory: true))
        let home = try moved.relocated(to: support)
        XCTAssertTrue(home.isAtDefaultLocation)
        XCTAssertTrue(home.exists)
        XCTAssertFalse(moved.exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent(VaultLocation.fileName).path))
    }

    func testMovingOntoAnotherVaultIsRefused() throws {
        _ = try makeSession()
        let cloud = directory.appendingPathComponent("cloud", isDirectory: true)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let other = cloud.appendingPathComponent(VaultStore.fileName)
        try Data("dummy-other".utf8).write(to: other)

        XCTAssertThrowsError(try store.relocated(to: cloud)) { error in
            XCTAssertEqual(error as? VaultError, .alreadyExists(other.path))
        }
        XCTAssertTrue(store.exists)
        XCTAssertNil(VaultLocation.read(support.appendingPathComponent(VaultLocation.fileName)))
    }

    func testUsingAnotherMacsVaultChecksTheFile() throws {
        let notVault = directory.appendingPathComponent("notes.pmvault")
        try Data("dummy-notes".utf8).write(to: notVault)
        XCTAssertThrowsError(try VaultLocation.check(notVault)) { error in
            XCTAssertEqual(error as? VaultLocationError, .notAVault(notVault.path))
        }

        _ = try makeSession()
        let moved = try store.relocated(to: directory.appendingPathComponent("cloud", isDirectory: true))
        XCTAssertNoThrow(try VaultLocation.check(moved.url))
        let pointed = try store.pointing(to: moved.url)
        XCTAssertEqual(pointed.url, moved.url)
        XCTAssertEqual(pointed.supportDirectory, support)
    }

    func testSocketsStayInTheSupportFolder() throws {
        _ = try makeSession()
        let moved = try store.relocated(to: directory.appendingPathComponent("cloud", isDirectory: true))
        XCTAssertEqual(SSHAgentSocket.defaultPath(for: moved), SSHAgentSocket.defaultPath(for: store))
        XCTAssertEqual(moved.supportDirectory, support)
    }
}
