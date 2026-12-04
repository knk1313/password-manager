import Foundation
import PasswordManagerCore
import XCTest

final class FormFillTests: XCTestCase {
    func card(number: String = "4242 4242 4242 4242", expiry: String = "08/29") -> Item {
        var item = Item(category: .creditCard, title: "Dummy card", customFields: ItemTemplate.customFields(for: .creditCard))
        item.customFields[0].value = "DUMMY HOLDER"
        item.customFields[1].value = number
        item.customFields[2].value = expiry
        item.customFields[3].value = "123"
        return item
    }

    func identity() -> Item {
        var item = Item(category: .identity, title: "Dummy home", customFields: ItemTemplate.customFields(for: .identity))
        let values = ["dummy-family", "dummy-given", "dummy@example.com", "000-0000-0000", "100-0001", "東京都", "dummy-city", "dummy-street 1-2-3", ""]
        for index in values.indices { item.customFields[index].value = values[index] }
        return item
    }

    func testCardNumberChecksAndBrands() throws {
        XCTAssertTrue(try XCTUnwrap(CardNumber("4242 4242 4242 4242")).passesLuhn)
        XCTAssertFalse(try XCTUnwrap(CardNumber("4242 4242 4242 4241")).passesLuhn)
        XCTAssertNil(CardNumber("dummy-1234"))
        XCTAssertNil(CardNumber("1234"))
        XCTAssertEqual(CardNumber("4242424242424242")?.brand, .visa)
        XCTAssertEqual(CardNumber("5555555555554444")?.brand, .mastercard)
        XCTAssertEqual(CardNumber("2223003122003222")?.brand, .mastercard)
        XCTAssertEqual(CardNumber("378282246310005")?.brand, .amex)
        XCTAssertEqual(CardNumber("3530111333300000")?.brand, .jcb)
        XCTAssertEqual(CardNumber("36227206271667")?.brand, .diners)
        XCTAssertEqual(CardNumber("6011111111111117")?.brand, .discover)
        XCTAssertEqual(CardNumber("4242-4242-4242-4242")?.masked, "Visa •••• 4242")
    }

    func testExpiryParsing() throws {
        let short = try XCTUnwrap(CardExpiry(parsing: "8/29"))
        XCTAssertEqual(short.month, 8)
        XCTAssertEqual(short.year, 2029)
        XCTAssertEqual(short.shortText, "08/29")
        XCTAssertEqual(CardExpiry(parsing: "12/2030")?.year, 2030)
        XCTAssertNil(CardExpiry(parsing: "13/29"))
        XCTAssertNil(CardExpiry(parsing: "dummy"))
        let december = try XCTUnwrap(CardExpiry(parsing: "12/29"))
        XCTAssertEqual(december.firstDayAfter, Date(timeIntervalSince1970: 1_893_456_000))
    }

    func testAutofillFieldsUseAutocompleteNames() {
        let fields = card().autofillFields
        XCTAssertEqual(fields["cc-number"], "4242424242424242")
        XCTAssertEqual(fields["cc-name"], "DUMMY HOLDER")
        XCTAssertEqual(fields["cc-exp"], "08/29")
        XCTAssertEqual(fields["cc-exp-month"], "08")
        XCTAssertEqual(fields["cc-exp-year"], "2029")
        XCTAssertEqual(fields["cc-csc"], "123")

        let address = identity().autofillFields
        XCTAssertEqual(address["family-name"], "dummy-family")
        XCTAssertEqual(address["name"], "dummy-family dummy-given")
        XCTAssertEqual(address["postal-code"], "100-0001")
        XCTAssertEqual(address["address-level1"], "東京都")
        XCTAssertNil(address["address-line2"])
    }

