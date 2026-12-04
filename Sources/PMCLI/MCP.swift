import Foundation
import PasswordManagerCore

struct MCPToolError: Error {
    let message: String
}

struct MCPServer {
    static let protocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]
    static let outputLimit = 40_000
    static let defaultTimeout: TimeInterval = 120
    static let maxTimeout: TimeInterval = 600

    static let instructions = """
    pm keeps the user's passwords and API tokens encrypted on this Mac. Secret values never reach you.
    To use a secret, put a pm:// reference (from list_items) in a .env file or in env, then call run_command. \
    The command gets the real values, and any value that shows up in its output is replaced with <concealed by pm>.
    Never ask the user to paste a secret into the chat: when you need a new secret, call ask_user_for_secret. \
    When you need a new random password or token (for a local database, a webhook signing key), call generate_secret. \
    If a .env still holds plain secrets (see env_status), call import_env: it moves the values into pm and rewrites the file with references, without showing you the values.
    The Password Manager app asks the user to approve access with Touch ID; if it is locked or closed, ask the user to open and unlock it.
    """

    var cli: CLI

    init(cli base: CLI) {
        var cli = base
        cli.env.writeOut = { _ in }
        cli.env.prompt = { _ in
            throw UsageError(message: "Password Manager アプリが開いていないかロック中。アプリを開いて解錠してから、もう一度呼ぶ（pm mcp はマスターパスワードを聞かない）")
        }
        if CodingAgent.detect(cli.env.processEnvironment) == nil {
            cli.env.processEnvironment[CodingAgent.variable] = "MCP クライアント"
        }
        self.cli = cli
    }

    mutating func handle(_ line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            return MCPServer.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        guard let message = parsed as? [String: Any] else {
            return MCPServer.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32600, "message": "Invalid Request"]])
        }
        guard let method = message["method"] as? String, let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            result = initialize(params)
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": MCPServer.tools]
        case "tools/call":
            guard let name = params["name"] as? String else {
                return MCPServer.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Missing tool name"]])
            }
            guard MCPServer.tools.contains(where: { $0["name"] as? String == name }) else {
                return MCPServer.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool: \(name)"]])
            }
            result = call(name, arguments: params["arguments"] as? [String: Any] ?? [:])
        default:
            return MCPServer.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
        return MCPServer.encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    mutating func initialize(_ params: [String: Any]) -> [String: Any] {
        let requested = params["protocolVersion"] as? String ?? ""
        let version = MCPServer.protocolVersions.contains(requested) ? requested : MCPServer.protocolVersions[0]
        if let client = params["clientInfo"] as? [String: Any], let name = client["name"] as? String,
           !name.isEmpty, cli.env.processEnvironment[CodingAgent.variable] == "MCP クライアント" {
            cli.env.processEnvironment[CodingAgent.variable] = name
        }
        return [
            "protocolVersion": version,
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "pm", "version": cli.env.version],
            "instructions": MCPServer.instructions,
        ]
    }

    func call(_ name: String, arguments: [String: Any]) -> [String: Any] {
        do {
            let text: String
            switch name {
            case "list_items": text = try listItems(arguments)
            case "run_command": text = try runCommand(arguments)
            case "ask_user_for_secret": text = try askUser(arguments)
            case "save_secret": text = try saveSecret(arguments)
            case "import_env": text = try importEnv(arguments)
            case "generate_secret": text = try generateSecret(arguments)
            default: text = try envStatus(arguments)
            }
            return ["content": [["type": "text", "text": text]], "isError": false]
        } catch {
            return ["content": [["type": "text", "text": MCPServer.describe(error)]], "isError": true]
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let error as MCPToolError: return error.message
        case let error as UsageError: return error.message
        case let error as CodingAgentRefusal: return error.message
        default: return error.localizedDescription
        }
    }

    struct ListedField: Encodable {
        var label: String
        var reference: String
    }

    struct Listed: Encodable {
        var id: String
        var title: String
        var category: String
        var username: String
        var folder: String
        var tags: [String]
        var urls: [String]
        var fields: [ListedField]
    }

    func listItems(_ arguments: [String: Any]) throws -> String {
        let contents = try cli.metadataContents(command: "pm mcp list_items")
        let search = SearchQuery(arguments["query"] as? String ?? "")
        let items = contents.activeItems.filter(search.matches).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let rows: [Listed] = items.map { item in
            Listed(
                id: item.id.uuidString.lowercased(), title: item.title, category: item.category.rawValue,
                username: item.username, folder: contents.folderName(of: item), tags: item.tags, urls: item.urls,
                fields: contents.referenceFields(for: item).map { field in
                    ListedField(label: field.label, reference: contents.reference(for: item, field: field.field).description)
                }
            )
        }
        return try MCPServer.pretty(rows)
    }

    func runCommand(_ arguments: [String: Any]) throws -> String {
        guard let command = arguments["command"] as? [String], let executable = command.first, !executable.isEmpty else {
            throw MCPToolError(message: "command must be a non-empty array of strings, e.g. [\"npm\", \"test\"]")
        }
        let directory = arguments["cwd"] as? String
        var environment = cli.env.processEnvironment
        var envFiles: [String] = []
        if let one = arguments["env_file"] as? String {
            envFiles = [one]
        } else if let many = arguments["env_file"] as? [String] {
            envFiles = many
        } else if arguments["env_file"] != nil {
            throw MCPToolError(message: "env_file must be a path or an array of paths")
        }
        for file in envFiles {
            let path = (file.hasPrefix("/") || directory == nil) ? file : (directory! as NSString).appendingPathComponent(file)
            do {
                for variable in try EnvFile.parse(cli.env.readFile(path)) {
                    environment[variable.key] = variable.value
                }
            } catch let error as EnvFileError {
                throw MCPToolError(message: "\(path): \(error.localizedDescription)")
            } catch {
                throw MCPToolError(message: "\(path) を読めない: \(error.localizedDescription)")
            }
        }
        if let extra = arguments["env"] {
            guard let pairs = extra as? [String: String] else { throw MCPToolError(message: "env must map names to strings") }
            environment.merge(pairs) { _, new in new }
        }
        var timeout = MCPServer.defaultTimeout
        if let seconds = MCPServer.number(arguments["timeout_seconds"]) {
            timeout = min(max(seconds, 1), MCPServer.maxTimeout)
        }
        let (resolved, secrets) = try cli.resolvedEnvironment(environment, label: "pm mcp run_command " + command.joined(separator: " "))
        let captured = try cli.env.runner.capture(command, environment: resolved, directory: directory, timeout: timeout)
        var masker = OutputMasker(secrets: secrets)
        var output = masker.feed(captured.output)
        output.append(masker.finish())
        var lines = ["exit_code: \(captured.exitCode)"]
        if captured.timedOut { lines.append("timed_out: true (stopped after \(Int(timeout)) seconds)") }
        if captured.output.count >= CapturedOutput.limit { lines.append("note: output was cut at \(CapturedOutput.limit) bytes") }
        lines.append("output:")
        lines.append(MCPServer.shorten(String(decoding: output, as: UTF8.self)))
        return lines.joined(separator: "\n")
    }

    func target(_ arguments: [String: Any]) throws -> SecretReference {
        guard let item = arguments["item"] as? String, !item.isEmpty, let field = arguments["field"] as? String, !field.isEmpty else {
            throw MCPToolError(message: "item and field are required, e.g. {\"item\": \"Stripe\", \"field\": \"STRIPE_SECRET_KEY\"}")
        }
        return SecretReference(item: item, field: field)
    }

    func askUser(_ arguments: [String: Any]) throws -> String {
        let reference = try target(arguments)
        let stored = try cli.askThroughApp(reference, note: arguments["reason"] as? String, command: "pm mcp ask_user_for_secret \(reference.item) \(reference.field)")
        return "The user entered the value in the Password Manager app and it was saved. Use this reference: \(stored)"
    }

    func saveSecret(_ arguments: [String: Any]) throws -> String {
        let reference = try target(arguments)
        guard let value = arguments["value"] as? String, !value.isEmpty else { throw MCPToolError(message: "value is required") }
        guard try cli.storeThroughApp(value, reference: reference, create: true, command: "pm mcp save_secret \(reference.item) \(reference.field)") else {
            throw UsageError(message: "Password Manager アプリが開いていないかロック中。アプリを開いて解錠してから、もう一度呼ぶ")
        }
        return "Saved. Use this reference instead of the value: \(reference.description)"
    }

    func generateSecret(_ arguments: [String: Any]) throws -> String {
        let reference = try target(arguments)
        var length: String?
        if let value = arguments["length"] {
            guard let number = MCPServer.number(value) else { throw MCPToolError(message: "length must be a number") }
            length = String(Int(number))
        }
        let value = try CLI.generatedSecret(length: length, symbols: arguments["symbols"] as? Bool ?? true)
        guard try cli.storeThroughApp(value, reference: reference, create: true, command: "pm mcp generate_secret \(reference.item) \(reference.field)") else {
            throw UsageError(message: "Password Manager アプリが開いていないかロック中。アプリを開いて解錠してから、もう一度呼ぶ")
        }
        return "Generated a random value and saved it. Use this reference instead of the value: \(reference.description)"
    }

    struct EnvEntry: Encodable {
        var key: String
        var status: String
        var reference: String?
        var looksLike: String?

        enum CodingKeys: String, CodingKey {
            case key, status, reference
            case looksLike = "looks_like"
        }
    }

    struct EnvReport: Encodable {
        var path: String
        var variables: [EnvEntry]
        var advice: String?
    }

    func envStatus(_ arguments: [String: Any]) throws -> String {
        guard let path = arguments["path"] as? String, !path.isEmpty else {
            throw MCPToolError(message: "path is required, e.g. \".env\"")
        }
        let text: String
        do {
            text = try cli.env.readFile(path)
        } catch {
            throw MCPToolError(message: "\(path) を読めない: \(error.localizedDescription)")
        }
        let variables: [EnvVar]
        do {
            variables = try EnvFile.parse(text)
        } catch let error as EnvFileError {
            throw MCPToolError(message: "\(path): \(error.localizedDescription)")
        }
        var kinds: [String: String] = [:]
        for finding in SecretScanner.scan(text: text, path: path) where kinds[finding.key] == nil {
            kinds[finding.key] = finding.kind
        }
        let entries: [EnvEntry] = variables.map { variable in
            if SecretReference.isReference(variable.value) {
                return EnvEntry(key: variable.key, status: "reference", reference: variable.value)
            }
            if variable.value.isEmpty {
                return EnvEntry(key: variable.key, status: "empty")
            }
            return EnvEntry(key: variable.key, status: "plain", looksLike: kinds[variable.key])
        }
        let leaking = entries.filter { $0.looksLike != nil }.map(\.key)
        let advice: String? = leaking.isEmpty ? nil :
            "\(leaking.joined(separator: ", ")) look like plain secrets. Call import_env with this path and an item name to move the values into pm and replace them with pm:// references."
        return try MCPServer.pretty(EnvReport(path: path, variables: entries, advice: advice))
    }

    func importEnv(_ arguments: [String: Any]) throws -> String {
        guard let path = arguments["path"] as? String, !path.isEmpty, let item = arguments["item"] as? String, !item.isEmpty else {
            throw MCPToolError(message: "path and item are required, e.g. {\"path\": \".env\", \"item\": \"myapp\"}")
        }
        let force = arguments["force"] as? Bool ?? false
        let imported: CLI.ImportedEnv
        do {
            imported = try cli.importEnv(path, into: item, force: force, write: true, command: "pm mcp import_env \(path)")
        } catch let error as EnvFileError {
            throw MCPToolError(message: "\(path): \(error.localizedDescription)")
        }
        guard !imported.stored.isEmpty else { return "\(path) has no plain values to move. Nothing changed." }
        let lines = imported.stored.map { "\($0)=\(imported.references[$0] ?? "")" }
        return "Moved \(imported.stored.count) values into pm and rewrote \(path) with references:\n" + lines.joined(separator: "\n")
    }

    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        return nil
    }

    static func shorten(_ text: String) -> String {
        guard text.count > outputLimit else { return text }
        let head = text.prefix(outputLimit / 4)
        let tail = text.suffix(outputLimit * 3 / 4)
        return "\(head)\n…（\(text.count - head.count - tail.count) 文字省略）…\n\(tail)"
    }

    static func pretty<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return #"{"error":{"code":-32603,"message":"Internal error"},"id":null,"jsonrpc":"2.0"}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    static let tools: [[String: Any]] = [
        [
            "name": "list_items",
            "title": "List pm items",
            "description": "List the items in the user's pm vault with their pm:// references. Values are never included. Use a reference in a .env file or in run_command's env.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Words to match against titles, usernames, URLs, tags and folders"],
                ],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "run_command",
            "title": "Run a command with secrets",
            "description": "Run a command with pm:// references in its environment resolved to real values. Secret values in the output are replaced with <concealed by pm>. stdin is empty, stdout and stderr are combined. The user approves vault access in the Password Manager app.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "command": ["type": "array", "items": ["type": "string"], "minItems": 1, "description": "Program and arguments, e.g. [\"npm\", \"test\"]. No shell is used; wrap in [\"sh\", \"-c\", \"...\"] if you need one."],
                    "env_file": ["type": "array", "items": ["type": "string"], "description": ".env files to load, relative to cwd. Values may be pm:// references."],
                    "env": ["type": "object", "additionalProperties": ["type": "string"], "description": "Extra variables. Values may be pm:// references."],
                    "cwd": ["type": "string", "description": "Working directory"],
                    "timeout_seconds": ["type": "number", "description": "Stop the command after this many seconds (default 120, max 600)"],
                ],
                "required": ["command"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "openWorldHint": true],
        ],
        [
            "name": "ask_user_for_secret",
            "title": "Ask the user for a secret",
            "description": "Ask the user to type a secret (an API key, a token) into the Password Manager app. The value is saved in pm and never reaches you; you get its pm:// reference to put in .env. Use this instead of asking the user to paste a secret into the chat.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "item": ["type": "string", "description": "Item title, e.g. Stripe. A new API credential item is made if it does not exist."],
                    "field": ["type": "string", "description": "Field name, usually the environment variable name, e.g. STRIPE_SECRET_KEY"],
                    "reason": ["type": "string", "description": "One sentence shown to the user about why the secret is needed"],
                ],
                "required": ["item", "field"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "openWorldHint": false],
        ],
        [
            "name": "save_secret",
            "title": "Save a secret",
            "description": "Save a secret you already have (for example one a command just created) into pm, and get its pm:// reference. Overwriting an existing value asks the user with Touch ID; the old value stays in the item's history.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "item": ["type": "string", "description": "Item title. A new API credential item is made if it does not exist."],
                    "field": ["type": "string", "description": "Field name, usually the environment variable name"],
                    "value": ["type": "string", "description": "The secret value"],
                ],
                "required": ["item", "field", "value"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "openWorldHint": false],
        ],
        [
            "name": "generate_secret",
            "title": "Generate a secret",
            "description": "Make a new random password or token, save it in pm, and get its pm:// reference. The value never reaches you. Use it for passwords you set up yourself, such as a local database password or a signing key, then pass the reference to run_command.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "item": ["type": "string", "description": "Item title. A new API credential item is made if it does not exist."],
                    "field": ["type": "string", "description": "Field name, usually the environment variable name, e.g. POSTGRES_PASSWORD"],
                    "length": ["type": "number", "description": "Length, 8 to 100 (default 32)"],
                    "symbols": ["type": "boolean", "description": "Include symbols such as - _ . ! (default true). Turn off for values that go into URLs."],
                ],
                "required": ["item", "field"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "openWorldHint": false],
        ],
        [
            "name": "env_status",
            "title": "Check a .env file",
            "description": "Report, for each variable in a .env file, whether it is a pm:// reference, empty, or a plain value, and whether a plain value looks like a secret. Values are never included.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Path to the .env file"],
                ],
                "required": ["path"],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "import_env",
            "title": "Move .env secrets into pm",
            "description": "Store every plain value in a .env file in one pm item (one field per variable) and rewrite the file in place with pm:// references. Comments and other lines stay. Values are never included in the result. Fails without changing anything if a field already exists, unless force is true.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Path to the .env file"],
                    "item": ["type": "string", "description": "Item title to store the values in, e.g. the project name. Made if it does not exist."],
                    "force": ["type": "boolean", "description": "Overwrite fields that already exist (the user approves with Touch ID)"],
                ],
                "required": ["path", "item"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "openWorldHint": false],
        ],
    ]
}

extension CLI {
    func cmdMCP(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty, parsed.afterDoubleDash == nil else { throw UsageError(message: "使い方: pm mcp") }
        var server = MCPServer(cli: self)
        while let line = env.readLine() {
            if let reply = server.handle(line) {
                env.writeOut(reply + "\n")
            }
        }
    }
}
