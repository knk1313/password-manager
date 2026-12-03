import XCTest
@testable import PasswordManagerCore

final class ModelTests: XCTestCase {
    func testRandomGeneratorCoversClasses() {
        for _ in 0..<50 {
            let value = PasswordGenerator.generate(GeneratorOptions(length: 12))
            XCTAssertEqual(value.count, 12)
            XCTAssertTrue(value.contains { $0.isLowercase })
            XCTAssertTrue(value.contains { $0.isUppercase })
            XCTAssertTrue(value.contains { $0.isNumber })
            XCTAssertTrue(value.contains { PasswordGenerator.symbolChars.contains($0) })
        }
        let plain = PasswordGenerator.generate(GeneratorOptions(length: 20, digits: false, symbols: false))
        XCTAssertTrue(plain.allSatisfy { $0.isLetter })
    }

    func testMemorableAndPin() {
        let words = PasswordGenerator.generate(GeneratorOptions(kind: .memorable, wordCount: 5))
        XCTAssertEqual(words.split(separator: "-").count, 5)
        let pin = PasswordGenerator.generate(GeneratorOptions(kind: .pin, length: 6))
        XCTAssertEqual(pin.count, 6)
        XCTAssertTrue(pin.allSatisfy(\.isNumber))
    }

    func testStrength() {
        XCTAssertEqual(PasswordStrength.evaluate("password").score, 0)
        XCTAssertLessThan(PasswordStrength.evaluate("aaaaaaaaaa").score, 2)
        XCTAssertGreaterThanOrEqual(PasswordStrength.evaluate(PasswordGenerator.generate(GeneratorOptions())).score, 3)
    }

    func testTOTPRFC6238() throws {
        let sha1 = TOTPConfiguration(secret: Data("12345678901234567890".utf8), digits: 8)
        XCTAssertEqual(sha1.code(at: Date(timeIntervalSince1970: 59)), "94287082")
        XCTAssertEqual(sha1.code(at: Date(timeIntervalSince1970: 1111111109)), "07081804")
        let sha256 = TOTPConfiguration(secret: Data("12345678901234567890123456789012".utf8), algorithm: .sha256, digits: 8)
        XCTAssertEqual(sha256.code(at: Date(timeIntervalSince1970: 59)), "46119246")
        let sha512 = TOTPConfiguration(
            secret: Data("1234567890123456789012345678901234567890123456789012345678901234".utf8), algorithm: .sha512, digits: 8
        )
        XCTAssertEqual(sha512.code(at: Date(timeIntervalSince1970: 59)), "90693936")
        XCTAssertEqual(sha1.secondsRemaining(at: Date(timeIntervalSince1970: 59)), 1)
    }

    func testTOTPParsing() throws {
        let uri = "otpauth://totp/Example:dummy?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example&digits=8"
        let config = try XCTUnwrap(TOTPConfiguration(parsing: uri))
        XCTAssertEqual(config.digits, 8)
        XCTAssertEqual(config.secret, Data("12345678901234567890".utf8))
        XCTAssertNotNil(TOTPConfiguration(parsing: "gezd gnbv gy3t qojq"))
        XCTAssertNil(TOTPConfiguration(parsing: "otpauth://hotp/x?secret=GEZDGNBV"))
        XCTAssertNil(TOTPConfiguration(parsing: ""))
    }

    func testPasswordHistory() throws {
        var contents = VaultContents()
        var item = Item(category: .login, title: "Site", password: "dummy-old")
        contents.add(item)
        item.password = "dummy-new"
        try contents.update(item, at: Date(timeIntervalSince1970: 100))
        let updated = try XCTUnwrap(contents.item(id: item.id))
        XCTAssertEqual(updated.passwordHistory.map(\.value), ["dummy-old"])
        XCTAssertEqual(updated.passwordChangedAt, Date(timeIntervalSince1970: 100))
    }

    func testFindArchiveAndDelete() throws {
        var contents = VaultContents()
        let a = Item(category: .login, title: "GitHub")
        contents.add(a)
        XCTAssertEqual(try contents.find("github").id, a.id)
        XCTAssertEqual(try contents.find(a.id.uuidString).id, a.id)
        contents.add(Item(category: .login, title: "GITHUB"))
        XCTAssertThrowsError(try contents.find("github")) {
            guard case VaultError.ambiguousItem = $0 else { return XCTFail("\($0)") }
        }
        try contents.setArchived(a.id, true)
        XCTAssertEqual(contents.archivedItems.map(\.id), [a.id])
        XCTAssertNoThrow(try contents.find("github"))
        try contents.deletePermanently(a.id)
        XCTAssertNil(contents.item(id: a.id))
    }

    func testWatchtower() {
        let weak = Item(category: .login, title: "Weak", password: "password", urls: ["https://a.example"])
        let reusedA = Item(category: .login, title: "R1", password: "dummy-Reused-Value-9!", urls: ["http://b.example"])
        let reusedB = Item(category: .login, title: "R2", password: "dummy-Reused-Value-9!")
        let report = Watchtower.analyze([weak, reusedA, reusedB], compromisedPasswords: ["password"])
        XCTAssertEqual(report.weak, [weak.id])
        XCTAssertEqual(report.reused.map(Set.init), [Set([reusedA.id, reusedB.id])])
        XCTAssertEqual(report.unsecuredWebsites, [reusedA.id])
        XCTAssertEqual(report.compromised, [weak.id])
        XCTAssertFalse(report.issues(for: weak.id).isEmpty)
    }

    func testPwnedPasswordsRange() {
        let (prefix, suffix) = PwnedPasswords.rangeRequest(for: "password")
        XCTAssertEqual(prefix, "5BAA6")
        XCTAssertEqual(suffix, "1E4C9B93F3F0682250B6CF8331B7EE68FD8")
        let body = "0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:3730471\r\nAAAA:0"
        XCTAssertEqual(PwnedPasswords.count(suffix: suffix, inResponse: body), 3730471)
        XCTAssertEqual(PwnedPasswords.count(suffix: "AAAA", inResponse: body), 0)
    }
}
