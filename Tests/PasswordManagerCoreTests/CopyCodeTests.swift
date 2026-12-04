import XCTest
@testable import PasswordManagerCore

final class CopyCodeTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 59)

    func request(_ url: String, _ id: UUID) -> AgentRequest {
        AgentRequest(kind: .copyCode, command: "Chrome 拡張", url: url, itemID: id.uuidString)
    }

    func testGivesTheCodeOnlyForTheMatchingSite() {
        var contents = VaultContents()
        let item = Item(
            category: .login, title: "Dummy Shop", username: "dummy", password: "dummy-pass-1",
            urls: ["https://shop.example.com"], totp: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        )
        contents.add(item)
        let ok = AgentResponse.answering(request("https://shop.example.com/login", item.id), in: contents, at: date)
        XCTAssertEqual(ok.status, .ok)
        XCTAssertEqual(ok.credentials?.oneTimeCode, "287082")
        XCTAssertEqual(ok.credentials?.password, "")
        let other = AgentResponse.answering(request("https://evil.example.net/login", item.id), in: contents, at: date)
        XCTAssertEqual(other.status, .error)
        XCTAssertNil(other.credentials)
    }

    func testItemWithoutCodeIsAnError() {
        var contents = VaultContents()
        let item = Item(category: .login, title: "Dummy Shop", password: "dummy-pass-1", urls: ["https://shop.example.com"])
        contents.add(item)
        let answer = AgentResponse.answering(request("https://shop.example.com", item.id), in: contents, at: date)
        XCTAssertEqual(answer.status, .error)
        XCTAssertEqual(answer.message, "この項目にはワンタイムパスワードがない")
    }
}
