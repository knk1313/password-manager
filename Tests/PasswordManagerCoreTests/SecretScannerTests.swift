import XCTest
@testable import PasswordManagerCore

final class SecretScannerTests: XCTestCase {
    let github = "dummy-ghp_0123456789abcdefghijABCDEFGHIJ012345"
    let aws = "dummy-AKIADUMMYKEY00000000"
    let openai = "dummy-sk-proj-abcdefghijklmnopqrstuvwxyz"
    let npm = "dummy-npm_0123456789abcdefghijABCDEFGHIJ012345"
    let dbPassword = "dummy-db-pass-42"

    func testFindsKnownTokensAndSecretNames() {
        let text = """
        # GITHUB_TOKEN=\(github)
        GITHUB_TOKEN=\(github)
        export OPENAI_API_KEY="\(openai)"
        AWS_ACCESS_KEY_ID=\(aws)
        DB_PASSWORD=\(dbPassword)
        API_TOKEN=changeme
        SECRET_KEY=${SECRET}
        SHORT_TOKEN=dummy
        PORT=3000
        REFERENCE_TOKEN=pm://GitHub/password
        not a line
        """
        let findings = SecretScanner.scan(text: text, path: "/proj/.env")
        XCTAssertEqual(findings.map(\.key), ["GITHUB_TOKEN", "OPENAI_API_KEY", "AWS_ACCESS_KEY_ID", "DB_PASSWORD"])
        XCTAssertEqual(findings.map(\.line), [2, 3, 4, 5])
        XCTAssertEqual(findings.map(\.kind), ["GitHub トークン", "OpenAI API キー", "AWS アクセスキー", SecretScanner.nameKind])
        XCTAssertEqual(findings[0].hint, "ghp_…（40文字）")
        XCTAssertEqual(findings[1].hint, "sk-proj-…（34文字）")
        XCTAssertEqual(findings[2].hint, "AKIA…（20文字）")
        XCTAssertEqual(findings[3].hint, "…（\(dbPassword.count)文字）")
        for finding in findings {
            XCTAssertFalse(finding.hint.contains("0123456789"))
            XCTAssertFalse(finding.hint.contains("db-pass"))
        }
    }

    func testExampleFilesOnlyReportRealLookingTokens() {
        let text = "DB_PASSWORD=\(dbPassword)\nGITHUB_TOKEN=\(github)\n"
        let findings = SecretScanner.scan(text: text, path: "/proj/.env.example")
        XCTAssertEqual(findings.map(\.key), ["GITHUB_TOKEN"])
    }

    func testReadsNpmrcTokens() {
        let text = "//registry.npmjs.org/:_authToken=\(npm)\n//npm.example.com/:_authToken=${NPM_TOKEN}\n; comment\n"
        let findings = SecretScanner.scan(text: text, path: "/proj/.npmrc")
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.kind, "npm トークン")
        XCTAssertEqual(findings.first?.key, "//registry.npmjs.org/:_authToken")
    }

    func testCandidateFiles() {
        for name in [".env", ".env.local", ".env.production", "app.env", ".npmrc"] {
            XCTAssertTrue(SecretScanner.isCandidateFile(name), name)
        }
        for name in ["env", "README.md", "environment.ts", ".envrc", "config.yml"] {
            XCTAssertFalse(SecretScanner.isCandidateFile(name), name)
        }
    }

    func testScansAFolderAndSkipsDependenciesAndLinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pm-scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("proj")
        func write(_ path: String, _ text: String) throws {
            let url = project.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try write(".env", "GITHUB_TOKEN=\(github)\n")
        try write("sub/app.env", "DB_PASSWORD=\(dbPassword)\n")
        try write("node_modules/pkg/.env", "GITHUB_TOKEN=\(github)\n")
        try write(".git/.env", "GITHUB_TOKEN=\(github)\n")
        try write("README.md", "GITHUB_TOKEN=\(github)\n")
        try write("big/.env", "GITHUB_TOKEN=\(github)\n" + String(repeating: "#", count: SecretScanner.maxFileBytes))
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("GITHUB_TOKEN=\(github)\n".utf8).write(to: outside.appendingPathComponent(".env"))
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("link"), withDestinationURL: outside)

        let result = SecretScanner.scan(directory: project)
        XCTAssertEqual(result.findings.map { ($0.path as NSString).lastPathComponent }, [".env", "app.env"])
        XCTAssertEqual(result.filesScanned, 2)
        XCTAssertEqual(result.fileCount, 2)
        XCTAssertEqual(result.unreadable.count, 1)
        XCTAssertFalse(result.truncated)

        let single = SecretScanner.scan(directory: project.appendingPathComponent(".env"))
        XCTAssertEqual(single.findings.count, 1)
    }

    func testMatchesValuesAlreadyInTheVault() {
        let contents = VaultContents(items: [
            Item(category: .apiCredential, title: "GitHub", password: github),
            Item(category: .apiCredential, title: "myapp", customFields: [CustomField(label: "DB_PASSWORD", value: dbPassword)]),
            Item(category: .password, title: "Old", password: aws, archivedAt: Date(timeIntervalSince1970: 0)),
        ])
        let findings = SecretScanner.scan(text: "GITHUB_TOKEN=\(github)\nDB_PASSWORD=\(dbPassword)\nAWS_ACCESS_KEY_ID=\(aws)\n", path: "/proj/.env")
        XCTAssertEqual(SecretScanner.vaultMatches(findings, in: contents), ["GitHub", "myapp", nil])
    }
}
