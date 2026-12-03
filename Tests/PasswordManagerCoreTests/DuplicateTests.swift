import Foundation
import XCTest
@testable import PasswordManagerCore

final class DuplicateTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func sample() throws -> (VaultContents, Item, UUID) {
        var contents = VaultContents()
        let folder = try contents.createFolder(named: "Work", at: start)
        var item = Item(
            category: .login,
            title: "Dummy Shop",
            username: "dummy-user",
            password: "dummy-pass-1",
            urls: ["https://shop.example.com"],
            customFields: [CustomField(label: "TOKEN", value: "dummy-token-1")],
            favorite: true,
            createdAt: start,
            folderID: folder.id
        )
        item.passkey = Passkey(credentialID: Data([9, 9]), rpID: "shop.example.com", userHandle: Data([1, 2, 3]), userName: "dummy-user", privateKey: Data(repeating: 7, count: 32), createdAt: start)
        contents.add(item)
        _ = try contents.attach(name: "dummy.txt", data: Data("dummy-file".utf8), to: item.id, at: start)
        item = try XCTUnwrap(contents.item(id: item.id))
        item.password = "dummy-pass-2"
        item.customFields[0].value = "dummy-token-2"
        try contents.update(item, at: start)
        return (contents, try XCTUnwrap(contents.item(id: item.id)), folder.id)
    }

    func testCopyKeepsValuesButNotHistoryPasskeyOrFavorite() throws {
        var (contents, original, folderID) = try sample()
        let later = start.addingTimeInterval(60)
        let copy = try contents.duplicate(original.id, at: later)

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.title, "Dummy Shop のコピー")
        XCTAssertEqual(copy.folderID, folderID)
        XCTAssertEqual(copy.username, "dummy-user")
        XCTAssertEqual(copy.password, "dummy-pass-2")
        XCTAssertEqual(copy.value(forField: "TOKEN"), "dummy-token-2")
        XCTAssertNotEqual(copy.customFields[0].id, original.customFields[0].id)
        XCTAssertEqual(copy.attachments.map(\.data), original.attachments.map(\.data))
        XCTAssertNotEqual(copy.attachments[0].id, original.attachments[0].id)
        XCTAssertFalse(copy.favorite)
        XCTAssertNil(copy.passkey)
        XCTAssertTrue(copy.valueHistory.isEmpty)
        XCTAssertFalse(original.valueHistory.isEmpty)
        XCTAssertEqual(copy.createdAt, later)
        XCTAssertEqual(contents.item(id: original.id), original)
        XCTAssertEqual(contents.activeItems.count, 2)
    }

    func testTitlesCountUpAndClashesAreRefused() throws {
        var (contents, original, _) = try sample()
        XCTAssertEqual(try contents.duplicate(original.id).title, "Dummy Shop のコピー")
        XCTAssertEqual(try contents.duplicate(original.id).title, "Dummy Shop のコピー 2")
        XCTAssertEqual(try contents.duplicate(original.id, title: "Dummy Shop B").title, "Dummy Shop B")
        XCTAssertThrowsError(try contents.duplicate(original.id, title: "dummy shop b")) { error in
            XCTAssertEqual(error as? DuplicateError, .titleTaken("dummy shop b"))
        }
        XCTAssertThrowsError(try contents.duplicate(original.id, title: "  ")) { error in
            XCTAssertEqual(error as? DuplicateError, .emptyTitle)
        }
    }

    func testArchivedCopiesBecomeActiveAndDeletedItemsAreRefused() throws {
        var (contents, original, _) = try sample()
        try contents.setArchived(original.id, true, at: start)
        let copy = try contents.duplicate(original.id)
        XCTAssertFalse(copy.isArchived)
        try contents.moveToTrash(original.id, at: start)
        XCTAssertThrowsError(try contents.duplicate(original.id)) { error in
            XCTAssertEqual(error as? DuplicateError, .deleted("Dummy Shop"))
        }
    }

    func testCopyThatWouldOverfillAttachmentsIsRefused() throws {
        var contents = VaultContents()
        let item = Item(category: .document, title: "Dummy Doc")
        contents.add(item)
        _ = try contents.attach(name: "big.bin", data: Data(repeating: 1, count: Attachment.maxBytes), to: item.id)
        for _ in 0..<4 { try contents.duplicate(item.id) }
        XCTAssertThrowsError(try contents.duplicate(item.id)) { error in
            XCTAssertEqual(error as? AttachmentError, .vaultFull)
        }
        XCTAssertEqual(contents.items.count, 5)
    }

    func testLargeTypeNumbersAndClassifiesCharacters() {
        let cells = LargeType.cells(for: "aB3 -9")
        XCTAssertEqual(cells.map(\.position), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(cells.map(\.character), ["a", "B", "3", "␣", "-", "9"])
        XCTAssertEqual(cells.map(\.kind), [.letter, .letter, .digit, .space, .symbol, .digit])
        let rows = LargeType.rows(for: String(repeating: "x", count: LargeType.perRow * 2 + 1))
        XCTAssertEqual(rows.map(\.count), [LargeType.perRow, LargeType.perRow, 1])
        XCTAssertEqual(rows[2][0].position, LargeType.perRow * 2 + 1)
        XCTAssertTrue(LargeType.rows(for: "").isEmpty)
    }
}
