import Foundation
import XCTest
@testable import PasswordManagerCore

final class TrashTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let day: TimeInterval = 24 * 60 * 60

    func sample() -> (VaultContents, Item, Item) {
        let login = Item(category: .login, title: "Dummy Shop", username: "dummy-user", password: "dummy-pass-1", urls: ["https://shop.example.com"], favorite: true)
        let token = Item(category: .apiCredential, title: "Dummy Token", password: "dummy-pass-1")
        return (VaultContents(items: [login, token]), login, token)
    }

    func testTrashHidesItemsUntilRestored() throws {
        var (contents, login, token) = sample()
        XCTAssertEqual(Watchtower.analyze(contents.items).reused.count, 1)

        try contents.moveToTrash(login.id, at: start)
        XCTAssertEqual(contents.activeItems.map(\.title), ["Dummy Token"])
        XCTAssertEqual(contents.deletedItems.map(\.title), ["Dummy Shop"])
        XCTAssertTrue(contents.archivedItems.isEmpty)
        XCTAssertThrowsError(try contents.find("Dummy Shop"))
        XCTAssertEqual(try contents.findInTrash("dummy shop").id, login.id)
        XCTAssertTrue(URLMatcher.items(in: contents, for: "https://shop.example.com/login").isEmpty)
        XCTAssertTrue(Watchtower.analyze(contents.items).reused.isEmpty)
        XCTAssertEqual(contents.item(id: login.id)?.favorite, false)
        XCTAssertEqual(contents.item(id: login.id)?.purgeDate, start.addingTimeInterval(30 * day))

        try contents.restoreFromTrash(login.id, at: start.addingTimeInterval(day))
        XCTAssertEqual(contents.activeItems.count, 2)
        XCTAssertTrue(contents.deletedItems.isEmpty)
        XCTAssertThrowsError(try contents.restoreFromTrash(token.id))
    }

    func testArchivedItemGoesBackToArchive() throws {
        var (contents, login, _) = sample()
        try contents.setArchived(login.id, true, at: start)
        try contents.moveToTrash(login.id, at: start)
        XCTAssertTrue(contents.archivedItems.isEmpty)
        try contents.restoreFromTrash(login.id, at: start)
        XCTAssertEqual(contents.archivedItems.map(\.id), [login.id])
    }

    func testItemsLeaveTrashAfterThirtyDays() throws {
        var (contents, login, token) = sample()
        try contents.moveToTrash(login.id, at: start)
        XCTAssertTrue(contents.expiredTrash(at: start.addingTimeInterval(29 * day)).isEmpty)
        XCTAssertEqual(contents.expiredTrash(at: start.addingTimeInterval(30 * day)).map(\.id), [login.id])

        try contents.moveToTrash(token.id, at: start.addingTimeInterval(31 * day))
        XCTAssertNil(contents.item(id: login.id))
        XCTAssertEqual(contents.deletedItems.map(\.id), [token.id])
        XCTAssertEqual(contents.emptyTrash(), 1)
        XCTAssertTrue(contents.items.isEmpty)
    }

    func testExportLeavesTrashOut() throws {
        var (contents, login, _) = sample()
        try contents.moveToTrash(login.id, at: start)
        XCTAssertEqual(VaultExport.csv(contents).itemCount, 1)
        let json = try VaultExport.json(contents, at: start)
        XCTAssertEqual(try VaultExport.items(fromJSON: json.data).map(\.title), ["Dummy Token"])
    }

    func testTrashSurvivesEncoding() throws {
        var (contents, login, _) = sample()
        try contents.moveToTrash(login.id, at: start)
        let data = try JSONEncoder().encode(contents)
        let decoded = try JSONDecoder().decode(VaultContents.self, from: data)
        XCTAssertEqual(decoded.deletedItems.map(\.id), [login.id])
    }
}
