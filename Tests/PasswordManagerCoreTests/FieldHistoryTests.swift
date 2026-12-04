import Foundation
import XCTest
@testable import PasswordManagerCore

final class FieldHistoryTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func sample() -> (VaultContents, Item) {
        let item = Item(
            category: .apiCredential,
            title: "Dummy API",
            password: "dummy-pass-1",
            totp: "dummy-otp-1",
            customFields: [
                CustomField(label: "TOKEN", value: "dummy-token-1"),
                CustomField(label: "REGION", value: "dummy-region-1", concealed: false),
            ]
        )
        return (VaultContents(items: [item]), item)
    }

    func testReplacedSecretsGoToHistoryNewestFirst() throws {
        var (contents, item) = sample()
        item.customFields[0].value = "dummy-token-2"
        item.customFields[1].value = "dummy-region-2"
        try contents.update(item, at: start)
        item.password = "dummy-pass-2"
        item.totp = "dummy-otp-2"
        try contents.update(item, at: start.addingTimeInterval(60))

        let saved = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(saved.valueHistory.map(\.label), ["password", "otp", "TOKEN"])
        XCTAssertEqual(saved.valueHistory.map(\.value), ["dummy-pass-1", "dummy-otp-1", "dummy-token-1"])
        XCTAssertEqual(saved.valueHistory.map(\.displayLabel), ["パスワード", "ワンタイムパスワード", "TOKEN"])
        XCTAssertEqual(saved.fieldHistory.count, 2)
    }

    func testRemovedFieldKeepsItsValueAndCanBeRestored() throws {
        var (contents, item) = sample()
        item.customFields.removeAll { $0.label == "TOKEN" }
        try contents.update(item, at: start)
        var saved = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertNil(saved.customFields.first { $0.label == "TOKEN" })
        let entry = try XCTUnwrap(saved.valueHistory.first)

        try contents.update(saved.restoring(entry), at: start.addingTimeInterval(60))
        saved = try XCTUnwrap(contents.item(id: item.id))
        let restored = try XCTUnwrap(saved.customFields.first { $0.label == "TOKEN" })
        XCTAssertEqual(restored.value, "dummy-token-1")
        XCTAssertTrue(restored.concealed)
    }

    func testRestoringRecordsTheCurrentValue() throws {
        var (contents, item) = sample()
        item.customFields[0].value = "dummy-token-2"
        try contents.update(item, at: start)
        var saved = try XCTUnwrap(contents.item(id: item.id))
        try contents.update(saved.restoring(saved.valueHistory[0]), at: start.addingTimeInterval(60))
        saved = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(saved.value(forField: "TOKEN"), "dummy-token-1")
        XCTAssertEqual(saved.valueHistory.map(\.value), ["dummy-token-2", "dummy-token-1"])

        try contents.update(saved.restoring(FieldHistoryEntry(label: "password", value: "dummy-pass-0", replacedAt: start)), at: start.addingTimeInterval(120))
        saved = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(saved.password, "dummy-pass-0")
        XCTAssertEqual(saved.passwordHistory.first?.value, "dummy-pass-1")
    }

    func testUnchangedAndEmptyValuesAreNotRecorded() throws {
        var (contents, item) = sample()
        item.title = "Dummy API 2"
        item.customFields[0].label = "API_TOKEN"
        item.customFields.append(CustomField(label: "NEW", value: ""))
        try contents.update(item, at: start)
        item.customFields[2].value = "dummy-new-1"
        try contents.update(item, at: start.addingTimeInterval(60))
        XCTAssertTrue(try XCTUnwrap(contents.item(id: item.id)).valueHistory.isEmpty)
    }

    func testHistoryIsCappedAndSurvivesEncoding() throws {
        var (contents, item) = sample()
        for index in 2...(Item.maxFieldHistory + 5) {
            item.customFields[0].value = "dummy-token-\(index)"
            try contents.update(item, at: start.addingTimeInterval(Double(index)))
        }
        let saved = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(saved.fieldHistory.count, Item.maxFieldHistory)
        XCTAssertEqual(saved.fieldHistory.first?.value, "dummy-token-\(Item.maxFieldHistory + 4)")

        let decoded = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents))
        XCTAssertEqual(decoded.item(id: item.id)?.fieldHistory, saved.fieldHistory)

        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Item(category: .password, title: "Dummy Old"))) as? [String: Any])
        legacy.removeValue(forKey: "fieldHistory")
        let old = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(old.fieldHistory.isEmpty)
    }
}
