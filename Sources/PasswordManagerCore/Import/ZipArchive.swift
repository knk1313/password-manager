import Foundation

public enum ZipError: Error, Equatable, LocalizedError {
    case notZip
    case unsupported(String)
    case encrypted(String)
    case malformed(String)
    case tooLarge(String)

    public var errorDescription: String? {
        switch self {
        case .notZip: return "ZIP ファイルではない"
        case .unsupported(let name): return "読めない圧縮のしかた: \(name)"
        case .encrypted(let name): return "パスワード付きの ZIP は読めない: \(name)"
        case .malformed(let name): return "ZIP が壊れている: \(name)"
        case .tooLarge(let name): return "大きすぎる: \(name)"
        }
    }
}

public struct ZipArchive {
    public struct Entry: Equatable, Sendable {
        public let name: String
        let flags: Int
        let method: Int
        let compressedSize: Int
        public let size: Int
        let localOffset: Int
    }

    public static let maxEntryBytes = 64 * 1024 * 1024
    public static let maxEntries = 20_000

    public let entries: [Entry]
    let bytes: [UInt8]

    public static func isZip(_ data: Data) -> Bool {
        data.starts(with: [0x50, 0x4B, 0x03, 0x04]) || data.starts(with: [0x50, 0x4B, 0x05, 0x06])
    }

    public init(_ data: Data) throws {
        let bytes = [UInt8](data)
        self.bytes = bytes
        guard bytes.count >= 22 else { throw ZipError.notZip }
        var end = -1
        var position = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 0xFFFF)
        while position >= lowest {
            if ZipArchive.uint32(bytes, position) == 0x0605_4B50 {
                end = position
                break
            }
            position -= 1
        }
        guard end >= 0 else { throw ZipError.notZip }
        let count = ZipArchive.uint16(bytes, end + 10)
        let directorySize = ZipArchive.uint32(bytes, end + 12)
        let directoryOffset = ZipArchive.uint32(bytes, end + 16)
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw ZipError.unsupported("ZIP64") }
        guard count <= ZipArchive.maxEntries else { throw ZipError.tooLarge("\(count)件") }
        guard directoryOffset + directorySize <= end else { throw ZipError.malformed("目次") }
        var entries: [Entry] = []
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= bytes.count, ZipArchive.uint32(bytes, cursor) == 0x0201_4B50 else {
                throw ZipError.malformed("目次")
            }
            let nameLength = ZipArchive.uint16(bytes, cursor + 28)
            let extraLength = ZipArchive.uint16(bytes, cursor + 30)
            let commentLength = ZipArchive.uint16(bytes, cursor + 32)
            guard cursor + 46 + nameLength <= bytes.count else { throw ZipError.malformed("目次") }
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + nameLength)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            entries.append(Entry(
                name: name,
                flags: ZipArchive.uint16(bytes, cursor + 8),
                method: ZipArchive.uint16(bytes, cursor + 10),
                compressedSize: ZipArchive.uint32(bytes, cursor + 20),
                size: ZipArchive.uint32(bytes, cursor + 24),
                localOffset: ZipArchive.uint32(bytes, cursor + 42)
            ))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    public func entry(named name: String) -> Entry? {
        entries.first { $0.name == name }
    }

    public func data(for entry: Entry, limit: Int = ZipArchive.maxEntryBytes) throws -> Data {
        guard entry.flags & 1 == 0 else { throw ZipError.encrypted(entry.name) }
        guard entry.size <= limit else { throw ZipError.tooLarge(entry.name) }
        let header = entry.localOffset
        guard header + 30 <= bytes.count, ZipArchive.uint32(bytes, header) == 0x0403_4B50 else {
            throw ZipError.malformed(entry.name)
        }
        let start = header + 30 + ZipArchive.uint16(bytes, header + 26) + ZipArchive.uint16(bytes, header + 28)
        guard start + entry.compressedSize <= bytes.count else { throw ZipError.malformed(entry.name) }
        let body = Data(bytes[start..<(start + entry.compressedSize)])
        let result: Data
        switch entry.method {
        case 0:
            result = body
        case 8:
            do {
                result = try Inflate.raw(body, limit: entry.size)
            } catch InflateError.tooLarge {
                throw ZipError.tooLarge(entry.name)
            } catch {
                throw ZipError.malformed(entry.name)
            }
        default:
            throw ZipError.unsupported(entry.name)
        }
        guard result.count == entry.size else { throw ZipError.malformed(entry.name) }
        return result
    }

    static func uint16(_ bytes: [UInt8], _ offset: Int) -> Int {
        guard offset + 2 <= bytes.count else { return 0 }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    static func uint32(_ bytes: [UInt8], _ offset: Int) -> Int {
        guard offset + 4 <= bytes.count else { return 0 }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
    }
}
