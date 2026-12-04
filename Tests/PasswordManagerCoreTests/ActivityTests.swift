import XCTest
@testable import PasswordManagerCore

final class ActivityTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000)

    func contents() -> (VaultContents, Item) {
        var contents = VaultContents()
        let item = Item(category: .login, title: "Dummy Site", username: "dummy-user", password: "dummy-pass", urls: ["https://example.com"])
        contents.add(item)
        return (contents, item)
    }

    func testRecordsTargetsWithoutValues() throws {
        let (contents, item) = contents()
        let resolve = AgentActivity(
            AgentRequest(references: ["pm://Dummy%20Site/password"], command: "Claude Code から pm run npm test"),
            response: AgentResponse(status: .ok, values: ["dummy-pass"]), requester: "zsh", contents: contents, at: now
        )
        XCTAssertEqual(resolve.kind, "値を渡す")
        XCTAssertEqual(resolve.targets, ["pm://Dummy%20Site/password"])
        XCTAssertEqual(resolve.outcome, .allowed)
        XCTAssertNil(resolve.message)

        let fill = AgentActivity(
            AgentRequest(kind: .fill, command: "Chrome 拡張", url: "https://example.com/login", itemID: item.id.uuidString),
            response: AgentResponse(status: .ok, credentials: AgentCredentials(username: "dummy-user", password: "dummy-pass", oneTimeCode: nil)),
            requester: "Google Chrome", contents: contents, at: now
        )
        XCTAssertEqual(fill.targets, ["Dummy Site"])

        let store = AgentActivity(
            AgentRequest(kind: .store, command: "pm set", references: ["pm://Stripe/KEY"], value: "dummy-stored-secret"),
            response: AgentResponse(status: .denied, message: "Password Manager で上書きを許可されなかった"),
            requester: "zsh", contents: contents, at: now
        )
        XCTAssertEqual(store.outcome, .denied)
        XCTAssertEqual(store.message, "Password Manager で上書きを許可されなかった")

        let save = AgentActivity(
            AgentRequest(kind: .save, command: "Chrome 拡張", url: "https://login.example.com/signup"),
            response: AgentResponse(status: .error, message: "dummy error"), requester: "Google Chrome", contents: contents, at: now
        )
        XCTAssertEqual(save.targets, ["login.example.com"])
        XCTAssertEqual(save.outcome, .failed)

        let encoded = String(decoding: try JSONEncoder().encode([resolve, fill, store, save]), as: UTF8.self)
        XCTAssertFalse(encoded.contains("dummy-pass"))
        XCTAssertFalse(encoded.contains("dummy-stored-secret"))
        XCTAssertFalse(encoded.contains("dummy-user"))
    }

    func testLogKeepsNewestWithinLimits() {
        var log = AgentActivityLog()
        let old = AgentActivity(date: now.addingTimeInterval(-AgentActivityLog.retention - 1), requester: "zsh", command: "old", kind: "値を渡す", outcome: .allowed)
        log.append(old, now: now)
        XCTAssertTrue(log.entries.isEmpty)
        for index in 0..<(AgentActivityLog.maxEntries + 5) {
            log.append(AgentActivity(date: now.addingTimeInterval(Double(index)), requester: index % 2 == 0 ? "zsh" : "Google Chrome", command: "c\(index)", kind: "値を渡す", outcome: .allowed), now: now)
        }
        XCTAssertEqual(log.entries.count, AgentActivityLog.maxEntries)
        XCTAssertEqual(log.entries.first?.command, "c\(AgentActivityLog.maxEntries + 4)")
        XCTAssertTrue(log.filtered(requester: "chrome").allSatisfy { $0.requester == "Google Chrome" })
        XCTAssertEqual(log.filtered(since: now.addingTimeInterval(Double(AgentActivityLog.maxEntries + 3))).count, 2)
        XCTAssertEqual(AgentActivity(date: now, requester: "zsh", command: String(repeating: "x", count: 500), kind: "k", outcome: .allowed).command.count, AgentActivity.commandLimit)
    }

    func testStoreIsEncryptedWithTheVaultKey() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-activity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 7, count: 32)
        let store = AgentActivityStore(directory: directory, vaultKeyData: key)
        XCTAssertTrue(store.load().entries.isEmpty)
        let entry = AgentActivity(date: now, requester: "zsh", command: "Claude Code から pm run", kind: "値を渡す", targets: ["pm://Dummy/TOKEN"], outcome: .allowed)
        try store.append(entry, now: now)
        XCTAssertEqual(store.load().entries, [entry])
        let raw = String(decoding: try Data(contentsOf: store.url), as: UTF8.self)
        XCTAssertFalse(raw.contains("pm://Dummy"))
        XCTAssertFalse(raw.contains("Claude"))
        XCTAssertTrue(AgentActivityStore(directory: directory, vaultKeyData: Data(repeating: 8, count: 32)).load().entries.isEmpty)
        store.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
    }
}
