import Foundation
import PasswordManagerCore
import XCTest

final class URLMatcherTests: XCTestCase {
    func login(_ urls: [String], title: String = "Dummy", favorite: Bool = false, archived: Bool = false) -> Item {
        Item(
            category: .login, title: title, username: "dummy", password: "dummy-pass-1", urls: urls,
            favorite: favorite, archivedAt: archived ? Date(timeIntervalSince1970: 0) : nil
        )
    }

    func testSameHostAndSubdomainsMatch() {
        let item = login(["https://example.com/login"])
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://example.com/account"))
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://www.example.com/"))
        XCTAssertTrue(URLMatcher.matches(item, pageURL: "https://accounts.example.com/signin"))
        XCTAssertTrue(URLMatcher.matches(login(["example.com"]), pageURL: "https://EXAMPLE.com."))
    }

    func testLookAlikeHostsDoNotMatch() {
        let item = login(["https://example.com"])
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://example.com.evil.test/"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://notexample.com/"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://evil.test/?next=https://example.com"))
        XCTAssertFalse(URLMatcher.matches(item, pageURL: "https://example.com@evil.test/"))
    }

    func testHTTPSItemsAreNotOfferedOnHTTPPages() {
        XCTAssertFalse(URLMatcher.matches(login(["https://example.com"]), pageURL: "http://example.com/"))
        XCTAssertTrue(URLMatcher.matches(login(["http://192.168.0.1"]), pageURL: "http://192.168.0.1/admin"))
        XCTAssertTrue(URLMatcher.matches(login(["http://router.test"]), pageURL: "https://router.test/"))
    }

    func testOnlyWebPagesAreFillable() {
        XCTAssertFalse(URLMatcher.isFillable("chrome://settings"))
        XCTAssertFalse(URLMatcher.isFillable("file:///etc/hosts"))
        XCTAssertFalse(URLMatcher.isFillable("example.com"))
        XCTAssertFalse(URLMatcher.matches(login(["https://example.com"]), pageURL: "javascript:alert(1)"))
        XCTAssertTrue(URLMatcher.isFillable("https://example.com"))
    }

    func testItemsAreActiveFavoritesFirstThenByTitle() {
        let contents = VaultContents(items: [
            login(["https://example.com"], title: "b"),
            login(["https://example.com"], title: "a"),
            login(["https://example.com"], title: "z", favorite: true),
            login(["https://example.com"], title: "archived", archived: true),
            login(["https://other.test"], title: "other"),
        ])
        XCTAssertEqual(URLMatcher.items(in: contents, for: "https://example.com/").map(\.title), ["z", "a", "b"])
    }
}

final class AgentBrowserTests: XCTestCase {
    let item = Item(
        category: .login, title: "Dummy Shop", username: "dummy", password: "dummy-pass-1",
        urls: ["https://shop.example.com"], totp: "otpauth://totp/x?secret=JBSWY3DPEHPK3PXP"
    )

    func testListReturnsTitlesWithoutSecrets() throws {
        let contents = VaultContents(items: [item])
        let response = AgentResponse.answering(AgentRequest(kind: .list, command: "Chrome 拡張", url: "https://shop.example.com/login"), in: contents)
        XCTAssertEqual(response.status, .ok)
        XCTAssertEqual(response.items?.map(\.title), ["Dummy Shop"])
        XCTAssertEqual(response.items?.first?.hasOneTimeCode, true)
        let encoded = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
        XCTAssertFalse(encoded.contains("dummy-pass-1"))
    }

    func testFillReturnsCredentialsOnlyForMatchingPage() {
        let contents = VaultContents(items: [item])
        let date = Date(timeIntervalSince1970: 59)
        let ok = AgentResponse.answering(
            AgentRequest(kind: .fill, command: "Chrome 拡張", url: "https://shop.example.com/login", itemID: item.id.uuidString),
            in: contents, at: date
        )
        XCTAssertEqual(ok.credentials?.username, "dummy")
        XCTAssertEqual(ok.credentials?.password, "dummy-pass-1")
        XCTAssertEqual(ok.credentials?.oneTimeCode, TOTPConfiguration(parsing: item.totp)?.code(at: date))

        let phishing = AgentResponse.answering(
            AgentRequest(kind: .fill, command: "Chrome 拡張", url: "https://shop-example.test/login", itemID: item.id.uuidString),
            in: contents
        )
        XCTAssertEqual(phishing.status, .error)
        XCTAssertNil(phishing.credentials)

        let unknown = AgentResponse.answering(
            AgentRequest(kind: .fill, command: "Chrome 拡張", url: "https://shop.example.com/", itemID: UUID().uuidString),
            in: contents
        )
        XCTAssertEqual(unknown.status, .error)
    }

    func testOldRequestsWithoutKindStillResolve() throws {
        let json = #"{"version":1,"references":["pm://Dummy%20Shop/password"],"command":"pm read"}"#
        let request = try JSONDecoder().decode(AgentRequest.self, from: Data(json.utf8))
        XCTAssertNil(request.kind)
        XCTAssertEqual(AgentResponse.answering(request, in: VaultContents(items: [item])).values, ["dummy-pass-1"])
    }
}
