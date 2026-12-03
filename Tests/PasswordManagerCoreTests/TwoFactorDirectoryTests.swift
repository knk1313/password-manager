import Foundation
import PasswordManagerCore
import XCTest

final class TwoFactorDirectoryTests: XCTestCase {
    let sample = Data(#"""
    {
      "example.com": {"methods": ["totp", "sms"], "documentation": "https://example.com/help/2fa"},
      "dummy-bank.test": {"methods": ["totp"], "documentation": "javascript:alert(1)"},
      "www.dummy-shop.test": {"methods": ["totp", "custom-software"], "custom-software": ["Dummy app"]},
      "not a domain": {"methods": ["totp"]}
    }
    """#.utf8)

    func login(_ urls: [String], totp: String = "", category: ItemCategory = .login, archived: Bool = false) -> Item {
        Item(
            category: category, title: "Dummy", username: "dummy-user", password: "dummy-pass-1", urls: urls, totp: totp,
            archivedAt: archived ? Date(timeIntervalSince1970: 0) : nil
        )
    }

    func testParsesTheVersion4List() throws {
        let directory = try TwoFactorDirectory(parsing: sample)
        XCTAssertEqual(Set(directory.sites.keys), ["example.com", "dummy-bank.test", "dummy-shop.test"])
        XCTAssertEqual(directory.documentation(for: "example.com"), URL(string: "https://example.com/help/2fa"))
        XCTAssertNil(directory.documentation(for: "dummy-bank.test"))
        XCTAssertNil(directory.documentation(for: "dummy-shop.test"))
    }

    func testRejectsBrokenOrEmptyLists() {
        XCTAssertThrowsError(try TwoFactorDirectory(parsing: Data("[]".utf8)))
        XCTAssertThrowsError(try TwoFactorDirectory(parsing: Data("{}".utf8)))
        XCTAssertThrowsError(try TwoFactorDirectory(parsing: Data("not json".utf8)))
        XCTAssertThrowsError(try TwoFactorDirectory(parsing: Data(count: TwoFactorDirectory.maxBytes + 1)))
    }

    func testMatchesHostsAndParentDomainsOnly() throws {
        let directory = try TwoFactorDirectory(parsing: sample)
        XCTAssertEqual(directory.site(forHost: "example.com"), "example.com")
        XCTAssertEqual(directory.site(forHost: "accounts.login.example.com"), "example.com")
        XCTAssertEqual(directory.site(forHost: "WWW.Dummy-Shop.test."), "dummy-shop.test")
        XCTAssertNil(directory.site(forHost: "example.com.evil.test"))
        XCTAssertNil(directory.site(forHost: "notexample.com"))
        XCTAssertNil(directory.site(forHost: "com"))
    }

    func testOnlyActiveLoginsWithoutOneTimeCodesAreFlagged() throws {
        let directory = try TwoFactorDirectory(parsing: sample)
        XCTAssertEqual(directory.site(for: login(["https://login.example.com/signin"])), "example.com")
        XCTAssertEqual(directory.site(for: login(["https://other.test", "dummy-shop.test"])), "dummy-shop.test")
        XCTAssertNil(directory.site(for: login(["https://example.com"], totp: "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP")))
        XCTAssertNil(directory.site(for: login(["https://example.com"], category: .apiCredential)))
        XCTAssertNil(directory.site(for: login(["https://example.com"], archived: true)))
        XCTAssertNil(directory.site(for: login(["ftp://example.com"])))
        XCTAssertNil(directory.site(for: login([])))
    }

    func testWatchtowerReportsAvailableTwoFactor() throws {
        let directory = try TwoFactorDirectory(parsing: sample)
        let flagged = login(["https://example.com"])
        let done = login(["https://example.com"], totp: "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP")
        let unknown = login(["https://unknown.test"])
        let report = Watchtower.analyze([flagged, done, unknown], twoFactor: directory)
        XCTAssertEqual(report.twoFactorAvailable, [flagged.id])
        XCTAssertEqual(report.twoFactorSite[flagged.id], "example.com")
        XCTAssertTrue(report.issues(for: flagged.id).contains("2段階認証を使える（example.com）"))
        XCTAssertTrue(report.issues(for: done.id).allSatisfy { !$0.contains("2段階") })
        XCTAssertGreaterThanOrEqual(report.issueCount, 1)
        XCTAssertTrue(Watchtower.analyze([flagged]).twoFactorAvailable.isEmpty)
    }

    func testOnlyHTTPSLinksAreKept() {
        XCTAssertTrue(TwoFactorDirectory.isSafeLink("https://example.com/2fa"))
        XCTAssertFalse(TwoFactorDirectory.isSafeLink("http://example.com/2fa"))
        XCTAssertFalse(TwoFactorDirectory.isSafeLink("javascript:alert(1)"))
        XCTAssertFalse(TwoFactorDirectory.isSafeLink("https://dummy:pass@example.com/"))
        XCTAssertFalse(TwoFactorDirectory.isSafeLink("https:///nohost"))
    }
}
