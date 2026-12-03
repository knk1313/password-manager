import Foundation
@testable import PasswordManagerCore
import XCTest

final class OnePUXImportTests: XCTestCase {
    static let exportZipParts: [String] = [
        "UEsDBBQAAAAAAPWVg11wZJ5vVgAAAFYAAAARAAAAZXhwb3J0LmF0dHJpYnV0ZXN7InZlcnNpb24iOiAzLCAiZGVzY3JpcHRpb24i",
        "OiAiMVBhc3N3b3JkIFVuZW5jcnlwdGVkIEV4cG9ydCIsICJjcmVhdGVkQXQiOiAxNzAwMDAwMDAwfVBLAwQUAAAACAD1lYNdW+03",
        "m/wCAAAdCQAACwAAAGV4cG9ydC5kYXRhtVVdT9swFP0rlZ9baFJga6Vp6igTbAOi0YqhqZpc+9JaJHbkOKEd6n/ftZ3Qpi1Fk4An",
        "fHrP8f0413kilDGVS5OR3u8nQo3R+N9ThV7RBEiPDPIkWZAmyXPB7XF0eXnXPz29Hl0NybJJCprHmwJlaBEgTXqVCHSmJI0RMYvU",
        "IZYtDCSeXHKE5dzT4kJymJNe0CRMAzXA+wZPH9rlH6aT8g04sHBmEEUdyowoALUYnqdKL0ZeH8MQ5GCoiF2usZoK+VVAzH0eBY1z",
        "K8Bt2a08A43xjroqBhJk2zwtbejLOXOymZhKaoSSiFiuIyybm7IpzbJWsC1s8Uel+YZ2tKX9HLgcI1kZyKKYClld0LAQkjJgluAr",
        "M8LEULsuC6qL6hFKQsuIBBpr+bhMh9fD6M+cNKtykKJMahkmpbmZ9Q4PLXDoPPMZb9dgPn37cnN71xlEZ+fR9070C+duG1LdpYGp",
        "AvSiwRSH6h4drN/BlGRAY+DP/atIKDW2HajyPBeZwVnvGKSKueu69Z+wxQcn3dJLKNEkVq4Q8OhqKlNzVTRuZiq19tcxQjNj0gyr",
        "9KIZ/nSAvTf+d9/EmE4g9m3ez7FdeDHY2fJgi4K1Gjq1FxGLkrHrZbU7YW132v+xO+3a7mg2w+Xhu7YnrG/Pawbb7S9GNZ/hREA3",
        "XGA59RW8Pv3MaCGn1cvTOL/+MTj7WfeQzJPJak8Zw3PNPxq4MKeofuUDK1MchUdhXQldIO4Fc2vW2JAtiv2mDMJOXQzmqUBj215X",
        "Ih5a10mUNLM7oJhV2A4/BqGz9F5H2kqc85s73txw1f1bpR9W7+1o93vbeSPPvPDeBsHbOAZHCNII9wHx41hH9kzFqAeQLTph9dnM",
        "VGbWvbd23nYeTYVfxXILX51QP7ogtc08et8ut9sn9S5zxfIE29NHe4hJjmlb9F7EUH7Vy3Lm9umqgi+eu4aI4E6R6UWKCd2Iv/bN",
        "PF7uLXugWL3s4/ctu9vt1sve8SVM7cl/D/fmPpIPUj3Kcrjj5T9QSwMEFAAAAAAA9ZWDXUNGkosPAAAADwAAABsAAABmaWxlcy9k",
        "dW1teWRvY2lkX19kdW1teS50eHRkdW1teSBmaWxlIGJvZHlQSwECFAMUAAAAAAD1lYNdcGSeb1YAAABWAAAAEQAAAAAAAAAAAAAA",
        "gAEAAAAAZXhwb3J0LmF0dHJpYnV0ZXNQSwECFAMUAAAACAD1lYNdW+03m/wCAAAdCQAACwAAAAAAAAAAAAAAgAGFAAAAZXhwb3J0",
        "LmRhdGFQSwECFAMUAAAAAAD1lYNdQ0aSiw8AAAAPAAAAGwAAAAAAAAAAAAAAgAGqAwAAZmlsZXMvZHVtbXlkb2NpZF9fZHVtbXku",
        "dHh0UEsFBgAAAAADAAMAwQAAAPIDAAAAAA==",
    ]

