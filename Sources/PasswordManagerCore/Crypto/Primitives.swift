#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(CommonCrypto)
import CommonCrypto
#endif
import Foundation

public enum CryptoError: Error, Equatable {
    case authenticationFailed
    case invalidInput
    case randomFailure
}

public enum SecureRandom {
    public static func bytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        var out = Data(count: count)
        for i in 0..<count {
            out[i] = UInt8.random(in: UInt8.min...UInt8.max, using: &generator)
        }
        return out
    }

    public static func int(below upperBound: Int) -> Int {
        var generator = SystemRandomNumberGenerator()
        return Int.random(in: 0..<upperBound, using: &generator)
    }
}

public enum PBKDF2 {
    public static func sha256(password: Data, salt: Data, iterations: Int, length: Int) -> Data {
        #if canImport(CommonCrypto)
        return commonCrypto(password: password, salt: salt, iterations: iterations, length: length)
        #else
        return portable(password: password, salt: salt, iterations: iterations, length: length)
        #endif
    }

    #if canImport(CommonCrypto)
    static func commonCrypto(password: Data, salt: Data, iterations: Int, length: Int) -> Data {
        var derived = Data(count: length)
        let status = derived.withUnsafeMutableBytes { derivedBuffer in
            password.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.bindMemory(to: CChar.self).baseAddress,
                        password.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBuffer.bindMemory(to: UInt8.self).baseAddress,
                        length
                    )
                }
            }
        }
        precondition(status == Int32(kCCSuccess), "PBKDF2 failed")
        return derived
    }
    #endif

    static func portable(password: Data, salt: Data, iterations: Int, length: Int) -> Data {
        let key = SymmetricKey(data: password)
        var output = Data()
        var blockIndex: UInt32 = 1
        while output.count < length {
            var message = Data(salt)
            withUnsafeBytes(of: blockIndex.bigEndian) { message.append(contentsOf: $0) }
            var u = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
            var t = u
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = Array(HMAC<SHA256>.authenticationCode(for: u, using: key))
                    for i in 0..<t.count {
                        t[i] ^= u[i]
                    }
                }
            }
            output.append(contentsOf: t)
            blockIndex += 1
        }
        return Data(output.prefix(length))
    }
}

public enum HKDFSHA256 {
    public static func derive(inputKeyMaterial: Data, salt: Data, info: String, length: Int = 32) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: inputKeyMaterial),
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: length
        )
        return key.withUnsafeBytes { Data($0) }
    }
}

public struct SealedData: Codable, Equatable {
    public var nonce: Data
    public var ciphertext: Data
    public var tag: Data
}

public enum AEAD {
    public static func seal(_ plaintext: Data, key: SymmetricKey, aad: Data) throws -> SealedData {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(), authenticating: aad)
        return SealedData(nonce: Data(box.nonce), ciphertext: Data(box.ciphertext), tag: Data(box.tag))
    }

    public static func open(_ sealed: SealedData, key: SymmetricKey, aad: Data) throws -> Data {
        guard sealed.nonce.count == 12, sealed.tag.count == 16 else {
            throw CryptoError.invalidInput
        }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: sealed.nonce),
                ciphertext: sealed.ciphertext,
                tag: sealed.tag
            )
            return Data(try AES.GCM.open(box, using: key, authenticating: aad))
        } catch {
            throw CryptoError.authenticationFailed
        }
    }
}

public enum Digest {
    public static func sha1Hex(_ data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02X", $0) }.joined()
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension SymmetricKey {
    public var rawData: Data {
        withUnsafeBytes { Data($0) }
    }
}

public func xor(_ a: Data, _ b: Data) -> Data {
    precondition(a.count == b.count)
    var out = Data(count: a.count)
    let aa = Array(a)
    let bb = Array(b)
    for i in 0..<aa.count {
        out[i] = aa[i] ^ bb[i]
    }
    return out
}
