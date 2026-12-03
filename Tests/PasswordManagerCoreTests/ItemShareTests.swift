import Foundation
import PasswordManagerCore
import XCTest

final class ItemShareTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_000_000)

    func sample() throws -> Item {
        var item = Item(
            category: .login, title: "Dummy Shop", username: "dummy-user", password: "dummy-pass-2",
            urls: ["https://dummy.example.com"], notes: "dummy-note", favorite: true, createdAt: start,
            passwordHistory: [PasswordHistoryEntry(value: "dummy-pass-1", replacedAt: start)],
            attachments: [try Attachment(name: "dummy.txt", data: Data("dummy-file".utf8), addedAt: start)],
            folderID: UUID(), relatedIDs: [UUID()]
        )
        item.tags = ["dummy"]
        return item
    }

    func testRoundTripKeepsTheItemButNotItsHistory() throws {
        let item = try sample()
        let passphrase = ItemShare.newPassphrase()
        XCTAssertEqual(passphrase.split(separator: "-").count, ItemShare.passphraseWords)
        let data = try ItemShare.make(item, passphrase: passphrase, days: 3, now: start, iterations: ItemShare.testIterations)
        XCTAssertNil(data.range(of: Data("dummy-pass-2".utf8)))
        XCTAssertNil(data.range(of: Data("Dummy Shop".utf8)))

        let shared = try ItemShare.open(data, passphrase: "  " + passphrase.uppercased() + "\n", now: start.addingTimeInterval(60))
        XCTAssertEqual(shared.sharedAt, start)
        XCTAssertEqual(shared.expiresAt, start.addingTimeInterval(3 * 24 * 60 * 60))
        let received = ItemShare.received(shared, now: start.addingTimeInterval(120))
        XCTAssertNotEqual(received.id, item.id)
        XCTAssertEqual(received.title, "Dummy Shop")
        XCTAssertEqual(received.password, "dummy-pass-2")
        XCTAssertEqual(received.attachments.map(\.name), ["dummy.txt"])
        XCTAssertEqual(received.passwordHistory, [])
        XCTAssertEqual(received.relatedIDs, [])
        XCTAssertNil(received.folderID)
        XCTAssertFalse(received.favorite)
        XCTAssertEqual(received.createdAt, start.addingTimeInterval(120))
    }

    func testRefusesWrongPassphraseExpiredAndForeignFiles() throws {
        let data = try ItemShare.make(try sample(), passphrase: "dummy-words-here", includeFiles: false, now: start, iterations: ItemShare.testIterations)
        XCTAssertThrowsError(try ItemShare.open(data, passphrase: "dummy-other-words", now: start)) {
            XCTAssertEqual($0 as? ItemShareError, .wrongPassphrase)
        }
        let late = start.addingTimeInterval(TimeInterval(ItemShare.defaultDays) * 24 * 60 * 60)
        XCTAssertThrowsError(try ItemShare.open(data, passphrase: "dummy-words-here", now: late)) {
            XCTAssertEqual($0 as? ItemShareError, .expired(late))
        }
        XCTAssertEqual(try ItemShare.open(data, passphrase: "dummy-words-here", now: start).item.attachments, [])
        XCTAssertThrowsError(try ItemShare.open(Data("{\"dummy\":1}".utf8), passphrase: "x", now: start)) {
            XCTAssertEqual($0 as? ItemShareError, .notAShare)
        }

        var tampered = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        tampered["iterations"] = ItemShare.testIterations + 1
        let edited = try JSONSerialization.data(withJSONObject: tampered)
        XCTAssertThrowsError(try ItemShare.open(edited, passphrase: "dummy-words-here", now: start)) {
            XCTAssertEqual($0 as? ItemShareError, .wrongPassphrase)
        }
    }

    func testDoesNotSharePasskeysOrSSHKeys() {
        let ssh = Item(category: .sshKey, title: "Dummy key", password: SSHKey().openSSHPrivateKey)
        XCTAssertFalse(ItemShare.canShare(ssh))
        XCTAssertThrowsError(try ItemShare.make(ssh, passphrase: "dummy", iterations: ItemShare.testIterations)) {
            XCTAssertEqual($0 as? ItemShareError, .cannotShare)
        }
    }
}
