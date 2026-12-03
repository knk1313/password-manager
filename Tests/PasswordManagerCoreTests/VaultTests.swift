import XCTest
@testable import PasswordManagerCore

let dummyPassword = "dummy-orange-kettle-42"

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pm-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class VaultTests: XCTestCase {
    var directory: URL!
    var store: VaultStore!

    override func setUpWithError() throws {
        directory = try temporaryDirectory()
        store = VaultStore(url: directory.appendingPathComponent("vault/vault.pmvault"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeSession(key: SecretKey = SecretKey.generate()) throws -> (VaultSession, SecretKey) {
        (try VaultSession.create(store: store, password: dummyPassword, secretKey: key, iterations: 1000), key)
    }

    func testCreateUnlockAndModify() throws {
        let (session, key) = try makeSession()
        try session.modify { $0.add(Item(category: .login, title: "Example", username: "user@example.com", password: "dummy-pass-1")) }
        let reopened = try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1)
        XCTAssertEqual(reopened.contents.items.map(\.title), ["Example"])
        XCTAssertEqual(reopened.vaultID, session.vaultID)
    }

    func testPasswordIsNormalized() throws {
        let (_, key) = try makeSession()
        XCTAssertNoThrow(try VaultSession.unlock(store: store, password: "  \(dummyPassword)\n", secretKey: key, minimumIterations: 1))
    }

    func testWrongPasswordOrSecretKeyFails() throws {
        let (_, key) = try makeSession()
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: "dummy-wrong-password", secretKey: key, minimumIterations: 1)) {
            XCTAssertEqual($0 as? VaultError, .wrongPasswordOrSecretKey)
        }
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: .generate(), minimumIterations: 1)) {
            XCTAssertEqual($0 as? VaultError, .wrongPasswordOrSecretKey)
        }
    }

    func testFileHasNoPlaintext() throws {
        let (session, _) = try makeSession()
        try session.modify { $0.add(Item(category: .login, title: "DummyBankTitle", username: "dummy-user", password: "dummy-secret-value")) }
        let text = String(decoding: try Data(contentsOf: store.url), as: UTF8.self)
        for needle in ["DummyBankTitle", "dummy-user", "dummy-secret-value"] {
            XCTAssertFalse(text.contains(needle), needle)
        }
    }

    func testTamperedHeaderIsRejected() throws {
        let (_, key) = try makeSession()
        var file = try store.read()
        file.kdf.iterations = 999
        try store.write(file)
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1))
    }

    func testIterationFloorIsEnforced() throws {
        let (_, key) = try makeSession()
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key)) {
            XCTAssertEqual($0 as? VaultError, .weakKeyDerivation)
        }
    }

    func testPayloadSwapBetweenVaultsIsRejected() throws {
        let (_, key) = try makeSession()
        let other = VaultStore(url: directory.appendingPathComponent("other/vault.pmvault"))
        _ = try VaultSession.create(store: other, password: dummyPassword, secretKey: key, iterations: 1000)
        var mine = try store.read()
        mine.payload = try other.read().payload
        try store.write(mine)
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1))
    }

    func testUnknownVersionIsRejected() throws {
        _ = try makeSession()
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
        json["version"] = 99
        try JSONSerialization.data(withJSONObject: json).write(to: store.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)
        XCTAssertThrowsError(try store.read()) { XCTAssertEqual($0 as? VaultError, .unsupportedFormat) }
    }

    func testChangePassword() throws {
        let (session, key) = try makeSession()
        try session.modify { $0.add(Item(category: .password, title: "Wi-Fi", password: "dummy-wifi")) }
        try session.changePassword(to: "dummy-new-violet-lamp-7", secretKey: key, iterations: 1000)
        XCTAssertThrowsError(try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1))
        let reopened = try VaultSession.unlock(store: store, password: "dummy-new-violet-lamp-7", secretKey: key, minimumIterations: 1)
        XCTAssertEqual(reopened.contents.items.first?.password, "dummy-wifi")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
    }

    func testWeakMasterPasswordIsRefused() {
        XCTAssertThrowsError(try MasterPassword.validateNew("short"))
        XCTAssertThrowsError(try MasterPassword.validateNew("password123"))
        XCTAssertNoThrow(try MasterPassword.validateNew(dummyPassword))
    }

    func testPermissionsAndBackup() throws {
        let (session, _) = try makeSession()
        let mode = (try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
        try session.modify { $0.add(Item(category: .secureNote, title: "Note")) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.backupURL.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.url.path)
        XCTAssertThrowsError(try store.read()) {
            XCTAssertEqual($0 as? VaultError, .insecurePermissions(store.url.path))
        }
    }

    func testModifyMergesConcurrentWrites() throws {
        let (first, key) = try makeSession()
        let second = try VaultSession.unlock(store: store, password: dummyPassword, secretKey: key, minimumIterations: 1)
        try first.modify { $0.add(Item(category: .login, title: "A")) }
        try second.modify { $0.add(Item(category: .login, title: "B")) }
        try first.reload()
        XCTAssertEqual(Set(first.contents.items.map(\.title)), ["A", "B"])
    }

    func testUnlockWithVaultKeyData() throws {
        let (session, _) = try makeSession()
        let again = try VaultSession.unlock(store: store, vaultKeyData: session.vaultKeyData)
        XCTAssertEqual(again.vaultID, session.vaultID)
        XCTAssertThrowsError(try VaultSession.unlock(store: store, vaultKeyData: Data(repeating: 0, count: 32)))
    }

    func testFileSecretKeyStore() throws {
        let keys = FileSecretKeyStore(directory: directory.appendingPathComponent("keys"))
        let key = SecretKey.generate()
        XCTAssertNil(try keys.load(vaultID: "v1"))
        try keys.save(key, vaultID: "v1")
        XCTAssertEqual(try keys.load(vaultID: "v1"), key)
        try keys.delete(vaultID: "v1")
        XCTAssertNil(try keys.load(vaultID: "v1"))
    }
}