    func testSubtitlesAndExpiry() {
        XCTAssertEqual(card().subtitle, "Visa •••• 4242")
        XCTAssertEqual(identity().subtitle, "dummy-family dummy-given")
        var saved = card()
        saved.applyEdit(from: card(expiry: "12/29"), at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(saved.expiresAt, Date(timeIntervalSince1970: 1_893_456_000))
    }

    func testDatabaseConnectionURL() {
        var item = Item(category: .database, title: "Dummy DB", username: "dummy-user", password: "dummy-pass@x/y",
                        customFields: ItemTemplate.customFields(for: .database))
        XCTAssertNil(item.databaseURL)
        item.customFields[0].value = "PostgreSQL"
        item.customFields[1].value = "db.example.com"
        item.customFields[2].value = "5432"
        item.customFields[3].value = "dummy_db"
        XCTAssertEqual(item.databaseURL, "postgres://dummy-user:dummy-pass%40x%2Fy@db.example.com:5432/dummy_db")
        XCTAssertEqual(item.value(forField: "connection-url"), item.databaseURL)
        XCTAssertEqual(item.subtitle, "PostgreSQL db.example.com")
        item.customFields[0].value = "MariaDB"
        item.customFields[2].value = "dummy-port"
        item.password = ""
        XCTAssertEqual(item.databaseURL, "mysql://dummy-user@db.example.com/dummy_db")
        XCTAssertTrue(item.autofillFields.isEmpty)
        XCTAssertNil(Item(category: .login, title: "Login").databaseURL)
    }

    func testServerAndWiFi() {
        var server = Item(category: .server, title: "Dummy server", username: "dummy-admin", password: "dummy-pass",
                          customFields: ItemTemplate.customFields(for: .server))
        server.customFields[0].value = "203.0.113.10"
        XCTAssertEqual(server.subtitle, "203.0.113.10")
        XCTAssertNil(server.wifiQRPayload)

        var wifi = Item(category: .wifi, title: "Dummy home Wi-Fi", password: "dummy;pass:1",
                        customFields: ItemTemplate.customFields(for: .wifi))
        XCTAssertNil(wifi.wifiQRPayload)
        wifi.customFields[0].value = "dummy,net"
        XCTAssertEqual(wifi.subtitle, "dummy,net")
        XCTAssertEqual(wifi.wifiQRPayload, "WIFI:T:WPA;S:dummy\\,net;P:dummy\\;pass\\:1;;")
        wifi.customFields[1].value = "wep"
        XCTAssertTrue(wifi.wifiQRPayload?.hasPrefix("WIFI:T:WEP;") == true)
        wifi.password = ""
        XCTAssertEqual(wifi.wifiQRPayload, "WIFI:T:nopass;S:dummy\\,net;;")
    }

    func testAgentListsAndFillsForms() throws {
        let login = Item(category: .login, title: "Shop", username: "dummy-user", password: "dummy-pass", urls: ["https://shop.example.com"])
        let contents = VaultContents(items: [login, card(), identity()])
        let list = AgentResponse.answering(AgentRequest(kind: .listForms, command: "Chrome 拡張", url: "https://shop.example.com/pay"), in: contents)
        XCTAssertEqual(list.items?.map(\.title), ["Dummy card", "Dummy home"])
        XCTAssertEqual(list.items?.first?.kind, "creditCard")
        XCTAssertEqual(list.items?.first?.username, "Visa •••• 4242")

        let plain = AgentResponse.answering(AgentRequest(kind: .listForms, command: "Chrome 拡張", url: "http://shop.example.com/pay"), in: contents)
        XCTAssertEqual(plain.items?.map(\.title), ["Dummy home"])

        let cardID = contents.items[1].id.uuidString
        let filled = AgentResponse.answering(AgentRequest(kind: .fillForm, command: "Chrome 拡張", url: "https://shop.example.com/pay", itemID: cardID), in: contents)
        XCTAssertEqual(filled.fields?["cc-csc"], "123")
        let insecure = AgentResponse.answering(AgentRequest(kind: .fillForm, command: "Chrome 拡張", url: "http://shop.example.com/pay", itemID: cardID), in: contents)
        XCTAssertEqual(insecure.status, .error)
        XCTAssertNil(insecure.fields)
        let notForm = AgentResponse.answering(AgentRequest(kind: .fillForm, command: "Chrome 拡張", url: "https://shop.example.com/pay", itemID: login.id.uuidString), in: contents)
        XCTAssertEqual(notForm.status, .error)
    }
}
