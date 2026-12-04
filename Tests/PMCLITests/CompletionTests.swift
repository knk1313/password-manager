import XCTest
@testable import PMCLI

final class CompletionTests: XCTestCase {
    func testHelpAndCompletionListTheSameCommands() {
        let names = Completion.summaries.map(\.name)
        XCTAssertEqual(names.count, Set(names).count)
        XCTAssertEqual(Set(Completion.helpCommands(CLI.help) + ["help"]), Set(names))
        XCTAssertTrue(Set(Completion.subcommands.keys).isSubset(of: Set(names)))
    }

    func testEveryListedCommandIsKnown() throws {
        for name in Completion.summaries.map(\.name) where !["help", "version", "completion"].contains(name) {
            let h = try Harness()
            h.run(name, "--dummy-unknown-flag")
            XCTAssertFalse(h.err.contains("知らないコマンド"), name)
        }
    }

    func testSummariesAndWordsAreSafeToQuote() {
        let unsafe = Set("'\":\\$`")
        for entry in Completion.entries(help: CLI.help) {
            XCTAssertFalse(entry.summary.contains(where: { unsafe.contains($0) }), entry.name)
            for word in entry.words {
                XCTAssertTrue(word.allSatisfy { "abcdefghijklmnopqrstuvwxyz0123456789-".contains($0) }, word)
            }
        }
    }

    func testFlagsComeFromTheHelpText() {
        let flags = Completion.helpFlags(CLI.help)
        XCTAssertEqual(flags["ls"], ["--archived", "--folder", "--category", "--tag", "--favorite", "--json"])
        XCTAssertEqual(flags["gen"], ["--length", "--no-symbols", "--memorable", "--pin", "--rules", "--remember", "--site", "--reveal"])
        XCTAssertTrue(flags["add"]?.contains("--sign-in-with") ?? false)
        XCTAssertNil(flags["run"]?.first(where: { $0 == "--" }))
        XCTAssertEqual(Completion.flags(in: "pm run [--env-file F]... -- CMD"), ["--env-file"])
    }

    func testCompletionPrintsScriptsForEachShell() throws {
        let h = try Harness()
        XCTAssertEqual(h.run("completion", "zsh"), 0, h.err)
        XCTAssertTrue(h.out.hasPrefix("#compdef pm\n"))
        XCTAssertTrue(h.out.contains("    'folder:フォルダを作る・変える・消す'\n"))
        XCTAssertTrue(h.out.contains("    folder) extra=(ls create rename autofill agents rm --no-autofill) ;;\n"))
        XCTAssertTrue(h.out.contains("  compdef _pm pm\n"))
        XCTAssertEqual(h.run("completion", "bash"), 0, h.err)
        XCTAssertTrue(h.out.contains("      ls) candidates=\"--archived --folder --category --tag --favorite --json\" ;;\n"))
        XCTAssertTrue(h.out.hasSuffix("complete -o default -F _pm pm\n"))
        XCTAssertEqual(h.run("completion", "fish"), 0, h.err)
        XCTAssertTrue(h.out.contains("complete -c pm -n __fish_use_subcommand -a ls -d '項目の一覧（値は出さない）'\n"))
        XCTAssertTrue(h.out.contains("complete -c pm -n '__fish_seen_subcommand_from ls' -l tag\n"))
        XCTAssertTrue(h.out.contains("complete -c pm -n '__fish_seen_subcommand_from vault' -a move\n"))
        XCTAssertEqual(h.run("completion"), 2)
        XCTAssertEqual(h.run("completion", "tcsh"), 2)
        XCTAssertTrue(h.err.contains("zsh|bash|fish"))
        XCTAssertTrue(CLI.help.contains("pm completion zsh|bash|fish"))
    }

    func testBashCompletesCommandsSubcommandsAndFlags() throws {
        guard FileManager.default.isExecutableFile(atPath: "/bin/bash") else { throw XCTSkip("bash がない") }
        let script = try XCTUnwrap(Completion.script(shell: "bash", help: CLI.help))
        let checks = [
            ("(pm fol)", 1, "folder"),
            ("(pm ls --ta)", 2, "--tag"),
            ("(pm folder cr)", 2, "create"),
            ("(pm completion z)", 2, "zsh"),
            ("(pm gen --le)", 2, "--length"),
            ("(pm sign)", 1, "sign-ins"),
        ]
        var body = ""
        for (words, index, _) in checks {
            body += "COMP_WORDS=\(words); COMP_CWORD=\(index); _pm; echo \"${COMPREPLY[*]}\"\n"
        }
        let output = try runShell("/bin/bash", arguments: ["-c", script + body])
        XCTAssertEqual(output, checks.map { $0.2 + "\n" }.joined())
    }

    func testScriptsParseInShellsThatAreInstalled() throws {
        let shells: [(path: String, shell: String, arguments: [String])] = [
            ("/bin/zsh", "zsh", ["-n"]),
            ("/usr/bin/zsh", "zsh", ["-n"]),
            ("/usr/bin/fish", "fish", ["--no-execute"]),
            ("/opt/homebrew/bin/fish", "fish", ["--no-execute"]),
        ]
        for shell in shells where FileManager.default.isExecutableFile(atPath: shell.path) {
            let script = try XCTUnwrap(Completion.script(shell: shell.shell, help: CLI.help))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("pm-completion-\(UUID().uuidString)")
            try script.write(to: file, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertNoThrow(try runShell(shell.path, arguments: shell.arguments + [file.path]), shell.path)
        }
    }

    private func runShell(_ path: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "shell", code: Int(process.terminationStatus))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
