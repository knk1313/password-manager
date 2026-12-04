import XCTest
@testable import PasswordManagerCore

final class StoreTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_000)

    func testStoreCreatesSetsAndReportsReplacing() throws {
        var contents = VaultContents()
        let first = try contents.store("dummy-one", item: "Stripe", field: "STRIPE_KEY", create: true, at: date)
        XCTAssertTrue(first.created)
        XCTAssertFalse(first.replaced)
        XCTAssertEqual(first.item.category, .apiCredential)
        XCTAssertTrue(contents.hasValue(at: SecretReference(item: "Stripe", field: "stripe_key")))
        XCTAssertFalse(contents.hasValue(at: SecretReference(item: "Stripe", field: "OTHER")))

        let same = try contents.store("dummy-one", item: "Stripe", field: "STRIPE_KEY", create: false, at: date)
        XCTAssertFalse(same.created)
        XCTAssertFalse(same.replaced)
        let second = try contents.store("dummy-two", item: "Stripe", field: "stripe_key", create: false, at: date)
        XCTAssertTrue(second.replaced)
        XCTAssertEqual(try contents.find("Stripe").value(forField: "STRIPE_KEY"), "dummy-two")
        XCTAssertEqual(try contents.find("Stripe").customFields.count, 1)

        XCTAssertThrowsError(try contents.store("dummy", item: "Missing", field: "password", create: false, at: date))
        _ = try contents.store("dummy-pass", item: "Login", field: "password", create: true, at: date)
        XCTAssertEqual(try contents.find("Login").password, "dummy-pass")
    }

    func testAgentStoringNeedsOneReferenceAndAValue() {
        var contents = VaultContents()
        var request = AgentRequest(kind: .store, command: "pm set", references: ["pm://Dummy%20API/TOKEN"], value: "dummy-token")
        let ok = AgentResponse.storing(request, in: &contents, at: date)
        XCTAssertEqual(ok.status, .ok)
        XCTAssertEqual(ok.values, ["pm://Dummy%20API/TOKEN"])
        XCTAssertEqual(try contents.find("Dummy API").value(forField: "TOKEN"), "dummy-token")

        request.value = ""
        XCTAssertEqual(AgentResponse.storing(request, in: &contents, at: date).status, .error)
        request.value = "dummy"
        request.references = []
        XCTAssertEqual(AgentResponse.storing(request, in: &contents, at: date).status, .error)
        request.references = ["pm://Nope/TOKEN"]
        request.create = false
        XCTAssertEqual(AgentResponse.storing(request, in: &contents, at: date).status, .error)
    }

    func testRequestKeepsValueAndCreateWhenEncoded() throws {
        let request = AgentRequest(kind: .ask, command: "pm ask", name: "dummy reason", references: ["pm://A/B"], value: nil, create: true)
        let decoded = try JSONDecoder().decode(AgentRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded, request)
    }
}
