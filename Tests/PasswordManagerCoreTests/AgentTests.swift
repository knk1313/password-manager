#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import PasswordManagerCore
import XCTest

final class AgentTests: XCTestCase {
    var path: String!

    override func setUp() {
        path = "/tmp/pm-test-\(UUID().uuidString.prefix(8)).sock"
    }

    override func tearDown() {
        unlink(path)
    }

    func testRoundTripReportsPeerAndPermissions() throws {
        let seen = Locked<AgentPeer?>(nil)
        let server = AgentServer(path: path) { request, peer, respond in
            seen.value = peer
            respond(AgentResponse(status: .ok, values: request.references.map { "dummy-value-for-\($0)" }))
        }
        try server.start()
        defer { server.stop() }

        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let response = try AgentClient(path: path).send(AgentRequest(references: ["pm://a/b", "pm://c/d"], command: "pm run"))
        XCTAssertEqual(response, AgentResponse(status: .ok, values: ["dummy-value-for-pm://a/b", "dummy-value-for-pm://c/d"]))
        XCTAssertEqual(seen.value?.uid, getuid())
        XCTAssertEqual(seen.value?.pid, getpid())
    }

    func testClientReturnsNilWithoutServer() throws {
        XCTAssertNil(try AgentClient(path: path).send(AgentRequest(references: [], command: "pm get")))
        FileManager.default.createFile(atPath: path, contents: Data())
        XCTAssertNil(try AgentClient(path: path).send(AgentRequest(references: [], command: "pm get")))
    }

    func testStopRemovesSocket() throws {
        let server = AgentServer(path: path) { _, _, respond in respond(AgentResponse(status: .locked)) }
        try server.start()
        XCTAssertTrue(server.isRunning)
        server.stop()
        XCTAssertFalse(server.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertNil(try AgentClient(path: path).send(AgentRequest(references: [], command: "pm get")))
    }

    func testMalformedRequestGetsError() throws {
        let server = AgentServer(path: path) { _, _, respond in respond(AgentResponse(status: .ok, values: [])) }
        try server.start()
        defer { server.stop() }
        let fd = socket(AF_UNIX, SOCK_STREAM_VALUE, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (i, byte) in path.utf8.enumerated() { buffer[i] = byte }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(connected, 0)
        let garbage = "not json\n"
        _ = garbage.withCString { write(fd, $0, strlen($0)) }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &buffer, buffer.count)
        XCTAssertGreaterThan(n, 0)
        let response = try JSONDecoder().decode(AgentResponse.self, from: Data(buffer[0..<(n - 1)]))
        XCTAssertEqual(response.status, .error)
    }

    func testRejectsTooLongSocketPath() {
        let long = "/tmp/" + String(repeating: "x", count: 200)
        XCTAssertThrowsError(try AgentServer(path: long) { _, _, _ in }.start())
    }
}

#if canImport(Darwin)
let SOCK_STREAM_VALUE = SOCK_STREAM
#else
let SOCK_STREAM_VALUE = Int32(SOCK_STREAM.rawValue)
#endif

final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class AgentResolvingTests: XCTestCase {
    func testResolvesEachReference() throws {
        let contents = VaultContents(items: [
            Item(category: .apiCredential, title: "Tokens", customFields: [CustomField(label: "GITHUB_TOKEN", value: "dummy-token")])
        ])
        let request = AgentRequest(references: ["pm://Tokens/GITHUB_TOKEN", "pm://Tokens/none"], command: "pm run")
        XCTAssertEqual(AgentResponse.resolving(request, in: contents), AgentResponse(status: .ok, values: ["dummy-token", nil]))
        let bad = AgentResponse.resolving(AgentRequest(references: ["nope"], command: "pm read"), in: contents)
        XCTAssertEqual(bad.status, .error)
    }
}
