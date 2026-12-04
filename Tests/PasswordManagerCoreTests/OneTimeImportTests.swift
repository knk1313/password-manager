import Foundation
@testable import PasswordManagerCore
import XCTest

final class OneTimeImportTests: XCTestCase {
    func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            out.append(byte)
        } while value != 0
        return out
    }

    func field(_ number: Int, bytes: [UInt8]) -> [UInt8] {
        varint(UInt64(number << 3 | 2)) + varint(UInt64(bytes.count)) + bytes
    }

    func field(_ number: Int, value: UInt64) -> [UInt8] {
        varint(UInt64(number << 3)) + varint(value)
    }

    func entry(secret: String, name: String, issuer: String, algorithm: UInt64 = 1, digits: UInt64 = 1, type: UInt64 = 2) -> [UInt8] {
        field(1, bytes: Array(secret.utf8)) + field(2, bytes: Array(name.utf8)) + field(3, bytes: Array(issuer.utf8))
            + field(4, value: algorithm) + field(5, value: digits) + field(6, value: type) + field(7, value: 0)
    }

    func migrationURI(_ entries: [[UInt8]]) -> String {
        var payload: [UInt8] = []
        for item in entries { payload += field(1, bytes: item) }
        payload += field(2, value: 1) + field(3, value: 1) + field(4, value: 0) + field(5, value: 12345)
        let encoded = Data(payload).base64EncodedString()
            .replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "/", with: "%2F").replacingOccurrences(of: "=", with: "%3D")
        return "otpauth-migration://offline?data=" + encoded
    }

    func testParsesOtpauthLabels() throws {
        let account = try XCTUnwrap(OneTimeAccount(uri: "otpauth://totp/Example:dummy-user@example.com?secret=JBSWY3DPEHPK3PXP"))
        XCTAssertEqual(account.issuer, "Example")
        XCTAssertEqual(account.name, "dummy-user@example.com")
        let overridden = try XCTUnwrap(OneTimeAccount(uri: "otpauth://totp/dummy-user?secret=JBSWY3DPEHPK3PXP&issuer=Dummy%20Co"))
        XCTAssertEqual(overridden.displayName, "Dummy Co")
        XCTAssertNil(OneTimeAccount(uri: "otpauth://hotp/Example:dummy?secret=JBSWY3DPEHPK3PXP&counter=1"))
        XCTAssertNil(OneTimeAccount(uri: "https://example.com"))
    }

    func testBuildsURIsThatRoundTrip() throws {
        let secret = Data("dummy-secret-01".utf8)
        let account = OneTimeAccount(secret: secret, issuer: "Dummy Co", name: "Dummy Co:dummy-user", algorithm: .sha256, digits: 8)
        XCTAssertEqual(account.name, "dummy-user")
        let configuration = try XCTUnwrap(TOTPConfiguration(parsing: account.uri))
        XCTAssertEqual(configuration.secret, secret)
        XCTAssertEqual(configuration.algorithm, .sha256)
        XCTAssertEqual(configuration.digits, 8)
        XCTAssertEqual(OneTimeAccount(uri: account.uri), account)
    }

    func testDecodesAuthenticatorExports() throws {
        let uri = migrationURI([
            entry(secret: "dummy-secret-01", name: "dummy-user@example.com", issuer: "GitHub"),
            entry(secret: "dummy-secret-02", name: "dummy-admin", issuer: "AWS", algorithm: 2, digits: 2),
            entry(secret: "dummy-secret-03", name: "dummy-counter", issuer: "Old", type: 1),
            entry(secret: "dummy-secret-04", name: "dummy-md5", issuer: "Weird", algorithm: 4),
        ])
        let scan = try OneTimeImport.scan([uri])
        XCTAssertEqual(scan.accounts.map(\.displayName), ["GitHub", "AWS"])
        XCTAssertEqual(scan.skipped, 2)
        XCTAssertEqual(TOTPConfiguration(parsing: scan.accounts[0].uri)?.secret, Data("dummy-secret-01".utf8))
        XCTAssertEqual(TOTPConfiguration(parsing: scan.accounts[1].uri)?.digits, 8)
        XCTAssertEqual(TOTPConfiguration(parsing: scan.accounts[1].uri)?.algorithm, .sha256)
    }

    func testRejectsBrokenInput() {
        XCTAssertThrowsError(try OneTimeImport.scan(["otpauth-migration://offline?data=%%%"]))
        XCTAssertThrowsError(try OneTimeImport.scan(["otpauth-migration://offline?data=" + Data([0x0A, 0xFF]).base64EncodedString()]))
        XCTAssertThrowsError(try OneTimeImport.scan(["dummy text without codes"])) { error in
            XCTAssertEqual(error as? OneTimeImportError, .nothingFound)
        }
        let duplicated = "otpauth://totp/A:dummy?secret=JBSWY3DPEHPK3PXP"
        XCTAssertEqual(try OneTimeImport.scan([duplicated + "\n" + duplicated]).accounts.count, 1)
    }

    func testImportAttachesToMatchingLoginsOrCreatesNew() throws {
        let github = Item(category: .login, title: "GitHub", username: "dummy-user@example.com", password: "dummy-pass", urls: ["https://github.com"])
        let aws = Item(category: .login, title: "Work console", username: "dummy-admin", password: "dummy-pass-2", urls: ["https://signin.aws.amazon.com"])
        var contents = VaultContents(items: [github, aws])
        let scan = try OneTimeImport.scan([migrationURI([
            entry(secret: "dummy-secret-01", name: "dummy-user@example.com", issuer: "GitHub"),
            entry(secret: "dummy-secret-02", name: "dummy-admin", issuer: "AWS"),
            entry(secret: "dummy-secret-05", name: "dummy-someone", issuer: "Dummy Forum"),
        ])])
        let summary = try contents.importOneTimeCodes(scan.accounts, at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(summary.attached, ["GitHub", "Work console"])
        XCTAssertEqual(summary.created, ["Dummy Forum"])
        XCTAssertEqual(TOTPConfiguration(parsing: contents.item(id: github.id)?.totp ?? "")?.secret, Data("dummy-secret-01".utf8))
        let created = try XCTUnwrap(contents.items.first { $0.title == "Dummy Forum" })
        XCTAssertEqual(created.username, "dummy-someone")

        let again = try contents.importOneTimeCodes(scan.accounts, at: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(again.unchanged, ["GitHub", "AWS", "Dummy Forum"])
        XCTAssertEqual(contents.items.count, 3)
    }
}
