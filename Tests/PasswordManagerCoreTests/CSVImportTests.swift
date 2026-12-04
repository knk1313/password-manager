import PasswordManagerCore
import XCTest

final class CSVImportTests: XCTestCase {
    func testParsesQuotesCommasNewlinesAndCRLF() throws {
        let text = "a,b,c\r\n\"x, y\",\"say \"\"hi\"\"\",\"line1\nline2\"\r\n,,\n"
        XCTAssertEqual(try CSV.parse(text), [
            ["a", "b", "c"],
            ["x, y", "say \"hi\"", "line1\nline2"],
            ["", "", ""],
        ])
        XCTAssertEqual(try CSV.parse("a,b"), [["a", "b"]])
        XCTAssertThrowsError(try CSV.parse("a,\"b"))
    }

    func testApplePasswordsExport() throws {
        let text = """
        Title,URL,Username,Password,Notes,OTPAuth
        example.com (dummy@example.com),https://example.com/,dummy@example.com,dummy-pass-1,,otpauth://totp/Dummy?secret=JBSWY3DPEHPK3PXP
        """
        let item = try XCTUnwrap(CSVImporter.importItems(fromCSV: text).items.first)
        XCTAssertEqual(item.category, .login)
        XCTAssertEqual(item.title, "example.com (dummy@example.com)")
        XCTAssertEqual(item.urls, ["https://example.com/"])
        XCTAssertEqual(item.username, "dummy@example.com")
        XCTAssertEqual(item.password, "dummy-pass-1")
        XCTAssertNotNil(TOTPConfiguration(parsing: item.totp))
    }

    func testChromeExportWithBOM() throws {
        let text = "\u{FEFF}name,url,username,password,note\nDummy Shop,https://shop.example.com/login,dummy,dummy-pass-2,memo\n"
        let item = try XCTUnwrap(CSVImporter.importItems(fromCSV: text).items.first)
        XCTAssertEqual(item.title, "Dummy Shop")
        XCTAssertEqual(item.notes, "memo")
    }

    func testBitwardenExport() throws {
        let text = """
        folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp
        Work,1,login,Dummy Git,,,0,https://git.example.com,dummy,dummy-pass-3,
        ,,note,Dummy Note,"dummy note body",,0,,,,
        """
        let items = try CSVImporter.importItems(fromCSV: text).items
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].tags, ["Work"])
        XCTAssertTrue(items[0].favorite)
        XCTAssertEqual(items[0].urls, ["https://git.example.com"])
        XCTAssertEqual(items[1].category, .secureNote)
        XCTAssertEqual(items[1].notes, "dummy note body")
    }

    func testFirefoxExportGetsTitleFromHost() throws {
        let text = """
        "url","username","password","httpRealm","formActionOrigin","guid","timeCreated","timeLastUsed","timePasswordChanged"
        "https://mail.example.org","dummy","dummy-pass-4",,"https://mail.example.org","{dummy-guid}","1","1","1"
        """
        let item = try XCTUnwrap(CSVImporter.importItems(fromCSV: text).items.first)
        XCTAssertEqual(item.title, "mail.example.org")
    }

    func testOnePasswordExportKeepsArchivedAndTags() throws {
        let text = """
        Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes
        Dummy Router,,,dummy-pass-5,,false,true,home;network,
        """
        let item = try XCTUnwrap(CSVImporter.importItems(fromCSV: text).items.first)
        XCTAssertEqual(item.category, .password)
        XCTAssertTrue(item.isArchived)
        XCTAssertEqual(item.tags, ["home", "network"])
    }

    func testSkipsEmptyRowsAndRejectsUnknownFormat() throws {
        let result = try CSVImporter.importItems(fromCSV: "name,url,username,password\nEmpty,,,\n")
        XCTAssertEqual(result.items.count, 0)
        XCTAssertEqual(result.skippedEmpty, 1)
        XCTAssertThrowsError(try CSVImporter.importItems(fromCSV: "foo,bar\n1,2\n"))
        XCTAssertThrowsError(try CSVImporter.importItems(fromCSV: ""))
    }

    func testMergeSkipsDuplicates() throws {
        let text = "name,url,username,password\nDummy,https://a.example.com,dummy,dummy-pass-6\n"
        var contents = VaultContents()
        let first = try CSVImporter.importItems(fromCSV: text).items
        XCTAssertEqual(CSVImporter.merge(first, into: &contents).added, 1)
        let again = try CSVImporter.importItems(fromCSV: text).items
        let second = CSVImporter.merge(again, into: &contents)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.duplicates, 1)
        XCTAssertEqual(contents.items.count, 1)
    }
}