    static let exportZip: String = exportZipParts.joined()

    static let words: [String] = ["dummy", "kettle", "orange", "vault", "token", "pass", "alpha", "beta"]

    func testInflateStoredFixedAndDynamicBlocks() throws {
        XCTAssertEqual(try Inflate.raw(Data(base64Encoded: "AQwA8/9kdW1teSBzdG9yZWQ=")!, limit: 100), Data("dummy stored".utf8))
        XCTAssertEqual(try Inflate.raw(Data(base64Encoded: "SynNza3UTcusSE3RTUGwAQ==")!, limit: 100), Data("dummy-fixed-dummy-fixed".utf8))
        var picked: [String] = []
        for index in 0..<300 {
            let square: Int = index * index * 7
            let position: Int = (square + index * 3 + index / 5) % 8
            picked.append(OnePUXImportTests.words[position])
        }
        let expected = picked.joined(separator: " ")
        let dynamic = Data(base64Encoded: "7Y1LCsAwCESv4tUsSgsxHxoT6O0Laq/QlZsRh3k8WrU+0G9sJ3+HrNNeuMHBih4D54TCqsKwcYnGIiCUcWGgnkb50lgL/ymtaU1rWtOa1n+sLw==")!
        XCTAssertEqual(try Inflate.raw(dynamic, limit: 10_000), Data(expected.utf8))
        XCTAssertThrowsError(try Inflate.raw(dynamic, limit: 100)) { XCTAssertEqual($0 as? InflateError, .tooLarge) }
        XCTAssertThrowsError(try Inflate.raw(Data([0xFF, 0xFF]), limit: 100))
    }

    func testZipArchiveListsAndReadsEntries() throws {
        let zip = try ZipArchive(Data(base64Encoded: OnePUXImportTests.exportZip)!)
        XCTAssertEqual(zip.entries.map(\.name), ["export.attributes", "export.data", "files/dummydocid__dummy.txt"])
        let file = try XCTUnwrap(zip.entry(named: "files/dummydocid__dummy.txt"))
        XCTAssertEqual(try zip.data(for: file), Data("dummy file body".utf8))
        let data = try XCTUnwrap(zip.entry(named: "export.data"))
        XCTAssertThrowsError(try zip.data(for: data, limit: 10))
        XCTAssertThrowsError(try ZipArchive(Data("dummy-not-a-zip-file-at-all".utf8)))
    }

    func testImportsLoginsCardsAPIAndDocumentsByVault() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let result = try OnePUXImporter.importItems(from: Data(base64Encoded: OnePUXImportTests.exportZip)!, now: now)
        XCTAssertEqual(result.items.map(\.item.title), ["Dummy Shop", "Dummy Card", "Dummy API", "Dummy Doc", "Dummy Unknown"])
        XCTAssertEqual(result.items.map(\.vaultName), [nil, nil, "Work", "Work", "Work"])
        XCTAssertEqual(result.skippedFiles, [])

