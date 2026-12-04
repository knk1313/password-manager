import XCTest
@testable import PasswordManagerCore

final class CodingAgentTests: XCTestCase {
    func testDetectsKnownAgents() {
        XCTAssertNil(CodingAgent.detect(["PATH": "/usr/bin"]))
        XCTAssertEqual(CodingAgent.detect(["CLAUDECODE": "1"]), "Claude Code")
        XCTAssertEqual(CodingAgent.detect(["OPENCODE": "1"]), "OpenCode")
        XCTAssertEqual(CodingAgent.detect(["CODEX_THREAD_ID": "dummy-thread"]), "Codex")
        XCTAssertEqual(CodingAgent.detect(["GEMINI_CLI": "1"]), "Gemini CLI")
        XCTAssertNil(CodingAgent.detect(["GEMINI_CLI": "0"]))
        XCTAssertNil(CodingAgent.detect(["CLAUDECODE": ""]))
    }

    func testPMAgentForcesAndNames() {
        XCTAssertEqual(CodingAgent.detect(["PM_AGENT": "1"]), "AI エージェント")
        XCTAssertEqual(CodingAgent.detect(["PM_AGENT": "my-bot"]), "my-bot")
        XCTAssertEqual(CodingAgent.detect(["PM_AGENT": "my-bot", "CLAUDECODE": "1"]), "my-bot")
        XCTAssertEqual(CodingAgent.detect(["PM_AGENT": "0", "CLAUDECODE": "1"]), "Claude Code")
        XCTAssertNil(CodingAgent.detect(["PM_AGENT": "false"]))
    }
}
