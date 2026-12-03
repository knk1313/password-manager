import Foundation
import XCTest
@testable import PasswordManagerCore

final class FolderTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_000_000)

    func testFolderNamesAreChecked() throws {
        var contents = VaultContents()
        let work = try contents.createFolder(named: " Work ", at: date)
        XCTAssertEqual(work.name, "Work")
        XCTAssertThrowsError(try contents.createFolder(named: "work")) { XCTAssertEqual($0 as? FolderError, .duplicateName("work")) }
        XCTAssertThrowsError(try contents.createFolder(named: Folder.personalName))
        XCTAssertThrowsError(try contents.createFolder(named: "a/b")) { XCTAssertEqual($0 as? FolderError, .badName("a/b")) }
        XCTAssertThrowsError(try contents.createFolder(named: "  "))
        try contents.renameFolder(work.id, to: "Job")
        XCTAssertEqual(contents.folder(named: "job")?.id, work.id)
        XCTAssertNil(try contents.resolveFolder("個人"))
        XCTAssertThrowsError(try contents.resolveFolder("Nope")) { XCTAssertEqual($0 as? FolderError, .notFound("Nope")) }
    }

    func testFolderPathPicksAmongSameTitles() throws {
        var contents = VaultContents()
        let work = try contents.createFolder(named: "Work", at: date)
        let personal = Item(category: .apiCredential, title: "GitHub", password: "dummy-token-personal")
        let job = Item(category: .apiCredential, title: "GitHub", password: "dummy-token-work", folderID: work.id)
        contents.add(personal)
        contents.add(job)

        XCTAssertThrowsError(try contents.find("GitHub")) {
            guard case VaultError.ambiguousItem(_, let choices) = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue(choices.contains { $0.hasPrefix("Work/GitHub") })
        }
        XCTAssertEqual(try contents.find("work/github").id, job.id)
        XCTAssertEqual(try contents.find("個人/GitHub").id, personal.id)
        XCTAssertEqual(try SecretReference(parsing: "pm://Work/GitHub/password").resolve(in: contents), "dummy-token-work")
        XCTAssertThrowsError(try contents.find("Other/GitHub"))
        XCTAssertEqual(contents.items(inFolder: work.id).map(\.id), [job.id])
        XCTAssertEqual(contents.items(inFolder: nil).map(\.id), [personal.id])
        XCTAssertEqual(contents.folderName(of: job), "Work")
        XCTAssertEqual(contents.splitFolderPath("Work/NPM").folderID, work.id)
        XCTAssertEqual(contents.splitFolderPath("Other/NPM").title, "Other/NPM")

        try contents.moveItem(job.id, toFolder: nil, at: date)
        XCTAssertEqual(contents.items(inFolder: nil).count, 2)
        XCTAssertThrowsError(try contents.moveItem(job.id, toFolder: UUID()))
    }

    func testFoldersCanStayOutOfChrome() throws {
        var contents = VaultContents()
        let tokens = try contents.createFolder(named: "Tokens", autofill: false, at: date)
        let item = Item(category: .login, title: "Dummy Shop", username: "dummy", password: "dummy-pass-1", urls: ["https://shop.example.com"], folderID: tokens.id)
        contents.add(item)
        XCTAssertTrue(URLMatcher.items(in: contents, for: "https://shop.example.com/login").isEmpty)
        let fill = AgentResponse.answering(
            AgentRequest(kind: .fill, command: "Chrome 拡張", url: "https://shop.example.com/login", itemID: item.id.uuidString),
            in: contents
        )
        XCTAssertEqual(fill.status, .error)
        XCTAssertEqual(try contents.find("Dummy Shop").id, item.id)

        try contents.setFolderAutofill(tokens.id, true)
        XCTAssertEqual(URLMatcher.items(in: contents, for: "https://shop.example.com/login").map(\.id), [item.id])
    }

    func testDeletingFolderNeedsItToBeEmpty() throws {
        var contents = VaultContents()
        let work = try contents.createFolder(named: "Work", at: date)
        let kept = Item(category: .secureNote, title: "Dummy Note", folderID: work.id)
        let trashed = Item(category: .secureNote, title: "Dummy Old", folderID: work.id)
        contents.add(kept)
        contents.add(trashed)
        try contents.moveToTrash(trashed.id, at: date)
        XCTAssertThrowsError(try contents.deleteFolder(work.id)) { XCTAssertEqual($0 as? FolderError, .notEmpty("Work", 1)) }
        try contents.setArchived(kept.id, true, at: date)
        XCTAssertThrowsError(try contents.deleteFolder(work.id))
        try contents.moveItem(kept.id, toFolder: nil, at: date)
        try contents.deleteFolder(work.id)
        XCTAssertTrue(contents.folders.isEmpty)
        XCTAssertNil(contents.item(id: trashed.id)?.folderID)
    }

    func testFoldersSurviveEncodingAndImportDropsUnknownFolders() throws {
        var contents = VaultContents()
        let work = try contents.createFolder(named: "Work", at: date)
        contents.add(Item(category: .secureNote, title: "Dummy Note", folderID: work.id))
        let decoded = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents))
        XCTAssertEqual(decoded.folders, contents.folders)
        XCTAssertEqual(decoded.items(inFolder: work.id).count, 1)

        let old = try JSONDecoder().decode(VaultContents.self, from: Data(#"{"items":[]}"#.utf8))
        XCTAssertTrue(old.folders.isEmpty)

        var other = VaultContents()
        CSVImporter.merge([Item(category: .secureNote, title: "Dummy Moved", folderID: work.id)], into: &other)
        XCTAssertNil(other.items.first?.folderID)
    }
}