        let login = result.items[0].item
        XCTAssertEqual(login.category, .login)
        XCTAssertEqual(login.username, "dummy-user")
        XCTAssertEqual(login.password, "dummy-pass-1")
        XCTAssertEqual(login.urls, ["https://dummy-shop.test", "https://login.dummy-shop.test"])
        XCTAssertEqual(login.totp, "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(login.notes, "dummy note")
        XCTAssertEqual(login.tags, ["shop"])
        XCTAssertTrue(login.favorite)
        XCTAssertNil(login.archivedAt)
        XCTAssertEqual(login.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(login.updatedAt, Date(timeIntervalSince1970: 1_700_000_100))
        XCTAssertEqual(login.passwordHistory.map(\.value), ["dummy-old-pass"])
        XCTAssertEqual(login.customFields.map(\.label), ["recovery code"])
        XCTAssertEqual(login.customFields.first?.concealed, true)

        let card = result.items[1].item
        XCTAssertEqual(card.category, .creditCard)
        XCTAssertEqual(card.archivedAt, now)
        XCTAssertEqual(card.value(forField: ItemTemplate.cardholder), "DUMMY HOLDER")
        XCTAssertEqual(card.value(forField: ItemTemplate.cardNumber), "dummy-4242")
        XCTAssertEqual(card.value(forField: ItemTemplate.cardCode), "dummy-123")
        XCTAssertEqual(card.value(forField: ItemTemplate.cardExpiry), "12/2028")
        XCTAssertEqual(CardExpiry(parsing: card.value(forField: ItemTemplate.cardExpiry) ?? "")?.year, 2028)

        let api = result.items[2].item
        XCTAssertEqual(api.category, .apiCredential)
        XCTAssertEqual(api.password, "dummy-token-abc")
        XCTAssertEqual(api.customFields.map(\.label), ["hostname"])
        XCTAssertEqual(api.customFields.first?.concealed, false)

        let document = result.items[3].item
        XCTAssertEqual(document.category, .document)
        XCTAssertEqual(document.attachments.map(\.name), ["dummy.txt"])
        XCTAssertEqual(document.attachments.first?.data, Data("dummy file body".utf8))

        XCTAssertEqual(result.items[4].item.category, .secureNote)
        XCTAssertEqual(result.items[4].item.notes, "dummy plain note")
    }

    func testReadsBareExportDataAndRejectsOtherFiles() throws {
        let zip = try ZipArchive(Data(base64Encoded: OnePUXImportTests.exportZip)!)
        let data = try zip.data(for: XCTUnwrap(zip.entry(named: "export.data")))
        let result = try OnePUXImporter.importItems(from: data)
        XCTAssertEqual(result.items.count, 5)
        XCTAssertEqual(result.skippedFiles, [])
        XCTAssertTrue(result.items[3].item.attachments.isEmpty)
        XCTAssertThrowsError(try OnePUXImporter.importItems(from: Data("dummy,csv\n".utf8)))
    }

    func testFieldValuesOfOtherKinds() {
        XCTAssertEqual(OnePUXImporter.fieldValue(["email": ["email_address": "dummy@example.test"]])?.text, "dummy@example.test")
        XCTAssertEqual(OnePUXImporter.fieldValue(["date": 1_700_000_000])?.text, "2023-11-14")
        XCTAssertEqual(OnePUXImporter.fieldValue(["address": ["street": "dummy 1", "city": "Tsukuba", "zip": "305"]])?.text, "dummy 1 Tsukuba 305")
        XCTAssertNil(OnePUXImporter.fieldValue("dummy"))
    }

    func testMergeMakesFoldersOnceAndSkipsDuplicates() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let result = try OnePUXImporter.importItems(from: Data(base64Encoded: OnePUXImportTests.exportZip)!, now: now)
        var contents = VaultContents()
        let first = try OnePUXImporter.merge(result.items, into: &contents, at: now)
        XCTAssertEqual(first.added, 5)
        XCTAssertEqual(first.duplicates, 0)
        XCTAssertEqual(contents.folders.map(\.name), ["Work"])
        let work = try XCTUnwrap(contents.folder(named: "Work"))
        XCTAssertEqual(contents.items.filter { $0.folderID == work.id }.count, 3)
        let second = try OnePUXImporter.merge(result.items, into: &contents, at: now)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.duplicates, 5)
        XCTAssertEqual(contents.folders.count, 1)
    }
}
