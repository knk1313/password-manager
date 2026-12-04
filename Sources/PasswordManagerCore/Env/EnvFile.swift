import Foundation

public struct EnvVar: Equatable, Sendable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct EnvFileError: Error, Equatable, LocalizedError {
    public let line: Int
    public let reason: String

    public var errorDescription: String? { "\(line)行目: \(reason)" }
}

public enum EnvFile {
    static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, first == "_" || (first.isASCII && CharacterSet.letters.contains(first)) else {
            return false
        }
        return key.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0)) }
    }

    public static func parse(_ text: String) throws -> [EnvVar] {
        var vars: [EnvVar] = []
        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            let lineNumber = index + 1
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count))
            }
            guard let eq = line.firstIndex(of: "=") else {
                throw EnvFileError(line: lineNumber, reason: "KEY=VALUE の形になっていない")
            }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else {
                throw EnvFileError(line: lineNumber, reason: "変数名 \(key) が使えない")
            }
            let raw = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            do {
                vars.append(EnvVar(key: key, value: try parseValue(raw)))
            } catch let failure as ParseFailure {
                throw EnvFileError(line: lineNumber, reason: "\(key): \(failure.reason)")
            }
        }
        return vars
    }

    public static func replacingValues(in text: String, with references: [String: String]) -> String {
        text.components(separatedBy: "\n").map { rawLine -> String in
            let indent = String(rawLine.prefix { $0 == " " || $0 == "\t" })
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { return rawLine }
            var prefix = indent
            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count))
                prefix += "export "
            }
            guard let eq = line.firstIndex(of: "=") else { return rawLine }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard let reference = references[key] else { return rawLine }
            return prefix + key + "=" + reference
        }.joined(separator: "\n")
    }

    static func parseValue(_ raw: String) throws -> String {
        guard let first = raw.first else { return "" }
        if first == "'" {
            let rest = raw.dropFirst()
            guard let end = rest.firstIndex(of: "'") else { throw ParseFailure(reason: "' が閉じていない") }
            return String(rest[..<end])
        }
        if first == "\"" {
            var out = ""
            var iterator = raw.dropFirst().makeIterator()
            while let c = iterator.next() {
                if c == "\"" { return out }
                if c == "\\", let next = iterator.next() {
                    switch next {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    default: out.append(next)
                    }
                } else {
                    out.append(c)
                }
            }
            throw ParseFailure(reason: "\" が閉じていない")
        }
        var value = raw
        if let range = value.range(of: " #") {
            value = String(value[..<range.lowerBound])
        }
        return value.trimmingCharacters(in: .whitespaces)
    }
}

struct ParseFailure: Error {
    let reason: String
}

public struct SecretReference: Equatable, Sendable, CustomStringConvertible {
    public static let scheme = "pm://"

    public var item: String
    public var field: String

    public init(item: String, field: String) {
        self.item = item
        self.field = field
    }

    public static func isReference(_ value: String) -> Bool {
        value.hasPrefix(scheme)
    }

    public init(parsing value: String) throws {
        guard SecretReference.isReference(value) else {
            throw ReferenceError.malformed(value)
        }
        let body = String(value.dropFirst(SecretReference.scheme.count))
        guard let slash = body.lastIndex(of: "/") else {
            throw ReferenceError.malformed(value)
        }
        let item = String(body[..<slash]).removingPercentEncoding ?? ""
        let field = String(body[body.index(after: slash)...]).removingPercentEncoding ?? ""
        guard !item.isEmpty, !field.isEmpty else {
            throw ReferenceError.malformed(value)
        }
        self.item = item
        self.field = field
    }

    public var description: String {
        SecretReference.scheme + SecretReference.encode(item) + "/" + SecretReference.encode(field)
    }

    static func encode(_ text: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let spaces = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(.illegalCharacters)
        var out = ""
        for scalar in text.unicodeScalars {
            if !scalar.isASCII && !spaces.contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else {
                let piece = String(scalar)
                out += piece.addingPercentEncoding(withAllowedCharacters: allowed) ?? piece
            }
        }
        return out
    }

    public func resolve(in contents: VaultContents, at date: Date = Date()) throws -> String {
        let found = try contents.find(item)
        if field.lowercased() == "otp", !found.customFields.contains(where: { $0.label == field }) {
            guard let config = TOTPConfiguration(parsing: found.totp) else {
                throw ReferenceError.fieldNotFound(description)
            }
            return config.code(at: date)
        }
        guard let value = found.value(forField: field) else {
            throw ReferenceError.fieldNotFound(description)
        }
        return value
    }
}

public enum ReferenceError: Error, Equatable, LocalizedError {
    case malformed(String)
    case fieldNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let ref): return "参照の形が違う: \(ref)（pm://項目/フィールド か pm://フォルダ/項目/フィールド）"
        case .fieldNotFound(let ref): return "参照先のフィールドがない: \(ref)"
        }
    }
}
