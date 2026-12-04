import Foundation
import PasswordManagerCore
import XCTest

final class AutofillBehaviorTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func login(_ autofill: AutofillBehavior, urls: [String] = ["https://example.com"]) -> Item {
        Item(category: .login, title: "Dummy", username: "dummy-user", password: "dummy-pass-1", urls: urls, autofill: autofill)
    }

    func testAnywhereFillsSubdomains() {
        let item = login(.anywhere)
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://example.com/"))
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://accounts.example.com/"))
    }

    func testHostOnlyFillsTheSameHost() {
        let item = login(.host, urls: ["https://accounts.example.com/login"])
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://accounts.example.com/signin"))
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://www.accounts.example.com/"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://shop.accounts.example.com/"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://example.com/"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://shop.accounts.example.com/", forFilling: false))
    }

    func testNeverIsNotOfferedButStillFoundForSaving() {
        let item = login(.never)
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://example.com/"))
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://example.com/", forFilling: false))
        var contents = VaultContents()
        contents.add(item)
        XCTAssertEqual(URLMatcher.items(in: contents, for: "https://example.com/"), [])
        XCTAssertEqual(URLMatcher.items(in: contents, for: "https://example.com/", forFilling: false).map(\.id), [item.id])
    }

    func testSavingOnANeverSiteUpdatesTheSameItem() throws {
        var contents = VaultContents()
        contents.add(login(.never))
        let outcome = try contents.saveLogin(pageURL: "https://example.com/login", username: "dummy-user", password: "dummy-pass-2", at: start)
        guard case .updated(let item) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(item.password, "dummy-pass-2")
        XCTAssertEqual(item.autofill, .never)
        XCTAssertEqual(contents.items.count, 1)
    }

    func testOldItemsDecodeAsAnywhereAndTheSettingSurvivesRoundTrips() throws {
        let data = try JSONEncoder().encode(login(.host))
        let decoded = try JSONDecoder().decode(Item.self, from: data)
        XCTAssertEqual(decoded.autofill, .host)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "autofill")
        let old = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.autofill, .anywhere)

        object["autofill"] = "dummy-mode"
        let unknown = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(unknown.autofill, .anywhere)
    }

    func testUpdateKeepsTheSetting() throws {
        var contents = VaultContents()
        let item = login(.anywhere)
        contents.add(item)
        var edited = item
        edited.autofill = .never
        try contents.update(edited, at: start)
        XCTAssertEqual(contents.item(id: item.id)?.autofill, .never)
    }
}
