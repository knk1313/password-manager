#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum SSHKeyError: Error, Equatable, LocalizedError {
    case notOpenSSH
    case encrypted
    case unsupportedType(String)
    case malformed

    public var errorDescription: String? {
        switch self {
        case .notOpenSSH:
            return "OpenSSH 形式の秘密鍵ではない（-----BEGIN OPENSSH PRIVATE KEY----- で始まるもの）"
        case .encrypted:
            return "パスフレーズ付きの秘密鍵は読めない。ssh-keygen -p -N \"\" -f 鍵ファイル で外した写しを取り込み、写しは消す"
        case .unsupportedType(let type):
            return "対応していない鍵の種類: \(type)（Ed25519 だけに対応）"
        case .malformed:
            return "秘密鍵が壊れている"
        }
    }
}

struct SSHWireReader {
    let data: Data
    var offset: Int

    init(_ data: Data) {
        self.data = Data(data)
        self.offset = 0
    }

    var isAtEnd: Bool { offset >= data.count }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else { throw SSHKeyError.malformed }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start..<(start + count))
    }

    mutating func uint32() throws -> UInt32 {
        let raw = try bytes(4)
        return raw.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    mutating func string() throws -> Data {
        let length = try uint32()
        guard length <= 1 << 20 else { throw SSHKeyError.malformed }
        return try bytes(Int(length))
    }

    mutating func text() throws -> String {
        guard let value = String(data: try string(), encoding: .utf8) else { throw SSHKeyError.malformed }
        return value
    }
}

enum SSHWire {
    static func uint32(_ value: UInt32) -> Data {
        Data([UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)])
    }

    static func string(_ value: Data) -> Data {
        uint32(UInt32(value.count)) + value
    }

    static func string(_ value: String) -> Data {
        string(Data(value.utf8))
    }
}

public struct SSHKey: Sendable {
    public static let keyType = "ssh-ed25519"
    static let magic = Data("openssh-key-v1".utf8) + Data([0])
    static let pemHeader = "-----BEGIN OPENSSH PRIVATE KEY-----"
    static let pemFooter = "-----END OPENSSH PRIVATE KEY-----"

    let privateKey: Curve25519.Signing.PrivateKey
    public var comment: String

    public init(comment: String = "") {
        self.privateKey = Curve25519.Signing.PrivateKey()
        self.comment = comment
    }

    init(privateKey: Curve25519.Signing.PrivateKey, comment: String) {
        self.privateKey = privateKey
        self.comment = comment
    }

    public init(parsing text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(SSHKey.pemHeader), trimmed.hasSuffix(SSHKey.pemFooter) else { throw SSHKeyError.notOpenSSH }
        let body = trimmed.dropFirst(SSHKey.pemHeader.count).dropLast(SSHKey.pemFooter.count)
            .filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(body)), data.starts(with: SSHKey.magic) else { throw SSHKeyError.malformed }
        var reader = SSHWireReader(data.subdata(in: SSHKey.magic.count..<data.count))
        let cipher = try reader.text()
        let kdf = try reader.text()
        _ = try reader.string()
        guard cipher == "none", kdf == "none" else { throw SSHKeyError.encrypted }
        guard try reader.uint32() == 1 else { throw SSHKeyError.malformed }
        var publicBlob = SSHWireReader(try reader.string())
        let publicType = try publicBlob.text()
        guard publicType == SSHKey.keyType else { throw SSHKeyError.unsupportedType(publicType) }
        let outerPublicKey = try publicBlob.string()
        var section = SSHWireReader(try reader.string())
        guard try section.uint32() == (try section.uint32()) else { throw SSHKeyError.malformed }
        let type = try section.text()
        guard type == SSHKey.keyType else { throw SSHKeyError.unsupportedType(type) }
        let publicKey = try section.string()
        let secret = try section.string()
        let comment = try section.text()
        guard publicKey.count == 32, secret.count == 64,
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: secret.prefix(32)),
              key.publicKey.rawRepresentation == publicKey,
              outerPublicKey == publicKey,
              secret.suffix(32) == publicKey
        else { throw SSHKeyError.malformed }
        self.privateKey = key
        self.comment = comment
    }

    public var publicKeyBlob: Data {
        SSHWire.string(SSHKey.keyType) + SSHWire.string(privateKey.publicKey.rawRepresentation)
    }

    public var authorizedKey: String {
        let line = SSHKey.keyType + " " + publicKeyBlob.base64EncodedString()
        return comment.isEmpty ? line : line + " " + comment
    }

    public var fingerprint: String {
        let digest = Data(SHA256.hash(data: publicKeyBlob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    public func signature(for data: Data) throws -> Data {
        SSHWire.string(SSHKey.keyType) + SSHWire.string(try privateKey.signature(for: data))
    }

    public var openSSHPrivateKey: String {
        let publicKey = privateKey.publicKey.rawRepresentation
        let check = UInt32.random(in: 0...UInt32.max)
        var section = SSHWire.uint32(check) + SSHWire.uint32(check)
        section += SSHWire.string(SSHKey.keyType)
        section += SSHWire.string(publicKey)
        section += SSHWire.string(privateKey.rawRepresentation + publicKey)
        section += SSHWire.string(comment)
        var pad: UInt8 = 1
        while section.count % 8 != 0 {
            section.append(pad)
            pad += 1
        }
        var data = SSHKey.magic
        data += SSHWire.string("none") + SSHWire.string("none") + SSHWire.string(Data())
        data += SSHWire.uint32(1)
        data += SSHWire.string(publicKeyBlob)
        data += SSHWire.string(section)
        let encoded = data.base64EncodedString()
        var lines: [String] = []
        var index = encoded.startIndex
        while index < encoded.endIndex {
            let end = encoded.index(index, offsetBy: 70, limitedBy: encoded.endIndex) ?? encoded.endIndex
            lines.append(String(encoded[index..<end]))
            index = end
        }
        return ([SSHKey.pemHeader] + lines + [SSHKey.pemFooter]).joined(separator: "\n") + "\n"
    }

    public static func isValidSignature(_ signature: Data, for data: Data, publicKeyBlob: Data) -> Bool {
        var blob = SSHWireReader(publicKeyBlob)
        var wrapped = SSHWireReader(signature)
        guard (try? blob.text()) == keyType, let raw = try? blob.string(),
              (try? wrapped.text()) == keyType, let signatureBytes = try? wrapped.string(),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
        else { return false }
        return key.isValidSignature(signatureBytes, for: data)
    }
}

extension Item {
    public var sshKey: SSHKey? {
        guard category == .sshKey, var key = try? SSHKey(parsing: password) else { return nil }
        if key.comment.isEmpty { key.comment = title }
        return key
    }
}
