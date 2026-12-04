import Foundation
import PasswordManagerCore
import XCTest

final class SiteIconsTests: XCTestCase {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data("dummy-icon".utf8)

    var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-icons-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTakesOnlyPublicWebHosts() {
        XCTAssertEqual(SiteIcons.host(of: "https://GitHub.com/login"), "github.com")
        XCTAssertEqual(SiteIcons.host(of: "dummy.example.com"), "dummy.example.com")
        XCTAssertEqual(SiteIcons.host(of: "http://dummy.example.org:8080/x"), "dummy.example.org")
        XCTAssertNil(SiteIcons.host(of: "http://localhost:3000"))
        XCTAssertNil(SiteIcons.host(of: "http://192.168.1.10"))
        XCTAssertNil(SiteIcons.host(of: "https://printer.local"))
        XCTAssertNil(SiteIcons.host(of: "ssh://dummy.example.com"))
        XCTAssertNil(SiteIcons.host(of: "https://intranet"))
        XCTAssertNil(SiteIcons.host(of: ""))

        let login = Item(category: .login, title: "Dummy", urls: ["", "https://dummy.example.com"])
        XCTAssertEqual(SiteIcons.host(for: login), "dummy.example.com")
        var deleted = login
        deleted.deletedAt = Date(timeIntervalSince1970: 0)
        XCTAssertNil(SiteIcons.host(for: deleted))
        XCTAssertEqual(SiteIcons.candidates(for: "dummy.example.com").map(\.absoluteString), [
            "https://dummy.example.com/apple-touch-icon.png",
            "https://dummy.example.com/favicon.ico",
        ])
    }

    func testRecognizesImagesOnly() {
        XCTAssertTrue(SiteIcons.isImage(Self.png))
        XCTAssertTrue(SiteIcons.isImage(Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x10, 0x10])))
        XCTAssertFalse(SiteIcons.isImage(Data("<html>dummy</html>".utf8)))
        XCTAssertFalse(SiteIcons.isImage(Data(repeating: 0x89, count: 4)))
        XCTAssertFalse(SiteIcons.isImage(Self.png + Data(count: SiteIcons.maxBytes)))
    }

    func testCacheIsEncryptedAndRefreshesWhenOld() throws {
        let key = Data(repeating: 7, count: 32)
        let cache = SiteIconCache(directory: directory, vaultKeyData: key)
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(cache.needsDownload("dummy.example.com", now: start))

        try cache.store(Self.png, for: "dummy.example.com", at: start)
        XCTAssertEqual(cache.image(for: "dummy.example.com"), Self.png)
        XCTAssertFalse(cache.needsDownload("dummy.example.com", now: start.addingTimeInterval(60)))
        XCTAssertTrue(cache.needsDownload("dummy.example.com", now: start.addingTimeInterval(SiteIcons.maxAge)))

        let file = cache.fileURL(for: "dummy.example.com")
        XCTAssertFalse(file.lastPathComponent.contains("dummy"))
        let raw = try Data(contentsOf: file)
        XCTAssertNil(raw.range(of: Data("dummy-icon".utf8)))
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)

        let other = SiteIconCache(directory: directory, vaultKeyData: Data(repeating: 8, count: 32))
        XCTAssertNil(other.image(for: "dummy.example.com"))
        XCTAssertTrue(other.needsDownload("dummy.example.com", now: start))

        try cache.store(nil, for: "missing.example.com", at: start)
        XCTAssertNil(cache.image(for: "missing.example.com"))
        XCTAssertFalse(cache.needsDownload("missing.example.com", now: start.addingTimeInterval(60)))
        XCTAssertTrue(cache.needsDownload("missing.example.com", now: start.addingTimeInterval(SiteIcons.retryAfter)))

        try cache.store(Data("<html>dummy</html>".utf8), for: "html.example.com", at: start)
        XCTAssertNil(cache.image(for: "html.example.com"))

        cache.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
