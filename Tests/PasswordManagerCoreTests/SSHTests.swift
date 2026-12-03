#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
@testable import PasswordManagerCore
import XCTest

final class SSHKeyTests: XCTestCase {
    func pem(_ data: Data) -> String {
        "-----BEGIN OPENSSH PRIVATE KEY-----\n" + data.base64EncodedString() + "\n-----END OPENSSH PRIVATE KEY-----\n"
    }

    func container(cipher: String = "none", publicType: String = "ssh-ed25519", outer: Data = Data(repeating: 1, count: 32), section: Data) -> Data {
        var data = SSHKey.magic
        data += SSHWire.string(cipher) + SSHWire.string(cipher == "none" ? "none" : "bcrypt") + SSHWire.string(Data())
        data += SSHWire.uint32(1)
        data += SSHWire.string(SSHWire.string(publicType) + SSHWire.string(outer))
        data += SSHWire.string(section)
        return data
    }

    func testGeneratedKeyRoundTrips() throws {
        let key = SSHKey(comment: "dummy@test")
        let text = key.openSSHPrivateKey
        XCTAssertTrue(text.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----\n"))
        XCTAssertTrue(text.split(separator: "\n").allSatisfy { $0.count <= 70 })
        let parsed = try SSHKey(parsing: text)
        XCTAssertEqual(parsed.publicKeyBlob, key.publicKeyBlob)
        XCTAssertEqual(parsed.comment, "dummy@test")
        XCTAssertEqual(try SSHKey(parsing: "  \n" + text.replacingOccurrences(of: "\n", with: "\r\n")).publicKeyBlob, key.publicKeyBlob)
    }

    func testPublicKeyFormats() {
        let key = SSHKey(comment: "dummy")
        XCTAssertTrue(key.authorizedKey.hasPrefix("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI"))
        XCTAssertTrue(key.authorizedKey.hasSuffix(" dummy"))
        XCTAssertEqual(SSHKey().authorizedKey.split(separator: " ").count, 2)
        XCTAssertTrue(key.fingerprint.hasPrefix("SHA256:"))
        XCTAssertEqual(key.fingerprint.count, 7 + 43)
        XCTAssertEqual(key.publicKeyBlob.count, 4 + 11 + 4 + 32)
    }

    func testSignatureVerifies() throws {
        let key = SSHKey()
        let data = Data("dummy session data".utf8)
        let signature = try key.signature(for: data)
        XCTAssertTrue(SSHKey.isValidSignature(signature, for: data, publicKeyBlob: key.publicKeyBlob))
        XCTAssertFalse(SSHKey.isValidSignature(signature, for: Data("other".utf8), publicKeyBlob: key.publicKeyBlob))
        XCTAssertFalse(SSHKey.isValidSignature(signature, for: data, publicKeyBlob: SSHKey().publicKeyBlob))
    }

    func testRejectsOtherFormats() {
        XCTAssertThrowsError(try SSHKey(parsing: "-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----")) {
            XCTAssertEqual($0 as? SSHKeyError, .notOpenSSH)
        }
        XCTAssertThrowsError(try SSHKey(parsing: "dummy-not-a-key")) {
            XCTAssertEqual($0 as? SSHKeyError, .notOpenSSH)
        }
        XCTAssertThrowsError(try SSHKey(parsing: pem(container(cipher: "aes256-ctr", section: Data(count: 16))))) {
            XCTAssertEqual($0 as? SSHKeyError, .encrypted)
        }
        XCTAssertThrowsError(try SSHKey(parsing: pem(container(publicType: "ssh-rsa", section: Data(count: 16))))) {
            XCTAssertEqual($0 as? SSHKeyError, .unsupportedType("ssh-rsa"))
        }
        XCTAssertThrowsError(try SSHKey(parsing: pem(Data("dummy".utf8)))) {
            XCTAssertEqual($0 as? SSHKeyError, .malformed)
        }
    }

    func testRejectsMismatchedCheckAndPublicKey() throws {
        let key = SSHKey()
        let raw = key.privateKey.rawRepresentation
        let publicKey = key.privateKey.publicKey.rawRepresentation
        func section(check: (UInt32, UInt32), publicKey shown: Data) -> Data {
            SSHWire.uint32(check.0) + SSHWire.uint32(check.1) + SSHWire.string("ssh-ed25519")
                + SSHWire.string(shown) + SSHWire.string(raw + shown) + SSHWire.string("dummy")
        }
        XCTAssertNoThrow(try SSHKey(parsing: pem(container(outer: publicKey, section: section(check: (7, 7), publicKey: publicKey)))))
        XCTAssertThrowsError(try SSHKey(parsing: pem(container(outer: publicKey, section: section(check: (7, 8), publicKey: publicKey))))) {
            XCTAssertEqual($0 as? SSHKeyError, .malformed)
        }
        XCTAssertThrowsError(try SSHKey(parsing: pem(container(outer: publicKey, section: section(check: (7, 7), publicKey: Data(repeating: 9, count: 32)))))) {
            XCTAssertEqual($0 as? SSHKeyError, .malformed)
        }
        XCTAssertThrowsError(try SSHKey(parsing: pem(container(section: section(check: (7, 7), publicKey: publicKey))))) {
            XCTAssertEqual($0 as? SSHKeyError, .malformed)
        }
    }

    func testItemExposesKeyOnlyForSSHCategory() {
        let key = SSHKey()
        let item = Item(category: .sshKey, title: "Dummy server", password: key.openSSHPrivateKey)
        XCTAssertEqual(item.sshKey?.publicKeyBlob, key.publicKeyBlob)
        XCTAssertEqual(item.sshKey?.comment, "Dummy server")
        XCTAssertEqual(item.value(forField: "public-key"), item.sshKey?.authorizedKey)
        XCTAssertNil(Item(category: .password, title: "x", password: key.openSSHPrivateKey).sshKey)
        XCTAssertNil(Item(category: .sshKey, title: "x", password: "dummy").sshKey)
    }

    func testWatchtowerIgnoresSSHKeys() {
        let key = SSHKey().openSSHPrivateKey
        let report = Watchtower.analyze([
            Item(category: .sshKey, title: "A", password: key),
            Item(category: .sshKey, title: "B", password: key),
        ])
        XCTAssertEqual(report.issueCount, 0)
    }
}

final class SSHAgentTests: XCTestCase {
    var path: String!
    var directory: URL!

