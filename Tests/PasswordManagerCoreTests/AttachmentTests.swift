import XCTest
@testable import PasswordManagerCore

final class AttachmentTests: XCTestCase {
    let dummy = Data("DUMMY_TOKEN=dummy-value\n".utf8)

    func testNamesKeepOnlyTheLastPathComponent() throws {
        XCTAssertEqual(try Attachment.cleanName("/tmp/dummy/.env"), ".env")
        XCTAssertEqual(try Attachment.cleanName(" dummy cert.pem "), "dummy cert.pem")
        for bad in ["", "/", "..", ".", "dummy\\name", "dummy\u{0}name", String(repeating: "a", count: 256)] {
            XCTAssertThrowsError(try Attachment.cleanName(bad), bad) { error in
                XCTAssertEqual(error as? AttachmentError, .badName(bad))
            }
        }
    }

    func testSizeLimits() throws {
        XCTAssertThrowsError(try Attachment(name: "empty", data: Data())) {
            XCTAssertEqual($0 as? AttachmentError, .empty("empty"))
        }
        XCTAssertNoThrow(try Attachment(name: "max", data: Data(count: Attachment.maxBytes)))
        XCTAssertThrowsError(try Attachment(name: "big", data: Data(count: Attachment.maxBytes + 1))) {
            XCTAssertEqual($0 as? AttachmentError, .tooLarge("big"))
        }
        XCTAssertEqual(Attachment.sizeText(12), "12 B")
        XCTAssertEqual(Attachment.sizeText(1_500), "1.5 KB")
        XCTAssertEqual(Attachment.sizeText(2_097_152), "2.1 MB")
    }

    func testAttachDetachAndDuplicates() throws {
        let item = Item(category: .document, title: "Dummy project")
        var contents = VaultContents(items: [item])
        let date = Date(timeIntervalSince1970: 100)
        let attached = try contents.attach(name: "/dummy/.env", data: dummy, to: item.id, at: date)
        XCTAssertEqual(attached.name, ".env")
        XCTAssertEqual(contents.item(id: item.id)?.attachments.map(\.name), [".env"])
        XCTAssertEqual(contents.item(id: item.id)?.updatedAt, date)
        XCTAssertThrowsError(try contents.attach(name: ".env", data: dummy, to: item.id)) {
            XCTAssertEqual($0 as? AttachmentError, .duplicate(".env"))
        }
        XCTAssertTrue(contents.item(id: item.id)!.matches("env"))
        XCTAssertThrowsError(try contents.detach(named: "nope", from: item.id))
        try contents.detach(named: ".env", from: item.id)
        XCTAssertEqual(contents.item(id: item.id)?.attachments, [])
    }

    func testVaultTotalLimit() throws {
        let items = (0..<6).map { Item(category: .document, title: "Dummy \($0)") }
        var contents = VaultContents(items: items)
        for item in items.prefix(5) {
            _ = try contents.attach(name: "dummy.bin", data: Data(count: Attachment.maxBytes), to: item.id)
        }
        XCTAssertEqual(contents.attachmentBytes, Attachment.maxTotalBytes)
        XCTAssertThrowsError(try contents.attach(name: "one-more", data: Data(count: 1), to: items[5].id)) {
            XCTAssertEqual($0 as? AttachmentError, .vaultFull)
        }
        XCTAssertEqual(contents.item(id: items[5].id)?.attachments, [])

        var edited = items[5]
        edited.attachments = [try Attachment(name: "one-more", data: Data(count: 1))]
        XCTAssertThrowsError(try contents.update(edited)) {
            XCTAssertEqual($0 as? AttachmentError, .vaultFull)
        }
        XCTAssertEqual(contents.item(id: items[5].id)?.attachments, [])
    }

    func testFindingAnAttachment() throws {
        var item = Item(category: .document, title: "Dummy certs")
        XCTAssertThrowsError(try item.attachment(named: nil)) {
            XCTAssertEqual($0 as? AttachmentError, .notFound("Dummy certs"))
        }
        item.attachments = [try Attachment(name: "Cert.pem", data: dummy)]
        XCTAssertEqual(try item.attachment(named: nil).name, "Cert.pem")
        XCTAssertEqual(try item.attachment(named: "cert.pem").name, "Cert.pem")
        item.attachments.append(try Attachment(name: "key.pem", data: dummy))
        XCTAssertThrowsError(try item.attachment(named: nil)) {
            XCTAssertEqual($0 as? AttachmentError, .ambiguous(["Cert.pem", "key.pem"]))
        }
        XCTAssertThrowsError(try item.attachment(named: "other.pem")) {
            XCTAssertEqual($0 as? AttachmentError, .notFound("other.pem"))
        }
    }

    func testOldItemsWithoutAttachmentsStillDecode() throws {
        let item = Item(category: .login, title: "Dummy old", password: "dummy-pass")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        object.removeValue(forKey: "attachments")
        let decoded = try JSONDecoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.attachments, [])
        XCTAssertEqual(decoded.password, "dummy-pass")

        var withFile = item
        withFile.attachments = [try Attachment(name: ".env", data: dummy)]
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: JSONEncoder().encode(withFile)), withFile)
    }

    func testAgentAnswersFileRequests() throws {
        var item = Item(category: .document, title: "Dummy env")
        item.attachments = [try Attachment(name: ".env", data: dummy)]
        let contents = VaultContents(items: [item])
        let ok = AgentResponse.answering(AgentRequest(kind: .file, command: "pm file", itemID: "Dummy env"), in: contents)
        XCTAssertEqual(ok.status, .ok)
        XCTAssertEqual(ok.file, AgentFile(name: ".env", data: dummy))
        let decoded = try JSONDecoder().decode(AgentResponse.self, from: JSONEncoder().encode(ok))
        XCTAssertEqual(decoded.file?.data, dummy)

        let missing = AgentResponse.answering(AgentRequest(kind: .file, command: "pm file", itemID: "Dummy env", name: "nope"), in: contents)
        XCTAssertEqual(missing.status, .error)
        XCTAssertNil(missing.file)
        let noItem = AgentResponse.answering(AgentRequest(kind: .file, command: "pm file"), in: contents)
        XCTAssertEqual(noItem.status, .error)
    }
}
