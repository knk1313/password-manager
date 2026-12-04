import Foundation
import XCTest
@testable import PasswordManagerCore

final class ItemVersionTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    func original() -> Item {
        Item(category: .login, title: "Dummy Site", username: "dummy-user", password: "dummy-pass", urls: ["https://example.com"], notes: "dummy note", tags: ["work"], createdAt: at(0))
    }

    func testEditingDetailsKeepsThePreviousVersion() throws {
        let item = original()
        var contents = VaultContents(items: [item])
        var edit = item
        edit.title = "Dummy Site Renamed"
        edit.notes = "dummy note 2"
        try contents.update(edit, at: at(5))
        let updated = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(updated.versions, [ItemVersion(title: "Dummy Site", username: "dummy-user", urls: ["https://example.com"], notes: "dummy note", tags: ["work"], replacedAt: at(5))])
        XCTAssertEqual(updated.versions[0].changes(comparedWith: updated), ["タイトル", "メモ"])
    }

    func testValueOnlyEditsAndNoOpEditsAddNoVersion() throws {
        let item = original()
        var contents = VaultContents(items: [item])
        var edit = item
        edit.password = "dummy-pass-2"
        edit.favorite = true
        try contents.update(edit, at: at(5))
        var again = try XCTUnwrap(contents.item(id: item.id))
        again.urls = ["https://example.com", " "]
        again.tags = ["work", "work"]
        try contents.update(again, at: at(6))
        XCTAssertEqual(contents.item(id: item.id)?.versions, [])
    }

    func testRestoringAVersionKeepsTheCurrentDetailsAsAVersion() throws {
        let item = original()
        var contents = VaultContents(items: [item])
        var edit = item
        edit.username = "dummy-other"
        edit.urls = []
        edit.password = "dummy-pass-2"
        try contents.update(edit, at: at(5))
        let edited = try XCTUnwrap(contents.item(id: item.id))
        try contents.update(edited.restoring(edited.versions[0]), at: at(9))
        let restored = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(restored.username, "dummy-user")
        XCTAssertEqual(restored.urls, ["https://example.com"])
        XCTAssertEqual(restored.password, "dummy-pass-2")
        XCTAssertEqual(restored.versions.map(\.username), ["dummy-other", "dummy-user"])
        XCTAssertEqual(restored.versions[0].replacedAt, at(9))
    }

    func testVersionsAreCappedAndOldVaultsDecode() throws {
        var item = original()
        for index in 1...(Item.maxVersions + 5) {
            var edit = item
            edit.notes = "dummy note \(index)"
            item.applyEdit(from: edit, at: at(Double(index)))
        }
        XCTAssertEqual(item.versions.count, Item.maxVersions)
        XCTAssertEqual(item.versions.first?.notes, "dummy note \(Item.maxVersions + 4)")

        let data = try JSONEncoder().encode(original())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["versions"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: legacy).versions, [])
    }

    func testDuplicatesSharesAndMergesHandleVersions() throws {
        let item = original()
        var mine = VaultContents(items: [item])
        var theirs = mine
        var myEdit = item
        myEdit.title = "Dummy Mine"
        try mine.update(myEdit, at: at(5))
        var theirEdit = item
        theirEdit.title = "Dummy Theirs"
        try theirs.update(theirEdit, at: at(9))
        mine.merge(theirs)
        let merged = try XCTUnwrap(mine.item(id: item.id))
        XCTAssertEqual(merged.title, "Dummy Theirs")
        XCTAssertEqual(merged.versions.map(\.title), ["Dummy Mine", "Dummy Site"])

        let copy = try mine.duplicate(item.id, at: at(10))
        XCTAssertEqual(copy.versions, [])
        XCTAssertEqual(ItemShare.sanitized(merged, includeFiles: false).versions, [])
    }
}
