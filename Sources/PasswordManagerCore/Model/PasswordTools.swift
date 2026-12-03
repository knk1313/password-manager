#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public struct PasswordStrength: Equatable, Sendable {
    public let score: Int
    public let bits: Double

    public var label: String {
        ["とても弱い", "弱い", "普通", "強い", "とても強い"][score]
    }

    static let common: Set<String> = [
        "password", "password1", "123456", "12345678", "123456789", "1234567890", "qwerty", "qwertyuiop",
        "abc123", "111111", "000000", "iloveyou", "admin", "welcome", "letmein", "monkey", "dragon",
        "football", "baseball", "sunshine", "princess", "master", "shadow", "superman", "trustno1",
        "passw0rd", "p@ssw0rd", "password123", "qwerty123", "1q2w3e4r", "asdfghjkl", "zxcvbnm",
    ]

    public static func evaluate(_ password: String) -> PasswordStrength {
        if password.isEmpty || common.contains(password.lowercased()) {
            return PasswordStrength(score: 0, bits: 0)
        }
        var pool = 0
        let scalars = Array(password.unicodeScalars)
        if scalars.contains(where: { CharacterSet.lowercaseLetters.contains($0) && $0.isASCII }) { pool += 26 }
        if scalars.contains(where: { CharacterSet.uppercaseLetters.contains($0) && $0.isASCII }) { pool += 26 }
        if scalars.contains(where: { CharacterSet.decimalDigits.contains($0) && $0.isASCII }) { pool += 10 }
        if scalars.contains(where: { $0.isASCII && !CharacterSet.alphanumerics.contains($0) }) { pool += 33 }
        if scalars.contains(where: { !$0.isASCII }) { pool += 100 }
        var effective = 0.0
        for i in scalars.indices {
            if i > 0 {
                let previous = Int(scalars[i - 1].value)
                let current = Int(scalars[i].value)
                if current == previous || abs(current - previous) == 1 {
                    effective += 0.25
                    continue
                }
            }
            effective += 1
        }
        let bits = effective * log2(Double(max(pool, 1)))
        let score: Int
        switch bits {
        case ..<28: score = 0
        case ..<40: score = 1
        case ..<60: score = 2
        case ..<80: score = 3
        default: score = 4
        }
        return PasswordStrength(score: score, bits: bits)
    }
}

public struct GeneratorOptions: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case random
        case memorable
        case pin
    }

    public var kind: Kind
    public var length: Int
    public var digits: Bool
    public var symbols: Bool
    public var wordCount: Int
    public var separator: String
    public var capitalize: Bool

    public init(
        kind: Kind = .random,
        length: Int = 24,
        digits: Bool = true,
        symbols: Bool = true,
        wordCount: Int = 4,
        separator: String = "-",
        capitalize: Bool = true
    ) {
        self.kind = kind
        self.length = length
        self.digits = digits
        self.symbols = symbols
        self.wordCount = wordCount
        self.separator = separator
        self.capitalize = capitalize
    }
}

public enum PasswordGenerator {
    static let lowercase = Array("abcdefghijkmnopqrstuvwxyz")
    static let uppercase = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
    static let digitChars = Array("23456789")
    static let symbolChars = Array("-_.!@#%^*+=?")
    static let consonants = Array("kstnhmyrwgzdbpf")
    static let vowels = Array("aiueo")

    public static let lengthRange = 8...100
    public static let pinRange = 4...12
    public static let wordRange = 3...10

    public static func generate(_ options: GeneratorOptions) -> String {
        switch options.kind {
        case .random: return random(options)
        case .memorable: return memorable(options)
        case .pin: return pin(length: options.length.clamped(to: pinRange))
        }
    }

    static func pick<T>(_ array: [T]) -> T {
        array[SecureRandom.int(below: array.count)]
    }

    static func random(_ options: GeneratorOptions) -> String {
        let length = options.length.clamped(to: lengthRange)
        var classes: [[Character]] = [lowercase, uppercase]
        if options.digits { classes.append(digitChars) }
        if options.symbols { classes.append(symbolChars) }
        let all = classes.flatMap { $0 }
        while true {
            let candidate = (0..<length).map { _ in pick(all) }
            if classes.allSatisfy({ cls in candidate.contains(where: { cls.contains($0) }) }) {
                return String(candidate)
            }
        }
    }

    static func memorable(_ options: GeneratorOptions) -> String {
        let count = options.wordCount.clamped(to: wordRange)
        var words: [String] = (0..<count).map { _ in
            String((0..<3).flatMap { _ in [pick(consonants), pick(vowels)] })
        }
        if options.capitalize {
            let index = SecureRandom.int(below: words.count)
            words[index] = words[index].uppercased()
        }
        if options.digits {
            let index = SecureRandom.int(below: words.count)
            words[index] += String(pick(digitChars))
        }
        return words.joined(separator: options.separator)
    }

    static func pin(length: Int) -> String {
        String((0..<length).map { _ in pick(Array("0123456789")) })
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

public struct TOTPConfiguration: Equatable, Sendable {
    public enum Algorithm: String, Sendable {
        case sha1 = "SHA1"
        case sha256 = "SHA256"
        case sha512 = "SHA512"
    }

    public var secret: Data
    public var algorithm: Algorithm
    public var digits: Int
    public var period: Int

    public init(secret: Data, algorithm: Algorithm = .sha1, digits: Int = 6, period: Int = 30) {
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
    }

    public init?(parsing text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("otpauth://") {
            guard let components = URLComponents(string: trimmed),
                  components.host?.lowercased() == "totp",
                  let items = components.queryItems
            else { return nil }
            var query: [String: String] = [:]
            for item in items {
                query[item.name.lowercased()] = item.value
            }
            guard let secretText = query["secret"], let secret = Base32.decodeRFC4648Lenient(secretText), !secret.isEmpty else {
                return nil
            }
            let algorithm = Algorithm(rawValue: (query["algorithm"] ?? "SHA1").uppercased()) ?? .sha1
            let digits = Int(query["digits"] ?? "6") ?? 6
            let period = Int(query["period"] ?? "30") ?? 30
            guard (6...8).contains(digits), (1...300).contains(period) else { return nil }
            self.init(secret: secret, algorithm: algorithm, digits: digits, period: period)
        } else {
            guard let secret = Base32.decodeRFC4648Lenient(trimmed), !secret.isEmpty else { return nil }
            self.init(secret: secret)
        }
    }

    public func code(at date: Date) -> String {
        let counter = UInt64(max(0, date.timeIntervalSince1970) / Double(period))
        var message = Data()
        withUnsafeBytes(of: counter.bigEndian) { message.append(contentsOf: $0) }
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let value = (UInt32(mac[offset] & 0x7F) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        var modulus: UInt32 = 1
        for _ in 0..<digits { modulus *= 10 }
        let code = String(value % modulus)
        return String(repeating: "0", count: digits - code.count) + code
    }

    public func secondsRemaining(at date: Date) -> Int {
        period - Int(date.timeIntervalSince1970) % period
    }
}
