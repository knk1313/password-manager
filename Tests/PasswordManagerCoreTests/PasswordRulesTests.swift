import XCTest
@testable import PasswordManagerCore

final class PasswordRulesTests: XCTestCase {
    func testParsesAppleStyleRules() throws {
        let rules = try PasswordRules(parsing: "minlength: 8; maxlength: 16; required: lower; required: upper, [!#]; allowed: [-_.]; max-consecutive: 2;")
        XCTAssertEqual(rules.minLength, 8)
        XCTAssertEqual(rules.maxLength, 16)
        XCTAssertEqual(rules.maxConsecutive, 2)
        XCTAssertEqual(rules.required.count, 2)
        XCTAssertTrue(rules.required[1].contains("A"))
        XCTAssertTrue(rules.required[1].contains("#"))
        XCTAssertEqual(rules.allowed, ["-_."])
    }

    func testReadsBracketsHoldingSemicolonAndBracket() throws {
        let rules = try PasswordRules(parsing: "allowed: [-;]]; required: digit")
        XCTAssertEqual(rules.allowed, ["-;]"])
        XCTAssertEqual(rules.required.count, 1)
    }

    func testRejectsUnknownClasses() {
        XCTAssertThrowsError(try PasswordRules(parsing: "required: emoji"))
        XCTAssertThrowsError(try PasswordRules(parsing: "allowed: [abc"))
    }

    func testGeneratesWithinTheRules() throws {
        let rules = try PasswordRules(parsing: "minlength: 8; maxlength: 12; required: lower; required: digit; allowed: [_]; max-consecutive: 1")
        let allowed = Set("abcdefghijkmnopqrstuvwxyz23456789_")
        for _ in 0..<200 {
            let password = try rules.generate()
            let chars: [Character] = Array(password)
            XCTAssertEqual(chars.count, 12)
            XCTAssertTrue(chars.allSatisfy { allowed.contains($0) })
            XCTAssertTrue(chars.contains { $0.isLetter })
            XCTAssertTrue(chars.contains { $0.isNumber })
            XCTAssertEqual(PasswordRules.longestRun(chars), 1)
        }
    }

    func testEmptyRulesUseTheUsualMix() throws {
        let password = try PasswordRules(parsing: "").generate()
        XCTAssertEqual(password.count, 24)
        XCTAssertNotNil(password.rangeOfCharacter(from: .decimalDigits))
        XCTAssertNotNil(password.rangeOfCharacter(from: .uppercaseLetters))
    }

    func testLengthIsClampedAndImpossibleRulesFail() throws {
        XCTAssertEqual(try PasswordRules(parsing: "maxlength: 10").generate(length: 40).count, 10)
        XCTAssertEqual(try PasswordRules(parsing: "minlength: 30").generate().count, 30)
        XCTAssertThrowsError(try PasswordRules(parsing: "minlength: 20; maxlength: 10").generate())
        XCTAssertThrowsError(try PasswordRules(parsing: "required: lower; required: upper; required: digit; maxlength: 2").generate())
    }
}
