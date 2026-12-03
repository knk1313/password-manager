import Foundation
import PasswordManagerCore
import XCTest
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class EnvMountTests: XCTestCase {
    var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-env-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func contents(mountedAt path: String? = nil) -> VaultContents {
        let item = Item(category: .apiCredential, title: "myapp", customFields: [
            CustomField(label: "API_KEY", value: "dummy-api-key"),
            CustomField(label: "NOTE", value: "dummy value's \"quoted\""),
        ])
        let template = "API_KEY=pm://myapp/API_KEY\nNOTE=pm://myapp/NOTE\nPORT=3000\nMISSING=pm://myapp/NOPE\n"
        return VaultContents(items: [item], envMounts: path.map { [EnvMount(path: $0, template: template)] } ?? [])
    }

    func read(_ path: String, timeout: TimeInterval = 5) -> String? {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        DispatchQueue.global().async {
            box.text = FileHandle(forReadingAtPath: path).map { String(decoding: $0.readDataToEndOfFile(), as: UTF8.self) }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            let writer = open(path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
            _ = done.wait(timeout: .now() + 1)
            return nil
        }
        return box.text
    }

    final class Box: @unchecked Sendable {
        var text: String?
    }

    func testRenderResolvesReferencesAndQuotes() {
        let rendered = EnvMountFile.render(contents(mountedAt: "/dummy/.env").envMounts[0].template, contents: contents())
        XCTAssertEqual(rendered, """
        API_KEY=dummy-api-key
        NOTE="dummy value's \\"quoted\\""
        PORT=3000
        # MISSING: pm://myapp/NOPE を読めない

        """)
        XCTAssertEqual(EnvMountFile.quote("dummy value"), "'dummy value'")
        XCTAssertEqual(EnvMountFile.quote("dummy\nline"), "\"dummy\\nline\"")
        XCTAssertEqual(try EnvFile.parse("A=\(EnvMountFile.quote("dummy value's \"x\""))").first?.value, "dummy value's \"x\"")
        XCTAssertEqual(contents(mountedAt: "/dummy/.env").envMounts[0].references.count, 3)
    }

    func testOlderVaultsHaveNoMounts() throws {
        let data = Data(#"{"items":[],"revision":3}"#.utf8)
        let decoded = try JSONDecoder().decode(VaultContents.self, from: data)
        XCTAssertEqual(decoded.envMounts, [])
        let roundTrip = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents(mountedAt: "/dummy/.env")))
        XCTAssertEqual(roundTrip.envMounts.first?.path, "/dummy/.env")
    }

    func testPathsAndKinds() throws {
        XCTAssertEqual(EnvMountFile.standardPath("app/../.env", relativeTo: "/dummy/project"), "/dummy/project/.env")
        let file = directory.appendingPathComponent(".env").path
        XCTAssertEqual(EnvMountFile.kind(of: file), .missing)
        FileManager.default.createFile(atPath: file, contents: Data("A=1\n".utf8))
        XCTAssertEqual(EnvMountFile.kind(of: file), .regular)
        try FileManager.default.removeItem(atPath: file)
        try EnvMountFile.makePipe(at: file)
        XCTAssertEqual(EnvMountFile.kind(of: file), .pipe)
        XCTAssertThrowsError(try EnvMountFile.makePipe(at: file))
        XCTAssertEqual(EnvMountList.decode(try EnvMountList.encode([EnvMount(path: file, template: "")])), [file])
        XCTAssertEqual(EnvMountList.decode(Data(#"["relative/.env", "/dummy/.env"]"#.utf8)), ["/dummy/.env"])
    }

    func testPipeServerWritesOnEveryRead() throws {
        let path = directory.appendingPathComponent(".env").path
        try EnvMountFile.makePipe(at: path)
        let server = EnvPipeServer(path: path) { "DUMMY=dummy-value\n" }
        server.start()
        XCTAssertEqual(read(path), "DUMMY=dummy-value\n")
        XCTAssertEqual(read(path), "DUMMY=dummy-value\n")
        XCTAssertEqual(server.reads, 2)
        server.stop()
        XCTAssertEqual(EnvMountFile.kind(of: path), .pipe)
    }

    func testScannerSkipsPipes() throws {
        let path = directory.appendingPathComponent(".env").path
        try EnvMountFile.makePipe(at: path)
        XCTAssertEqual(SecretScanner.scan(directory: URL(fileURLWithPath: path)).filesScanned, 0)
        XCTAssertEqual(SecretScanner.scan(directory: directory).filesScanned, 0)
    }

    func testServiceServesOnlyWhileUnlockedAndAllowed() throws {
        let path = directory.appendingPathComponent(".env").path
        try EnvMountFile.makePipe(at: path)
        let asked = Box()
        let service = EnvMountService(authorize: { mount in
            asked.text = mount.path
            return true
        })
        defer { service.stopAll() }

        service.serveWhileLocked([path])
        XCTAssertEqual(read(path), EnvMountFile.lockedText)
        XCTAssertNil(asked.text)

        service.update(contents(mountedAt: path))
        let rendered = try XCTUnwrap(read(path))
        XCTAssertTrue(rendered.hasPrefix("API_KEY=dummy-api-key\n"), rendered)
        XCTAssertEqual(asked.text, path)
        XCTAssertEqual(service.serving[path], 2)

        service.update(nil)
        XCTAssertEqual(read(path), EnvMountFile.lockedText)

        service.update(contents())
        XCTAssertTrue(service.serving.isEmpty)
    }

    func testDeniedMountStaysDeniedUntilLock() throws {
        let path = directory.appendingPathComponent(".env").path
        try EnvMountFile.makePipe(at: path)
        let service = EnvMountService(authorize: { _ in false })
        defer { service.stopAll() }
        service.update(contents(mountedAt: path))
        XCTAssertEqual(read(path), EnvMountFile.deniedText)
        XCTAssertEqual(read(path), EnvMountFile.deniedText)
    }
}
