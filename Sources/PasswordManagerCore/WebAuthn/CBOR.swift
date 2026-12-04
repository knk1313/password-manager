import Foundation

public indirect enum CBOR: Equatable, Sendable {
    case unsigned(UInt64)
    case negative(Int64)
    case bytes(Data)
    case text(String)
    case array([CBOR])
    case map([(CBOR, CBOR)])

    public static func int(_ value: Int) -> CBOR {
        value >= 0 ? .unsigned(UInt64(value)) : .negative(Int64(value))
    }

    public static func == (lhs: CBOR, rhs: CBOR) -> Bool {
        lhs.encoded == rhs.encoded
    }

    public var encoded: Data {
        var out = Data()
        append(to: &out)
        return out
    }

    func append(to out: inout Data) {
        switch self {
        case .unsigned(let value):
            CBOR.head(0, value, into: &out)
        case .negative(let value):
            CBOR.head(1, UInt64(-1 - value), into: &out)
        case .bytes(let data):
            CBOR.head(2, UInt64(data.count), into: &out)
            out.append(data)
        case .text(let string):
            let data = Data(string.utf8)
            CBOR.head(3, UInt64(data.count), into: &out)
            out.append(data)
        case .array(let values):
            CBOR.head(4, UInt64(values.count), into: &out)
            values.forEach { $0.append(to: &out) }
        case .map(let pairs):
            CBOR.head(5, UInt64(pairs.count), into: &out)
            let sorted = pairs.map { ($0.0.encoded, $0.1) }.sorted { a, b in
                a.0.count != b.0.count ? a.0.count < b.0.count : a.0.lexicographicallyPrecedes(b.0)
            }
            for (key, value) in sorted {
                out.append(key)
                value.append(to: &out)
            }
        }
    }

    static func head(_ major: UInt8, _ value: UInt64, into out: inout Data) {
        let type = major << 5
        switch value {
        case 0..<24:
            out.append(type | UInt8(value))
        case 24...0xff:
            out.append(type | 24)
            out.append(UInt8(value))
        case 0x100...0xffff:
            out.append(type | 25)
            out.append(contentsOf: [UInt8(value >> 8), UInt8(value & 0xff)])
        case 0x10000...0xffff_ffff:
            out.append(type | 26)
            out.append(contentsOf: (0..<4).reversed().map { UInt8((value >> ($0 * 8)) & 0xff) })
        default:
            out.append(type | 27)
            out.append(contentsOf: (0..<8).reversed().map { UInt8((value >> ($0 * 8)) & 0xff) })
        }
    }
}

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        return Data(base64Encoded: base)
    }
}
