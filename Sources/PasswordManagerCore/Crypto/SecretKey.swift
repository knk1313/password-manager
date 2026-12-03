import Foundation

public enum Base32 {
    public static let rfc4648 = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    public static let crockford = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public static func encode(_ data: Data, alphabet: [Character]) -> String {
        var result = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                result.append(alphabet[Int((buffer >> UInt32(bits)) & 0x1F)])
            }
        }
        if bits > 0 {
            result.append(alphabet[Int((buffer << UInt32(5 - bits)) & 0x1F)])
        }
        return result
    }

    public static func decode(_ text: String, alphabet: [Character], aliases: [Character: Character] = [:]) -> Data? {
        var lookup: [Character: UInt32] = [:]
        for (i, c) in alphabet.enumerated() {
            lookup[c] = UInt32(i)
        }
        var out = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for raw in text {
            let c = aliases[raw] ?? raw
            guard let value = lookup[c] else { return nil }
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        if bits >= 5 || (buffer & ((1 << UInt32(bits)) - 1)) != 0 {
            return nil
        }
        return out
    }

    public static func decodeRFC4648Lenient(_ text: String) -> Data? {
        let cleaned = text.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "=" }
        guard !cleaned.isEmpty else { return nil }
        return decodeIgnoringTrailingBits(cleaned, alphabet: rfc4648)
    }

    static func decodeIgnoringTrailingBits(_ text: String, alphabet: [Character]) -> Data? {
        var lookup: [Character: UInt32] = [:]
        for (i, c) in alphabet.enumerated() {
            lookup[c] = UInt32(i)
        }
        var out = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for c in text {
            guard let value = lookup[c] else { return nil }
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        return out
    }
}

public struct SecretKey: Equatable {
    public static let version = "P1"
    public static let byteCount = 16
    static let groupSizes = [6, 5, 5, 5, 5]
    static let aliases: [Character: Character] = ["I": "1", "L": "1", "O": "0"]

    public let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == SecretKey.byteCount else { throw CryptoError.invalidInput }
        self.bytes = bytes
    }

    public static func generate() -> SecretKey {
        try! SecretKey(bytes: SecureRandom.bytes(byteCount))
    }

    public var formatted: String {
        let body = Array(Base32.encode(bytes, alphabet: Base32.crockford))
        var groups: [String] = [SecretKey.version]
        var index = 0
        for size in SecretKey.groupSizes {
            groups.append(String(body[index..<index + size]))
            index += size
        }
        return groups.joined(separator: "-")
    }

    public init(parsing text: String) throws {
        var cleaned = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let prefix = String(cleaned.prefix(SecretKey.version.count).map { SecretKey.aliases[$0] ?? $0 })
        guard prefix == SecretKey.version else { throw CryptoError.invalidInput }
        cleaned.removeFirst(SecretKey.version.count)
        guard cleaned.count == SecretKey.groupSizes.reduce(0, +),
              let data = Base32.decode(cleaned, alphabet: Base32.crockford, aliases: SecretKey.aliases),
              data.count == SecretKey.byteCount
        else {
            throw CryptoError.invalidInput
        }
        self.bytes = data
    }
}
