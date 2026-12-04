import Foundation
import PasswordManagerCore
import XCTest

final class BreachedSitesTests: XCTestCase {
    let sample = Data(#"""
    [
      {"Name": "DummyShop", "Title": "Dummy Shop", "Domain": "dummy-shop.test", "BreachDate": "2020-06-01", "AddedDate": "2020-08-01T00:00:00Z",
       "DataClasses": ["Email addresses", "Passwords"], "IsVerified": true, "IsFabricated": false, "IsSpamList": false, "IsRetired": false, "IsMalware": false, "IsStealerLog": false},
      {"Name": "DummyShop2018", "Title": "Dummy Shop (2018)", "Domain": "dummy-shop.test", "BreachDate": "2018-01-01",
       "DataClasses": ["Email addresses"], "IsVerified": true},
      {"Name": "DummyForum", "Title": "Dummy Forum", "Domain": "forum.dummy.test", "BreachDate": "2021-03-04",
       "DataClasses": ["Usernames"], "IsVerified": true},
      {"Name": "DummyFake", "Title": "Dummy Fake", "Domain": "fake.test", "BreachDate": "2021-01-01", "IsVerified": true, "IsFabricated": true},
      {"Name": "DummySpam", "Title": "Dummy Spam", "Domain": "spam.test", "BreachDate": "2021-01-01", "IsVerified": true, "IsSpamList": true},
      {"Name": "DummyLogs", "Title": "Dummy Logs", "Domain": "logs.test", "BreachDate": "2021-01-01", "IsVerified": true, "IsStealerLog": true},
      {"Name": "DummyUnverified", "Title": "Dummy Unverified", "Domain": "unverified.test", "BreachDate": "2021-01-01", "IsVerified": false},
      {"Name": "DummyNoDomain", "Title": "Dummy No Domain", "Domain": "", "BreachDate": "2021-01-01", "IsVerified": true}
    ]
    """#.utf8)

    func day(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)!
    }

    func login(_ url: String, changed: String, category: ItemCategory = .login, password: String = "dummy-pass-1") -> Item {
        Item(category: category, title: "Dummy", username: "dummy-user", password: password, urls: [url], createdAt: day(changed))
    }

    func testKeepsOnlyVerifiedSiteBreaches() throws {
        let sites = try BreachedSites(parsing: sample)
        XCTAssertEqual(Set(sites.sites.keys), ["dummy-shop.test", "forum.dummy.test"])
        let shop = try XCTUnwrap(sites.sites["dummy-shop.test"])
        XCTAssertEqual(shop.name, "DummyShop")
        XCTAssertEqual(shop.dateText, "2020-06-01")
        XCTAssertTrue(shop.includesPasswords)
        XCTAssertEqual(shop.summary, "Dummy Shop で 2020-06-01 に漏えい（パスワードも）")
        XCTAssertEqual(shop.page, URL(string: "https://haveibeenpwned.com/PwnedWebsites#DummyShop"))
        XCTAssertFalse(try XCTUnwrap(sites.sites["forum.dummy.test"]).includesPasswords)
    }

    func testRejectsBrokenOrEmptyLists() {
        XCTAssertThrowsError(try BreachedSites(parsing: Data("[]".utf8)))
        XCTAssertThrowsError(try BreachedSites(parsing: Data("{\"dummy\": 1}".utf8)))
        XCTAssertThrowsError(try BreachedSites(parsing: Data("dummy-not-json".utf8)))
    }

    func testFlagsPasswordsOlderThanTheBreach() throws {
        let sites = try BreachedSites(parsing: sample)
        XCTAssertEqual(sites.breach(for: login("https://www.dummy-shop.test/login", changed: "2019-12-31"))?.name, "DummyShop")
        XCTAssertEqual(sites.breach(for: login("https://accounts.dummy-shop.test", changed: "2019-12-31"))?.name, "DummyShop")
        XCTAssertNil(sites.breach(for: login("https://dummy-shop.test", changed: "2020-06-02")))
        XCTAssertNil(sites.breach(for: login("https://dummy.test", changed: "2019-01-01")))
        XCTAssertNil(sites.breach(for: login("https://other-dummy-shop.test", changed: "2019-01-01")))
        XCTAssertNil(sites.breach(for: login("https://dummy-shop.test", changed: "2019-01-01", category: .password)))
        XCTAssertNil(sites.breach(for: login("https://dummy-shop.test", changed: "2019-01-01", password: "")))
        var deleted = login("https://dummy-shop.test", changed: "2019-01-01")
        deleted.deletedAt = day("2022-01-01")
        XCTAssertNil(sites.breach(for: deleted))

        var changedLater = login("https://dummy-shop.test", changed: "2019-01-01")
        changedLater.passwordChangedAt = day("2021-01-01")
        XCTAssertNil(sites.breach(for: changedLater))
    }

    func testWatchtowerReportsBreachedSites() throws {
        let sites = try BreachedSites(parsing: sample)
        let old = login("https://dummy-shop.test", changed: "2019-01-01")
        let fresh = login("https://forum.dummy.test", changed: "2022-01-01")
        let report = Watchtower.analyze([old, fresh], breaches: sites, now: day("2023-01-01"))
        XCTAssertEqual(report.breachedSites, [old.id])
        XCTAssertEqual(report.siteBreach[old.id]?.domain, "dummy-shop.test")
        XCTAssertTrue(report.issues(for: old.id).contains("漏えいのあとで変えていない（dummy-shop.test、2020-06-01）"))
        XCTAssertNil(report.siteBreach[fresh.id])
        XCTAssertGreaterThanOrEqual(report.issueCount, 1)
        XCTAssertTrue(Watchtower.analyze([old], now: day("2023-01-01")).breachedSites.isEmpty)
    }
}
