import Foundation

public struct SecretFinding: Equatable, Sendable {
    public let path: String
    public let line: Int
    public let key: String
    public let kind: String
    public let hint: String
    let value: String

    public init(path: String, line: Int, key: String, kind: String, hint: String, value: String) {
        self.path = path
        self.line = line
        self.key = key
        self.kind = kind
        self.hint = hint
        self.value = value
    }
}

public struct SecretScanResult: Equatable, Sendable {
    public var findings: [SecretFinding] = []
    public var filesScanned = 0
    public var unreadable: [String] = []
    public var truncated = false

    public init() {}

    public var fileCount: Int { Set(findings.map(\.path)).count }
}

public enum SecretScanner {
    public static let maxFileBytes = 256 * 1024
    public static let maxEntries = 200_000
    public static let nameKind = "名前が秘密らしい"

    static let skippedDirectories: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", ".build", "build", "dist", "DerivedData", "Pods",
        "vendor", ".venv", "venv", "__pycache__", ".next", ".cache", ".Trash", "Library",
    ]

    static let exampleSuffixes = ["example", "sample", "template", "dist", "defaults"]

    static let secretNameParts = [
        "TOKEN", "SECRET", "PASSWORD", "PASSWD", "API_KEY", "APIKEY", "PRIVATE_KEY", "ACCESS_KEY", "CREDENTIAL",
    ]

    static let patternSources: [(String, String)] = [
        ("GitHub トークン", #"(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}"#),
        ("GitHub トークン", #"github_pat_[A-Za-z0-9_]{60,}"#),
        ("GitLab トークン", #"glpat-[A-Za-z0-9_\-]{20,}"#),
        ("npm トークン", #"npm_[A-Za-z0-9]{36}"#),
        ("AWS アクセスキー", #"(?:AKIA|ASIA)[0-9A-Z]{16}"#),
        ("Slack トークン", #"xox[abprs]-[A-Za-z0-9\-]{10,}"#),
        ("Anthropic API キー", #"sk-ant-[A-Za-z0-9_\-]{20,}"#),
        ("OpenAI API キー", #"sk-(?:proj-)?[A-Za-z0-9_\-]{20,}"#),
        ("Stripe キー", #"(?:sk|rk)_live_[A-Za-z0-9]{20,}"#),
        ("Google API キー", #"AIza[0-9A-Za-z_\-]{35}"#),
        ("Hugging Face トークン", #"hf_[A-Za-z0-9]{30,}"#),
        ("秘密鍵", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
    ]

    static let patterns: [(kind: String, regex: NSRegularExpression)] = patternSources.map { source in
        (kind: source.0, regex: try! NSRegularExpression(pattern: source.1))
    }

    public static func isCandidateFile(_ name: String) -> Bool {
        name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".env") || name == ".npmrc"
    }

    static func isExampleFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        return exampleSuffixes.contains { lower.hasSuffix("." + $0) }
    }

    static func looksLikePlaceholder(_ value: String) -> Bool {
        let lower = value.lowercased()
        if Set(lower).count <= 2 { return true }
        if lower.hasPrefix("<") || lower.hasPrefix("${") || lower.hasPrefix("$(") || lower.hasPrefix("{{") { return true }
        let words = ["changeme", "change_me", "your_", "your-", "xxxx", "example", "placeholder", "replace", "todo", "secret_here", "password_here"]
        return words.contains { lower.contains($0) }
    }

    static func hint(for match: String) -> String {
        let head = match.prefix(11)
        if let separator = head.lastIndex(where: { $0 == "_" || $0 == "-" }), separator != head.startIndex {
            return String(match[...separator]) + "…（\(match.count)文字）"
        }
        return String(match.prefix(4)) + "…（\(match.count)文字）"
    }

    static func splitLine(_ rawLine: String, npmrc: Bool) -> (key: String, value: String)? {
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { return nil }
        if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = line[..<eq].trimmingCharacters(in: .whitespaces)
        let raw = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if npmrc { return key.isEmpty ? nil : (key, raw) }
        guard EnvFile.isValidKey(key), let value = try? EnvFile.parseValue(raw) else { return nil }
        return (key, value)
    }

    public static func scan(text: String, path: String) -> [SecretFinding] {
        let name = (path as NSString).lastPathComponent
        let npmrc = name == ".npmrc"
        let example = isExampleFile(name)
        var findings: [SecretFinding] = []
        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            guard let pair = splitLine(rawLine, npmrc: npmrc),
                  !pair.value.isEmpty, !SecretReference.isReference(pair.value) else { continue }
            let key = pair.key
            let value = pair.value
            let range = NSRange(value.startIndex..., in: value)
            var found = false
            for pattern in patterns {
                guard let match = pattern.regex.firstMatch(in: value, range: range),
                      let matchRange = Range(match.range, in: value) else { continue }
                let token = String(value[matchRange])
                let shown = pattern.kind == "秘密鍵" ? "-----BEGIN …" : hint(for: token)
                findings.append(SecretFinding(path: path, line: index + 1, key: key, kind: pattern.kind, hint: shown, value: value))
                found = true
                break
            }
            if found || example { continue }
            let upper = key.uppercased()
            if value.count >= 8, secretNameParts.contains(where: { upper.contains($0) }), !looksLikePlaceholder(value) {
                findings.append(SecretFinding(path: path, line: index + 1, key: key, kind: nameKind, hint: "…（\(value.count)文字）", value: value))
            }
        }
        return findings
    }

    public static func scanTokens(text: String, path: String) -> [SecretFinding] {
        guard !text.contains("\0") else { return [] }
        var findings: [SecretFinding] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let range = NSRange(line.startIndex..., in: line)
            for pattern in patterns {
                guard let match = pattern.regex.firstMatch(in: line, range: range),
                      let matchRange = Range(match.range, in: line) else { continue }
                let token = String(line[matchRange])
                let lower = token.lowercased()
                if pattern.kind != "秘密鍵", looksLikePlaceholder(token) || lower.contains("dummy") || lower.contains("fake") { continue }
                let shown = pattern.kind == "秘密鍵" ? "-----BEGIN …" : hint(for: token)
                findings.append(SecretFinding(path: path, line: index + 1, key: "-", kind: pattern.kind, hint: shown, value: token))
                break
            }
        }
        return findings
    }

    public static func scanStaged(text: String, path: String) -> [SecretFinding] {
        let name = (path as NSString).lastPathComponent
        return isCandidateFile(name) ? scan(text: text, path: path) : scanTokens(text: text, path: path)
    }

    public static func scan(directory: URL) -> SecretScanResult {
        var result = SecretScanResult()
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        var candidates: [URL] = []
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: directory.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            if EnvMountFile.kind(of: directory.path) == .regular { candidates = [directory] }
        } else if let enumerator = manager.enumerator(at: directory, includingPropertiesForKeys: keys, options: [], errorHandler: { url, _ in
            result.unreadable.append(url.path)
            return true
        }) {
            var seen = 0
            while let url = enumerator.nextObject() as? URL {
                seen += 1
                if seen > maxEntries {
                    result.truncated = true
                    break
                }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true {
                    if values?.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                if values?.isDirectory == true {
                    if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                    continue
                }
                if values?.isRegularFile == true, isCandidateFile(url.lastPathComponent) {
                    candidates.append(url)
                }
            }
        }
        for url in candidates.sorted(by: { $0.path < $1.path }) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= maxFileBytes, let data = try? Data(contentsOf: url) else {
                result.unreadable.append(url.path)
                continue
            }
            result.filesScanned += 1
            result.findings += scan(text: String(decoding: data, as: UTF8.self), path: url.path)
        }
        return result
    }

    public static func vaultMatches(_ findings: [SecretFinding], in contents: VaultContents) -> [String?] {
        var owners: [String: String] = [:]
        for item in contents.items where item.isActive {
            var values = [item.password]
            values += item.customFields.map(\.value)
            for value in values where !value.isEmpty && owners[value] == nil {
                owners[value] = item.title
            }
        }
        return findings.map { owners[$0.value] }
    }
}
