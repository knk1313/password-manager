import Foundation

public enum InflateError: Error, Equatable {
    case malformed
    case tooLarge
}

struct InflateBits {
    let bytes: [UInt8]
    var position = 0
    var buffer: UInt32 = 0
    var count = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func bits(_ needed: Int) throws -> Int {
        while count < needed {
            guard position < bytes.count else { throw InflateError.malformed }
            buffer |= UInt32(bytes[position]) << UInt32(count)
            position += 1
            count += 8
        }
        let value = Int(buffer & ((UInt32(1) << UInt32(needed)) - 1))
        buffer >>= UInt32(needed)
        count -= needed
        return value
    }

    mutating func alignToByte() {
        buffer = 0
        count = 0
    }
}

struct InflateHuffman {
    var counts: [Int]
    var symbols: [Int]

    init(lengths: [Int]) throws {
        counts = Array(repeating: 0, count: 16)
        for length in lengths {
            guard (0...15).contains(length) else { throw InflateError.malformed }
            counts[length] += 1
        }
        counts[0] = 0
        var left = 1
        for length in 1..<16 {
            left <<= 1
            left -= counts[length]
            guard left >= 0 else { throw InflateError.malformed }
        }
        var offsets = Array(repeating: 0, count: 16)
        for length in 1..<15 {
            offsets[length + 1] = offsets[length] + counts[length]
        }
        symbols = Array(repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length != 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
        }
    }

    func decode(_ reader: inout InflateBits) throws -> Int {
        var code = 0
        var first = 0
        var index = 0
        for length in 1..<16 {
            code |= try reader.bits(1)
            let count = counts[length]
            if code - count < first {
                return symbols[index + (code - first)]
            }
            index += count
            first += count
            first <<= 1
            code <<= 1
        }
        throw InflateError.malformed
    }
}

public enum Inflate {
    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    public static func raw(_ data: Data, limit: Int) throws -> Data {
        var reader = InflateBits([UInt8](data))
        var out: [UInt8] = []
        var last = 0
        repeat {
            last = try reader.bits(1)
            switch try reader.bits(2) {
            case 0:
                try stored(&reader, into: &out, limit: limit)
            case 1:
                try codes(&reader, into: &out, limit: limit, lengths: fixedLengths, distances: fixedDistances)
            case 2:
                let (lengths, distances) = try dynamicTables(&reader)
                try codes(&reader, into: &out, limit: limit, lengths: lengths, distances: distances)
            default:
                throw InflateError.malformed
            }
        } while last == 0
        return Data(out)
    }

    static let fixedLengths: InflateHuffman = {
        var lengths = Array(repeating: 8, count: 288)
        for symbol in 144..<256 { lengths[symbol] = 9 }
        for symbol in 256..<280 { lengths[symbol] = 7 }
        return try! InflateHuffman(lengths: lengths)
    }()

    static let fixedDistances: InflateHuffman = try! InflateHuffman(lengths: Array(repeating: 5, count: 30))

    static func stored(_ reader: inout InflateBits, into out: inout [UInt8], limit: Int) throws {
        reader.alignToByte()
        let start = reader.position
        guard start + 4 <= reader.bytes.count else { throw InflateError.malformed }
        let length = Int(reader.bytes[start]) | Int(reader.bytes[start + 1]) << 8
        let check = Int(reader.bytes[start + 2]) | Int(reader.bytes[start + 3]) << 8
        guard length == (~check & 0xFFFF) else { throw InflateError.malformed }
        guard start + 4 + length <= reader.bytes.count else { throw InflateError.malformed }
        guard out.count + length <= limit else { throw InflateError.tooLarge }
        out.append(contentsOf: reader.bytes[(start + 4)..<(start + 4 + length)])
        reader.position = start + 4 + length
    }

    static func dynamicTables(_ reader: inout InflateBits) throws -> (InflateHuffman, InflateHuffman) {
        let lengthCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeCount = try reader.bits(4) + 4
        guard lengthCount <= 286, distanceCount <= 30 else { throw InflateError.malformed }
        var codeLengths = Array(repeating: 0, count: 19)
        for index in 0..<codeCount {
            codeLengths[codeLengthOrder[index]] = try reader.bits(3)
        }
        let codeTable = try InflateHuffman(lengths: codeLengths)
        var lengths: [Int] = []
        let total = lengthCount + distanceCount
        while lengths.count < total {
            let symbol = try codeTable.decode(&reader)
            if symbol < 16 {
                lengths.append(symbol)
                continue
            }
            var repeated = 0
            var times = 0
            switch symbol {
            case 16:
                guard let previous = lengths.last else { throw InflateError.malformed }
                repeated = previous
                times = 3 + (try reader.bits(2))
            case 17:
                times = 3 + (try reader.bits(3))
            case 18:
                times = 11 + (try reader.bits(7))
            default:
                throw InflateError.malformed
            }
            guard lengths.count + times <= total else { throw InflateError.malformed }
            lengths.append(contentsOf: Array(repeating: repeated, count: times))
        }
        guard lengths[256] != 0 else { throw InflateError.malformed }
        return (
            try InflateHuffman(lengths: Array(lengths[0..<lengthCount])),
            try InflateHuffman(lengths: Array(lengths[lengthCount..<total]))
        )
    }

    static func codes(
        _ reader: inout InflateBits, into out: inout [UInt8], limit: Int,
        lengths: InflateHuffman, distances: InflateHuffman
    ) throws {
        while true {
            let symbol = try lengths.decode(&reader)
            if symbol < 256 {
                guard out.count < limit else { throw InflateError.tooLarge }
                out.append(UInt8(symbol))
                continue
            }
            if symbol == 256 { return }
            let index = symbol - 257
            guard index < lengthBase.count else { throw InflateError.malformed }
            let length = lengthBase[index] + (try reader.bits(lengthExtra[index]))
            let distanceSymbol = try distances.decode(&reader)
            guard distanceSymbol < distanceBase.count else { throw InflateError.malformed }
            let distance = distanceBase[distanceSymbol] + (try reader.bits(distanceExtra[distanceSymbol]))
            guard distance <= out.count else { throw InflateError.malformed }
            guard out.count + length <= limit else { throw InflateError.tooLarge }
            for _ in 0..<length {
                out.append(out[out.count - distance])
            }
        }
    }
}
