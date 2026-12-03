import Foundation
import PasswordManagerCore
import XCTest

final class SignInWithTests: XCTestCase {
    let google = Item(category: .login, title: "Google", username: "dummy@gmail.com", password: "dummy-google-pass",
                      urls: ["https://accounts.google.com"])
    let work = Item(category: .login, title: "Google (work)", username: "dummy@work.example", password: "dummy-work-pass",
                    urls: ["https://mail.google.com"])

    func service(_ title: String, _ provider: SignInProvider, _ account: String) -> Item {
        Item(category: .login, title: title, urls: ["https://\(title.lowercased()).example.com"],
             signInWith: SignInWith(provider: provider, account: account))
    }

    func testParsingAndDisplay() {
        XCTAssertEqual(SignInWith(parsing: "google:dummy@gmail.com"), SignInWith(provider: .google, account: "dummy@gmail.com"))
        XCTAssertEqual(SignInWith(parsing: "Apple ID: dummy@icloud.com")?.provider, .apple)
        XCTAssertEqual(SignInWith(parsing: "twitter")?.account, "")
        XCTAssertNil(SignInWith(parsing: "dummy-provider:x"))
        XCTAssertEqual(SignInWith(provider: .google, account: "dummy@gmail.com").displayText, "Google（dummy@gmail.com）")
        XCTAssertEqual(SignInWith(provider: .github).displayText, "GitHub でサインイン")
        XCTAssertEqual(service("Notion", .google, "dummy@gmail.com").subtitle, "Google（dummy@gmail.com）")
    }

    func testLinksServicesToProviderLogin() {
        let notion = service("Notion", .google, "DUMMY@gmail.com")
        let figma = service("Figma", .google, "dummy@gmail.com")
        let slack = service("Slack", .google, "dummy@work.example")
        let apple = service("Music", .apple, "dummy@icloud.com")
        let contents = VaultContents(items: [google, work, notion, figma, slack, apple])

        XCTAssertEqual(contents.providerLogin(for: notion)?.id, google.id)
        XCTAssertEqual(contents.providerLogin(for: slack)?.id, work.id)
        XCTAssertNil(contents.providerLogin(for: apple))
        XCTAssertEqual(contents.itemsSigningIn(with: google).map(\.title), ["Figma", "Notion"])
        XCTAssertEqual(contents.itemsSigningIn(with: notion), [])

        let accounts = contents.signInAccounts
        XCTAssertEqual(accounts.map(\.signIn.displayText), ["Apple（dummy@icloud.com）", "Google（dummy@gmail.com）", "Google（dummy@work.example）"])
        XCTAssertEqual(accounts[1].items.map(\.title), ["Figma", "Notion"])
        XCTAssertEqual(contents.accountSuggestions(for: .google), ["dummy@gmail.com", "dummy@work.example"])
        XCTAssertTrue(notion.matches("dummy@gmail"))
    }

    func testEditKeepsSignInAndOlderItemsDecode() throws {
        var saved = google
        var edited = google
        edited.signInWith = SignInWith(provider: .microsoft, account: "dummy@outlook.com")
        saved.applyEdit(from: edited, at: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(saved.signInWith?.provider, .microsoft)
        edited.signInWith = SignInWith(provider: .other)
        saved.applyEdit(from: edited, at: Date(timeIntervalSince1970: 20))
        XCTAssertNil(saved.signInWith)

        let encoded = try JSONEncoder().encode(service("Notion", .google, "dummy@gmail.com"))
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: encoded).signInWith?.account, "dummy@gmail.com")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(google)) as? [String: Any])
        object["signInWith"] = nil
        XCTAssertNil(try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object)).signInWith)
    }

    func testAgentItemsSaySignInMethod() {
        let notion = service("Notion", .google, "dummy@gmail.com")
        XCTAssertEqual(AgentItem(notion).signInWith, "Google（dummy@gmail.com）")
        XCTAssertFalse(AgentItem(notion).hasPassword)
        XCTAssertNil(AgentItem(google).signInWith)
    }
}
