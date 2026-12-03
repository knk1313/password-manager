import Foundation
import XCTest
@testable import PasswordManagerCore
#if canImport(PDFKit)
import PDFKit
#endif

final class EmergencyKitTests: XCTestCase {
    func kit() throws -> EmergencyKit {
        EmergencyKit(secretKey: try SecretKey(bytes: Data(repeating: 7, count: SecretKey.byteCount)), vaultPath: "/dummy/vault.pmvault", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testTextHasTheKeyButNoPasswordAndANamedFile() throws {
        let kit = try kit()
        XCTAssertTrue(kit.secretKey.hasPrefix("P1-"))
        XCTAssertTrue(kit.text.contains(kit.secretKey))
        XCTAssertTrue(kit.text.contains("/dummy/vault.pmvault"))
        XCTAssertEqual(kit.dateText, "2027-01-15")
        XCTAssertEqual(kit.fileName, "緊急キット-2027-01-15.pdf")
        XCTAssertEqual(try SecretKey(parsing: kit.secretKey).bytes, Data(repeating: 7, count: SecretKey.byteCount))
    }

    #if canImport(PDFKit)
    func testPDFIsOnePageWithTheKey() throws {
        let kit = try kit()
        let data = kit.pdfData()
        XCTAssertTrue(data.starts(with: Data("%PDF".utf8)))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 1)
        let text = (document.string ?? "").filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains(kit.secretKey), text)
        XCTAssertTrue(text.contains("/dummy/vault.pmvault"), text)
        XCTAssertEqual(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, EmergencyKit.title)
    }
    #endif
}
