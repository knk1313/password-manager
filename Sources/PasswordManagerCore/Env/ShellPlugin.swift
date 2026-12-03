import Foundation

public struct ShellPluginCredential: Equatable, Sendable {
    public let variable: String
    public let field: String

    public init(variable: String, field: String) {
        self.variable = variable
        self.field = field
    }
}

public struct ShellPlugin: Equatable, Sendable {
    public let name: String
    public let title: String
    public let executables: [String]
    public let credentials: [ShellPluginCredential]

    public init(name: String, title: String, executables: [String], credentials: [ShellPluginCredential]) {
        self.name = name
        self.title = title
        self.executables = executables
        self.credentials = credentials
    }

    static func token(_ name: String, _ title: String, _ variable: String, executables: [String]? = nil) -> ShellPlugin {
        ShellPlugin(name: name, title: title, executables: executables ?? [name],
                    credentials: [ShellPluginCredential(variable: variable, field: "password")])
    }

    public static let all: [ShellPlugin] = [
        token("gh", "GitHub CLI", "GH_TOKEN"),
        token("glab", "GitLab CLI", "GITLAB_TOKEN"),
        ShellPlugin(name: "aws", title: "AWS CLI", executables: ["aws"], credentials: [
            ShellPluginCredential(variable: "AWS_ACCESS_KEY_ID", field: "username"),
            ShellPluginCredential(variable: "AWS_SECRET_ACCESS_KEY", field: "password"),
        ]),
        token("doctl", "DigitalOcean CLI", "DIGITALOCEAN_ACCESS_TOKEN"),
        token("flyctl", "Fly.io CLI", "FLY_API_TOKEN", executables: ["flyctl", "fly"]),
        token("hcloud", "Hetzner Cloud CLI", "HCLOUD_TOKEN"),
        token("wrangler", "Cloudflare Wrangler", "CLOUDFLARE_API_TOKEN"),
        token("heroku", "Heroku CLI", "HEROKU_API_KEY"),
        token("stripe", "Stripe CLI", "STRIPE_API_KEY"),
        token("huggingface-cli", "Hugging Face CLI", "HF_TOKEN", executables: ["huggingface-cli", "hf"]),
        token("openai", "OpenAI CLI", "OPENAI_API_KEY"),
    ]

    public static func named(_ name: String) -> ShellPlugin? {
        all.first { $0.name == name.lowercased() }
    }

    public static func forExecutable(_ command: String) -> ShellPlugin? {
        let base = (command as NSString).lastPathComponent
        return all.first { $0.executables.contains(base) }
    }
}

public enum ShellPluginError: Error, Equatable, LocalizedError {
    case unknownPlugin(String)
    case unknownVariable(String, String)
    case badConfig(String)

    public var errorDescription: String? {
        switch self {
        case .unknownPlugin(let name):
            return "\(name) のプラグインはない（pm plugin list で一覧を出す）"
        case .unknownVariable(let plugin, let variable):
            return "\(plugin) は \(variable) を使わない"
        case .badConfig(let reason):
            return "プラグインの設定ファイルが読めない: \(reason)"
        }
    }
}

public struct ShellPluginConfig: Codable, Equatable, Sendable {
    public static let fileName = "plugins.json"
    public static let maxBytes = 64 * 1024

    public var version: Int
    public var plugins: [String: [String: String]]

    public init() {
        version = 1
        plugins = [:]
    }

    public init(parsing data: Data) throws {
        guard data.count <= ShellPluginConfig.maxBytes else { throw ShellPluginError.badConfig("大きすぎる") }
        let decoded: ShellPluginConfig
        do {
            decoded = try JSONDecoder().decode(ShellPluginConfig.self, from: data)
        } catch {
            throw ShellPluginError.badConfig("JSON の形が違う")
        }
        guard decoded.version == 1 else { throw ShellPluginError.badConfig("版が違う（\(decoded.version)）") }
        for (name, variables) in decoded.plugins {
            guard let plugin = ShellPlugin.named(name), plugin.name == name else {
                throw ShellPluginError.badConfig("知らないプラグイン \(name)")
            }
            let known = Set(plugin.credentials.map(\.variable))
            for (variable, value) in variables {
                guard known.contains(variable) else { throw ShellPluginError.badConfig("\(name) に \(variable) はない") }
                guard (try? SecretReference(parsing: value)) != nil else {
                    throw ShellPluginError.badConfig("\(name) の \(variable) が pm:// の参照ではない")
                }
            }
        }
        self = decoded
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    public static func references(for plugin: ShellPlugin, item: String, fields: [String: String]) throws -> [String: SecretReference] {
        let known = Set(plugin.credentials.map(\.variable))
        for variable in fields.keys where !known.contains(variable) {
            throw ShellPluginError.unknownVariable(plugin.name, variable)
        }
        var references: [String: SecretReference] = [:]
        for credential in plugin.credentials {
            references[credential.variable] = SecretReference(item: item, field: fields[credential.variable] ?? credential.field)
        }
        return references
    }

    public mutating func set(_ plugin: ShellPlugin, references: [String: SecretReference]) {
        plugins[plugin.name] = references.mapValues(\.description)
    }

    @discardableResult
    public mutating func clear(_ plugin: ShellPlugin) -> Bool {
        plugins.removeValue(forKey: plugin.name) != nil
    }

    public func references(for plugin: ShellPlugin) -> [String: SecretReference]? {
        guard let variables = plugins[plugin.name], !variables.isEmpty else { return nil }
        return variables.compactMapValues { try? SecretReference(parsing: $0) }
    }

    public static func aliasLine(for executable: String) -> String {
        "alias \(executable)='pm plugin run -- \(executable)'"
    }

    public var aliases: [String] {
        ShellPlugin.all
            .filter { plugins[$0.name] != nil }
            .flatMap(\.executables)
            .map(ShellPluginConfig.aliasLine(for:))
    }
}
