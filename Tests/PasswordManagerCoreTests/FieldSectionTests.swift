import Foundation
import XCTest
@testable import PasswordManagerCore

final class FieldSectionTests: XCTestCase {
    func testFieldsGroupBySectionWithUnnamedFirst() {
        let item = Item(category: .server, title: "Dummy Server", customFields: [
            CustomField(label: "host", value: "dummy.example", concealed: false, section: "接続"),
            CustomField(label: "memo", value: "dummy", concealed: false),
            CustomField(label: "admin", value: "dummy-admin", section: "管理"),
            CustomField(label: "port", value: "22", concealed: false, section: " 接続 "),
        ])
        let groups = item.fieldGroups
        XCTAssertEqual(groups.map(\.section), ["", "接続", "管理"])
        XCTAssertEqual(groups.map { $0.fields.map(\.label) }, [["memo"], ["host", "port"], ["admin"]])
        XCTAssertEqual(Item(category: .login, title: "Dummy Empty").fieldGroups, [])
    }

    func testOldFieldsWithoutSectionStillDecode() throws {
        let data = Data(#"{"id":"00000000-0000-0000-0000-000000000001","label":"dummy","value":"dummy-value","concealed":true}"#.utf8)
        let field = try JSONDecoder().decode(CustomField.self, from: data)
        XCTAssertEqual(field.section, "")
        let encoded = try JSONEncoder().encode(CustomField(label: "dummy", value: "x", section: "dummy-section"))
        XCTAssertEqual(try JSONDecoder().decode(CustomField.self, from: encoded).section, "dummy-section")
    }

    func testOnePasswordSectionTitlesAreKept() {
        let source: [String: Any] = [
            "overview": ["title": "Dummy Server"],
            "details": [
                "sections": [
                    ["title": "", "fields": [["id": "memo", "title": "memo", "value": ["string": "dummy-memo"]]]],
                    ["title": "Admin Console", "fields": [
                        ["id": "user", "title": "admin user", "value": ["string": "dummy-admin"]],
                        ["id": "pw", "title": "admin password", "value": ["concealed": "dummy-secret"]],
                    ]],
                ],
            ],
        ]
        let item = OnePUXImporter.makeItem(source, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(item.customFields.map(\.label), ["memo", "admin user", "admin password"])
        XCTAssertEqual(item.customFields.map(\.section), ["", "Admin Console", "Admin Console"])
        XCTAssertEqual(item.fieldGroups.map(\.section), ["", "Admin Console"])
    }
}