    override func setUp() {
        path = "/tmp/pm-ssh-\(UUID().uuidString.prefix(8)).sock"
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-ssh-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        unlink(path)
        try? FileManager.default.removeItem(at: directory)
    }

    func testParsesRequests() {
        XCTAssertEqual(SSHAgentProtocol.parse(Data([11])), .requestIdentities)
        let sign = Data([13]) + SSHWire.string(Data([1, 2])) + SSHWire.string(Data([3])) + SSHWire.uint32(4)
        XCTAssertEqual(SSHAgentProtocol.parse(sign), .sign(keyBlob: Data([1, 2]), data: Data([3]), flags: 4))
        XCTAssertNil(SSHAgentProtocol.parse(Data([13, 0, 0])))
        XCTAssertNil(SSHAgentProtocol.parse(Data()))
        XCTAssertEqual(SSHAgentProtocol.parse(Data([17])), .unsupported(17))
    }

    func testEncodesAnswers() throws {
        let key = SSHKey(comment: "dummy")
        var reader = SSHWireReader(SSHAgentProtocol.identities([key]).dropFirst())
        XCTAssertEqual(SSHAgentProtocol.identities([key]).first, 12)
        XCTAssertEqual(try reader.uint32(), 1)
        XCTAssertEqual(try reader.string(), key.publicKeyBlob)
        XCTAssertEqual(try reader.text(), "dummy")
        XCTAssertTrue(reader.isAtEnd)
        XCTAssertEqual(SSHAgentProtocol.failureReply, Data([5]))
        XCTAssertEqual(SSHAgentProtocol.frame(Data([5])), Data([0, 0, 0, 1, 5]))
        XCTAssertEqual(SSHAgentProtocol.length(of: Data([0, 0, 1, 2])), 258)
    }

    func startServer(keys: [SSHKey]) throws -> SSHAgentServer {
        let server = SSHAgentServer(path: path) { request, peer, respond in
            XCTAssertEqual(peer.uid, getuid())
            switch request {
            case .requestIdentities:
                respond(SSHAgentProtocol.identities(keys))
            case let .sign(blob, data, _):
                guard let key = keys.first(where: { $0.publicKeyBlob == blob }), let signature = try? key.signature(for: data) else {
                    respond(SSHAgentProtocol.failureReply)
                    return
                }
                respond(SSHAgentProtocol.signed(signature))
            case .unsupported:
                respond(SSHAgentProtocol.failureReply)
            }
        }
        try server.start()
        return server
    }

    func exchange(_ fd: Int32, _ body: Data) throws -> Data {
        XCTAssertTrue(AgentSocket.writeAll(fd, SSHAgentProtocol.frame(body)))
        let header = try XCTUnwrap(AgentSocket.readExact(fd, 4))
        let length = try XCTUnwrap(SSHAgentProtocol.length(of: header))
        return try XCTUnwrap(AgentSocket.readExact(fd, length))
    }

