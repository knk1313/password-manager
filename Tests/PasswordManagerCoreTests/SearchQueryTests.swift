import XCTest
@testable import PasswordManagerCore

final class SearchQueryTests: XCTestCase {
    let github = Item(category: .login, title: "Dummy GitHub", username: "dummy-user", urls: ["https://github.com/login"], totp: "otpauth://totp/dummy?secret=JBSWY3DPEHPK3PXP", tags: ["work/dev"], favorite: true)
    let token = Item(category: .apiCredential, title: "Dummy OpenAI Token", password: "dummy-token", tags: ["work"])
    let note = Item(category: .secureNote, title: "Dummy Wi-Fi memo", notes: "dummy", tags: ["home"], expiresAt: Date(timeIntervalSince1970: 0))

    func titles(_ text: String) -> [String] {
        let query = SearchQuery(text)
        return [github, token, note].filter(query.matches).map(\.title)
    }

    func testPlainWordsMustAllMatch() {
        XCTAssertEqual(titles(""), ["Dummy GitHub", "Dummy OpenAI Token", "Dummy Wi-Fi memo"])
        XCTAssertEqual(titles("dummy token"), ["Dummy OpenAI Token"])
        XCTAssertEqual(titles("dummy\u{3000}github"), ["Dummy GitHub"])
        XCTAssertEqual(titles("\"openai token\""), ["Dummy OpenAI Token"])
        XCTAssertEqual(titles("\"github token\""), [])
    }

    func testTagMatchesWholeTagOrNestedTag() {
        XCTAssertEqual(titles("tag:work"), ["Dummy GitHub", "Dummy OpenAI Token"])
        XCTAssertEqual(titles("タグ:WORK/dev"), ["Dummy GitHub"])
        XCTAssertEqual(titles("tag:wor"), [])
    }

    func testTypeAcceptsRawValueJapaneseLabelAndAlias() {
        XCTAssertEqual(titles("type:api"), ["Dummy OpenAI Token"])
        XCTAssertEqual(titles("type:apiCredential"), ["Dummy OpenAI Token"])
        XCTAssertEqual(titles("種類:ログイン"), ["Dummy GitHub"])
        XCTAssertEqual(titles("type:note"), ["Dummy Wi-Fi memo"])
    }

    func testSiteFavoriteAndHas() {
        XCTAssertEqual(titles("site:github.com"), ["Dummy GitHub"])
        XCTAssertEqual(titles("is:favorite"), ["Dummy GitHub"])
        XCTAssertEqual(titles("has:otp"), ["Dummy GitHub"])
        XCTAssertEqual(titles("has:url"), ["Dummy GitHub"])
        XCTAssertEqual(titles("has:expiry"), ["Dummy Wi-Fi memo"])
        XCTAssertEqual(titles("has:passkey"), [])
        XCTAssertEqual(titles("has:file"), [])
    }

    func testMinusNegatesAndTermsCombine() {
        XCTAssertEqual(titles("tag:work -type:api"), ["Dummy GitHub"])
        XCTAssertEqual(titles("dummy -github -memo"), ["Dummy OpenAI Token"])
    }

    func testUnknownOperatorsFallBackToText() {
        XCTAssertEqual(titles("type:spaceship"), [])
        XCTAssertEqual(titles("wi-fi"), ["Dummy Wi-Fi memo"])
        XCTAssertEqual(SearchQuery("foo:bar").terms, [SearchQuery.Term(kind: .text("foo:bar"), negated: false)])
        XCTAssertEqual(SearchQuery("has:").terms, [SearchQuery.Term(kind: .text("has:"), negated: false)])
        XCTAssertTrue(SearchQuery("  \u{3000} ").isEmpty)
    }

    func testItemMatchesStringUsesSyntax() {
        XCTAssertTrue(github.matches("tag:work is:favorite"))
        XCTAssertFalse(token.matches("is:favorite"))
    }
}
