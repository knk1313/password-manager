import XCTest
@testable import PasswordManagerCore

final class ExpiryTests: XCTestCase {
    func testParseAndFormat() throws {
        let date = try XCTUnwrap(Expiry.parse("2027-03-01"))
        XCTAssertEqual(Expiry.format(date), "2027-03-01")
        XCTAssertEqual(Expiry.parse(" 2027-03-01 "), date)
        for bad in ["2027-02-30", "2027-3-1", "27-03-01", "dummy", "", "2027-03-01T00:00"] {
            XCTAssertNil(Expiry.parse(bad), bad)
        }
    }

    func testStatusBoundaries() throws {
        let today = try XCTUnwrap(Expiry.parse("2027-03-01"))
        let noon = today.addingTimeInterval(12 * 3600)
        func on(_ text: String) throws -> Date { try XCTUnwrap(Expiry.parse(text)) }
        XCTAssertNil(Expiry.status(of: nil, at: noon))
        XCTAssertEqual(Expiry.status(of: try on("2027-02-28"), at: noon), .expired)
        XCTAssertEqual(Expiry.status(of: today, at: noon), .expired)
        XCTAssertEqual(Expiry.status(of: try on("2027-03-02"), at: noon), .soon(days: 1))
        XCTAssertEqual(Expiry.status(of: try on("2027-03-15"), at: noon), .soon(days: 14))
        XCTAssertEqual(Expiry.status(of: try on("2027-03-16"), at: noon), .valid)
        XCTAssertEqual(Expiry.describe(try on("2027-03-08"), at: noon), "2027-03-08（あと7日）")
        XCTAssertEqual(Expiry.describe(today, at: noon), "2027-03-01（期限切れ）")
        XCTAssertEqual(Expiry.describe(try on("2028-01-01"), at: noon), "2028-01-01")
    }

    func testWatchtowerReportsExpiry() throws {
        let now = try XCTUnwrap(Expiry.parse("2027-03-01")).addingTimeInterval(3600)
        let expired = Item(category: .apiCredential, title: "Dummy old token", expiresAt: Expiry.parse("2027-02-01"))
        let soon = Item(category: .apiCredential, title: "Dummy token", expiresAt: Expiry.parse("2027-03-06"))
        let later = Item(category: .document, title: "Dummy cert", expiresAt: Expiry.parse("2028-03-06"))
        let archived = Item(category: .apiCredential, title: "Dummy archived", archivedAt: now, expiresAt: Expiry.parse("2027-01-01"))
        let none = Item(category: .secureNote, title: "Dummy note")
        let report = Watchtower.analyze([expired, soon, later, archived, none], now: now)
        XCTAssertEqual(report.expired, [expired.id])
        XCTAssertEqual(report.expiringSoon, [soon.id])
        XCTAssertEqual(report.issueCount, 2)
        XCTAssertEqual(report.issues(for: expired.id), ["期限切れ（2027-02-01）"])
        XCTAssertEqual(report.issues(for: soon.id), ["期限が近い（あと5日）"])
        XCTAssertEqual(report.issues(for: later.id), [])
    }

    func testExpiryIsKeptByEditsAndOldItemsDecode() throws {
        let expiry = try XCTUnwrap(Expiry.parse("2027-06-30"))
        var item = Item(category: .apiCredential, title: "Dummy", password: "dummy-token")
        var edited = item
        edited.expiresAt = expiry
        item.applyEdit(from: edited, at: Date())
        XCTAssertEqual(item.expiresAt, expiry)
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: JSONEncoder().encode(item)).expiresAt, expiry)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        object.removeValue(forKey: "expiresAt")
        let decoded = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.expiresAt)
    }
}
