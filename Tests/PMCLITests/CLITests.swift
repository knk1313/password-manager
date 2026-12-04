import XCTest
import PasswordManagerCore
@testable import PMCLI

final class RecordingRunner: ProcessRunner {
    var command: [String] = []
    var environment: [String: String] = [:]
    var masked: [String]? = nil
    var directory: String? = nil
    var timeout: TimeInterval? = nil
    var captureOutput = ""
    var captureExitCode: Int32 = 0
    var captureOutputs: [String: String] = [:]
    var captured: [[String]] = []

    func exec(_ command: [String], environment: [String: String]) throws -> Int32 {
        self.command = command
        self.environment = environment
        return 0
    }

    func runMasked(_ command: [String], environment: [String: String], secrets: [String]) throws -> Int32 {
        self.command = command
        self.environment = environment
        self.masked = secrets
        return 0
    }

    func capture(_ command: [String], environment: [String: String], directory: String?, timeout: TimeInterval) throws -> CapturedOutput {
        self.command = command
        self.environment = environment
        self.directory = directory
        self.timeout = timeout
        captured.append(command)
        return CapturedOutput(exitCode: captureExitCode, output: Data((captureOutputs[command.joined(separator: " ")] ?? captureOutput).utf8))
    }
}

final class RecordingClipboard: ClipboardWriter {
    var value: String?
    func copy(_ value: String, clearAfter seconds: Int) throws { self.value = value }
}

final class FakeAgent: AgentConnecting {
    var response: AgentResponse?
    var failure: Error?
    var requests: [AgentRequest] = []

    init(_ response: AgentResponse?) { self.response = response }

    func send(_ request: AgentRequest) throws -> AgentResponse? {
        requests.append(request)
        if let failure { throw failure }
        return response
    }
}

final class FakePort: NativeMessagePort {
    var incoming: [Data]
    var outgoing: [Data] = []
    init(_ incoming: [Data]) { self.incoming = incoming }
    func readMessage() -> Data? { incoming.isEmpty ? nil : incoming.removeFirst() }
    func writeMessage(_ data: Data) { outgoing.append(data) }
}

final class Harness {
    let directory: URL
    var store: VaultStore
    let keys = InMemorySecretKeyStore()
    let runner = RecordingRunner()
    let clipboard = RecordingClipboard()
    var answers: [String] = []
    var stdin = ""
    var stdinLines: [String] = []
    var stdinIsTTY = true
    var stdoutIsTTY = false
    var out = ""
    var err = ""
    var files: [String: String] = [:]
    var dataFiles: [String: Data] = [:]
    var outData = Data()
    var processEnvironment: [String: String] = ["PATH": "/usr/bin"]
    var agent: AgentConnecting? = nil
    var nativePort: NativeMessagePort? = nil
    var executables: [String] = []

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-cli-\(UUID().uuidString)")
        store = VaultStore(
            url: directory.appendingPathComponent("vault.pmvault"),
            revisions: InMemoryRevisionStore(),
            locationFile: directory.appendingPathComponent(VaultLocation.fileName)
        )
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    @discardableResult
    func run(_ args: String..., answers: [String] = [], stdin: String? = nil) -> Int32 {
        run(arguments: args, answers: answers, stdin: stdin)
    }

    @discardableResult
    func run(arguments args: [String], answers: [String] = [], stdin: String? = nil) -> Int32 {
        self.answers = answers
        if let stdin {
            self.stdin = stdin
            stdinLines = stdin.components(separatedBy: "\n")
            stdinIsTTY = false
        } else {
            stdinIsTTY = true
            stdinLines = []
        }
        out = ""
        err = ""
        outData = Data()
        var environment = CLIEnvironment(
            readStdin: { Data(self.stdin.utf8) },
            writeOut: { self.out += $0 },
            writeErr: { self.err += $0 },
            stdinIsTTY: stdinIsTTY,
            stdoutIsTTY: stdoutIsTTY,
            prompt: { _ in
                guard !self.answers.isEmpty else { throw UsageError(message: "テストで入力が足りない") }
                return self.answers.removeFirst()
            },
            store: store,
            secretKeys: keys,
            processEnvironment: processEnvironment,
            runner: runner,
            clipboard: clipboard,
            now: { Date(timeIntervalSince1970: 59) },
            iterations: 1000,
            minimumIterations: 1,
            readFile: { path in
                guard let text = self.files[path] else { throw CocoaError(.fileNoSuchFile) }
                return text
            },
            readData: { path in
                if let data = self.dataFiles[path] { return data }
                guard let text = self.files[path] else { throw CocoaError(.fileNoSuchFile) }
                return Data(text.utf8)
            },
            writeOutData: { self.outData += $0 },
            agent: agent,
            nativePort: nativePort,
            readLine: { self.stdinLines.isEmpty ? nil : self.stdinLines.removeFirst() },
            version: "test"
        )
        environment.writeTextFile = { path, text in self.files[path] = text }
        environment.makeExecutable = { self.executables.append($0) }
        return CLI(environment: environment).run(args)
    }
}

let pw = "dummy-orange-kettle-42"

final class CLITests: XCTestCase {
    func initialized() throws -> Harness {
        let h = try Harness()
        XCTAssertEqual(h.run("init", answers: [pw, pw]), 0, h.err)
        return h
    }

    func testAgentRulesAreWrittenOnceIntoTheProjectInstructions() throws {
        let h = try Harness()
        XCTAssertEqual(h.run("agent-rules"), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix(AgentRules.heading + "\n"))
        XCTAssertTrue(h.out.contains("pm run --env-file .env"))
        XCTAssertTrue(h.files.isEmpty)
        XCTAssertEqual(h.run("agent-rules", "AGENTS.md"), 2)

        XCTAssertEqual(h.run("agent-rules", "--write"), 0, h.err)
        XCTAssertEqual(h.files["AGENTS.md"], AgentRules.section)
        XCTAssertTrue(h.err.contains("作って"))
        XCTAssertEqual(h.run("agent-rules", "--write"), 0, h.err)
        XCTAssertTrue(h.err.contains("もう最新"))

        h.files = ["CLAUDE.md": "# dummy project\n\n## Build\n\n- make\n"]
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("agent-rules", "--write"), 0, h.err)
        XCTAssertNil(h.files["AGENTS.md"])
        let added = try XCTUnwrap(h.files["CLAUDE.md"])
        XCTAssertEqual(added, "# dummy project\n\n## Build\n\n- make\n\n" + AgentRules.section)

