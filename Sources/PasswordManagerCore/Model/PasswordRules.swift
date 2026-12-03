import Foundation

public struct PasswordRulesError: Error, Equatable, CustomStringConvertible {
    public let description: String
}

public struct PasswordRules: Equatable, Sendable {
    public var required: [String] = []
    public var allowed: [String] = []
    public var minLength: Int?
    public var maxLength: Int?
    public var maxConsecutive: Int?

    public static let defaultLength = 24

    static let classes: [String: String] = {
        let upper = "ABCDEFGHJKLMNPQRSTUVWXYZ"
        let lower = "abcdefghijkmnopqrstuvwxyz"
        let digit = "23456789"
        let special = "-~!@#$%^&*_+=`|(){}[]:;\"'<>,.?/"
        let printable = upper + lower + digit + special
        return ["upper": upper, "lower": lower, "digit": digit, "special": special, "ascii-printable": printable, "unicode": printable]
    }()

    static let defaultSets: [String] = [
        "abcdefghijkmnopqrstuvwxyz", "ABCDEFGHJKLMNPQRSTUVWXYZ", "23456789", "-_.!@#%+=?",
    ]

    public init() {}

    public init(parsing text: String) throws {
        let invalid = PasswordRulesError(description: "パスワードの決まりが読めない: \(text)")
        for part in Self.splitRules(text) {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let name = part[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(part[part.index(after: colon)...])
            switch name {
            case "required":
                guard let sets = Self.parseSets(value) else { throw invalid }
                if !sets.isEmpty { required.append(Self.unique(sets.joined())) }
            case "allowed":
                guard let sets = Self.parseSets(value) else { throw invalid }
                allowed.append(contentsOf: sets)
            case "minlength", "maxlength", "max-consecutive":
                guard let number = Int(value.trimmingCharacters(in: .whitespaces)), number > 0 else { continue }
                if name == "minlength" { minLength = max(minLength ?? 0, number) }
                if name == "maxlength" { maxLength = min(maxLength ?? Int.max, number) }
                if name == "max-consecutive" { maxConsecutive = min(maxConsecutive ?? Int.max, number) }
            default:
                continue
            }
        }
    }

    static func unique(_ text: String) -> String {
        var seen = Set<Character>()
        var out = ""
        for character in text where !seen.contains(character) {
            seen.insert(character)
            out.append(character)
        }
        return out
    }

    static func closesBracket(_ rest: Substring, separators: String) -> Bool {
        let trimmed = rest.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = trimmed.first else { return true }
        return separators.contains(first)
    }

    static func splitRules(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inBracket = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character == "[" && !inBracket {
                inBracket = true
            } else if character == "]" && inBracket && closesBracket(text[next...], separators: ",;") {
                inBracket = false
            }
            if character == ";" && !inBracket {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
            index = next
        }
        parts.append(current)
        return parts
    }

    static func parseSets(_ value: String) -> [String]? {
        var sets: [String] = []
        var rest = Substring(value).drop(while: { $0 == " " || $0 == "\t" })
        while let first = rest.first {
            if first == "[" {
                var end: Substring.Index?
                var index = rest.index(after: rest.startIndex)
                while index < rest.endIndex {
                    if rest[index] == "]" && closesBracket(rest[rest.index(after: index)...], separators: ",") {
                        end = index
                        break
                    }
                    index = rest.index(after: index)
                }
                guard let close = end else { return nil }
                let inner = rest[rest.index(after: rest.startIndex)..<close].filter { $0 > " " && $0 <= "~" }
                let chars = unique(String(inner))
                if !chars.isEmpty { sets.append(chars) }
                rest = rest[rest.index(after: close)...]
            } else {
                let name = rest.prefix(while: { $0.isLetter || $0 == "-" })
                guard !name.isEmpty, let set = classes[name.lowercased()] else { return nil }
                sets.append(set)
                rest = rest.dropFirst(name.count)
            }
            rest = rest.drop(while: { $0 == " " || $0 == "\t" })
            if rest.first == "," {
                rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
            }
        }
        return sets
    }

    public func length(requested: Int? = nil) -> Int? {
        let lower = minLength ?? 0
        let upper = maxLength ?? Int.max
        guard lower <= upper else { return nil }
        return min(max(requested ?? Self.defaultLength, lower), upper)
    }

    public func generate(length requested: Int? = nil) throws -> String {
        let impossible = PasswordRulesError(description: "この決まりに合うパスワードは作れない")
        let useDefault = required.isEmpty && allowed.isEmpty
        let requiredSets: [String] = useDefault ? Self.defaultSets : required
        let alphabet: [Character] = Array(Self.unique((requiredSets + allowed).joined()))
        guard let length = length(requested: requested), !alphabet.isEmpty, requiredSets.count <= length else {
            throw impossible
        }
        let maxRun = maxConsecutive ?? Int.max
        for _ in 0..<1000 {
            var chars: [Character] = requiredSets.map { set in
                let characters = Array(set)
                return characters[SecureRandom.int(below: characters.count)]
            }
            while chars.count < length {
                chars.append(alphabet[SecureRandom.int(below: alphabet.count)])
            }
            var i = chars.count - 1
            while i > 0 {
                chars.swapAt(i, SecureRandom.int(below: i + 1))
                i -= 1
            }
            if Self.longestRun(chars) <= maxRun { return String(chars) }
        }
        throw impossible
    }

    static func longestRun(_ chars: [Character]) -> Int {
        var longest = chars.isEmpty ? 0 : 1
        var run = 1
        var index = 1
        while index < chars.count {
            run = chars[index] == chars[index - 1] ? run + 1 : 1
            longest = max(longest, run)
            index += 1
        }
        return longest
    }
}