    func testServesIdentitiesAndSignaturesOverSocket() throws {
        let key = SSHKey(comment: "dummy")
        let server = try startServer(keys: [key])
        defer { server.stop() }
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let fd = try AgentSocket.makeSocket()
        defer { close(fd) }
        var address = try AgentSocket.makeAddress(path)
        XCTAssertEqual(AgentSocket.withAddress(&address) { connect(fd, $0, $1) }, 0)

        XCTAssertEqual(try exchange(fd, Data([11])), SSHAgentProtocol.identities([key]))
        let data = Data("dummy challenge".utf8)
        let reply = try exchange(fd, Data([13]) + SSHWire.string(key.publicKeyBlob) + SSHWire.string(data) + SSHWire.uint32(0))
        XCTAssertEqual(reply.first, 14)
        var reader = SSHWireReader(reply.dropFirst())
        XCTAssertTrue(SSHKey.isValidSignature(try reader.string(), for: data, publicKeyBlob: key.publicKeyBlob))
        XCTAssertEqual(try exchange(fd, Data([27]) + SSHWire.string("session-bind@openssh.com")), Data([5]))
        let unknown = SSHKey().publicKeyBlob
        XCTAssertEqual(try exchange(fd, Data([13]) + SSHWire.string(unknown) + SSHWire.string(data) + SSHWire.uint32(0)), Data([5]))
    }

    func tool(_ name: String) throws -> String {
        for directory in ["/usr/bin", "/bin", "/usr/local/bin", "/opt/homebrew/bin"] {
            let candidate = directory + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        throw XCTSkip("\(name) がない")
    }

    @discardableResult
    func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:], stdin: Data? = nil) throws -> (status: Int32, out: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["SSH_AUTH_SOCK"] = nil
        env.merge(environment) { _, new in new }
        process.environment = env
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let input = Pipe()
        process.standardInput = input
        try process.run()
        if let stdin { input.fileHandleForWriting.write(stdin) }
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testReadsKeysMadeByOpenSSH() throws {
        let keygen = try tool("ssh-keygen")
        let file = directory.appendingPathComponent("dummy_ed25519").path
        let made = try run(keygen, ["-q", "-t", "ed25519", "-N", "", "-C", "dummy@test", "-f", file])
        XCTAssertEqual(made.status, 0, made.out)
        let key = try SSHKey(parsing: String(contentsOfFile: file, encoding: .utf8))
        let publicLine = try String(contentsOfFile: file + ".pub", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(key.authorizedKey, publicLine)
    }

    func testOpenSSHReadsOurKeys() throws {
        let keygen = try tool("ssh-keygen")
        let key = SSHKey(comment: "dummy@test")
        let file = directory.appendingPathComponent("ours").path
        FileManager.default.createFile(atPath: file, contents: Data(key.openSSHPrivateKey.utf8), attributes: [.posixPermissions: 0o600])
        let derived = try run(keygen, ["-y", "-f", file])
        XCTAssertEqual(derived.status, 0, derived.out)
        let derivedFields = derived.out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        XCTAssertEqual(Array(derivedFields.prefix(2)), Array(key.authorizedKey.split(separator: " ").prefix(2)))
    }

    func testOpenSSHSignsThroughOurAgent() throws {
        let keygen = try tool("ssh-keygen")
        let add = try tool("ssh-add")
        let key = SSHKey(comment: "dummy@test")
        let server = try startServer(keys: [key])
        defer { server.stop() }
        let env = ["SSH_AUTH_SOCK": path!]

        let listed = try run(add, ["-L"], environment: env)
        XCTAssertEqual(listed.status, 0, listed.out)
        XCTAssertEqual(listed.out.trimmingCharacters(in: .whitespacesAndNewlines), key.authorizedKey)

        let publicFile = directory.appendingPathComponent("dummy.pub").path
        try (key.authorizedKey + "\n").write(toFile: publicFile, atomically: true, encoding: .utf8)
        let message = directory.appendingPathComponent("message.txt").path
        try "dummy commit\n".write(toFile: message, atomically: true, encoding: .utf8)
        let signed = try run(keygen, ["-Y", "sign", "-n", "git", "-f", publicFile, message], environment: env)
        XCTAssertEqual(signed.status, 0, signed.out)
        let checked = try run(
            keygen, ["-Y", "check-novalidate", "-n", "git", "-s", message + ".sig"],
            stdin: Data("dummy commit\n".utf8)
        )
        XCTAssertEqual(checked.status, 0, checked.out)
    }
}
