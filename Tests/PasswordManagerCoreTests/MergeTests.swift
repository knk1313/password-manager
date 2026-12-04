import Foundation
import XCTest
@testable import PasswordManagerCore

final class MergeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    func item(_ title: String, password: String, at date: Date) -> Item {
        Item(category: .password, title: title, password: password, createdAt: date, updatedAt: date)
    }

    func edited(_ item: Item, password: String, totp: String = "") -> Item {
        var edit = item
        edit.password = password
        edit.totp = totp
        return edit
    }

    func testNewerEditWinsAndTheOtherValueStaysInHistory() throws {
        let shared = item("Dummy Shared", password: "dummy-old", at: at(0))
        var mine = VaultContents(items: [shared])
        var theirs = mine
        try mine.update(edited(shared, password: "dummy-mine"), at: at(5))
        try theirs.update(edited(shared, password: "dummy-theirs", totp: "JBSWY3DPEHPK3PXP"), at: at(9))
        mine.add(item("Dummy Mine Only", password: "dummy-1", at: at(6)))
        theirs.add(item("Dummy Their Only", password: "dummy-2", at: at(7)))

        let summary = mine.merge(theirs)
        XCTAssertEqual(summary, MergeSummary(added: 1, updated: 1, removed: 0))
        XCTAssertEqual(Set(mine.items.map(\.title)), ["Dummy Shared", "Dummy Mine Only", "Dummy Their Only"])
        let merged = try XCTUnwrap(mine.item(id: shared.id))
        XCTAssertEqual(merged.password, "dummy-theirs")
        XCTAssertEqual(merged.totp, "JBSWY3DPEHPK3PXP")
        XCTAssertEqual(merged.passwordHistory.map(\.value), ["dummy-mine", "dummy-old"])

        XCTAssertTrue(mine.merge(theirs).isEmpty)
        var reverse = theirs
        reverse.merge(mine)
        XCTAssertEqual(reverse.item(id: shared.id)?.password, "dummy-theirs")
        XCTAssertEqual(Set(reverse.items.map(\.id)), Set(mine.items.map(\.id)))
    }

    func testDeletionsWinUnlessTheItemChangedLater() throws {
        let gone = item("Dummy Gone", password: "dummy-1", at: at(0))
        let kept = item("Dummy Kept", password: "dummy-2", at: at(0))
        var mine = VaultContents(items: [gone, kept])
        var theirs = mine
        try mine.deletePermanently(gone.id, at: at(5))
        try mine.deletePermanently(kept.id, at: at(5))
        try theirs.update(edited(kept, password: "dummy-3"), at: at(8))

        mine.merge(theirs)
        XCTAssertEqual(mine.items.map(\.title), ["Dummy Kept"])
        XCTAssertEqual(mine.removed.map(\.id), [gone.id])

        theirs.merge(VaultContents(items: [], removed: [Tombstone(id: gone.id, removedAt: at(5))]))
        XCTAssertEqual(theirs.items.map(\.title), ["Dummy Kept"])
    }

    func testTrashAndFoldersMerge() throws {
        let note = item("Dummy Note", password: "dummy-1", at: at(0))
        var mine = VaultContents(items: [note])
        var theirs = mine
        try theirs.moveToTrash(note.id, at: at(3))
        let work = try mine.createFolder(named: "Work", at: at(1))
        let empty = try theirs.createFolder(named: "Old", at: at(1))
        var mirror = theirs
        try theirs.deleteFolder(empty.id, at: at(4))

        mine.merge(theirs)
        XCTAssertTrue(try XCTUnwrap(mine.item(id: note.id)).isDeleted)
        XCTAssertNotNil(mine.folder(id: work.id))
        XCTAssertNil(mine.folder(id: empty.id))

        mirror.merge(mine)
        XCTAssertNil(mirror.folder(id: empty.id))
        XCTAssertNotNil(mirror.folder(id: work.id))
    }

    func testEmptyingTheTrashLeavesTombstonesThatExpire() throws {
        var contents = VaultContents(items: [item("Dummy", password: "dummy-1", at: at(0))])
        try contents.moveToTrash(contents.items[0].id, at: at(1))
        XCTAssertEqual(contents.emptyTrash(at: at(2)), 1)
        XCTAssertEqual(contents.removed.count, 1)
        let later = at(2).addingTimeInterval(VaultContents.tombstoneRetention + 60)
        contents.add(item("Dummy 2", password: "dummy-2", at: later))
        try contents.deletePermanently(contents.items[0].id, at: later)
        XCTAssertEqual(contents.removed.count, 1)
    }

    func testOldVaultsDecodeWithoutTombstones() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(VaultContents())) as? [String: Any])
        object.removeValue(forKey: "removed")
        let contents = try JSONDecoder().decode(VaultContents.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(contents.removed.isEmpty)
    }

    func testSessionMergesConflictCopiesAndSetsThemAside() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = VaultStore(url: directory.appendingPathComponent("vault.pmvault"), revisions: InMemoryRevisionStore())
        let session = try VaultSession.create(store: store, password: dummyPassword, secretKey: SecretKey.generate(), iterations: 1000)
        try session.modify { $0.add(Item(category: .password, title: "Dummy Base", password: "dummy-base")) }
        let base = try Data(contentsOf: store.url)
        try session.modify { $0.add(Item(category: .password, title: "Dummy Here", password: "dummy-here")) }

        let copyURL = directory.appendingPathComponent("vault 2.pmvault")
        try base.write(to: copyURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copyURL.path)
        let other = try VaultSession.unlock(store: VaultStore(url: copyURL), vaultKeyData: session.vaultKeyData)
        try other.modify { $0.add(Item(category: .apiCredential, title: "Dummy There", password: "dummy-there")) }
        try Data("dummy-not-a-vault".utf8).write(to: directory.appendingPathComponent("notes.pmvault"))
        XCTAssertEqual(store.conflictCopies().map(\.lastPathComponent), ["notes.pmvault", "vault 2.pmvault"])

        let report = try session.mergeConflictCopies()
        XCTAssertEqual(report.copies, ["vault 2.pmvault"])
        XCTAssertEqual(report.summary.added, 1)
        XCTAssertEqual(Set(session.contents.items.map(\.title)), ["Dummy Base", "Dummy Here", "Dummy There"])
        XCTAssertEqual(store.conflictCopies().map(\.lastPathComponent), ["notes.pmvault"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.mergedDirectory.path).count, 1)

        let reopened = try VaultSession.unlock(store: store, vaultKeyData: session.vaultKeyData)
        XCTAssertEqual(reopened.contents, session.contents)
        XCTAssertEqual(try session.mergeConflictCopies(), SyncReport())
    }
}
