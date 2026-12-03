import Foundation
import PasswordManagerCore
import XCTest

final class SaveLoginTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewLoginKeepsOnlyTheOrigin() throws {
        var contents = VaultContents()
        let outcome = try contents.saveLogin(
            pageURL: "https://www.Example.com:8443/login?next=/home#top",
            username: " dummy-user@example.com ",
            password: "dummy-pass-1",
            at: start
        )
        guard case .created(let item) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(item.category, .login)
        XCTAssertEqual(item.title, "example.com")
        XCTAssertEqual(item.username, "dummy-user@example.com")
        XCTAssertEqual(item.password, "dummy-pass-1")
        XCTAssertEqual(item.urls, ["https://www.example.com:8443"])
        XCTAssertEqual(contents.items, [item])
        XCTAssertTrue(outcome.message.contains("example.com"))
    }

    func testSameSiteAndUserUpdatesThePasswordAndKeepsHistory() throws {
        var contents = VaultContents()
        let saved = Item(category: .login, title: "Dummy site", username: "Dummy-User", password: "dummy-pass-1", urls: ["https://example.com"], createdAt: start)
        contents.add(saved)
        let outcome = try contents.saveLogin(pageURL: "https://accounts.example.com/password", username: "dummy-user", password: "dummy-pass-2", at: start.addingTimeInterval(60))
        guard case .updated(let item) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(item.id, saved.id)
        XCTAssertEqual(item.title, "Dummy site")
        XCTAssertEqual(item.password, "dummy-pass-2")
        XCTAssertEqual(item.passwordHistory.map(\.value), ["dummy-pass-1"])
        XCTAssertEqual(contents.items.count, 1)
    }

    func testSamePasswordChangesNothing() throws {
        var contents = VaultContents()
        let saved = Item(category: .login, title: "Dummy", username: "dummy-user", password: "dummy-pass-1", urls: ["https://example.com"], createdAt: start)
        contents.add(saved)
        let before = contents
        let outcome = try contents.saveLogin(pageURL: "https://example.com/", username: "dummy-user", password: "dummy-pass-1")
        XCTAssertEqual(outcome, .unchanged(saved))
        XCTAssertEqual(contents, before)
    }

    func testOtherUsersArchivedItemsAndLookAlikesGetANewItem() throws {
        var contents = VaultContents()
        contents.add(Item(category: .login, title: "Other", username: "dummy-other", password: "dummy-pass-1", urls: ["https://example.com"]))
        contents.add(Item(category: .login, title: "Old", username: "dummy-user", password: "dummy-pass-1", urls: ["https://example.com"], archivedAt: start))
        contents.add(Item(category: .apiCredential, title: "Key", username: "dummy-user", password: "dummy-pass-1", urls: ["https://example.com"]))
        contents.add(Item(category: .login, title: "Look-alike", username: "dummy-user", password: "dummy-pass-1", urls: ["https://example.com"]))
        let outcome = try contents.saveLogin(pageURL: "https://example.com.evil.test/", username: "dummy-user", password: "dummy-pass-2")
        guard case .created(let item) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(item.urls, ["https://example.com.evil.test"])

        let second = try contents.saveLogin(pageURL: "https://example.com/", username: "dummy-new", password: "dummy-pass-3")
        guard case .created = second else { return XCTFail("\(second)") }
        XCTAssertEqual(contents.items.count, 6)
    }

    func testRejectsBadInput() {
        var contents = VaultContents()
        XCTAssertThrowsError(try contents.saveLogin(pageURL: "chrome://settings", username: "dummy", password: "dummy-pass-1")) {
            XCTAssertEqual($0 as? SaveLoginError, .badURL)
        }
        XCTAssertThrowsError(try contents.saveLogin(pageURL: "example.com", username: "dummy", password: "dummy-pass-1")) {
            XCTAssertEqual($0 as? SaveLoginError, .badURL)
        }
        XCTAssertThrowsError(try contents.saveLogin(pageURL: "https://example.com", username: "dummy", password: "")) {
            XCTAssertEqual($0 as? SaveLoginError, .emptyPassword)
        }
        let long = String(repeating: "d", count: VaultContents.maxSavedLength + 1)
        XCTAssertThrowsError(try contents.saveLogin(pageURL: "https://example.com", username: long, password: "dummy-pass-1")) {
            XCTAssertEqual($0 as? SaveLoginError, .tooLong)
        }
        XCTAssertTrue(contents.items.isEmpty)
    }

    func testAgentWithoutTheAppDoesNotSave() {
        let contents = VaultContents()
        let request = AgentRequest(
            kind: .save, command: "Chrome 拡張", url: "https://example.com",
            credentials: AgentCredentials(username: "dummy-user", password: "dummy-pass-1", oneTimeCode: nil)
        )
        XCTAssertEqual(AgentResponse.answering(request, in: contents).status, .error)
        var copy = contents
        let saved = AgentResponse.saving(request, in: &copy)
        XCTAssertEqual(saved.status, .ok)
        XCTAssertEqual(saved.items?.first?.username, "dummy-user")
        XCTAssertNil(saved.credentials)
        XCTAssertEqual(AgentResponse.saving(AgentRequest(kind: .save, command: "x", url: "https://example.com"), in: &copy).status, .error)
    }

    func testRequestCarriesCredentialsThroughJSON() throws {
        let request = AgentRequest(
            kind: .save, command: "Chrome 拡張", url: "https://example.com",
            credentials: AgentCredentials(username: "dummy-user", password: "dummy-pass-1", oneTimeCode: nil)
        )
        let decoded = try JSONDecoder().decode(AgentRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded, request)
        let old = try JSONDecoder().decode(AgentRequest.self, from: Data(#"{"version":1,"kind":"list","command":"x","references":[]}"#.utf8))
        XCTAssertNil(old.credentials)
    }
}
