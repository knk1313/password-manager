import Foundation
import PasswordManagerCore
import XCTest

final class ReferenceCopyTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_000_000)

    func resolves(_ reference: SecretReference, in contents: VaultContents) throws -> String {
        try SecretReference(parsing: reference.description).resolve(in: contents, at: date)
    }

    func testUniqueTitleIsUsedAsIs() throws {
        var contents = VaultContents()
        let item = Item(category: .apiCredential, title: "Dummy GitHub", username: "dummy-user", password: "dummy-token-1")
        contents.add(item)
        let reference = contents.reference(for: item, field: "password")
        XCTAssertEqual(reference.description, "pm://Dummy%20GitHub/password")
        XCTAssertEqual(try resolves(reference, in: contents), "dummy-token-1")
    }

    func testJapaneseTitlesStayReadable() throws {
        var contents = VaultContents()
        let item = Item(category: .database, title: "本番 DB", password: "dummy-db-pass")
        contents.add(item)
        let reference = contents.reference(for: item, field: "password")
        XCTAssertEqual(reference.description, "pm://本番%20DB/password")
        XCTAssertEqual(try resolves(reference, in: contents), "dummy-db-pass")
    }

    func testSameTitlesUseTheFolderOrTheID() throws {
        var contents = VaultContents()
        let work = try contents.createFolder(named: "Work", at: date)
        let personal = Item(category: .apiCredential, title: "GitHub", password: "dummy-token-personal")
        let job = Item(category: .apiCredential, title: "GitHub", password: "dummy-token-work", folderID: work.id)
        let twin = Item(category: .apiCredential, title: "GitHub", password: "dummy-token-twin", folderID: work.id)
        contents.add(personal)
        contents.add(job)
        XCTAssertEqual(contents.reference(for: job, field: "password").description, "pm://Work%2FGitHub/password")
        XCTAssertEqual(try resolves(contents.reference(for: job, field: "password"), in: contents), "dummy-token-work")
        XCTAssertEqual(try resolves(contents.reference(for: personal, field: "password"), in: contents), "dummy-token-personal")

        contents.add(twin)
        let reference = contents.reference(for: twin, field: "password")
        XCTAssertEqual(reference.item, twin.id.uuidString)
        XCTAssertEqual(try resolves(reference, in: contents), "dummy-token-twin")
    }

    func testFieldsListOnlyWhatCanBeRead() throws {
        var contents = VaultContents()
        let item = Item(
            category: .login, title: "Dummy Shop", username: "dummy-user", password: "dummy-pass-1",
            totp: "otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP",
            customFields: [
                CustomField(label: "API_KEY", value: "dummy-api-key"),
                CustomField(label: "EMPTY", value: ""),
                CustomField(label: "a/b", value: "dummy-slash"),
            ]
        )
        contents.add(item)
        let fields = contents.referenceFields(for: item)
        XCTAssertEqual(fields.map(\.field), ["username", "password", "otp", "API_KEY", "a/b"])
        XCTAssertEqual(try resolves(contents.reference(for: item, field: "a/b"), in: contents), "dummy-slash")
        XCTAssertEqual(try resolves(contents.reference(for: item, field: "API_KEY"), in: contents), "dummy-api-key")
        XCTAssertEqual(try resolves(contents.reference(for: item, field: "otp"), in: contents).count, 6)
        XCTAssertEqual(contents.referenceFields(for: Item(category: .secureNote, title: "Dummy note")), [])
    }

    func testCustomFieldNamedLikeABuiltInWins() throws {
        var contents = VaultContents()
        let item = Item(
            category: .apiCredential, title: "Dummy API", password: "dummy-pass-1",
            customFields: [CustomField(label: "password", value: "dummy-custom")]
        )
        contents.add(item)
        XCTAssertEqual(contents.referenceFields(for: item).map(\.field), ["password"])
        XCTAssertEqual(try resolves(contents.reference(for: item, field: "password"), in: contents), "dummy-custom")
    }
}
