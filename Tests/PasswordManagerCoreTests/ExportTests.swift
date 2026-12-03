import Foundation
import PasswordManagerCore
import XCTest

final class ExportTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func sample() throws -> VaultContents {
        var contents = VaultContents()
        contents.add(Item(
            category: .login, title: "Dummy, \"quoted\" site", username: "dummy-user", password: "dummy-pass-1",
            urls: ["https://example.com", "https://login.example.com"], notes: "line 1\nline 2",
            totp: "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP", tags: ["work", "dev"], favorite: true, createdAt: date
        ))
        contents.add(Item(
            category: .apiCredential, title: "myapp",
            customFields: [CustomField(label: "GITHUB_TOKEN", value: "dummy-gh-token")], createdAt: date
        ))
        contents.add(Item(category: .secureNote, title: "Old note", notes: "dummy-note", createdAt: date, archivedAt: date))
        let id = contents.items[1].id
        _ = try contents.attach(name: "cert.pem", data: Data("dummy-cert".utf8), to: id, at: date)
        return contents
    }

    func testCSVCanBeReadBackByTheImporter() throws {
        let result = VaultExport.csv(try sample())
        XCTAssertEqual(result.itemCount, 3)
        XCTAssertEqual(result.attachmentsLeftOut, 1)
        XCTAssertTrue(result.summary.contains("添付ファイル 1個"))

        let imported = try CSVImporter.importItems(fromCSV: String(decoding: result.data, as: UTF8.self), now: date).items
        XCTAssertEqual(imported.count, 3)
        XCTAssertEqual(imported[0].title, "Dummy, \"quoted\" site")
        XCTAssertEqual(imported[0].urls, ["https://example.com", "https://login.example.com"])
        XCTAssertEqual(imported[0].password, "dummy-pass-1")
        XCTAssertEqual(imported[0].notes, "line 1\nline 2")
        XCTAssertEqual(imported[0].totp, "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(imported[0].tags, ["work", "dev"])
        XCTAssertTrue(imported[0].favorite)
        XCTAssertEqual(imported[1].notes, "GITHUB_TOKEN: dummy-gh-token")
        XCTAssertEqual(imported[2].category, .secureNote)
        XCTAssertTrue(imported[2].isArchived)
    }

    func testCSVOfAnEmptyVaultHasOnlyTheHeader() throws {
        let rows = try CSV.parse(String(decoding: VaultExport.csv(VaultContents()).data, as: UTF8.self))
        XCTAssertEqual(rows, [VaultExport.csvHeader])
    }

    func testJSONKeepsEverything() throws {
        let contents = try sample()
        let result = try VaultExport.json(contents, at: date)
        XCTAssertEqual(result.attachmentsLeftOut, 0)
        XCTAssertFalse(result.summary.contains("添付"))
        let items = try VaultExport.items(fromJSON: result.data)
        XCTAssertEqual(items, contents.items)
        let text = String(decoding: result.data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"format\" : \"password-manager-export\""))
    }

    func testMergeSkipsItemsThatAreAlreadyThere() throws {
        let contents = try sample()
        var target = VaultContents()
        target.add(contents.items[0])
        let counts = try VaultExport.merge(contents.items, into: &target)
        XCTAssertEqual(counts.added, 2)
        XCTAssertEqual(counts.existing, 1)
        XCTAssertEqual(target.items, contents.items)
    }

    func testMergeKeepsAttachmentLimits() throws {
        var big = VaultContents()
        for index in 0..<6 {
            let file = try Attachment(name: "f.bin", data: Data(count: Attachment.maxBytes), addedAt: date)
            big.add(Item(category: .document, title: "doc \(index)", attachments: [file]))
        }
        var target = VaultContents()
        XCTAssertThrowsError(try VaultExport.merge(big.items, into: &target))
        XCTAssertTrue(target.items.isEmpty)
    }

    func testRejectsOtherJSON() {
        XCTAssertThrowsError(try VaultExport.items(fromJSON: Data("{}".utf8)))
        let otherFormat = #"{"format":"other","version":1,"exportedAt":"2027-01-15T08:00:00Z","items":[]}"#
        XCTAssertThrowsError(try VaultExport.items(fromJSON: Data(otherFormat.utf8)))
        let newer = #"{"format":"password-manager-export","version":2,"exportedAt":"2027-01-15T08:00:00Z","items":[]}"#
        XCTAssertThrowsError(try VaultExport.items(fromJSON: Data(newer.utf8))) {
            XCTAssertTrue(($0 as? ExportFileError)?.reason.contains("新しい版") ?? false)
        }
    }
}
