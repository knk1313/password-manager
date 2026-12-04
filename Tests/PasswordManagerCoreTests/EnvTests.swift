import XCTest
@testable import PasswordManagerCore

final class EnvTests: XCTestCase {
    func testParse() throws {
        let text = """
        # comment
        export TOKEN=dummy-token
        QUOTED="a b # not comment\\nnext"
        SINGLE='raw \\n value'
        INLINE=value # comment
        EMPTY=
        REF=pm://My App/GITHUB_TOKEN
        """
        let vars = try EnvFile.parse(text)
        XCTAssertEqual(vars.map(\.key), ["TOKEN", "QUOTED", "SINGLE", "INLINE", "EMPTY", "REF"])
        XCTAssertEqual(vars[1].value, "a b # not comment\nnext")
        XCTAssertEqual(vars[2].value, "raw \\n value")
        XCTAssertEqual(vars[3].value, "value")
        XCTAssertEqual(vars[4].value, "")
        XCTAssertEqual(vars[5].value, "pm://My App/GITHUB_TOKEN")
    }

    func testParseErrorsHaveLineNumbers() {
        XCTAssertThrowsError(try EnvFile.parse("OK=1\nBAD LINE")) {
            XCTAssertEqual(($0 as? EnvFileError)?.line, 2)
        }
        XCTAssertThrowsError(try EnvFile.parse("A=\"unterminated"))
    }

    func testReferenceRoundTrip() throws {
        let reference = SecretReference(item: "My App/prod", field: "API KEY")
        let text = reference.description
        XCTAssertFalse(text.dropFirst(SecretReference.scheme.count).contains(" "))
        XCTAssertEqual(try SecretReference(parsing: text), reference)
        XCTAssertThrowsError(try SecretReference(parsing: "pm://onlyitem"))
        XCTAssertThrowsError(try SecretReference(parsing: "op://a/b"))
    }

    func testResolve() throws {
        var contents = VaultContents()
        contents.add(Item(
            category: .apiCredential, title: "Service", username: "dummy-user", password: "dummy-pass",
            totp: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
            customFields: [CustomField(label: "API_KEY", value: "dummy-key"), CustomField(label: "URL", value: "dummy-custom-url")]
        ))
        func resolve(_ text: String) throws -> String {
            try SecretReference(parsing: text).resolve(in: contents, at: Date(timeIntervalSince1970: 59))
        }
        XCTAssertEqual(try resolve("pm://service/password"), "dummy-pass")
        XCTAssertEqual(try resolve("pm://Service/username"), "dummy-user")
        XCTAssertEqual(try resolve("pm://Service/api_key"), "dummy-key")
        XCTAssertEqual(try resolve("pm://Service/URL"), "dummy-custom-url")
        XCTAssertEqual(try resolve("pm://Service/otp"), "287082")
        XCTAssertThrowsError(try resolve("pm://Service/missing")) {
            XCTAssertEqual($0 as? ReferenceError, .fieldNotFound("pm://Service/missing"))
        }
        XCTAssertThrowsError(try resolve("pm://Nope/password"))
    }

    func testReplacingValuesKeepsTheRestOfTheFile() {
        let text = "# dummy values only\n  export TOKEN=\"dummy-token\" \nPORT=3000 # port\nOTHER=dummy-other\n\n"
        let replaced = EnvFile.replacingValues(in: text, with: ["TOKEN": "pm://app/TOKEN", "PORT": "pm://app/PORT"])
        XCTAssertEqual(replaced, "# dummy values only\n  export TOKEN=pm://app/TOKEN\nPORT=pm://app/PORT\nOTHER=dummy-other\n\n")
    }
}
