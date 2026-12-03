import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import PasswordManagerCore

final class CryptoTests: XCTestCase {
    func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    func testPBKDF2Vectors() {
        let password = Data("password".utf8)
        let salt = Data("salt".utf8)
        XCTAssertEqual(hex(PBKDF2.sha256(password: password, salt: salt, iterations: 1, length: 32)),
                       "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
        XCTAssertEqual(hex(PBKDF2.sha256(password: password, salt: salt, iterations: 2, length: 32)),
                       "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43")
        XCTAssertEqual(hex(PBKDF2.sha256(password: password, salt: salt, iterations: 4096, length: 32)),
                       "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a")
    }

    func testPortablePBKDF2MatchesPlatform() {
        let password = Data("ダミーのパスワード".utf8)
        let salt = Data(repeating: 7, count: 16)
        XCTAssertEqual(PBKDF2.portable(password: password, salt: salt, iterations: 50, length: 32),
                       PBKDF2.sha256(password: password, salt: salt, iterations: 50, length: 32))
    }

    func testHKDFMatchesRFC5869TestCase3() {
        let okm = HKDFSHA256.derive(inputKeyMaterial: Data(repeating: 0x0b, count: 22), salt: Data(), info: "")
        XCTAssertEqual(hex(okm), "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d")
        XCTAssertNotEqual(okm, HKDFSHA256.derive(inputKeyMaterial: Data(repeating: 0x0b, count: 22), salt: Data(), info: "x"))
    }

    func testAEADRoundTripAndTamper() throws {
        let key = SymmetricKey(size: .bits256)
        let aad = Data("header".utf8)
        var sealed = try AEAD.seal(Data("dummy".utf8), key: key, aad: aad)
        XCTAssertEqual(try AEAD.open(sealed, key: key, aad: aad), Data("dummy".utf8))
        XCTAssertThrowsError(try AEAD.open(sealed, key: key, aad: Data("other".utf8)))
        sealed.ciphertext[0] ^= 1
        XCTAssertThrowsError(try AEAD.open(sealed, key: key, aad: aad)) {
            XCTAssertEqual($0 as? PasswordManagerCore.CryptoError, .authenticationFailed)
        }
    }

    func testSecretKeyFormatAndParsing() throws {
        let key = SecretKey.generate()
        let text = key.formatted
        XCTAssertTrue(text.hasPrefix("P1-"))
        XCTAssertEqual(text.split(separator: "-").map(\.count), [2, 6, 5, 5, 5, 5])
        XCTAssertEqual(try SecretKey(parsing: text), key)
        XCTAssertEqual(try SecretKey(parsing: text.lowercased().replacingOccurrences(of: "-", with: " ")), key)
        let confusable = text.replacingOccurrences(of: "0", with: "O").replacingOccurrences(of: "1", with: "I")
        XCTAssertEqual(try SecretKey(parsing: confusable), key)
        XCTAssertThrowsError(try SecretKey(parsing: "P1-AAAA"))
        XCTAssertThrowsError(try SecretKey(parsing: String(text.dropFirst(2))))
    }

    func testBase32RFC4648() {
        XCTAssertEqual(Base32.decodeRFC4648Lenient("MZXW6YTBOI======"), Data("foobar".utf8))
        XCTAssertEqual(Base32.decodeRFC4648Lenient("mzxw 6ytb oi"), Data("foobar".utf8))
        XCTAssertNil(Base32.decodeRFC4648Lenient("!!"))
    }

    func testDigests() {
        XCTAssertEqual(Digest.sha1Hex(Data("password".utf8)), "5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8")
    }
}
