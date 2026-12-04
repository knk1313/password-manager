import Foundation
import PasswordManagerCore
import XCTest

final class MetadataTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func sample() throws -> VaultContents {
        var item = Item(
            category: .apiCredential, title: "Dummy API", username: "dummy-user", password: "dummy-secret-password",
            urls: ["https://api.example.com"], notes: "dummy-secret-note", totp: "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP",
            customFields: [CustomField(label: "API_KEY", value: "dummy-secret-key", section: "本番"), CustomField(label: "EMPTY", value: "")],
            tags: ["work"], favorite: true, createdAt: start,
            passwordHistory: [PasswordHistoryEntry(value: "dummy-secret-old", replacedAt: start)],
            attachments: [try Attachment(name: "dummy.pem", data: Data("dummy-secret-file".utf8), addedAt: start)]
        )
        item.fieldHistory = [FieldHistoryEntry(label: "API_KEY", value: "dummy-secret-older", replacedAt: start)]
        var contents = VaultContents(generated: [GeneratedPassword(value: "dummy-secret-generated", createdAt: start)])
        contents.add(item)
        return contents
    }

    func testNoSecretValueSurvivesInTheEncodedMetadata() throws {
        let redacted = try sample().withoutSecrets()
        let json = String(decoding: try JSONEncoder().encode(redacted), as: UTF8.self)
        XCTAssertFalse(json.contains("dummy-secret"), json)
        XCTAssertFalse(json.contains("JBSWY3DPEHPK3PXP"))
        XCTAssertEqual(redacted.generated, [])
    }

    func testMetadataKeepsWhatListingAndReferencesNeed() throws {
        let contents = try sample()
        let redacted = contents.withoutSecrets()
        let item = try XCTUnwrap(redacted.items.first)
        XCTAssertEqual(item.title, "Dummy API")
        XCTAssertEqual(item.username, "dummy-user")
        XCTAssertEqual(item.urls, ["https://api.example.com"])
        XCTAssertEqual(item.tags, ["work"])
        XCTAssertEqual(item.attachments.map(\.name), ["dummy.pem"])
        XCTAssertEqual(item.attachments.map(\.data), [Data()])
        XCTAssertEqual(item.customFields.map(\.section), ["本番", ""])
        XCTAssertEqual(item.customFields.map(\.value), [VaultContents.concealedValue, ""])
        XCTAssertEqual(redacted.referenceFields(for: item), contents.referenceFields(for: contents.items[0]))
        XCTAssertEqual(try SecretReference(parsing: "pm://Dummy API/API_KEY").resolve(in: redacted), VaultContents.concealedValue)
        XCTAssertNoThrow(try SecretReference(parsing: "pm://Dummy API/otp").resolve(in: redacted))
        XCTAssertEqual(item.passwordHistory, [])
        XCTAssertEqual(item.fieldHistory, [])
    }

    func testAppAnswersMetadataWithoutValues() throws {
        let contents = try sample()
        let answer = AgentResponse.answering(AgentRequest(kind: .metadata, command: "pm ls"), in: contents)
        XCTAssertEqual(answer.status, .ok)
        XCTAssertEqual(answer.contents, contents.withoutSecrets())
        let wire = String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
        XCTAssertFalse(wire.contains("dummy-secret"))
    }
}
