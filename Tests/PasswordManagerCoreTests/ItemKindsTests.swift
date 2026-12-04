import Foundation
import XCTest
@testable import PasswordManagerCore

final class ItemKindsTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func make(_ category: ItemCategory, password: String = "", values: [String: String]) -> Item {
        var item = Item(category: category, title: "Dummy \(category.rawValue)", password: password, customFields: ItemTemplate.customFields(for: category))
        for index in item.customFields.indices {
            if let value = values[item.customFields[index].label] { item.customFields[index].value = value }
        }
        return item
    }

    func testTemplatesAndSummaries() {
        let bank = make(.bankAccount, password: "0000", values: [ItemTemplate.bankName: "ダミー銀行", ItemTemplate.branchName: "本店", ItemTemplate.accountNumber: "dummy-1234567"])
        XCTAssertEqual(bank.subtitle, "ダミー銀行 本店 •••• 4567")
        XCTAssertEqual(bank.customFields.first { $0.label == ItemTemplate.accountNumber }?.concealed, true)
        XCTAssertEqual(bank.category.passwordLabel, "暗証番号")

        let license = make(.softwareLicense, values: [ItemTemplate.version: "3", ItemTemplate.licensedTo: "dummy@example.com"])
        XCTAssertEqual(license.subtitle, "3・dummy@example.com")
        XCTAssertEqual(license.customFields.first { $0.label == ItemTemplate.licenseKey }?.concealed, true)

        let card = make(.membership, values: [ItemTemplate.organization: "ダミージム"])
        XCTAssertEqual(card.subtitle, "ダミージム")

        let document = make(.identityDocument, values: [ItemTemplate.documentKind: "パスポート"])
        XCTAssertEqual(document.subtitle, "パスポート")
        XCTAssertEqual(document.customFields.first { $0.label == ItemTemplate.documentNumber }?.concealed, true)

        XCTAssertEqual(make(.bankAccount, values: [:]).subtitle, "銀行口座")
        for category in [ItemCategory.bankAccount, .softwareLicense, .membership, .identityDocument] {
            XCTAssertFalse(ItemTemplate.isForm(category))
            XCTAssertFalse(ItemTemplate.fields(for: category).isEmpty)
            XCTAssertEqual(ItemCategory(rawValue: category.rawValue), category)
        }
    }

    func testDocumentExpiryFeedsTheExpiryCheck() throws {
        var contents = VaultContents()
        var document = make(.identityDocument, values: [ItemTemplate.documentKind: "運転免許証"])
        contents.add(document)
        document.customFields[3].value = "2001-01-20"
        try contents.update(document, at: start)
        let saved = try XCTUnwrap(contents.item(id: document.id))
        XCTAssertEqual(saved.expiresAt, Expiry.parse("2001-01-20"))

        document = saved
        document.customFields[3].value = "dummy-not-a-date"
        try contents.update(document, at: start)
        XCTAssertEqual(contents.item(id: document.id)?.expiresAt, Expiry.parse("2001-01-20"))

        let report = Watchtower.analyze(contents.items, now: Expiry.parse("2001-01-10")!)
        XCTAssertTrue(report.expiringSoon.contains(document.id))
    }

    func testPINsAreNotCalledWeakOrCompromisedButStillCountAsReused() {
        let bank = make(.bankAccount, password: "1234", values: [:])
        let member = make(.membership, password: "1234", values: [:])
        let login = Item(category: .login, title: "Dummy Weak", password: "1234")
        let report = Watchtower.analyze([bank, member, login], compromisedPasswords: ["1234"])
        XCTAssertEqual(report.weak, [login.id])
        XCTAssertEqual(report.compromised, [login.id])
        XCTAssertEqual(report.reused.first.map(Set.init), Set([bank.id, member.id, login.id]))
    }
}
