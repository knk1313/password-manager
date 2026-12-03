import Foundation
import PasswordManagerCore
import XCTest

final class UsageTests: XCTestCase {
    func item(_ title: String, created: TimeInterval, updated: TimeInterval, favorite: Bool = false) -> Item {
        Item(
            category: .password, title: title, password: "dummy-\(title)", favorite: favorite,
            createdAt: Date(timeIntervalSince1970: created), updatedAt: Date(timeIntervalSince1970: updated)
        )
    }

    func testSortsByEachOrder() {
        let a = item("Alpha", created: 30, updated: 10)
        let b = item("Bravo", created: 10, updated: 30)
        let c = item("Charlie", created: 20, updated: 20)
        var log = UsageLog(vaultID: "dummy-vault")
        log.record(c.id, at: Date(timeIntervalSince1970: 100))
        log.record(a.id, at: Date(timeIntervalSince1970: 50))
        let items = [b, c, a]
        XCTAssertEqual(log.sorted(items, by: .title).map(\.title), ["Alpha", "Bravo", "Charlie"])
        XCTAssertEqual(log.sorted(items, by: .recentlyUsed).map(\.title), ["Charlie", "Alpha", "Bravo"])
        XCTAssertEqual(log.sorted(items, by: .updated).map(\.title), ["Bravo", "Charlie", "Alpha"])
        XCTAssertEqual(log.sorted(items, by: .created).map(\.title), ["Alpha", "Charlie", "Bravo"])
    }

    func testQuickAccessPutsRecentFirstUntilSearching() {
        let favorite = item("Alpha", created: 0, updated: 0, favorite: true)
        let used = item("Bravo", created: 0, updated: 0)
        let plain = item("Charlie", created: 0, updated: 0)
        var log = UsageLog(vaultID: "dummy-vault")
        log.record(used.id, at: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(log.quickAccess([plain, favorite, used], query: "").map(\.title), ["Bravo", "Alpha", "Charlie"])
        XCTAssertEqual(log.quickAccess([plain, favorite, used], query: "a").map(\.title), ["Alpha", "Bravo", "Charlie"])
    }

    func testQuickAccessPutsTheItemUsedInThisAppFirst() {
        let favorite = item("Alpha", created: 0, updated: 0, favorite: true)
        let slack = item("Bravo", created: 0, updated: 0)
        let recent = item("Charlie", created: 0, updated: 0)
        var log = UsageLog(vaultID: "dummy-vault")
        log.recordApp("com.example.dummy-chat", item: slack.id, at: Date(timeIntervalSince1970: 10))
        log.record(recent.id, at: Date(timeIntervalSince1970: 20))
        let items = [favorite, slack, recent]
        XCTAssertEqual(log.quickAccess(items, query: "", app: "com.example.dummy-chat").map(\.title), ["Bravo", "Charlie", "Alpha"])
        XCTAssertEqual(log.quickAccess(items, query: "a", app: "com.example.dummy-chat").map(\.title), ["Bravo", "Alpha", "Charlie"])
        XCTAssertEqual(log.quickAccess(items, query: "", app: "com.example.other").map(\.title), ["Charlie", "Bravo", "Alpha"])
        XCTAssertEqual(log.quickAccess(items, query: "").map(\.title), ["Charlie", "Bravo", "Alpha"])
        XCTAssertEqual(log.rememberedItem(forApp: "com.example.dummy-chat"), slack.id)
        XCTAssertNil(log.rememberedItem(forApp: nil))

        log.forgetApp("com.example.dummy-chat")
        XCTAssertNil(log.rememberedItem(forApp: "com.example.dummy-chat"))
        log.recordApp("", item: slack.id, at: Date(timeIntervalSince1970: 30))
        XCTAssertTrue(log.apps.isEmpty)
    }

    func testAppMemoryDropsDeletedItemsAndOldFilesStillLoad() throws {
        let kept = item("Alpha", created: 0, updated: 0)
        let gone = item("Bravo", created: 0, updated: 0)
        var log = UsageLog(vaultID: "dummy-vault")
        log.recordApp("com.example.a", item: kept.id, at: Date(timeIntervalSince1970: 10))
        log.recordApp("com.example.b", item: gone.id, at: Date(timeIntervalSince1970: 20))
        log.keepOnly([kept.id])
        XCTAssertEqual(log.apps, ["com.example.a": kept.id])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try log.encoded().write(to: url)
        XCTAssertEqual(UsageLog.load(from: url, vaultID: "dummy-vault"), log)

        let old = #"{"lastUsed":["\#(kept.id.uuidString)",10],"vaultID":"dummy-vault"}"#
        try Data(old.utf8).write(to: url)
        let loaded = UsageLog.load(from: url, vaultID: "dummy-vault")
        XCTAssertEqual(loaded.lastUsed[kept.id], Date(timeIntervalSince1970: 10))
        XCTAssertEqual(loaded.apps, [:])
    }

    func testAppMemoryKeepsTheMostRecentApps() {
        var log = UsageLog(vaultID: "dummy-vault")
        let items = (0...UsageLog.maxApps).map { item("Item \($0)", created: 0, updated: 0) }
        for (index, entry) in items.enumerated() {
            log.recordApp("com.example.app\(index)", item: entry.id, at: Date(timeIntervalSince1970: TimeInterval(index + 1)))
        }
        XCTAssertEqual(log.apps.count, UsageLog.maxApps)
        XCTAssertNil(log.apps["com.example.app0"])
        XCTAssertEqual(log.apps["com.example.app\(UsageLog.maxApps)"], items.last?.id)
    }

    func testKeepsTheNewestEntriesAndOnlyLiveItems() {
        var log = UsageLog(vaultID: "dummy-vault")
        let ids = (0..<(UsageLog.maxEntries + 5)).map { _ in UUID() }
        for (index, id) in ids.enumerated() {
            log.record(id, at: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        XCTAssertEqual(log.lastUsed.count, UsageLog.maxEntries)
        XCTAssertNil(log.lastUsed[ids[0]])
        XCTAssertNotNil(log.lastUsed[ids.last!])
        log.keepOnly([ids.last!])
        XCTAssertEqual(Array(log.lastUsed.keys), [ids.last!])
    }

    func testLoadsOnlyTheSameVault() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("usage.json")
        var log = UsageLog(vaultID: "dummy-vault")
        let id = UUID()
        log.record(id, at: Date(timeIntervalSince1970: 1234))
        try log.encoded().write(to: url)
        XCTAssertEqual(UsageLog.load(from: url, vaultID: "dummy-vault"), log)
        XCTAssertTrue(UsageLog.load(from: url, vaultID: "dummy-other").lastUsed.isEmpty)
        XCTAssertTrue(UsageLog.load(from: directory.appendingPathComponent("missing.json"), vaultID: "dummy-vault").lastUsed.isEmpty)
    }
}
