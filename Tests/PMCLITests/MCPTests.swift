import XCTest
import PasswordManagerCore
@testable import PMCLI

final class MCPTests: XCTestCase {
    func initialized() throws -> Harness {
        let h = try Harness()
        XCTAssertEqual(h.run("init", answers: [pw, pw]), 0, h.err)
        return h
    }

    func request(_ id: Int, _ method: String, _ params: [String: Any] = [:]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params], options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    func serve(_ h: Harness, _ lines: [String]) throws -> [[String: Any]] {
        XCTAssertEqual(h.run(arguments: ["mcp"], stdin: lines.joined(separator: "\n") + "\n"), 0, h.err)
        return try h.out.split(separator: "\n").map { line -> [String: Any] in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }

    func toolText(_ reply: [String: Any]) throws -> (String, Bool) {
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let isError = (result["isError"] as? NSNumber)?.boolValue ?? (result["isError"] as? Bool) ?? false
        return (text, isError)
    }

    let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"dummy-client","version":"1.0"}}}"#

    func testHandshakeAndErrors() throws {
        let h = try Harness()
        let replies = try serve(h, [
            initialize,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            request(2, "tools/list"),
            request(3, "ping"),
            request(4, "resources/list"),
            "{not json",
            request(5, "tools/call", ["name": "dummy_tool", "arguments": [String: Any]()]),
            #"{"jsonrpc":"2.0","id":"six","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#,
        ])
        XCTAssertEqual(replies.count, 7)
        let first = try XCTUnwrap(replies[0]["result"] as? [String: Any])
        XCTAssertEqual(first["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual((first["serverInfo"] as? [String: Any])?["name"] as? String, "pm")
        XCTAssertNotNil((first["capabilities"] as? [String: Any])?["tools"])
        XCTAssertTrue((first["instructions"] as? String)?.contains("pm://") ?? false)
        let tools = try XCTUnwrap((replies[1]["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["list_items", "run_command", "ask_user_for_secret", "save_secret", "generate_secret", "env_status", "import_env"])
        XCTAssertNotNil(replies[2]["result"] as? [String: Any])
        XCTAssertEqual((replies[3]["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((replies[4]["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertEqual((replies[5]["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertEqual(replies[6]["id"] as? String, "six")
        XCTAssertEqual((replies[6]["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual(h.run("mcp", "extra"), 2)
    }

    func testRunCommandResolvesReferencesAndMasksOutput() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, values: ["dummy-mcp-token"]))
        h.agent = agent
        h.files["/proj/.env"] = "TOKEN=pm://API/token\nPORT=3000\n"
        h.runner.captureOutput = "connected with dummy-mcp-token\n"
        h.runner.captureExitCode = 1
        let replies = try serve(h, [
            initialize,
            request(2, "tools/call", ["name": "run_command", "arguments": [
                "command": ["npm", "test"], "env_file": ".env", "cwd": "/proj", "env": ["EXTRA": "dummy-extra"], "timeout_seconds": 5,
            ]]),
        ])
        let (text, isError) = try toolText(replies[1])
        XCTAssertFalse(isError)
        XCTAssertTrue(text.hasPrefix("exit_code: 1\n"), text)
        XCTAssertTrue(text.contains("connected with <concealed by pm>"), text)
        XCTAssertFalse(text.contains("dummy-mcp-token"))
        XCTAssertFalse(h.out.contains("dummy-mcp-token"))
        XCTAssertEqual(h.runner.command, ["npm", "test"])
        XCTAssertEqual(h.runner.directory, "/proj")
        XCTAssertEqual(h.runner.timeout, 5)
        XCTAssertEqual(h.runner.environment["TOKEN"], "dummy-mcp-token")
        XCTAssertEqual(h.runner.environment["PORT"], "3000")
        XCTAssertEqual(h.runner.environment["EXTRA"], "dummy-extra")
        XCTAssertEqual(h.runner.environment["PM_AGENT"], "dummy-client")
        XCTAssertEqual(agent.requests.last?.references, ["pm://API/token"])
        XCTAssertEqual(agent.requests.last?.command, "dummy-client から pm mcp run_command npm test")

        h.processEnvironment["CLAUDECODE"] = "1"
        _ = try serve(h, [initialize, request(2, "tools/call", ["name": "run_command", "arguments": ["command": ["npm", "test"], "env_file": "/proj/.env"]])])
        XCTAssertEqual(agent.requests.last?.command, "Claude Code から pm mcp run_command npm test")
        XCTAssertEqual(h.runner.timeout, 120)
    }

    func testToolErrorsDoNotPromptForThePassword() throws {
        let h = try initialized()
        h.files["/proj/.env"] = "TOKEN=pm://API/token\n"
        let replies = try serve(h, [
            request(1, "tools/call", ["name": "run_command", "arguments": ["command": ["npm"], "env_file": "/proj/.env"]]),
            request(2, "tools/call", ["name": "run_command", "arguments": ["command": [String]()]]),
            request(3, "tools/call", ["name": "env_status", "arguments": ["path": "/proj/missing.env"]]),
            request(4, "tools/call", ["name": "list_items", "arguments": [String: Any]()]),
        ])
        for reply in replies {
            let (text, isError) = try toolText(reply)
            XCTAssertTrue(isError, text)
        }
        XCTAssertTrue(try toolText(replies[0]).0.contains("アプリを開いて解錠"))
        XCTAssertTrue(try toolText(replies[1]).0.contains("non-empty array"))
        XCTAssertTrue(h.runner.command.isEmpty)
    }

    func testListItemsGivesReferencesWithoutValues() throws {
        let h = try initialized()
        var contents = VaultContents()
        contents.add(Item(category: .apiCredential, title: "Dummy API", customFields: [CustomField(label: "API_KEY", value: "dummy-secret-key")]))
        contents.add(Item(category: .apiCredential, title: "Other", customFields: [CustomField(label: "TOKEN", value: "dummy-other")]))
        let agent = FakeAgent(AgentResponse(status: .ok, contents: contents.withoutSecrets()))
        h.agent = agent
        let replies = try serve(h, [request(1, "tools/call", ["name": "list_items", "arguments": ["query": "dummy"]])])
        let (text, isError) = try toolText(replies[0])
        XCTAssertFalse(isError, text)
        XCTAssertTrue(text.contains("pm://Dummy%20API/API_KEY"), text)
        XCTAssertFalse(text.contains("Other"))
        XCTAssertFalse(text.contains("dummy-secret"))
        XCTAssertFalse(text.contains("concealed"))
        XCTAssertEqual(agent.requests.last?.kind, .metadata)
        XCTAssertEqual(agent.requests.last?.command, "MCP クライアント から pm mcp list_items")
    }

    func testEnvStatusReportsKindsWithoutValues() throws {
        let h = try Harness()
        h.files["/proj/.env"] = "API=pm://API/token\nEMPTY=\nPORT=3000\nSERVICE_TOKEN=dummy-plain-token-value\n"
        let replies = try serve(h, [request(1, "tools/call", ["name": "env_status", "arguments": ["path": "/proj/.env"]])])
        let (text, isError) = try toolText(replies[0])
        XCTAssertFalse(isError, text)
        XCTAssertFalse(text.contains("dummy-plain"))
        XCTAssertFalse(text.contains("3000"))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let variables = try XCTUnwrap(report["variables"] as? [[String: Any]])
        XCTAssertEqual(variables.compactMap { $0["status"] as? String }, ["reference", "empty", "plain", "plain"])
        XCTAssertEqual(variables[0]["reference"] as? String, "pm://API/token")
        XCTAssertNil(variables[2]["looks_like"])
        XCTAssertEqual(variables[3]["looks_like"] as? String, SecretScanner.nameKind)
        XCTAssertTrue((report["advice"] as? String)?.contains("import_env") ?? false)
    }

    func testShortenKeepsHeadAndTail() {
        let text = String(repeating: "a", count: 30_000) + String(repeating: "b", count: 30_000)
        let short = MCPServer.shorten(text)
        XCTAssertTrue(short.hasPrefix("aaaa"))
        XCTAssertTrue(short.hasSuffix("bbbb"))
        XCTAssertTrue(short.contains("20000 文字省略"))
        XCTAssertEqual(MCPServer.shorten("dummy"), "dummy")
    }

    func testAskAndSaveGoThroughTheApp() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, values: ["pm://Stripe/STRIPE_KEY"], message: "Stripe を作って STRIPE_KEY を保存した"))
        h.agent = agent
        let replies = try serve(h, [
            initialize,
            request(2, "tools/call", ["name": "ask_user_for_secret", "arguments": ["item": "Stripe", "field": "STRIPE_KEY", "reason": "dummy reason"]]),
            request(3, "tools/call", ["name": "save_secret", "arguments": ["item": "Stripe", "field": "STRIPE_KEY", "value": "dummy-saved"]]),
            request(4, "tools/call", ["name": "save_secret", "arguments": ["item": "Stripe", "field": "STRIPE_KEY"]]),
        ])
        XCTAssertTrue(try toolText(replies[1]).0.contains("pm://Stripe/STRIPE_KEY"))
        XCTAssertEqual(agent.requests[0].kind, .ask)
        XCTAssertEqual(agent.requests[0].name, "dummy reason")
        XCTAssertEqual(agent.requests[0].command, "dummy-client から pm mcp ask_user_for_secret Stripe STRIPE_KEY")
        XCTAssertFalse(try toolText(replies[2]).1)
        XCTAssertEqual(agent.requests[1].kind, .store)
        XCTAssertEqual(agent.requests[1].value, "dummy-saved")
        XCTAssertFalse(h.out.contains("dummy-saved"))
        XCTAssertTrue(try toolText(replies[3]).1)
        XCTAssertEqual(agent.requests.count, 2)

        agent.response = AgentResponse(status: .denied, message: "値は入れられなかった")
        let denied = try serve(h, [request(1, "tools/call", ["name": "ask_user_for_secret", "arguments": ["item": "Stripe", "field": "STRIPE_KEY"]])])
        XCTAssertEqual(try toolText(denied[0]).0, "値は入れられなかった")
        XCTAssertTrue(try toolText(denied[0]).1)
    }

    func testImportEnvMovesValuesWithoutShowingThem() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok, contents: VaultContents()))
        h.agent = agent
        h.files["/proj/.env"] = "# dummy\nSERVICE_TOKEN=dummy-mcp-import\nREF=pm://Other/x\n"
        let replies = try serve(h, [
            initialize,
            request(2, "tools/call", ["name": "import_env", "arguments": ["path": "/proj/.env", "item": "proj"]]),
            request(3, "tools/call", ["name": "import_env", "arguments": ["path": "/proj/.env", "item": "proj"]]),
            request(4, "tools/call", ["name": "import_env", "arguments": ["path": "/proj/.env"]]),
        ])
        let (text, isError) = try toolText(replies[1])
        XCTAssertFalse(isError, text)
        XCTAssertTrue(text.contains("SERVICE_TOKEN=pm://proj/SERVICE_TOKEN"), text)
        XCTAssertFalse(h.out.contains("dummy-mcp-import"))
        XCTAssertEqual(h.files["/proj/.env"], "# dummy\nSERVICE_TOKEN=pm://proj/SERVICE_TOKEN\nREF=pm://Other/x\n")
        XCTAssertEqual(agent.requests.last?.value, "dummy-mcp-import")
        XCTAssertEqual(agent.requests.last?.command, "dummy-client から pm mcp import_env /proj/.env SERVICE_TOKEN")
        XCTAssertTrue(try toolText(replies[2]).0.contains("Nothing changed"))
        XCTAssertTrue(try toolText(replies[3]).1)
    }

    func testGenerateSecretSavesAValueItNeverReturns() throws {
        let h = try initialized()
        let agent = FakeAgent(AgentResponse(status: .ok))
        h.agent = agent
        let replies = try serve(h, [
            initialize,
            request(2, "tools/call", ["name": "generate_secret", "arguments": ["item": "Local DB", "field": "POSTGRES_PASSWORD", "length": 40, "symbols": false]]),
            request(3, "tools/call", ["name": "generate_secret", "arguments": ["item": "Local DB", "field": "X", "length": 3]]),
        ])
        let (text, isError) = try toolText(replies[1])
        XCTAssertFalse(isError, text)
        XCTAssertTrue(text.contains("pm://Local%20DB/POSTGRES_PASSWORD"), text)
        let value = try XCTUnwrap(agent.requests.first?.value)
        XCTAssertEqual(value.count, 40)
        XCTAssertTrue(value.allSatisfy { $0.isLetter || $0.isNumber }, value)
        XCTAssertFalse(h.out.contains(value))
        XCTAssertEqual(agent.requests.first?.kind, .store)
        XCTAssertEqual(agent.requests.first?.create, true)
        XCTAssertTrue(try toolText(replies[2]).1)
        XCTAssertEqual(agent.requests.count, 1)
    }
}
