import Foundation
import PasswordManagerCore
import XCTest

final class GeneratedPasswordsTests: XCTestCase {
    func date(_ days: Double) -> Date {
        Date(timeIntervalSince1970: 1_000_000 + days * 24 * 60 * 60)
    }

    func testRemembersNewestFirstAndKeepsSiteHost() {
        var contents = VaultContents()
        contents.rememberGenerated("dummy-first", site: "https://Dummy.Example.com/signup?x=1", now: date(0))
        contents.rememberGenerated("dummy-second", site: "dummy.example.org", now: date(1))
        contents.rememberGenerated("", now: date(2))
        XCTAssertEqual(contents.generated.map(\.value), ["dummy-second", "dummy-first"])
        XCTAssertEqual(contents.generated.map(\.site), ["dummy.example.org", "dummy.example.com"])

        let again = contents.rememberGenerated("dummy-first", site: "other.example.com", now: date(3))
        XCTAssertEqual(contents.generated.count, 2)
        XCTAssertEqual(again?.site, "dummy.example.com")
        XCTAssertEqual(again?.createdAt, date(0))
    }

    func testDropsOldAndKeepsAtMostTheLimit() {
        var contents = VaultContents()
        contents.rememberGenerated("dummy-old", now: date(0))
        for index in 0..<(VaultContents.generatedLimit + 5) {
            contents.rememberGenerated("dummy-\(index)", now: date(31).addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(contents.generated.count, VaultContents.generatedLimit)
        XCTAssertFalse(contents.generated.contains { $0.value == "dummy-old" })
        XCTAssertEqual(contents.generated.first?.value, "dummy-\(VaultContents.generatedLimit + 4)")
    }

    func testKnowsWhenAPasswordWasSavedAndMakesALoginDraft() throws {
        var contents = VaultContents()
        let entry = try XCTUnwrap(contents.rememberGenerated("dummy-new", site: "dummy.example.com", now: date(0)))
        XCTAssertFalse(contents.isSaved(entry))

        let draft = contents.loginDraft(from: entry, now: date(1))
        XCTAssertEqual(draft.category, .login)
        XCTAssertEqual(draft.title, "dummy.example.com")
        XCTAssertEqual(draft.password, "dummy-new")
        XCTAssertEqual(draft.urls, ["https://dummy.example.com"])
        contents.add(draft)
        XCTAssertTrue(contents.isSaved(entry))

        let plain = GeneratedPassword(value: "dummy-plain", createdAt: date(0))
        XCTAssertEqual(contents.loginDraft(from: plain).title, "新しいログイン")
        XCTAssertEqual(contents.loginDraft(from: plain).urls, [])
    }

    func testMergeJoinsHistoriesAndKeepsForgottenOnesGone() {
        var base = VaultContents()
        base.rememberGenerated("dummy-shared", now: date(0))
        var mine = base
        var theirs = base
        mine.rememberGenerated("dummy-mine", now: date(1))
        theirs.rememberGenerated("dummy-theirs", now: date(2))
        theirs.forgetGenerated(theirs.generated.filter { $0.value == "dummy-shared" }.map(\.id), at: date(2))

        mine.merge(theirs)
        XCTAssertEqual(mine.generated.map(\.value), ["dummy-theirs", "dummy-mine"])

        mine.forgetAllGenerated(at: date(3))
        XCTAssertTrue(mine.generated.isEmpty)
        mine.merge(theirs)
        XCTAssertTrue(mine.generated.isEmpty)
    }

    func testOlderVaultsWithoutHistoryStillDecode() throws {
        let data = Data(#"{"items":[],"revision":3}"#.utf8)
        let contents = try JSONDecoder().decode(VaultContents.self, from: data)
        XCTAssertEqual(contents.generated, [])
        var updated = contents
        updated.rememberGenerated("dummy-value", now: date(0))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let roundTrip = try decoder.decode(VaultContents.self, from: encoder.encode(updated))
        XCTAssertEqual(roundTrip.generated, updated.generated)
    }
}
