import XCTest
@testable import PasswordManagerCore

final class WatchtowerIgnoreTests: XCTestCase {
    func testIgnoredKindsLeaveTheReportButOthersStay() {
        var pin = Item(category: .login, title: "Dummy Kiosk", password: "1234", urls: ["http://dummy-kiosk.test"])
        pin.watchtowerIgnored = [.weak]
        let other = Item(category: .login, title: "Dummy Other", password: "1234")
        let report = Watchtower.analyze([pin, other])
        XCTAssertFalse(report.weak.contains(pin.id))
        XCTAssertTrue(report.weak.contains(other.id))
        XCTAssertTrue(report.unsecuredWebsites.contains(pin.id))
        XCTAssertEqual(report.ignored[pin.id], [.weak])
        XCTAssertEqual(report.ignoredCount, 1)
        XCTAssertEqual(report.issues(for: pin.id), ["使い回し", "http のサイト"])
        XCTAssertEqual(report.findings(for: pin.id).map(\.kind), [.reused, .http])
    }

    func testIgnoringReuseKeepsTheWarningOnTheOtherItem() {
        var first = Item(category: .login, title: "Dummy A", password: "dummy-Shared-Pass-8812-lamp")
        first.watchtowerIgnored = [.reused]
        let second = Item(category: .login, title: "Dummy B", password: "dummy-Shared-Pass-8812-lamp")
        let report = Watchtower.analyze([first, second])
        XCTAssertEqual(report.issues(for: first.id), [])
        XCTAssertEqual(report.issues(for: second.id), ["使い回し"])
        XCTAssertEqual(report.issueCount, 1)
    }

    func testIgnoredExpiryDropsItsText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var item = Item(category: .apiCredential, title: "Dummy Token", password: "dummy-token", expiresAt: now.addingTimeInterval(-86_400))
        item.watchtowerIgnored = [.expired]
        let report = Watchtower.analyze([item], now: now)
        XCTAssertTrue(report.expired.isEmpty)
        XCTAssertNil(report.expiryText[item.id])
        XCTAssertEqual(report.ignored[item.id], [.expired])
    }

    func testUpdateKeepsTheIgnoreList() throws {
        var contents = VaultContents()
        var item = Item(category: .login, title: "Dummy Kiosk", password: "1234")
        contents.add(item)
        item.watchtowerIgnored = [.weak]
        try contents.update(item)
        XCTAssertEqual(contents.item(id: item.id)?.watchtowerIgnored, [.weak])
    }

    func testIgnoresSurviveCodingAndUnknownNamesAreDropped() throws {
        var item = Item(category: .login, title: "Dummy", password: "dummy-pass")
        item.watchtowerIgnored = [.weak, .twoFactor]
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: data).watchtowerIgnored, [.weak, .twoFactor])

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["watchtowerIgnored"] = ["weak", "dummy-future-kind"]
        let changed = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: changed).watchtowerIgnored, [.weak])

        object["watchtowerIgnored"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: old).watchtowerIgnored, [])
    }
}
