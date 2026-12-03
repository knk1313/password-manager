import Foundation

public struct OutputMasker {
    public static let replacement = Data("<concealed by pm>".utf8)

    let secrets: [Data]
    let keep: Int
    var buffer = Data()

    public init(secrets: [String]) {
        let unique = Set(secrets.filter { $0.utf8.count >= 3 }).map { Data($0.utf8) }
        self.secrets = unique.sorted { $0.count > $1.count }
        self.keep = max(0, (self.secrets.first?.count ?? 1) - 1)
    }

    public mutating func feed(_ chunk: Data) -> Data {
        buffer.append(chunk)
        buffer = mask(buffer)
        if let newline = buffer.lastIndex(of: UInt8(ascii: "\n")) {
            let end = buffer.index(after: newline)
            let out = buffer[buffer.startIndex..<end]
            buffer = Data(buffer[end...])
            return Data(out)
        }
        guard buffer.count > keep + 4096 else { return Data() }
        let cut = buffer.count - keep
        let out = Data(buffer.prefix(cut))
        buffer = Data(buffer.suffix(keep))
        return out
    }

    public mutating func finish() -> Data {
        let out = mask(buffer)
        buffer = Data()
        return out
    }

    func mask(_ data: Data) -> Data {
        guard !secrets.isEmpty, !data.isEmpty else { return data }
        var result = Data()
        var index = data.startIndex
        outer: while index < data.endIndex {
            for secret in secrets where data.endIndex - index >= secret.count {
                if data[index..<index + secret.count].elementsEqual(secret) {
                    result.append(OutputMasker.replacement)
                    index += secret.count
                    continue outer
                }
            }
            result.append(data[index])
            index += 1
        }
        return result
    }
}
