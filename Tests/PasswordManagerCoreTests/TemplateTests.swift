import XCTest
@testable import PasswordManagerCore

final class TemplateTests: XCTestCase {
    func testFindsReferencesOnceInOrder() throws {
        let template = try Template(parsing: """
        token: {{ pm://myapp/GITHUB_TOKEN }}
        again: {{pm://myapp/GITHUB_TOKEN}}
        db: "{{ pm://Dummy%20DB/password }}"
        """)
        XCTAssertEqual(template.references.map(\.description), ["pm://myapp/GITHUB_TOKEN", "pm://Dummy%20DB/password"])
        XCTAssertEqual(template.references[1].item, "Dummy DB")
        let rendered = template.render([
            "pm://myapp/GITHUB_TOKEN": "dummy-token",
            "pm://Dummy%20DB/password": "dummy-db-pass",
        ])
        XCTAssertEqual(rendered, """
        token: dummy-token
        again: dummy-token
        db: "dummy-db-pass"
        """)
    }

    func testLeavesOtherBracesAlone() throws {
        let text = "name: {{ .Values.name }}\nurl: pm://not/braced\n{{}}"
        let template = try Template(parsing: text)
        XCTAssertEqual(template.references, [])
        XCTAssertEqual(template.render([:]), text)
        XCTAssertEqual(try Template(parsing: "").render([:]), "")
    }

    func testReportsBrokenReferencesWithLine() {
        XCTAssertThrowsError(try Template(parsing: "a\nb {{ pm://dummy/x")) {
            XCTAssertEqual($0 as? TemplateError, .unclosed(line: 2))
        }
        XCTAssertThrowsError(try Template(parsing: "a\n\nc {{ pm://dummy }}")) {
            XCTAssertEqual($0 as? TemplateError, .malformed("pm://dummy", line: 3))
        }
        XCTAssertThrowsError(try Template(parsing: "{{ pm://dummy item/x }}")) {
            XCTAssertEqual($0 as? TemplateError, .malformed("pm://dummy item/x", line: 1))
        }
    }
}
