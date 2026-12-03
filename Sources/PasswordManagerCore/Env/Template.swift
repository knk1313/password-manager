import Foundation

public enum TemplateError: Error, Equatable, LocalizedError {
    case unclosed(line: Int)
    case malformed(String, line: Int)

    public var errorDescription: String? {
        switch self {
        case .unclosed(let line): return "\(line)行目の {{ が閉じていない"
        case .malformed(let text, let line): return "\(line)行目の参照が読めない: \(text)"
        }
    }
}

public struct Template: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case text(String)
        case reference(SecretReference)
    }

    let parts: [Part]

    public init(parsing text: String) throws {
        var parts: [Part] = []
        var rest = Substring(text)
        var line = 1
        while let open = rest.range(of: "{{") {
            let before = rest[..<open.lowerBound]
            line += before.filter { $0 == "\n" }.count
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else {
                throw TemplateError.unclosed(line: line)
            }
            let inner = afterOpen[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            if SecretReference.isReference(inner) {
                guard !inner.contains(where: { $0.isWhitespace }),
                      let reference = try? SecretReference(parsing: inner)
                else { throw TemplateError.malformed(inner, line: line) }
                if !before.isEmpty { parts.append(.text(String(before))) }
                parts.append(.reference(reference))
            } else {
                parts.append(.text(String(rest[..<close.upperBound])))
            }
            line += afterOpen[..<close.lowerBound].filter { $0 == "\n" }.count
            rest = afterOpen[close.upperBound...]
        }
        if !rest.isEmpty { parts.append(.text(String(rest))) }
        self.parts = parts
    }

    public var references: [SecretReference] {
        var seen: Set<String> = []
        return parts.compactMap { part in
            guard case .reference(let reference) = part, seen.insert(reference.description).inserted else { return nil }
            return reference
        }
    }

    public func render(_ values: [String: String]) -> String {
        parts.map { part in
            switch part {
            case .text(let text): return text
            case .reference(let reference): return values[reference.description] ?? ""
            }
        }.joined()
    }
}
