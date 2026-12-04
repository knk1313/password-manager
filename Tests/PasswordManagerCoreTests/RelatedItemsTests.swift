import Foundation
import XCTest
@testable import PasswordManagerCore

final class RelatedItemsTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func sample() -> (VaultContents, Item, Item, Item) {
        let server = Item(category: .server, title: "Dummy Server")
        let key = Item(category: .sshKey, title: "Dummy Key")
        let database = Item(category: .database, title: "Dummy DB")
        return (VaultContents(items: [server, key, database]), server, key, database)
    }

    func testLinksGoBothWaysAndCanBeRemoved() throws {
        var (contents, server, key, database) = sample()
        try contents.link(server.id, key.id, at: start)
        try contents.link(server.id, database.id, at: start)
        try contents.link(key.id, server.id, at: start)
        XCTAssertEqual(contents.relatedItems(of: server.id).map(\.title), ["Dummy Key", "Dummy DB"])
        XCTAssertEqual(contents.relatedItems(of: key.id).map(\.title), ["Dummy Server"])
        XCTAssertEqual(contents.item(id: key.id)?.updatedAt, start)

        try contents.unlink(key.id, server.id, at: start)
        XCTAssertEqual(contents.relatedItems(of: server.id).map(\.title), ["Dummy DB"])
        XCTAssertTrue(contents.relatedItems(of: key.id).isEmpty)
        XCTAssertThrowsError(try contents.link(key.id, key.id)) { error in
            XCTAssertEqual(error as? RelatedItemsError, .sameItem)
        }
        XCTAssertThrowsError(try contents.link(key.id, UUID()))
    }

    func testEditsKeepLinksAndRemovedItemsDropOut() throws {
        var (contents, server, key, database) = sample()
        try contents.link(server.id, key.id)
        try contents.link(server.id, database.id)
        var edited = server
        edited.title = "Dummy Server 2"
        try contents.update(edited)
        XCTAssertEqual(contents.relatedItems(of: server.id).count, 2)

        try contents.moveToTrash(key.id)
        XCTAssertEqual(contents.relatedItems(of: server.id).map(\.title), ["Dummy DB"])
        try contents.restoreFromTrash(key.id)
        XCTAssertEqual(contents.relatedItems(of: server.id).count, 2)
        try contents.deletePermanently(key.id)
        XCTAssertEqual(contents.relatedItems(of: server.id).map(\.title), ["Dummy DB"])

        let copy = try contents.duplicate(server.id)
        XCTAssertTrue(contents.relatedItems(of: copy.id).isEmpty)
    }

    func testLinkCountIsCapped() throws {
        var contents = VaultContents()
        let hub = Item(category: .server, title: "Dummy Hub")
        contents.add(hub)
        for index in 0...Item.maxRelated {
            let other = Item(category: .password, title: "Dummy \(index)")
            contents.add(other)
            if index < Item.maxRelated {
                try contents.link(hub.id, other.id)
            } else {
                XCTAssertThrowsError(try contents.link(other.id, hub.id)) { error in
                    XCTAssertEqual(error as? RelatedItemsError, .tooMany("Dummy Hub"))
                }
                XCTAssertTrue(contents.relatedItems(of: other.id).isEmpty)
            }
        }
    }

    func testOldItemsDecodeWithoutLinks() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Item(category: .password, title: "Dummy Old"))) as? [String: Any])
        object.removeValue(forKey: "relatedIDs")
        let item = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(item.relatedIDs.isEmpty)
    }
}