        h.files["CLAUDE.md"] = "# dummy project\n\n\(AgentRules.heading)\n\n- dummy old rule\n\n## Test\n\n- make test\n"
        XCTAssertEqual(h.run("agent-rules", "--write", "CLAUDE.md"), 0, h.err)
        XCTAssertTrue(h.err.contains("最新にした"))
        XCTAssertEqual(h.files["CLAUDE.md"], "# dummy project\n\n" + AgentRules.section + "\n## Test\n\n- make test\n")
        XCTAssertEqual(AgentRules.merged(into: h.files["CLAUDE.md"]).change, .unchanged)
    }

    func testBackupListAndRestore() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("backups"), 0)
        XCTAssertTrue(h.err.contains("まだない"))
        XCTAssertEqual(h.run("add", "Keep", "--category", "password", answers: [pw], stdin: "dummy-keep\n"), 0, h.err)
        XCTAssertEqual(h.run("backup"), 0, h.err)
        let name = try XCTUnwrap(h.store.snapshots().first?.name)
        XCTAssertEqual(h.run("rm", "Keep", "--permanent", answers: [pw]), 0, h.err)

        XCTAssertEqual(h.run("backups"), 0)
        XCTAssertTrue(h.out.contains(name))
        XCTAssertEqual(h.run("restore", "vault-nope.pmvault"), 2)
        XCTAssertEqual(h.run("restore", name, answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "Keep", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-keep")
    }

    func testSSHKeys() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy server", "--category", "ssh", "--generate", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("ssh-ed25519 AAAA"))
        XCTAssertTrue(h.out.hasSuffix(" Dummy server\n"))
        let generated = h.out.trimmingCharacters(in: .newlines)
        XCTAssertEqual(h.run("get", "Dummy server", "--field", "public-key", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, generated)

        let imported = SSHKey(comment: "dummy@test")
        XCTAssertEqual(h.run("add", "Imported", "--category", "ssh", answers: [pw], stdin: imported.openSSHPrivateKey), 0, h.err)
        XCTAssertEqual(h.out, imported.authorizedKey + "\n")
        XCTAssertEqual(h.run("add", "Bad", "--category", "ssh", answers: [pw], stdin: "dummy-not-a-key\n"), 1)
        XCTAssertTrue(h.err.contains("OpenSSH"))
        XCTAssertEqual(h.run("add", "Typed", "--category", "ssh", answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("標準入力"))
    }

    func testDocumentsAndAttachments() throws {
        let h = try initialized()
        let env = Data("DUMMY_TOKEN=dummy-value\n".utf8)
        let cert = Data("-----BEGIN DUMMY-----\n".utf8)
        h.dataFiles = ["/dummy/project/.env": env, "/dummy/cert.pem": cert, "/dummy/big.bin": Data(count: Attachment.maxBytes + 1)]

        XCTAssertEqual(h.run("add", "Dummy env", "--category", "document", "--file", "/dummy/project/.env", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("file", "Dummy env", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.outData, env)

        XCTAssertEqual(h.run("attach", "Dummy env", "/dummy/cert.pem", "--name", "server.pem", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("server.pem"))
        XCTAssertEqual(h.run("file", "Dummy env", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains(".env, server.pem"))
        XCTAssertEqual(h.run("attach", "Dummy env", "/dummy/cert.pem", "--name", "server.pem", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("同じ名前"))
        XCTAssertEqual(h.run("attach", "Dummy env", "/dummy/big.bin", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("大きすぎる"))
        XCTAssertEqual(h.run("attach", "Dummy env", "/dummy/missing", answers: [pw]), 1)

        let out = h.directory.appendingPathComponent("server.pem").path
        XCTAssertEqual(h.run("file", "Dummy env", "server.pem", "--out", out, answers: [pw]), 0, h.err)
        XCTAssertEqual(FileManager.default.contents(atPath: out), cert)
        let permissions = try FileManager.default.attributesOfItem(atPath: out)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertEqual(h.run("file", "Dummy env", "server.pem", "--out", out, answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("--force"))
        XCTAssertEqual(h.run("file", "Dummy env", "server.pem", "--out", out, "--force", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("file", "Dummy env", "--force", answers: [pw]), 2)

        XCTAssertEqual(h.run("detach", "Dummy env", ".ENV", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("file", "Dummy env", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.outData, cert)
    }

    func testExpiryDates() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy token", "--category", "api", "--expires", "1970-01-10", answers: [pw], stdin: "dummy-token\n"), 0, h.err)
        XCTAssertEqual(h.run("add", "Dummy far", "--category", "api", "--expires", "1971-01-10", answers: [pw], stdin: "dummy-far\n"), 0, h.err)
        XCTAssertEqual(h.run("add", "Bad date", "--category", "api", "--expires", "1970-13-01", answers: [pw], stdin: "dummy\n"), 2)
        XCTAssertTrue(h.err.contains("YYYY-MM-DD"))

        XCTAssertEqual(h.run("expiring", answers: [pw]), 0, h.err)
        let lines = h.out.split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("1970-01-10\tあと"))
        XCTAssertTrue(lines[0].contains("\tDummy token\t"))

        XCTAssertEqual(h.run("expire", "dummy token", "1969-12-01", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("Dummy token の期限を 1969-12-01（期限切れ）"))
        XCTAssertEqual(h.run("expiring", "--days", "400", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.split(separator: "\n").map { $0.split(separator: "\t")[2] }, ["Dummy token", "Dummy far"])
        XCTAssertTrue(h.out.hasPrefix("1969-12-01\t期限切れ\t"))

        XCTAssertEqual(h.run("expire", "Dummy token", "none", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("expire", "Dummy far", "none", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("expiring", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("ない"))
        XCTAssertEqual(h.run("expire", "Dummy token", "soon"), 2)
        XCTAssertEqual(h.run("expiring", "--days", "-1"), 2)
    }

    func testInjectFillsTemplates() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("set", "myapp", "GITHUB_TOKEN", "--create", answers: [pw], stdin: "dummy-gh-token\n"), 0, h.err)
        h.files["config.yml.tpl"] = "github:\n  token: {{ pm://myapp/GITHUB_TOKEN }}\n  name: {{ .Values.name }}\n"

        XCTAssertEqual(h.run("inject", "--in", "config.yml.tpl", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "github:\n  token: dummy-gh-token\n  name: {{ .Values.name }}\n")

        XCTAssertEqual(h.run("inject", answers: [pw], stdin: "{{ pm://myapp/GITHUB_TOKEN }}"), 0, h.err)
        XCTAssertEqual(h.out, "dummy-gh-token")

        let out = h.directory.appendingPathComponent("config.yml").path
        XCTAssertEqual(h.run("inject", "--in", "config.yml.tpl", "--out", out, answers: [pw]), 0, h.err)
        XCTAssertTrue(String(decoding: FileManager.default.contents(atPath: out) ?? Data(), as: UTF8.self).contains("dummy-gh-token"))
        let permissions = try FileManager.default.attributesOfItem(atPath: out)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertEqual(h.run("inject", "--in", "config.yml.tpl", "--out", out), 2)
        XCTAssertTrue(h.err.contains("--force"))
        XCTAssertEqual(h.run("inject", "--in", "config.yml.tpl", "--out", out, "--force", answers: [pw]), 0, h.err)

        h.files["broken.tpl"] = "ok\n{{ pm://myapp/NOPE }} {{ pm://other/X }}"
        XCTAssertEqual(h.run("inject", "--in", "broken.tpl", answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("pm://myapp/NOPE, pm://other/X"))
        XCTAssertEqual(h.out, "")
        h.files["unclosed.tpl"] = "{{ pm://myapp/GITHUB_TOKEN"
        XCTAssertEqual(h.run("inject", "--in", "unclosed.tpl"), 2)
        XCTAssertTrue(h.err.contains("unclosed.tpl: 1行目"))
        XCTAssertEqual(h.run("inject"), 2)

        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-from-app"]))
        h.agent = agent
        XCTAssertEqual(h.run("inject", stdin: "x={{ pm://myapp/GITHUB_TOKEN }}"), 0, h.err)
        XCTAssertEqual(h.out, "x=dummy-from-app")
        XCTAssertEqual(agent.requests, [AgentRequest(references: ["pm://myapp/GITHUB_TOKEN"], command: "pm inject")])
    }

    func testExportAlwaysAsksAndRoundTripsThroughJSON() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy site", "--url", "https://example.com", "--username", "dummy-user", answers: [pw], stdin: "dummy-pass-1"), 0, h.err)
        XCTAssertEqual(h.run("set", "myapp", "GITHUB_TOKEN", "--create", answers: [pw], stdin: "dummy-gh-token\n"), 0, h.err)
        h.dataFiles["/dummy/cert.pem"] = Data("dummy-cert".utf8)
        XCTAssertEqual(h.run("attach", "myapp", "/dummy/cert.pem", answers: [pw]), 0, h.err)

        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-from-app"]))
        h.agent = agent
        XCTAssertNotEqual(h.run("export", "--format", "csv"), 0)
        XCTAssertTrue(agent.requests.isEmpty)
        XCTAssertEqual(h.outData, Data())

        XCTAssertEqual(h.run("export", "--format", "csv", answers: [pw]), 0, h.err)
        let csv = String(decoding: h.outData, as: UTF8.self)
        XCTAssertTrue(csv.hasPrefix("\"title\",\"url\",\"username\",\"password\""))
        XCTAssertTrue(csv.contains("\"Dummy site\",\"https://example.com\",\"dummy-user\",\"dummy-pass-1\""))
        XCTAssertTrue(csv.contains("GITHUB_TOKEN: dummy-gh-token"))
        XCTAssertTrue(h.err.contains("2件を書き出した"))
        XCTAssertTrue(h.err.contains("添付ファイル 1個"))
        XCTAssertTrue(agent.requests.isEmpty)

        h.stdoutIsTTY = true
        XCTAssertEqual(h.run("export", "--format", "json"), 2)
        XCTAssertTrue(h.err.contains("--out"))
        h.stdoutIsTTY = false
        XCTAssertEqual(h.run("export", "--format", "xml"), 2)

        let out = h.directory.appendingPathComponent("vault.json").path
        XCTAssertEqual(h.run("export", "--format", "json", "--out", out, answers: [pw]), 0, h.err)
        let permissions = try FileManager.default.attributesOfItem(atPath: out)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertEqual(h.run("export", "--format", "json", "--out", out), 2)
        XCTAssertTrue(h.err.contains("--force"))

        let fresh = try initialized()
        fresh.dataFiles["vault.json"] = try Data(contentsOf: URL(fileURLWithPath: out))
        XCTAssertEqual(fresh.run("import-json", "vault.json", "--dry-run"), 0, fresh.err)
        XCTAssertTrue(fresh.out.contains("login\tDummy site\tdummy-user"))
        XCTAssertEqual(fresh.run("import-json", "vault.json", answers: [pw]), 0, fresh.err)
        XCTAssertTrue(fresh.err.contains("2件を取り込んだ"))
        XCTAssertEqual(fresh.run("file", "myapp", "cert.pem", answers: [pw]), 0, fresh.err)
        XCTAssertEqual(fresh.outData, Data("dummy-cert".utf8))
        XCTAssertEqual(fresh.run("import-json", "vault.json", answers: [pw]), 0, fresh.err)
        XCTAssertTrue(fresh.err.contains("もうある項目 2件"))

        fresh.files["other.json"] = "{\"items\":[]}"
        XCTAssertEqual(fresh.run("import-json", "other.json"), 2)
        XCTAssertTrue(fresh.err.contains("書き出した JSON ではない"))
    }

    func testFileComesFromTheAppWhenUnlocked() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, file: AgentFile(name: ".env", data: Data("dummy-from-app".utf8))))
        h.agent = agent
        XCTAssertEqual(h.run("file", "Dummy env", ".env"), 0, h.err)
        XCTAssertEqual(h.outData, Data("dummy-from-app".utf8))
        XCTAssertEqual(agent.requests, [AgentRequest(kind: .file, command: "pm file", itemID: "Dummy env", name: ".env")])

        agent.response = AgentResponse(status: .error, message: "ファイルが見つからない: nope")
        XCTAssertEqual(h.run("file", "Dummy env", "nope"), 2)
        XCTAssertTrue(h.err.contains("nope"))
        agent.response = AgentResponse(status: .denied, message: "許可されなかった")
        XCTAssertEqual(h.run("file", "Dummy env"), 1)
    }

    func testOlderVaultNeedsAcceptOlder() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "A", "--category", "password", answers: [pw], stdin: "dummy-a\n"), 0, h.err)
        let older = try Data(contentsOf: h.store.url)
        XCTAssertEqual(h.run("add", "B", "--category", "password", answers: [pw], stdin: "dummy-b\n"), 0, h.err)
        try older.write(to: h.store.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: h.store.url.path)

        XCTAssertEqual(h.run("get", "A", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("accept-older"))
        XCTAssertEqual(h.run("accept-older", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "A", answers: [pw]), 0, h.err)
    }

    func testInitPrintsSecretKeyAndStoresIt() throws {
        let h = try Harness()
        XCTAssertEqual(h.run("init", answers: [pw, pw]), 0)
        XCTAssertTrue(h.err.contains("Secret Key: P1-"))
        XCTAssertTrue(h.store.exists)
        let id = try h.store.read().vaultID
        XCTAssertNotNil(try h.keys.load(vaultID: id))
        XCTAssertEqual(h.run("init", answers: [pw, pw]), 1)
    }

    func testInitRejectsMismatchAndWeakPassword() throws {
        let h = try Harness()
        XCTAssertEqual(h.run("init", answers: [pw, pw + "x"]), 2)
        XCTAssertEqual(h.run("init", answers: ["short"]), 1)
        XCTAssertFalse(h.store.exists)
    }

    func testAddGetAndList() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "GitHub", "--username", "dummy-user", "--url", "https://github.com", "--tag", "dev", answers: [pw], stdin: "dummy-gh-pass\n"), 0, h.err)
        XCTAssertEqual(h.run("get", "github", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-gh-pass")
        XCTAssertEqual(h.run("get", "GitHub", "--field", "username", answers: [pw]), 0)
        XCTAssertEqual(h.out, "dummy-user")
        XCTAssertEqual(h.run("ls", answers: [pw]), 0)
        XCTAssertTrue(h.out.hasPrefix("GitHub\tlogin\tdummy-user\t"))
        XCTAssertFalse(h.out.contains("dummy-gh-pass"))
        XCTAssertEqual(h.run("add", "github", answers: [pw], stdin: "x"), 2)
    }

    func testWrongPasswordFails() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("ls", answers: ["dummy-wrong-pass"]), 1)
        XCTAssertTrue(h.err.contains("違う"))
    }

    func testSecretKeyIsAskedWhenMissing() throws {
        let h = try initialized()
        let id = try h.store.read().vaultID
        let key = try XCTUnwrap(h.keys.load(vaultID: id))
        try h.keys.delete(vaultID: id)
        XCTAssertEqual(h.run("ls", answers: [key.formatted.lowercased(), pw]), 0, h.err)
        XCTAssertEqual(try h.keys.load(vaultID: id), key)
    }

    func testGenerateAndCopy() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Wi-Fi", "--category", "password", "--generate", "--length", "30", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "Wi-Fi", "--copy", answers: [pw]), 0)
        XCTAssertEqual(h.out, "")
        XCTAssertEqual(h.clipboard.value?.count, 30)
        XCTAssertEqual(h.run("gen", "--length", "16", "--no-symbols"), 0)
        XCTAssertEqual(h.out.count, 17)
        XCTAssertEqual(h.run("gen", "--pin"), 0)
        XCTAssertEqual(h.out.count, 7)
    }

    func testGenerateFollowsSiteRules() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("gen", "--rules", "required: digit; maxlength: 6"), 0, h.err)
        let pin: String = h.out.trimmingCharacters(in: .newlines)
        XCTAssertEqual(pin.count, 6)
        XCTAssertTrue(pin.allSatisfy { $0.isNumber })
        XCTAssertEqual(h.run("gen", "--rules", "required: emoji"), 2)
        XCTAssertTrue(h.err.contains("決まりが読めない"), h.err)
        XCTAssertEqual(h.run("gen", "--rules", "minlength: 20; maxlength: 10"), 2)
        XCTAssertEqual(h.run("gen", "--rules", "required: lower", "--pin"), 2)
    }

    func testImportEnvThroughTheAppRewritesTheFileInPlace() throws {
        let h = try initialized()
        let original = "# dummy values only\nexport TOKEN=\"dummy-token-value\"\nPORT=3000\nREF=pm://Other/x\n"
        h.files["/proj/.env"] = original
        var existing = VaultContents()
        existing.add(Item(category: .apiCredential, title: "proj", customFields: [CustomField(label: "TOKEN", value: "")]))
        let agent = FakeAgent(AgentResponse(status: .ok, contents: existing.withoutSecrets()))
        h.agent = agent
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", "--write"), 2)
        XCTAssertTrue(h.err.contains("TOKEN"), h.err)
        XCTAssertEqual(h.files["/proj/.env"], original)
        XCTAssertEqual(agent.requests.map(\.kind), [.metadata])

        agent.response = AgentResponse(status: .ok, contents: VaultContents())
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", "--write"), 0, h.err)
        XCTAssertEqual(h.files["/proj/.env"], "# dummy values only\nexport TOKEN=pm://proj/TOKEN\nPORT=pm://proj/PORT\nREF=pm://Other/x\n")
        XCTAssertEqual(h.out, "")
        XCTAssertFalse(h.err.contains("dummy-token-value"))
        let stores = agent.requests.filter { $0.kind == .store }
        XCTAssertEqual(stores.map(\.value), ["dummy-token-value", "3000"])
        XCTAssertEqual(stores.map(\.references), [["pm://proj/TOKEN"], ["pm://proj/PORT"]])

        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", "--write"), 0, h.err)
        XCTAssertTrue(h.err.contains("取り込む平文の値はない"), h.err)

        agent.response = nil
        h.files["/proj/.env"] = "TOKEN=dummy-locked\n"
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", "--write", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.files["/proj/.env"], "TOKEN=pm://proj/TOKEN\n")
        h.processEnvironment["CLAUDECODE"] = nil
        XCTAssertEqual(h.run("get", "proj", "--field", "TOKEN", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.trimmingCharacters(in: .newlines), "dummy-locked")
    }

    func testScanStagedStopsCommitsThatAddPlainSecrets() throws {
        let h = try Harness()
        let syntheticKey = "sk-" + "ant-" + String(repeating: "Ab3", count: 8)
        h.runner.captureOutputs = [
            "git diff --cached --name-only -z --diff-filter=ACMR": ".env\0src/config.ts\0README.md\0",
            "git show :.env": "API_TOKEN=dummy-plain-token-value\nREF=pm://A/b\n",
            "git show :src/config.ts": "const fixture = \"ghp_dummy000000000000000000000000000000\"\nconst key = \"\(syntheticKey)\"\n",
            "git show :README.md": "pm run --env-file .env -- npm test\n",
        ]
        XCTAssertEqual(h.run("scan", "--staged"), 2)
        XCTAssertEqual(h.out, ".env:1\tAPI_TOKEN\t\(SecretScanner.nameKind)\t…（23文字）\nsrc/config.ts:2\t-\tAnthropic API キー\tsk-ant-…（31文字）\n")
        XCTAssertFalse(h.out.contains("dummy-plain"))
        XCTAssertTrue(h.err.contains("コミットを止めた"), h.err)
        XCTAssertEqual(h.runner.captured.count, 4)

        h.runner.captureOutputs["git diff --cached --name-only -z --diff-filter=ACMR"] = "README.md\0"
        XCTAssertEqual(h.run("scan", "--staged"), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("見つからなかった"), h.err)

        h.runner.captureExitCode = 128
        XCTAssertEqual(h.run("scan", "--staged"), 2)
        XCTAssertEqual(h.run("scan", "--staged", "--vault"), 2)
    }

    func testDoctorReportsWhatIsMissingForAgents() throws {
        let h = try Harness()
        h.runner.captureExitCode = 128
        h.files[".env"] = "SERVICE_TOKEN=dummy-plain-token-value\nPORT=3000\n"
        XCTAssertEqual(h.run("doctor"), 0, h.err)
        let states = h.out.split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        XCTAssertEqual(states.map { $0[0] }, ["-", "要対応", "要対応", "-", "要対応"])
        XCTAssertEqual(states.map { $0[1] }, ["エージェントモード", "アプリ", "エージェント向けのルール", "pre-commit", ".env"])
        XCTAssertTrue(states[4][2].contains("SERVICE_TOKEN"))
        XCTAssertFalse(h.out.contains("dummy-plain"))
        XCTAssertTrue(h.err.contains("3件"), h.err)

        let agent = FakeAgent(AgentResponse(status: .ok, message: "このターミナルは許可済み"))
        h.agent = agent
        h.processEnvironment["CLAUDECODE"] = "1"
        h.runner.captureExitCode = 0
        h.runner.captureOutputs = ["git rev-parse --git-path hooks/pre-commit": ".git/hooks/pre-commit\n"]
        h.files[".git/hooks/pre-commit"] = CLI.scanHook
        h.files["AGENTS.md"] = "# dummy\n\n" + AgentRules.section
        h.files[".env"] = "SERVICE_TOKEN=pm://proj/SERVICE_TOKEN\nPORT=3000\n"
        XCTAssertEqual(h.run("doctor"), 0, h.err)
        XCTAssertEqual(h.out.split(separator: "\n").map { String($0.prefix(2)) }, ["ok", "ok", "ok", "ok", "ok"])
        XCTAssertTrue(h.out.contains("許可済み"), h.out)
        XCTAssertEqual(agent.requests.map(\.kind), [.status])
        XCTAssertEqual(agent.requests.first?.agent, "Claude Code")

        h.files["AGENTS.md"] = "# dummy\n\n\(AgentRules.heading)\n\n- dummy old rule\n"
        agent.response = AgentResponse(status: .locked)
        XCTAssertEqual(h.run("doctor"), 0, h.err)
        XCTAssertTrue(h.out.contains("要対応\tアプリ\tロック中"), h.out)
        XCTAssertTrue(h.out.contains("ルールが古い"), h.out)
    }

    func testScanInstallsAPreCommitHookOnce() throws {
        let h = try Harness()
        h.runner.captureOutputs = ["git rev-parse --git-path hooks/pre-commit": ".git/hooks/pre-commit\n"]
        XCTAssertEqual(h.run("scan", "--install-hook"), 0, h.err)
        XCTAssertEqual(h.files[".git/hooks/pre-commit"], CLI.scanHook)
        XCTAssertEqual(h.executables, [".git/hooks/pre-commit"])
        XCTAssertEqual(h.run("scan", "--install-hook"), 0, h.err)
        XCTAssertEqual(h.executables.count, 1)
        h.files[".git/hooks/pre-commit"] = "#!/bin/sh\nnpm run lint\n"
        XCTAssertEqual(h.run("scan", "--install-hook"), 2)
        XCTAssertEqual(h.files[".git/hooks/pre-commit"], "#!/bin/sh\nnpm run lint\n")
    }

    func testSetGenerateStoresAValueWithoutPrintingIt() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("set", "Local DB", "PASSWORD", "--generate", "--create", "--length", "20", "--no-symbols", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "pm://Local%20DB/PASSWORD\n")
        XCTAssertEqual(h.run("read", "pm://Local%20DB/PASSWORD", answers: [pw]), 0, h.err)
        let value = h.out
        XCTAssertEqual(value.count, 20)
        XCTAssertTrue(value.allSatisfy { $0.isLetter || $0.isNumber }, value)
        XCTAssertEqual(h.run("set", "Local DB", "PASSWORD", "--length", "20", answers: [pw], stdin: "dummy"), 2)
        XCTAssertEqual(h.run("set", "Local DB", "PASSWORD", "--generate", "--length", "4", answers: [pw]), 2)

        let agent = FakeAgent(AgentResponse(status: .ok))
        h.agent = agent
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("set", "Local DB", "TOKEN", "--generate", "--create"), 0, h.err)
        XCTAssertEqual(h.out, "pm://Local%20DB/TOKEN\n")
        XCTAssertEqual(agent.requests.last?.value?.count, 32)
        XCTAssertFalse(h.err.contains(agent.requests.last?.value ?? "-"))
    }

    func testSetCreateAndRead() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("set", "Tokens", "GITHUB_TOKEN", answers: [pw], stdin: "dummy-token"), 1)
        XCTAssertEqual(h.run("set", "Tokens", "GITHUB_TOKEN", "--create", answers: [pw], stdin: "dummy-token"), 0, h.err)
        XCTAssertEqual(h.run("read", "pm://Tokens/GITHUB_TOKEN", answers: [pw]), 0)
        XCTAssertEqual(h.out, "dummy-token")
        XCTAssertEqual(h.run("set", "Tokens", "GITHUB_TOKEN", answers: [pw], stdin: "dummy-token-2"), 0)
        XCTAssertEqual(h.run("read", "pm://Tokens/GITHUB_TOKEN", answers: [pw]), 0)
        XCTAssertEqual(h.out, "dummy-token-2")
    }

    func testImportEnvAndRun() throws {
        let h = try initialized()
        h.files["/proj/.env"] = """
        # dummy values only
        GITHUB_TOKEN=dummy-gh-token
        PORT=3000
        EMPTY=
        ALREADY=pm://Other/x
        """
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "GITHUB_TOKEN=pm://proj/GITHUB_TOKEN\nPORT=pm://proj/PORT\nEMPTY=\nALREADY=pm://Other/x\n")
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", answers: [pw]), 2)
        XCTAssertEqual(h.run("import-env", "/proj/.env", "--item", "proj", "--force", answers: [pw]), 0, h.err)

        h.files["/proj/.env.pm"] = "GITHUB_TOKEN=pm://proj/GITHUB_TOKEN\nPORT=pm://proj/PORT\n"
        h.processEnvironment["FROM_SHELL"] = "pm://proj/PORT"
        XCTAssertEqual(h.run("run", "--env-file", "/proj/.env.pm", "--", "node", "app.js", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.runner.command, ["node", "app.js"])
        XCTAssertEqual(h.runner.environment["GITHUB_TOKEN"], "dummy-gh-token")
        XCTAssertEqual(h.runner.environment["FROM_SHELL"], "3000")
        XCTAssertEqual(h.runner.environment["PATH"], "/usr/bin")
        XCTAssertNil(h.runner.masked)

        XCTAssertEqual(h.run("run", "--mask", "--env-file", "/proj/.env.pm", "--", "env", answers: [pw]), 0)
        XCTAssertEqual(Set(h.runner.masked ?? []), ["dummy-gh-token", "3000"])
    }

    func testImportCSV() throws {
        let h = try initialized()
        h.files["/tmp/export.csv"] = "name,url,username,password,note\nDummy Shop,https://shop.example.com,dummy,dummy-pass-7,\nEmpty,,,,\n"
        XCTAssertEqual(h.run("import-csv", "/tmp/export.csv", "--dry-run"), 0, h.err)
        XCTAssertEqual(h.out, "login\tDummy Shop\tdummy\n")
        XCTAssertEqual(h.run("ls", answers: [pw]), 0, h.err)
        XCTAssertFalse(h.out.contains("Dummy Shop"))

        XCTAssertEqual(h.run("import-csv", "/tmp/export.csv", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("1件を取り込んだ"))
        XCTAssertEqual(h.run("get", "Dummy Shop", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-pass-7")
        XCTAssertEqual(h.run("import-csv", "/tmp/export.csv", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("0件を取り込んだ"))

        h.files["/tmp/bad.csv"] = "foo,bar\n1,2\n"
        XCTAssertEqual(h.run("import-csv", "/tmp/bad.csv"), 2)
    }

    func testAgentAnswersWithoutPassword() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-from-app"]))
        h.agent = agent
        XCTAssertEqual(h.run("read", "pm://Tokens/GITHUB_TOKEN"), 0, h.err)
        XCTAssertEqual(h.out, "dummy-from-app")
        XCTAssertEqual(agent.requests.first?.references, ["pm://Tokens/GITHUB_TOKEN"])
        XCTAssertEqual(agent.requests.first?.command, "pm read")

        XCTAssertEqual(h.run("get", "GitHub", "--field", "username"), 0, h.err)
        XCTAssertEqual(agent.requests.last?.references, ["pm://GitHub/username"])

        agent.response = AgentResponse(status: .ok, values: [nil])
        XCTAssertEqual(h.run("read", "pm://Tokens/none"), 1)
        XCTAssertTrue(h.err.contains("pm://Tokens/none"))
    }

    func testCodingAgentGetsNoValuesButCanRun() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "AI Token", "--category", "password", answers: [pw], stdin: "dummy-ai-token"), 0, h.err)
        h.processEnvironment["CLAUDECODE"] = "1"
        for args in [
            ["get", "AI Token"], ["get", "AI Token", "--json", "--reveal"], ["read", "pm://AI Token/password"],
            ["history", "AI Token", "--reveal"], ["gen", "history", "--reveal"], ["secret-key"],
            ["export", "--format", "json", "--out", "/tmp/x.json"], ["file", "AI Token"],
            ["share", "AI Token", "--out", "/tmp/x.pmshare"], ["env", "mount", "/proj/.env"], ["emergency-kit"],
        ] {
            XCTAssertEqual(h.run(arguments: args), 3, args.joined(separator: " ") + h.err)
        }
        h.files["/tmp/t.tmpl"] = "TOKEN={{ pm://AI Token/password }}\n"
        XCTAssertEqual(h.run("inject", "--in", "/tmp/t.tmpl"), 3)
        XCTAssertTrue(h.err.contains("Claude Code の中なので値を入れたひな形は出さない"), h.err)
        XCTAssertFalse(h.out.contains("dummy-ai-token"))

        XCTAssertEqual(h.run("get", "AI Token", "--json", answers: [pw]), 0, h.err)
        XCTAssertFalse(h.out.contains("dummy-ai-token"))
        XCTAssertEqual(h.run("ls", answers: [pw]), 0, h.err)

        h.files["/proj/.env"] = "TOKEN=pm://AI Token/password\n"
        XCTAssertEqual(h.run("run", "--env-file", "/proj/.env", "--", "node", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.runner.environment["TOKEN"], "dummy-ai-token")
        XCTAssertEqual(h.runner.masked, ["dummy-ai-token"])

        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-from-app"]))
        h.agent = agent
        XCTAssertEqual(h.run("run", "--env-file", "/proj/.env", "--", "node"), 0, h.err)
        XCTAssertEqual(agent.requests.last?.command, "Claude Code から pm run node")
    }

    func testListingUsesTheAppWithoutValues() throws {
        let h = try initialized()
        var contents = VaultContents()
        contents.add(Item(category: .apiCredential, title: "Dummy API", customFields: [CustomField(label: "API_KEY", value: "dummy-secret-key")]))
        let agent = FakeAgent(AgentResponse(status: .ok, contents: contents.withoutSecrets()))
        h.agent = agent
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("ls", "--json"), 0, h.err)
        XCTAssertTrue(h.out.contains("Dummy API"))
        XCTAssertEqual(agent.requests.last?.kind, .metadata)
        XCTAssertEqual(agent.requests.last?.command, "Claude Code から pm ls")
        XCTAssertEqual(h.run("ref", "Dummy API"), 0, h.err)
        XCTAssertEqual(h.out, "API_KEY\tpm://Dummy%20API/API_KEY\n")
        XCTAssertEqual(h.run("ref", "Dummy API", "API_KEY"), 0, h.err)
        XCTAssertEqual(h.out, "pm://Dummy%20API/API_KEY\n")
        XCTAssertEqual(h.run("get", "Dummy API", "--json"), 0, h.err)
        XCTAssertTrue(h.out.contains("pm://Dummy%20API/API_KEY"))
        XCTAssertFalse(h.out.contains("dummy-secret"))
        XCTAssertFalse(h.out.contains("concealed"))

        agent.response = AgentResponse(status: .locked)
        XCTAssertEqual(h.run("ls", answers: [pw]), 0, h.err)
        agent.response = AgentResponse(status: .denied, message: "許可されなかった")
        XCTAssertEqual(h.run("ls"), 1)
    }

    func testActivityShowsWhatAgentsUsed() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("activity", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("記録はまだない"))
        let key = try XCTUnwrap(h.keys.load(vaultID: h.store.read().vaultID))
        let session = try VaultSession.unlock(store: h.store, password: pw, secretKey: key, minimumIterations: 1)
        let store = AgentActivityStore(directory: h.store.supportDirectory, vaultKeyData: session.vaultKeyData)
        let date = Date()
        try store.append(AgentActivity(date: date.addingTimeInterval(-60), requester: "Google Chrome", command: "Chrome 拡張", kind: "ログインを入力", targets: ["Dummy Site"], outcome: .allowed), now: date)
        try store.append(AgentActivity(date: date, requester: "zsh", command: "Claude Code から pm run npm test", kind: "値を渡す", targets: ["pm://API/token"], outcome: .denied, message: "Password Manager で許可されなかった"), now: date)

        XCTAssertEqual(h.run("activity", answers: [pw]), 0, h.err)
        let lines = h.out.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("拒否\t値を渡す\tpm://API/token\tzsh\tClaude Code から pm run npm test"), String(lines[0]))

        XCTAssertEqual(h.run("activity", "--agent", "chrome", "--json", answers: [pw]), 0, h.err)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(h.out.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["outcome"] as? String, "allowed")
        XCTAssertEqual(rows[0]["targets"] as? [String], ["Dummy Site"])

        XCTAssertEqual(h.run("activity", "--limit", "0", answers: [pw]), 2)
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("activity", "--clear", answers: [pw]), 3)
        XCTAssertEqual(store.load().entries.count, 2)
        h.processEnvironment["CLAUDECODE"] = nil
        XCTAssertEqual(h.run("activity", "--clear", answers: [pw]), 0, h.err)
        XCTAssertTrue(store.load().entries.isEmpty)
    }

    func testAgentsCannotUseClosedFolders() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("folder", "create", "Private", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Bank", "--category", "api", "--folder", "Private", answers: [pw], stdin: "dummy-bank-token"), 0, h.err)
        XCTAssertEqual(h.run("folder", "agents", "Private", "off", answers: [pw]), 0, h.err)
        h.run("folder", answers: [pw])
        XCTAssertTrue(h.out.contains("Private\t1\tautofill\tno-agents"), h.out)

        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("folder", "agents", "Private", "on", answers: [pw]), 3)
        XCTAssertNotEqual(h.run("set", "Private/Bank", "password", answers: [pw], stdin: "dummy-other\n"), 0)
        XCTAssertTrue(h.err.contains("エージェントに使わせないフォルダ「Private」"), h.err)

        let agent = FakeAgent(AgentResponse(status: .denied, message: "「Bank」はエージェントに使わせないフォルダ「Private」にある"))
        h.agent = agent
        XCTAssertNotEqual(h.run("ask", "Bank", "password"), 0)
        XCTAssertEqual(agent.requests.last?.agent, "Claude Code")
        h.processEnvironment["CLAUDECODE"] = nil
        XCTAssertEqual(h.run("folder", "agents", "Private", "on", answers: [pw]), 0, h.err)
    }

    func testSetAndAskGoThroughTheApp() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, values: ["pm://Stripe/KEY"], message: "Stripe を作って KEY を保存した"))
        h.agent = agent
        h.processEnvironment["CLAUDECODE"] = "1"
        XCTAssertEqual(h.run("set", "Stripe", "KEY", "--create", stdin: "dummy-stripe\n"), 0, h.err)
        XCTAssertEqual(agent.requests.last?.kind, .store)
        XCTAssertEqual(agent.requests.last?.value, "dummy-stripe")
        XCTAssertEqual(agent.requests.last?.create, true)
        XCTAssertEqual(agent.requests.last?.references, ["pm://Stripe/KEY"])
        XCTAssertEqual(agent.requests.last?.command, "Claude Code から pm set Stripe KEY")
        XCTAssertTrue(h.err.contains("Stripe を作って KEY を保存した"))

        XCTAssertEqual(h.run("ask", "Stripe", "KEY", "--note", "dummy reason"), 0, h.err)
        XCTAssertEqual(h.out, "pm://Stripe/KEY\n")
        XCTAssertEqual(agent.requests.last?.kind, .ask)
        XCTAssertEqual(agent.requests.last?.name, "dummy reason")

        agent.response = AgentResponse(status: .denied, message: "値は入れられなかった")
        XCTAssertEqual(h.run("ask", "Stripe", "KEY"), 1)
        agent.response = AgentResponse(status: .locked)
        XCTAssertEqual(h.run("ask", "Stripe", "KEY"), 2)
        XCTAssertEqual(h.run("set", "Local", "KEY", "--create", answers: [pw], stdin: "dummy-local\n"), 0, h.err)
        h.agent = nil
        XCTAssertEqual(h.run("ask", "Stripe", "KEY"), 2)
        XCTAssertTrue(h.err.contains("アプリにつながらない"))
        h.processEnvironment["CLAUDECODE"] = nil
        XCTAssertEqual(h.run("ls", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains("Local"))
        XCTAssertFalse(h.out.contains("Stripe"))
    }

    func testAgentRunsWithEnvFile() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-a", nil]))
        h.agent = agent
        h.files["/proj/.env.pm"] = "A=pm://x/a\nB=pm://x/b\nPLAIN=1\n"
        XCTAssertEqual(h.run("run", "--env-file", "/proj/.env.pm", "--", "node"), 2)
        XCTAssertTrue(h.err.contains("B（pm://x/b）"))
        XCTAssertEqual(agent.requests.first?.references, ["pm://x/a", "pm://x/b"])
        XCTAssertEqual(agent.requests.first?.command, "pm run node")

        agent.response = AgentResponse(status: .ok, values: ["dummy-a", "dummy-b"])
        XCTAssertEqual(h.run("run", "--env-file", "/proj/.env.pm", "--", "node"), 0, h.err)
        XCTAssertEqual(h.runner.environment["A"], "dummy-a")
        XCTAssertEqual(h.runner.environment["B"], "dummy-b")
        XCTAssertEqual(h.runner.environment["PLAIN"], "1")
    }

    func testAgentFallsBackToPassword() throws {
        let h = try initialized()
        h.run("set", "Tokens", "T", "--create", answers: [pw], stdin: "dummy-local")
        let agent = FakeAgent(AgentResponse(status: .locked))
        h.agent = agent
        XCTAssertEqual(h.run("read", "pm://Tokens/T", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-local")
        XCTAssertTrue(h.err.contains("ロック中"))

        agent.response = nil
        XCTAssertEqual(h.run("read", "pm://Tokens/T", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-local")

        agent.failure = AgentError.malformed
        XCTAssertEqual(h.run("read", "pm://Tokens/T", answers: [pw]), 0, h.err)

        agent.failure = nil
        agent.response = AgentResponse(status: .ok, values: ["a", "b"])
        XCTAssertEqual(h.run("read", "pm://Tokens/T", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-local")
    }

    func testAgentDeniedStops() throws {
        let h = try initialized()
        h.agent = FakeAgent(AgentResponse(status: .denied, message: "許可されなかった"))
        XCTAssertEqual(h.run("read", "pm://Tokens/T", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("許可されなかった"))
        XCTAssertEqual(h.answers, [pw])
    }

    func testNativeHostForwardsBrowserRequestsToTheApp() throws {
        let h = try Harness()
        let agent = FakeAgent(AgentResponse(status: .ok, items: []))
        h.agent = agent
        let port = FakePort([
            Data(#"{"kind":"list","url":"https://example.com/login"}"#.utf8),
            Data(#"{"kind":"resolve"}"#.utf8),
            Data(#"{"kind":"file","itemID":"Dummy env"}"#.utf8),
            Data(#"{"kind":"save","url":"https://example.com/signup","username":"dummy-user","password":"dummy-pass-1"}"#.utf8),
            Data("not json".utf8),
            Data(repeating: 0x20, count: NativeMessaging.maxIncomingBytes + 1),
        ])
        h.nativePort = port
        XCTAssertEqual(h.run("chrome-extension://jeglfkeklchemchhlahikbboeepknefa/"), 0)
        XCTAssertEqual(agent.requests, [
            AgentRequest(kind: .list, command: "Chrome 拡張", url: "https://example.com/login"),
            AgentRequest(
                kind: .save, command: "Chrome 拡張", url: "https://example.com/signup",
                credentials: AgentCredentials(username: "dummy-user", password: "dummy-pass-1", oneTimeCode: nil)
            ),
        ])
        let statuses = try port.outgoing.map { try JSONDecoder().decode(AgentResponse.self, from: $0).status }
        XCTAssertEqual(statuses, [.ok, .error, .error, .ok, .error, .error])
    }

    func testNativeHostRelaysPasskeyRequests() throws {
        let h = try Harness()
        let agent = FakeAgent(AgentResponse(status: .ok, passkeys: []))
        h.agent = agent
        h.nativePort = FakePort([
            Data(#"{"kind":"passkeyList","url":"https://example.com","passkey":{"rpID":"example.com","challenge":"ZHVtbXktY2hhbGxlbmdlLTAx"}}"#.utf8),
            Data(#"{"kind":"passkeyGet","url":"https://example.com","itemID":"dummy-item","passkey":{"challenge":"ZHVtbXktY2hhbGxlbmdlLTAx","allowCredentials":["AQ"]}}"#.utf8),
        ])
        XCTAssertEqual(h.run("chrome-extension://jeglfkeklchemchhlahikbboeepknefa/"), 0)
        XCTAssertEqual(agent.requests, [
            AgentRequest(kind: .passkeyList, command: "Chrome 拡張", url: "https://example.com",
                         passkey: PasskeyRequest(rpID: "example.com", challenge: "ZHVtbXktY2hhbGxlbmdlLTAx")),
            AgentRequest(kind: .passkeyGet, command: "Chrome 拡張", url: "https://example.com", itemID: "dummy-item",
                         passkey: PasskeyRequest(challenge: "ZHVtbXktY2hhbGxlbmdlLTAx", allowCredentials: ["AQ"])),
        ])
    }

    func testNativeHostAnswersLockedWithoutTheApp() throws {
        let h = try Harness()
        let port = FakePort([Data(#"{"kind":"list","url":"https://example.com/"}"#.utf8)])
        h.nativePort = port
        XCTAssertEqual(h.run("chrome-extension://jeglfkeklchemchhlahikbboeepknefa/"), 0)
        let response = try JSONDecoder().decode(AgentResponse.self, from: XCTUnwrap(port.outgoing.first))
        XCTAssertEqual(response.status, .locked)
        XCTAssertNotNil(response.message)
    }

    func testNativeMessagingFraming() {
        let framed = NativeMessaging.frame(Data("{}".utf8))
        XCTAssertEqual(Array(framed.prefix(4)), [2, 0, 0, 0])
        XCTAssertEqual(NativeMessaging.length(of: Data([0x10, 0x01, 0, 0])), 272)
        XCTAssertNil(NativeMessaging.length(of: Data([1, 2])))
    }

    func testRunWithoutReferencesDoesNotUnlock() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("run", "--", "true"), 0, h.err)
        XCTAssertEqual(h.runner.command, ["true"])
    }

    func testRunReportsMissingReferences() throws {
        let h = try initialized()
        h.processEnvironment["X"] = "pm://nothing/here"
        XCTAssertEqual(h.run("run", "--", "true", answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("pm://nothing/here"))
    }

    func testFoldersKeepSameTitlesApart() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("folder", "create", "Work", "--no-autofill", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "GitHub", "--category", "api", "--folder", "Work", answers: [pw], stdin: "dummy-token-work"), 0, h.err)
        XCTAssertEqual(h.run("add", "GitHub", "--category", "api", answers: [pw], stdin: "dummy-token-personal"), 0, h.err)
        XCTAssertEqual(h.run("add", "GitHub", "--category", "api", "--folder", "Work", answers: [pw], stdin: "dummy-again"), 2)
        XCTAssertEqual(h.run("add", "X", "--folder", "Nope", answers: [pw], stdin: "dummy-x"), 1)

        XCTAssertEqual(h.run("get", "GitHub", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("Work/GitHub"), h.err)
        XCTAssertEqual(h.run("get", "Work/GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-token-work")
        XCTAssertEqual(h.run("read", "pm://個人/GitHub/password", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-token-personal")

        XCTAssertEqual(h.run("set", "Work/NPM", "token", "--create", answers: [pw], stdin: "dummy-npm"), 0, h.err)
        h.run("ls", "--folder", "Work", answers: [pw])
        XCTAssertEqual(h.out.split(separator: "\n").map { $0.split(separator: "\t")[0] }, ["GitHub", "NPM"])
        h.run("folder", answers: [pw])
        XCTAssertEqual(h.out, "個人\t1\tautofill\tagents\nWork\t2\tno-autofill\tagents\n")

        XCTAssertEqual(h.run("folder", "rm", "Work", answers: [pw]), 1)
        XCTAssertEqual(h.run("mv", "GitHub", "個人", answers: [pw]), 1)
        XCTAssertEqual(h.run("mv", "Work/NPM", "個人", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("folder", "rename", "Work", "Job", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("folder", "autofill", "Job", "on", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("rm", "Job/GitHub", "--permanent", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("folder", "rm", "Job", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("folder", "rm", "個人", answers: [pw]), 1)
        h.run("folder", answers: [pw])
        XCTAssertEqual(h.out, "個人\t2\tautofill\tagents\n")
    }

    func testRemoveMovesToTrashOrArchive() throws {
        let h = try initialized()
        h.run("add", "Old", answers: [pw], stdin: "dummy-old")
        XCTAssertEqual(h.run("rm", "Old", answers: [pw]), 0, h.err)
        h.run("ls", answers: [pw])
        XCTAssertEqual(h.out, "")
        XCTAssertEqual(h.run("get", "Old", answers: [pw]), 1)
        XCTAssertEqual(h.run("trash", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("Old\tlogin\tあと30日\t"), h.out)

        XCTAssertEqual(h.run("trash", "restore", "Old", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "Old", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-old")

        XCTAssertEqual(h.run("rm", "Old", "--archive", answers: [pw]), 0, h.err)
        h.run("ls", "--archived", answers: [pw])
        XCTAssertTrue(h.out.hasPrefix("Old\t"))
        XCTAssertEqual(h.run("rm", "Old", answers: [pw]), 1)
        XCTAssertEqual(h.run("rm", "Old", "--archive", "--permanent", answers: [pw]), 2)

        h.run("add", "Gone", answers: [pw], stdin: "dummy-gone")
        XCTAssertEqual(h.run("rm", "Gone", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("rm", "Gone", "--permanent", answers: [pw]), 0, h.err)
        h.run("add", "Twice", answers: [pw], stdin: "dummy-twice")
        h.run("rm", "Twice", answers: [pw])
        XCTAssertEqual(h.run("trash", "empty", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("1件"), h.err)
        h.run("trash", answers: [pw])
        XCTAssertEqual(h.out, "")
    }

    func testHistoryShowsAndRestoresOverwrittenTokens() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("set", "GitHub", "token", "--create", answers: [pw], stdin: "dummy-token-1"), 0, h.err)
        XCTAssertEqual(h.run("history", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("前の値はない"), h.err)

        XCTAssertEqual(h.run("set", "GitHub", "token", answers: [pw], stdin: "dummy-token-2"), 0, h.err)
        XCTAssertEqual(h.run("history", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("1\ttoken\t"), h.out)
        XCTAssertFalse(h.out.contains("dummy-token-1"))
        XCTAssertEqual(h.run("history", "GitHub", "--reveal", "--field", "TOKEN", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasSuffix("\tdummy-token-1\n"), h.out)
        h.run("history", "GitHub", "--field", "password", answers: [pw])
        XCTAssertEqual(h.out, "")

        XCTAssertEqual(h.run("history", "restore", "GitHub", "1", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "GitHub", "--field", "token", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-token-1")
        h.run("history", "GitHub", "--reveal", answers: [pw])
        XCTAssertEqual(h.out.split(separator: "\n").count, 2)
        XCTAssertTrue(h.out.hasPrefix("1\ttoken\t"), h.out)
        XCTAssertTrue(h.out.split(separator: "\n")[0].hasSuffix("dummy-token-2"), h.out)

        XCTAssertNotEqual(h.run("history", "restore", "GitHub", "9", answers: [pw]), 0)
        XCTAssertNotEqual(h.run("history", "restore", "GitHub", answers: [pw]), 0)
    }

    func testVersionsShowAndRestoreEarlierDetails() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "GitHub", "--username", "dummy-user", answers: [pw], stdin: "dummy-pass"), 0, h.err)
        XCTAssertEqual(h.run("versions", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("以前の内容はない"), h.err)

        XCTAssertEqual(h.run("set", "GitHub", "username", answers: [pw], stdin: "dummy-other"), 0, h.err)
        XCTAssertEqual(h.run("tag", "GitHub", "--add", "work", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("versions", "GitHub", answers: [pw]), 0, h.err)
        let lines = h.out.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2, h.out)
        XCTAssertTrue(lines[0].hasPrefix("1\t") && lines[0].hasSuffix("\tGitHub\tタグ"), h.out)
        XCTAssertTrue(lines[1].hasPrefix("2\t") && lines[1].hasSuffix("\tGitHub\tユーザー名・タグ"), h.out)
        XCTAssertFalse(h.out.contains("dummy-pass"))

        XCTAssertEqual(h.run("versions", "restore", "GitHub", "2", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "GitHub", "--field", "username", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-user")
        XCTAssertEqual(h.run("get", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-pass")
        h.run("tag", "GitHub", answers: [pw])
        XCTAssertEqual(h.out, "")
        h.run("versions", "GitHub", answers: [pw])
        XCTAssertEqual(h.out.split(separator: "\n").count, 3, h.out)

        XCTAssertNotEqual(h.run("versions", "restore", "GitHub", "9", answers: [pw]), 0)
        XCTAssertNotEqual(h.run("versions", "restore", "GitHub", answers: [pw]), 0)
    }

    func testEditChangesTitleUsernameAndURLs() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "GitHub", "--username", "dummy-user", "--url", "https://github.com", answers: [pw], stdin: "dummy-pass"), 0, h.err)
        XCTAssertEqual(h.run("add", "GitLab", answers: [pw], stdin: "dummy-pass-2"), 0, h.err)

        XCTAssertEqual(h.run("edit", "GitHub", "--title", "GitHub Work", "--username", "dummy-other", "--add-url", "https://gist.github.com", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("タイトル・ユーザー名・URLを変えた"), h.err)
        XCTAssertEqual(h.run("get", "GitHub Work", "--field", "username", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-other")
        XCTAssertEqual(h.run("get", "GitHub Work", "--field", "url", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "https://github.com")
        XCTAssertEqual(h.run("get", "GitHub Work", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-pass")

        XCTAssertEqual(h.run("edit", "GitHub Work", "--remove-url", "https://github.com", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "GitHub Work", "--field", "url", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "https://gist.github.com")
        XCTAssertEqual(h.run("edit", "GitHub Work", "--url", "https://github.com/dummy", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("get", "GitHub Work", "--field", "url", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "https://github.com/dummy")

        XCTAssertEqual(h.run("edit", "GitHub Work", "--username", "dummy-other", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("変わったところはない"), h.err)
        XCTAssertEqual(h.run("versions", "GitHub Work", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.split(separator: "\n").count, 3, h.out)

        XCTAssertEqual(h.run("edit", "GitHub Work", "--title", "gitlab", answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("もうある"), h.err)
        XCTAssertEqual(h.run("edit", "GitHub Work", "--remove-url", "https://example.com", answers: [pw]), 2)
        XCTAssertEqual(h.run("edit", "GitHub Work", "--url", "https://a.example", "--add-url", "https://b.example"), 2)
        XCTAssertEqual(h.run("edit", "GitHub Work"), 2)
        XCTAssertEqual(h.run("edit", "GitHub Work", "--title", " "), 2)
    }

    func testSetPutsFieldsInSections() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("set", "Dummy DB", "host", "--create", "--section", "接続", answers: [pw], stdin: "dummy.example"), 0, h.err)
        XCTAssertEqual(h.run("set", "Dummy DB", "token", answers: [pw], stdin: "dummy-token"), 0, h.err)
        XCTAssertEqual(h.run("get", "Dummy DB", "--json", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains(#""section" : "接続""#), h.out)
        XCTAssertEqual(h.out.components(separatedBy: #""section""#).count, 2, h.out)

        XCTAssertEqual(h.run("set", "Dummy DB", "token", "--section", "鍵", answers: [pw], stdin: "dummy-token-2"), 0, h.err)
        h.run("get", "Dummy DB", "--json", answers: [pw])
        XCTAssertTrue(h.out.contains(#""section" : "鍵""#), h.out)
        XCTAssertEqual(h.run("get", "Dummy DB", "--field", "token", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-token-2")

        XCTAssertEqual(h.run("set", "Dummy DB", "password", "--section", "鍵", answers: [pw], stdin: "dummy"), 2)
        XCTAssertTrue(h.err.contains("--section"), h.err)
    }

    func testDuplicateCopiesValuesIntoTheSameFolder() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("folder", "create", "Work", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("set", "Work/GitHub", "token", "--create", answers: [pw], stdin: "dummy-token-1"), 0, h.err)
        XCTAssertEqual(h.run("duplicate", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("GitHub のコピー を作った"), h.err)
        XCTAssertEqual(h.run("get", "Work/GitHub のコピー", "--field", "token", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dummy-token-1")
        XCTAssertEqual(h.run("dup", "GitHub", "--title", "GitHub Staging", answers: [pw]), 0, h.err)
        h.run("ls", "--folder", "Work", answers: [pw])
        XCTAssertEqual(h.out.split(separator: "\n").count, 3, h.out)
        XCTAssertNotEqual(h.run("duplicate", "GitHub", "--title", "github staging", answers: [pw]), 0)
        XCTAssertNotEqual(h.run("duplicate", answers: [pw]), 0)
    }

    func testNewKindsSkipThePasswordPromptAndTrackDocumentExpiry() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy Passport", "--category", "id", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("書類の種類・氏名・番号・有効期限"), h.err)
        XCTAssertEqual(h.run("set", "Dummy Passport", "有効期限", answers: [pw], stdin: "1970-01-05"), 0, h.err)
        XCTAssertEqual(h.run("expiring", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains("Dummy Passport"), h.out)
        XCTAssertEqual(h.run("add", "Dummy Bank", "--category", "bank", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Dummy License", "--category", "license", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Dummy Gym", "--category", "membership", answers: [pw]), 0, h.err)
        h.run("ls", answers: [pw])
        XCTAssertTrue(h.out.contains("Dummy Bank\tbankAccount"), h.out)
        XCTAssertEqual(h.run("add", "Dummy X", "--category", "passport", answers: [pw]), 2)
    }

    func testSyncMergesAConflictCopy() throws {
        let h = try initialized()
        h.run("add", "Dummy Base", "--category", "password", answers: [pw], stdin: "dummy-base\n")
        let base = try Data(contentsOf: h.store.url)
        h.run("add", "Dummy Here", "--category", "password", answers: [pw], stdin: "dummy-here\n")
        let key = try XCTUnwrap(h.keys.load(vaultID: h.store.read().vaultID))
        let copyURL = h.directory.appendingPathComponent("vault (conflicted copy).pmvault")
        try base.write(to: copyURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copyURL.path)
        let other = try VaultSession.unlock(store: VaultStore(url: copyURL), password: pw, secretKey: key, minimumIterations: 1)
        try other.modify { $0.add(Item(category: .password, title: "Dummy There", password: "dummy-there")) }

        XCTAssertEqual(h.run("ls", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("pm sync"), h.err)
        XCTAssertFalse(h.out.contains("Dummy There"))
        XCTAssertEqual(h.run("sync", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("1 個まとめた"), h.err)
        h.run("ls", answers: [pw])
        XCTAssertTrue(h.out.contains("Dummy There"), h.out)
        XCTAssertFalse(h.err.contains("pm sync"))
        h.run("sync", answers: [pw])
        XCTAssertTrue(h.err.contains("まとめる版はなかった"), h.err)
    }

    func testVaultMoveAndUse() throws {
        let h = try initialized()
        h.run("add", "Dummy Token", "--category", "password", answers: [pw], stdin: "dummy-token\n")
        XCTAssertEqual(h.run("vault"), 0, h.err)
        XCTAssertEqual(h.out, h.store.url.path + "\n")

        let cloud = h.directory.appendingPathComponent("cloud", isDirectory: true)
        XCTAssertEqual(h.run("vault", "move", cloud.path, answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("pm vault use"), h.err)
        let moved = cloud.appendingPathComponent(VaultStore.fileName)
        XCTAssertFalse(h.store.exists)
        XCTAssertEqual(VaultLocation.read(h.directory.appendingPathComponent(VaultLocation.fileName))?.path, moved.standardizedFileURL.path)

        h.store = VaultStore(
            url: moved,
            revisions: h.store.revisions,
            supportDirectory: h.directory,
            locationFile: h.directory.appendingPathComponent(VaultLocation.fileName)
        )
        XCTAssertEqual(h.run("vault"), 0)
        XCTAssertTrue(h.err.contains("pm vault move"), h.err)
        h.run("ls", answers: [pw])
        XCTAssertTrue(h.out.contains("Dummy Token"), h.out)

        XCTAssertNotEqual(h.run("vault", "use", h.directory.appendingPathComponent("missing.pmvault").path), 0)
        XCTAssertTrue(h.err.contains("保管庫のファイルではない"), h.err)
        XCTAssertNotEqual(h.run("vault", "move"), 0)
    }

    func testGeneratedPasswordsAreRememberedAndListed() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("gen", "--length", "20", "--remember", "--site", "https://dummy.example.com/signup", answers: [pw]), 0, h.err)
        let first = h.out.trimmingCharacters(in: .newlines)
        XCTAssertEqual(first.count, 20)
        XCTAssertEqual(h.run("gen", "--remember", answers: [pw]), 0, h.err)
        let second = h.out.trimmingCharacters(in: .newlines)

        XCTAssertEqual(h.run("gen", "history", answers: [pw]), 0, h.err)
        let lines = h.out.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.contains { $0.contains("dummy.example.com") && $0.contains("未保存") }, h.out)
        XCTAssertFalse(h.out.contains(first), h.out)

        XCTAssertEqual(h.run("gen", "history", "--reveal", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains(first) && h.out.contains(second), h.out)
        let number = h.out.split(separator: "\n").firstIndex { $0.contains(first) }! + 1
        XCTAssertEqual(h.run("gen", "history", String(number), answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, first + "\n")

        XCTAssertEqual(h.run("gen", "history", "rm", String(number), answers: [pw]), 0, h.err)
        h.run("gen", "history", "--reveal", answers: [pw])
        XCTAssertFalse(h.out.contains(first), h.out)
        XCTAssertTrue(h.out.contains(second), h.out)

        XCTAssertEqual(h.run("gen", "history", "clear", answers: [pw]), 0, h.err)
        h.run("gen", "history", answers: [pw])
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("履歴はない"), h.err)

        XCTAssertNotEqual(h.run("gen", "--site", "dummy.example.com"), 0)
        XCTAssertNotEqual(h.run("gen", "history", "9", answers: [pw]), 0)
    }

    func testImport1PUXDryRunThenIntoFolders() throws {
        let h = try initialized()
        let export = """
        {"accounts":[{"attrs":{},"vaults":[{"attrs":{"name":"Work","type":"U"},"items":[{"categoryUuid":"001","favIndex":0,"createdAt":1700000000,"updatedAt":1700000000,"state":"active",\
        "details":{"loginFields":[{"designation":"username","value":"dummy-user"},{"designation":"password","value":"dummy-1pux-pass"}]},\
        "overview":{"title":"Dummy Work","url":"https://dummy-work.test"}}]}]}]}
        """
        h.dataFiles["dummy.1pux"] = Data(export.utf8)
        XCTAssertEqual(h.run("import-1pux", "dummy.1pux", "--dry-run"), 0, h.err)
        XCTAssertEqual(h.out, "login\tWork\tDummy Work\tdummy-user\n")
        XCTAssertEqual(h.run("import-1pux", "dummy.1pux", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("1件を取り込んだ"), h.err)
        h.run("get", "Work/Dummy Work", answers: [pw])
        XCTAssertEqual(h.out, "dummy-1pux-pass")
        XCTAssertEqual(h.run("import-1pux", "dummy.1pux", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("同じ項目 1件"), h.err)
        h.dataFiles["bad.1pux"] = Data("dummy".utf8)
        XCTAssertNotEqual(h.run("import-1pux", "bad.1pux", "--dry-run"), 0)
    }

    func testShareFileOpensWithThePassphraseOnly() throws {
        let h = try initialized()
        h.run("add", "Dummy Shop", "--category", "password", answers: [pw], stdin: "dummy-shared-pass\n")
        let file = h.directory.appendingPathComponent("dummy.pmshare").path
        XCTAssertEqual(h.run("share", "Dummy Shop", "--out", file, "--days", "2", answers: [pw]), 0, h.err)
        let passphrase = h.out.trimmingCharacters(in: .newlines)
        XCTAssertEqual(passphrase.split(separator: "-").count, ItemShare.passphraseWords)
        XCTAssertTrue(h.err.contains("別の手段"), h.err)
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        XCTAssertNil(data.range(of: Data("dummy-shared-pass".utf8)))
        let permissions = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertNotEqual(h.run("share", "Dummy Shop", "--out", file, answers: [pw]), 0)
        h.dataFiles[file] = data

        XCTAssertNotEqual(h.run("share", "open", file, answers: ["dummy-wrong-words"]), 0)
        XCTAssertTrue(h.err.contains("合言葉が違う"), h.err)
        XCTAssertEqual(h.run("share", "open", file, answers: [passphrase, pw]), 0, h.err)
        let id = h.out.trimmingCharacters(in: .newlines)
        h.run("get", id, answers: [pw])
        XCTAssertEqual(h.out, "dummy-shared-pass")

        XCTAssertNotEqual(h.run("share", "Dummy Shop", "--out", file, "--days", "99", "--force"), 0)
        XCTAssertNotEqual(h.run("share", "Dummy Shop"), 0)
    }

    func testWatchtowerUsesCachedLists() throws {
        let h = try initialized()
        h.run("add", "Dummy Shop", "--category", "login", "--url", "https://dummy-shop.test", answers: [pw], stdin: "dummy-Shop-Pass-7319-kettle\n")
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertFalse(h.out.contains("漏えいのあとで"), h.out)
        XCTAssertTrue(h.err.contains("一覧がまだない"), h.err)

        let list = #"[{"Name":"DummyShop","Title":"Dummy Shop","Domain":"dummy-shop.test","BreachDate":"2999-01-01","DataClasses":["Passwords"],"IsVerified":true}]"#
        try Data(list.utf8).write(to: h.store.supportDirectory.appendingPathComponent("breaches.json"))
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains("Dummy Shop\t漏えいのあとで変えていない（dummy-shop.test、2999-01-01）"), h.out)
        XCTAssertTrue(h.err.contains("2段階認証の一覧がまだない"), h.err)
        XCTAssertNotEqual(h.run("watchtower", "dummy-extra"), 0)
    }

    func testWatchtowerIgnoreAndUnignore() throws {
        let h = try initialized()
        h.run("add", "Dummy Kiosk", "--category", "login", answers: [pw], stdin: "1234\n")
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains("Dummy Kiosk\t弱いパスワード"), h.out)
        XCTAssertEqual(h.run("watchtower", "ignore", "Dummy Kiosk", "weak", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("無視している警告: 弱いパスワード"), h.err)
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertFalse(h.out.contains("Dummy Kiosk"), h.out)
        XCTAssertTrue(h.err.contains("1件の項目で警告を無視している"), h.err)
        XCTAssertEqual(h.run("watchtower", "--ignored", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("Dummy Kiosk\tweak\t"), h.out)
        XCTAssertEqual(h.run("watchtower", "ignore", "Dummy Kiosk", "dummy-kind", answers: [pw]), 2)
        XCTAssertEqual(h.run("watchtower", "ignore", "Dummy Kiosk"), 2)
        XCTAssertEqual(h.run("watchtower", "unignore", "Dummy Kiosk", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("警告をすべて出す"), h.err)
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains("Dummy Kiosk\t弱いパスワード"), h.out)
    }

    func testWatchtowerScore() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("watchtower", "--score", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("スコアを出せるパスワードがない"), h.err)
        h.run("add", "Dummy Kiosk", "--category", "login", answers: [pw], stdin: "1234\n")
        h.run("add", "Dummy Shop", "--category", "login", answers: [pw], stdin: "dummy-Shop-Pass-7319-kettle\n")
        XCTAssertEqual(h.run("watchtower", "--score", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "500\t普通\t2\n")
        XCTAssertEqual(h.run("watchtower", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("スコア: 500 / 1000（普通、パスワード 2件）"), h.err)
        XCTAssertEqual(h.run("watchtower", "ignore", "Dummy Kiosk", "weak", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("watchtower", "--score", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "1000\tとても良い\t2\n")
        XCTAssertEqual(h.run("watchtower", "--score", "--ignored"), 2)
    }

    func testAutofillShowsAndChangesTheBehavior() throws {
        let h = try initialized()
        h.run("add", "Dummy Shop", "--category", "login", answers: [pw], stdin: "dummy-pass-1\n")
        XCTAssertEqual(h.run("autofill", "Dummy Shop", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("anywhere\t"), h.out)
        XCTAssertEqual(h.run("autofill", "Dummy Shop", "host", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("このホストだけで入力する"), h.err)
        XCTAssertEqual(h.run("autofill", "Dummy Shop", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("host\t"), h.out)
        XCTAssertEqual(h.run("autofill", "Dummy Shop", "NEVER", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("autofill", "Dummy Shop", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("never\t"), h.out)
        XCTAssertEqual(h.run("autofill", "Dummy Shop", "dummy-mode"), 2)
        XCTAssertEqual(h.run("autofill"), 2)
    }

    func testGetJSONShowsFieldsAndRevealsValuesOnlyWhenAsked() throws {
        let h = try initialized()
        h.run("add", "Dummy GitHub", "--category", "api", "--username", "dummy-user", "--tag", "dummy-tag", answers: [pw], stdin: "dummy-token-1\n")
        XCTAssertEqual(h.run("get", "Dummy GitHub", "--json", answers: [pw]), 0, h.err)
        XCTAssertFalse(h.out.contains("dummy-token-1"))
        let hidden = try JSONSerialization.jsonObject(with: Data(h.out.utf8)) as? [String: Any]
        XCTAssertEqual(hidden?["title"] as? String, "Dummy GitHub")
        XCTAssertEqual(hidden?["category"] as? String, "apiCredential")
        XCTAssertEqual(hidden?["tags"] as? [String], ["dummy-tag"])
        let fields = hidden?["fields"] as? [[String: Any]]
        XCTAssertEqual(fields?.map { $0["field"] as? String }, ["username", "password"])
        XCTAssertEqual(fields?.last?["reference"] as? String, "pm://Dummy%20GitHub/password")
        XCTAssertNil(fields?.last?["value"])
        XCTAssertEqual(h.run("get", "Dummy GitHub", "--json", "--reveal", answers: [pw]), 0, h.err)
        let shown = try JSONSerialization.jsonObject(with: Data(h.out.utf8)) as? [String: Any]
        let values = (shown?["fields"] as? [[String: Any]])?.map { $0["value"] as? String }
        XCTAssertEqual(values, ["dummy-user", "dummy-token-1"])
        XCTAssertEqual(h.run("get", "Dummy GitHub", "--json", "--copy"), 2)
        XCTAssertEqual(h.run("get", "Dummy GitHub", "--json", "--field", "username"), 2)
        XCTAssertEqual(h.run("get", "Dummy GitHub", "--reveal"), 2)
    }

    func testRefPrintsReferencesWithoutValues() throws {
        let h = try initialized()
        h.run("add", "Dummy GitHub", "--category", "api", "--username", "dummy-user", answers: [pw], stdin: "dummy-token-1\n")
        XCTAssertEqual(h.run("ref", "Dummy GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "ユーザー名\tpm://Dummy%20GitHub/username\nパスワード\tpm://Dummy%20GitHub/password\n")
        XCTAssertFalse(h.out.contains("dummy-token-1"))
        XCTAssertEqual(h.run("ref", "Dummy GitHub", "password", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "pm://Dummy%20GitHub/password\n")
        XCTAssertEqual(h.run("read", "pm://Dummy%20GitHub/password", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("dummy-token-1"), h.out)
        XCTAssertNotEqual(h.run("ref", "Dummy GitHub", "DUMMY_MISSING", answers: [pw]), 0)
        XCTAssertEqual(h.run("ref"), 2)
    }

    func testListFiltersAndJSONWithoutValues() throws {
        let h = try initialized()
        h.run("add", "Dummy GitHub", "--category", "api", "--tag", "work", answers: [pw], stdin: "dummy-token-1\n")
        h.run("add", "Dummy Shop", "--category", "login", "--url", "https://example.com", answers: [pw], stdin: "dummy-pass-1\n")
        h.run("add", "Dummy Bank", "--category", "login", "--tag", "Money", answers: [pw], stdin: "dummy-pass-2\n")
        XCTAssertEqual(h.run("ls", "--category", "login", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.split(separator: "\n").map { String($0.split(separator: "\t")[0]) }, ["Dummy Bank", "Dummy Shop"])
        XCTAssertEqual(h.run("ls", "--tag", "money", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("Dummy Bank\t"), h.out)
        XCTAssertEqual(h.run("ls", "--category", "api", "--category", "login", "--tag", "work", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("Dummy GitHub\t"), h.out)
        XCTAssertEqual(h.run("ls", "--category", "dummy-kind"), 2)

        XCTAssertEqual(h.run("ls", "Shop", "--json", answers: [pw]), 0, h.err)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(h.out.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["title"] as? String, "Dummy Shop")
        XCTAssertEqual(rows[0]["urls"] as? [String], ["https://example.com"])
        XCTAssertEqual(rows[0]["folder"] as? String, Folder.personalName)
        XCTAssertFalse(h.out.contains("dummy-pass"), h.out)
    }

    func testTagAddsAndRemovesTags() throws {
        let h = try initialized()
        h.run("add", "Dummy GitHub", "--category", "api", "--tag", "work", answers: [pw], stdin: "dummy-token-1\n")
        XCTAssertEqual(h.run("tag", "Dummy GitHub", "--add", "dev", "--add", "WORK", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("dev・work"), h.err)
        XCTAssertEqual(h.run("tag", "Dummy GitHub", "--remove", "Work", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("tag", "Dummy GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "dev\n")
        XCTAssertEqual(h.run("tag", "Dummy GitHub", "--remove", "dev", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("全部外した"), h.err)
        XCTAssertEqual(h.run("tag", "Dummy GitHub", "--add", " "), 2)
        XCTAssertEqual(h.run("tag"), 2)
    }

    func testEmergencyKitWritesTheSecretKey() throws {
        let h = try initialized()
        let key = try XCTUnwrap(h.keys.load(vaultID: h.store.read().vaultID))
        XCTAssertEqual(h.run("emergency-kit", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.contains(key.formatted), h.out)
        XCTAssertTrue(h.out.contains(h.store.url.path))
        XCTAssertNotEqual(h.run("emergency-kit", "--force"), 0)

        let text = h.directory.appendingPathComponent("kit.txt").path
        XCTAssertEqual(h.run("emergency-kit", "--out", text, answers: [pw]), 0, h.err)
        XCTAssertTrue(try String(contentsOfFile: text, encoding: .utf8).contains(key.formatted))
        XCTAssertNotEqual(h.run("emergency-kit", "--out", text, answers: [pw]), 0)

        let pdf = h.directory.appendingPathComponent("kit.pdf").path
        #if canImport(CoreText)
        XCTAssertEqual(h.run("emergency-kit", "--out", pdf, answers: [pw]), 0, h.err)
        XCTAssertTrue(try Data(contentsOf: URL(fileURLWithPath: pdf)).starts(with: Data("%PDF".utf8)))
        #else
        XCTAssertNotEqual(h.run("emergency-kit", "--out", pdf, answers: [pw]), 0)
        #endif
    }

    func testLinkShowsAndRemovesRelatedItems() throws {
        let h = try initialized()
        h.run("add", "Dummy Server", "--category", "server", answers: [pw], stdin: "dummy-server-pass")
        h.run("add", "Dummy Key", "--category", "ssh", "--generate", answers: [pw])
        XCTAssertEqual(h.run("link", "Dummy Server", "Dummy Key", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("link", "Dummy Key", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("Dummy Server\tserver\t"), h.out)
        XCTAssertNotEqual(h.run("link", "Dummy Key", "Dummy Key", answers: [pw]), 0)
        XCTAssertNotEqual(h.run("unlink", "Dummy Key", "Nothing", answers: [pw]), 0)
        XCTAssertEqual(h.run("unlink", "Dummy Key", "dummy server", answers: [pw]), 0, h.err)
        h.run("link", "Dummy Server", answers: [pw])
        XCTAssertEqual(h.out, "")
    }

    func testPasswd() throws {
        let h = try initialized()
        let newPassword = "dummy-violet-lamp-77"
        XCTAssertEqual(h.run("passwd", answers: [pw, newPassword, newPassword]), 0, h.err)
        XCTAssertEqual(h.run("ls", answers: [pw]), 1)
        XCTAssertEqual(h.run("ls", answers: [newPassword]), 0)
    }

    func testOneTimeCodesImportFromStandardInput() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "GitHub", "--username", "dummy-user", "--url", "https://github.com", answers: [pw], stdin: "dummy-pass"), 0, h.err)
        let uris = [
            "otpauth://totp/GitHub:dummy-user?secret=JBSWY3DPEHPK3PXP&issuer=GitHub",
            "otpauth://totp/Dummy%20Forum:dummy-someone?secret=KRSXG5CTMVRXEZLU",
        ].joined(separator: "\n")
        XCTAssertEqual(h.run("otp", "import", "--dry-run", stdin: uris), 0, h.err)
        XCTAssertEqual(h.out, "GitHub\tdummy-user\nDummy Forum\tdummy-someone\n")
        XCTAssertEqual(h.run("otp", "import", answers: [pw], stdin: uris), 0, h.err)
        XCTAssertTrue(h.err.contains("既存の項目に入れた: GitHub"), h.err)
        XCTAssertTrue(h.err.contains("新しく作った: Dummy Forum"), h.err)
        XCTAssertEqual(h.run("get", "GitHub", "--field", "otp", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.trimmingCharacters(in: .newlines).count, 6)
        XCTAssertEqual(h.run("otp", "import", "otpauth://totp/X?secret=JBSWY3DPEHPK3PXP"), 2)
        XCTAssertEqual(h.run("otp", "import", stdin: "dummy text"), 1)
    }

    func testCardsAndIdentitiesStartWithTemplateFields() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy card", "--category", "card", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("名義・カード番号・有効期限・セキュリティコード"), h.err)
        XCTAssertEqual(h.run("set", "Dummy card", "カード番号", answers: [pw], stdin: "4242 4242 4242 4242"), 0, h.err)
        XCTAssertEqual(h.run("set", "Dummy card", "有効期限", answers: [pw], stdin: "12/29"), 0, h.err)
        XCTAssertEqual(h.run("get", "Dummy card", "--field", "カード番号", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.trimmingCharacters(in: .newlines), "4242 4242 4242 4242")

        XCTAssertEqual(h.run("add", "Dummy home", "--category", "identity", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.err.contains("姓・名・メール"), h.err)
        XCTAssertEqual(h.run("add", "Bad", "--category", "dummy-kind"), 2)
    }

    func testDatabaseItemsGiveConnectionURL() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Dummy DB", "--category", "db", "--username", "dummy-user", answers: [pw], stdin: "dummy-pass@x"), 0, h.err)
        XCTAssertTrue(h.err.contains("種類・ホスト・ポート・データベース名"), h.err)
        XCTAssertEqual(h.run("set", "Dummy DB", "ホスト", answers: [pw], stdin: "db.example.com"), 0, h.err)
        XCTAssertEqual(h.run("set", "Dummy DB", "ポート", answers: [pw], stdin: "5432"), 0, h.err)
        XCTAssertEqual(h.run("set", "Dummy DB", "データベース名", answers: [pw], stdin: "dummy_db"), 0, h.err)
        XCTAssertEqual(h.run("get", "Dummy DB", "--field", "connection-url", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.trimmingCharacters(in: .newlines), "postgres://dummy-user:dummy-pass%40x@db.example.com:5432/dummy_db")
        XCTAssertEqual(h.run("add", "Dummy Wi-Fi", "--category", "wifi", answers: [pw], stdin: "dummy-wifi-pass"), 0, h.err)
        XCTAssertTrue(h.err.contains("ネットワーク名・セキュリティ"), h.err)
    }

    func testEnvMountTurnsDotEnvIntoPipe() throws {
        let h = try initialized()
        let path = h.directory.appendingPathComponent(".env").path
        FileManager.default.createFile(atPath: path, contents: Data("GITHUB_TOKEN=ghp_dummy0000000000000000000000000000000000\nPORT=3000\n".utf8))
        XCTAssertEqual(h.run("env", "mount", path), 2)
        XCTAssertTrue(h.err.contains("GITHUB_TOKEN"), h.err)
        XCTAssertEqual(EnvMountFile.kind(of: path), .regular)

        XCTAssertEqual(h.run("env", "mount", path, "--item", "myapp", answers: [pw]), 0, h.err)
        XCTAssertEqual(EnvMountFile.kind(of: path), .pipe)
        XCTAssertEqual(h.run("get", "myapp", "--field", "GITHUB_TOKEN", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out.trimmingCharacters(in: .newlines), "ghp_dummy0000000000000000000000000000000000")
        XCTAssertEqual(h.run("env", "mount", path, "--item", "myapp"), 2)
        XCTAssertEqual(h.run("import-env", path, "--item", "other"), 2)

        XCTAssertEqual(h.run("env", "ls"), 0, h.err)
        XCTAssertEqual(h.out, "\(EnvMountFile.standardPath(path))\tパイプ\n")
        let list = try Data(contentsOf: h.directory.appendingPathComponent(EnvMountList.fileName))
        XCTAssertFalse(String(decoding: list, as: UTF8.self).contains("ghp_"))

        XCTAssertEqual(h.run("env", "unmount", path, answers: [pw]), 0, h.err)
        XCTAssertEqual(EnvMountFile.kind(of: path), .regular)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "GITHUB_TOKEN=pm://myapp/GITHUB_TOKEN\nPORT=pm://myapp/PORT\n")
        XCTAssertEqual(h.run("env", "unmount", path, answers: [pw]), 2)
        XCTAssertEqual(h.run("env", "bogus"), 2)
    }

    func testSignInWithItemsAreGroupedByAccount() throws {
        let h = try initialized()
        XCTAssertEqual(h.run("add", "Notion", "--sign-in-with", "google:dummy@gmail.com", "--url", "https://notion.so", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Figma", "--sign-in-with", "google:dummy@gmail.com", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Music", "--sign-in-with", "apple:dummy@icloud.com", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.run("add", "Bad", "--sign-in-with", "dummy-provider:x"), 2)
        XCTAssertEqual(h.run("add", "Bad", "--category", "note", "--sign-in-with", "google:x"), 2)

        XCTAssertEqual(h.run("sign-ins", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "Apple（dummy@icloud.com）\n  Music\t\nGoogle（dummy@gmail.com）\n  Figma\t\n  Notion\thttps://notion.so\n")
        XCTAssertEqual(h.run("sign-ins", "apple", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "Apple（dummy@icloud.com）\n  Music\t\n")
    }

    func testShellPluginsPassTokensToKnownCLIs() throws {
        let h = try initialized()
        let configURL = h.directory.appendingPathComponent("plugins.json")
        XCTAssertEqual(h.run("set", "GitHub", "password", "--create", answers: [pw], stdin: "dummy-gh-plugin"), 0, h.err)

        XCTAssertEqual(h.run("plugin", "init", "gh", "--item", "Missing", answers: [pw]), 2)
        XCTAssertTrue(h.err.contains("pm://Missing/password"), h.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
        XCTAssertEqual(h.run("plugin", "init", "gh", "--item", "GitHub", "--field", "NOPE=password"), 2)
        XCTAssertEqual(h.run("plugin", "init", "dummy-cli", "--item", "GitHub"), 2)

        XCTAssertEqual(h.run("plugin", "init", "gh", "--item", "GitHub", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.out, "eval \"$(pm plugin aliases)\"\n")
        let saved = try String(contentsOf: configURL, encoding: .utf8)
        XCTAssertTrue(saved.contains("pm://GitHub/password"))
        XCTAssertFalse(saved.contains("dummy-gh-plugin"))
        let attributes = try FileManager.default.attributesOfItem(atPath: configURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        XCTAssertEqual(h.run("plugin", "aliases"), 0)
        XCTAssertEqual(h.out, "alias gh='pm plugin run -- gh'\n")
        XCTAssertEqual(h.run("plugin", "list"), 0)
        XCTAssertTrue(h.out.contains("gh\tGitHub CLI\tGH_TOKEN=pm://GitHub/password\n"), h.out)
        XCTAssertTrue(h.out.contains("aws\tAWS CLI\t未設定（AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY）\n"), h.out)

        h.processEnvironment["OTHER"] = "pm://GitHub/password"
        XCTAssertEqual(h.run("plugin", "run", "--", "gh", "pr", "list", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.runner.command, ["gh", "pr", "list"])
        XCTAssertEqual(h.runner.environment["GH_TOKEN"], "dummy-gh-plugin")
        XCTAssertNil(h.runner.environment["OTHER"])
        XCTAssertEqual(h.runner.environment["PATH"], "/usr/bin")

        XCTAssertEqual(h.run("plugin", "run", "--", "/opt/homebrew/bin/gh", "auth", "status", answers: [pw]), 0, h.err)
        XCTAssertEqual(h.runner.environment["GH_TOKEN"], "dummy-gh-plugin")

        XCTAssertEqual(h.run("plugin", "run", "--", "aws", "s3", "ls"), 0, h.err)
        XCTAssertEqual(h.runner.command, ["aws", "s3", "ls"])
        XCTAssertNil(h.runner.environment["AWS_SECRET_ACCESS_KEY"])

        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-from-app"]))
        h.agent = agent
        XCTAssertEqual(h.run("plugin", "run", "--", "gh", "repo", "view"), 0, h.err)
        XCTAssertEqual(h.runner.environment["GH_TOKEN"], "dummy-from-app")
        XCTAssertEqual(agent.requests.last?.command, "pm plugin run gh repo view")
        XCTAssertEqual(agent.requests.last?.references, ["pm://GitHub/password"])
        h.agent = nil

        XCTAssertEqual(h.run("plugin", "clear", "gh"), 0, h.err)
        XCTAssertEqual(h.run("plugin", "aliases"), 0)
        XCTAssertEqual(h.out, "")
        XCTAssertEqual(h.run("plugin", "run", "--", "gh", "pr", "list"), 0, h.err)
        XCTAssertNil(h.runner.environment["GH_TOKEN"])

        try Data("{".utf8).write(to: configURL)
        XCTAssertEqual(h.run("plugin", "run", "--", "gh", "pr", "list"), 2)
        XCTAssertTrue(h.err.contains("plugins.json"), h.err)
        XCTAssertEqual(h.run("plugin"), 2)
    }

    func testScanFindsPlaintextTokensAndMatchesTheVault() throws {
        let h = try initialized()
        let project = h.directory.appendingPathComponent("proj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let token = "dummy-ghp_0123456789abcdefghijABCDEFGHIJ012345"
        try Data("GITHUB_TOKEN=\(token)\nPORT=3000\n".utf8).write(to: project.appendingPathComponent(".env"))

        XCTAssertEqual(h.run("scan", project.path), 0, h.err)
        XCTAssertTrue(h.out.hasSuffix("/proj/.env:1\tGITHUB_TOKEN\tGitHub トークン\tghp_…（40文字）\n"), h.out)
        XCTAssertEqual(h.out.components(separatedBy: "\n").count, 2)
        XCTAssertFalse(h.out.contains("0123456789"))
        XCTAssertTrue(h.err.contains("1個のファイル"), h.err)

        XCTAssertEqual(h.run("set", "GitHub", "password", "--create", answers: [pw], stdin: token), 0, h.err)
        XCTAssertEqual(h.run("scan", project.path, "--vault", answers: [pw]), 0, h.err)
        XCTAssertTrue(h.out.hasSuffix("\t保管庫の「GitHub」と同じ値\n"), h.out)

        try Data("PORT=3000\n".utf8).write(to: project.appendingPathComponent(".env"))
        XCTAssertEqual(h.run("scan", project.path, "--vault"), 0, h.err)
        XCTAssertEqual(h.out, "")
        XCTAssertTrue(h.err.contains("見つからなかった"), h.err)
        XCTAssertEqual(h.run("scan", project.appendingPathComponent("missing").path), 2)
    }

    func testUsageErrors() throws {
        let h = try Harness()
        XCTAssertEqual(h.run("nope"), 2)
        XCTAssertEqual(h.run("get"), 2)
        XCTAssertEqual(h.run("gen", "--bogus"), 2)
        XCTAssertEqual(h.run("ls", answers: [pw]), 1)
        XCTAssertTrue(h.err.contains("保管庫がない"))
    }

    func testArguments() throws {
        let parsed = try parseArguments(["a", "--x=1", "--x", "2", "--f", "--", "--y"], values: ["x"], flags: ["f"])
        XCTAssertEqual(parsed.positionals, ["a"])
        XCTAssertEqual(parsed.all("x"), ["1", "2"])
        XCTAssertTrue(parsed.has("f"))
        XCTAssertEqual(parsed.afterDoubleDash, ["--y"])
        XCTAssertThrowsError(try parseArguments(["--x"], values: ["x"]))
    }

    func testMasker() {
        var masker = OutputMasker(secrets: ["dummy-secret", "ab"])
        var out = Data()
        out.append(masker.feed(Data("line dummy-sec".utf8)))
        out.append(masker.feed(Data("ret end\nab\n".utf8)))
        out.append(masker.finish())
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "line <concealed by pm> end\nab\n")
    }
}
