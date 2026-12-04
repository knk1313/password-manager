#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public struct Passkey: Codable, Hashable, Sendable {
    public var credentialID: Data
    public var rpID: String
    public var userHandle: Data
    public var userName: String
    public var userDisplayName: String
    public var privateKey: Data
    public var createdAt: Date

    public init(
        credentialID: Data,
        rpID: String,
        userHandle: Data,
        userName: String,
        userDisplayName: String = "",
        privateKey: Data,
        createdAt: Date = Date()
    ) {
        self.credentialID = credentialID
        self.rpID = rpID
        self.userHandle = userHandle
        self.userName = userName
        self.userDisplayName = userDisplayName
        self.privateKey = privateKey
        self.createdAt = createdAt
    }

    public var credentialIDText: String { Base64URL.encode(credentialID) }

    public var displayName: String {
        userName.isEmpty ? (userDisplayName.isEmpty ? rpID : userDisplayName) : userName
    }

    func signingKey() throws -> P256.Signing.PrivateKey {
        try P256.Signing.PrivateKey(rawRepresentation: privateKey)
    }

    public func publicKeyDER() throws -> Data {
        try signingKey().publicKey.derRepresentation
    }
}

public enum PasskeyError: Error, Equatable, LocalizedError {
    case insecureOrigin
    case badRelyingParty(String)
    case unsupportedAlgorithm
    case malformed(String)
    case excluded
    case notFound
    case tooLong

    public var errorDescription: String? {
        switch self {
        case .insecureOrigin: return "パスキーは https のページでだけ使う"
        case .badRelyingParty(let rpID): return "このページは \(rpID) のパスキーを使えない"
        case .unsupportedAlgorithm: return "このサイトが求める鍵の種類に対応していない"
        case .malformed(let field): return "パスキーの依頼の \(field) が読めない"
        case .excluded: return "このサイトのこのアカウントのパスキーは、もう保管庫にある"
        case .notFound: return "このサイトのパスキーが見つからない"
        case .tooLong: return "パスキーの依頼が長すぎる"
        }
    }

    public var domExceptionName: String {
        switch self {
        case .excluded: return "InvalidStateError"
        case .insecureOrigin, .badRelyingParty: return "SecurityError"
        case .unsupportedAlgorithm: return "NotSupportedError"
        default: return "NotAllowedError"
        }
    }
}

public struct PasskeyRequest: Codable, Equatable, Sendable {
    public var rpID: String?
    public var rpName: String?
    public var userID: String?
    public var userName: String?
    public var userDisplayName: String?
    public var challenge: String
    public var algorithms: [Int]?
    public var excludeCredentials: [String]?
    public var allowCredentials: [String]?

    public init(
        rpID: String? = nil,
        rpName: String? = nil,
        userID: String? = nil,
        userName: String? = nil,
        userDisplayName: String? = nil,
        challenge: String,
        algorithms: [Int]? = nil,
        excludeCredentials: [String]? = nil,
        allowCredentials: [String]? = nil
    ) {
        self.rpID = rpID
        self.rpName = rpName
        self.userID = userID
        self.userName = userName
        self.userDisplayName = userDisplayName
        self.challenge = challenge
        self.algorithms = algorithms
        self.excludeCredentials = excludeCredentials
        self.allowCredentials = allowCredentials
    }
}

public struct PasskeyCredential: Codable, Equatable, Sendable {
    public var id: String
    public var clientDataJSON: String
    public var authenticatorData: String
    public var attestationObject: String?
    public var publicKey: String?
    public var publicKeyAlgorithm: Int?
    public var transports: [String]?
    public var signature: String?
    public var userHandle: String?

    public init(
        id: String,
        clientDataJSON: String,
        authenticatorData: String,
        attestationObject: String? = nil,
        publicKey: String? = nil,
        publicKeyAlgorithm: Int? = nil,
        transports: [String]? = nil,
        signature: String? = nil,
        userHandle: String? = nil
    ) {
        self.id = id
        self.clientDataJSON = clientDataJSON
        self.authenticatorData = authenticatorData
        self.attestationObject = attestationObject
        self.publicKey = publicKey
        self.publicKeyAlgorithm = publicKeyAlgorithm
        self.transports = transports
        self.signature = signature
        self.userHandle = userHandle
    }
}

public struct PasskeyChoice: Codable, Equatable, Sendable {
    public var itemID: String
    public var title: String
    public var userName: String

    public init(itemID: String, title: String, userName: String) {
        self.itemID = itemID
        self.title = title
        self.userName = userName
    }
}

public enum WebAuthn {
    public static let es256 = -7
    public static let aaguid = Data(count: 16)
    public static let maxFieldLength = 1024
    public static let transports = ["internal", "hybrid"]

    public struct Site: Equatable, Sendable {
        public var origin: String
        public var host: String
    }

    public static func site(of pageURL: String) -> Site? {
        guard let components = URLComponents(string: pageURL),
              let scheme = components.scheme?.lowercased(),
              var host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        guard scheme == "https" || (scheme == "http" && host == "localhost") else { return nil }
        var origin = "\(scheme)://\(host)"
        if let port = components.port { origin += ":\(port)" }
        return Site(origin: origin, host: host)
    }

    public static func relyingParty(_ requested: String?, pageURL: String) throws -> (site: Site, rpID: String) {
        guard let site = site(of: pageURL) else { throw PasskeyError.insecureOrigin }
        let rpID = (requested ?? site.host).lowercased()
        guard isPlausibleRPID(rpID), site.host == rpID || site.host.hasSuffix("." + rpID) else {
            throw PasskeyError.badRelyingParty(rpID)
        }
        return (site, rpID)
    }

    static func isPlausibleRPID(_ rpID: String) -> Bool {
        if rpID == "localhost" { return true }
        let labels = rpID.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        return !rpID.contains(":")
    }

    public static func clientDataJSON(type: String, challenge: String, origin: String) -> Data {
        Data("{\"type\":\"\(type)\",\"challenge\":\"\(challenge)\",\"origin\":\"\(origin)\",\"crossOrigin\":false}".utf8)
    }

    public static func authenticatorData(rpID: String, attested: Passkey? = nil) throws -> Data {
        var out = Data(SHA256.hash(data: Data(rpID.utf8)))
        let flags: UInt8 = 0x01 | 0x04 | 0x08 | 0x10 | (attested == nil ? 0 : 0x40)
        out.append(flags)
        out.append(contentsOf: [0, 0, 0, 0])
        if let passkey = attested {
            out.append(aaguid)
            out.append(contentsOf: [UInt8(passkey.credentialID.count >> 8), UInt8(passkey.credentialID.count & 0xff)])
            out.append(passkey.credentialID)
            out.append(try coseKey(passkey).encoded)
        }
        return out
    }

    public static func coseKey(_ passkey: Passkey) throws -> CBOR {
        let point = try passkey.signingKey().publicKey.x963Representation
        return .map([
            (.int(1), .int(2)),
            (.int(3), .int(es256)),
            (.int(-1), .int(1)),
            (.int(-2), .bytes(point.subdata(in: 1..<33))),
            (.int(-3), .bytes(point.subdata(in: 33..<65))),
        ])
    }

    static func checked(_ request: PasskeyRequest) throws -> PasskeyRequest {
        let fields = [request.rpID, request.rpName, request.userID, request.userName, request.userDisplayName, request.challenge]
        guard fields.allSatisfy({ ($0 ?? "").count <= maxFieldLength }),
              (request.excludeCredentials ?? []).count <= 100, (request.allowCredentials ?? []).count <= 100
        else { throw PasskeyError.tooLong }
        guard let challenge = Base64URL.decode(request.challenge), challenge.count >= 16 else {
            throw PasskeyError.malformed("challenge")
        }
        return request
    }

    public static func register(_ request: PasskeyRequest, pageURL: String, at date: Date = Date()) throws -> (Passkey, PasskeyCredential) {
        let request = try checked(request)
        let (site, rpID) = try relyingParty(request.rpID, pageURL: pageURL)
        if let algorithms = request.algorithms, !algorithms.isEmpty, !algorithms.contains(es256) {
            throw PasskeyError.unsupportedAlgorithm
        }
        guard let userID = request.userID.flatMap(Base64URL.decode), (1...64).contains(userID.count) else {
            throw PasskeyError.malformed("user.id")
        }
        let key = P256.Signing.PrivateKey()
        let passkey = Passkey(
            credentialID: SecureRandom.bytes(16),
            rpID: rpID,
            userHandle: userID,
            userName: request.userName ?? "",
            userDisplayName: request.userDisplayName ?? "",
            privateKey: key.rawRepresentation,
            createdAt: date
        )
        let authData = try authenticatorData(rpID: rpID, attested: passkey)
        let attestation = CBOR.map([
            (.text("fmt"), .text("none")),
            (.text("attStmt"), .map([])),
            (.text("authData"), .bytes(authData)),
        ])
        let clientData = clientDataJSON(type: "webauthn.create", challenge: request.challenge, origin: site.origin)
        let credential = PasskeyCredential(
            id: passkey.credentialIDText,
            clientDataJSON: Base64URL.encode(clientData),
            authenticatorData: Base64URL.encode(authData),
            attestationObject: Base64URL.encode(attestation.encoded),
            publicKey: Base64URL.encode(key.publicKey.derRepresentation),
            publicKeyAlgorithm: es256,
            transports: transports
        )
        return (passkey, credential)
    }

    public static func assert(_ passkey: Passkey, request: PasskeyRequest, pageURL: String) throws -> PasskeyCredential {
        let request = try checked(request)
        let (site, rpID) = try relyingParty(request.rpID, pageURL: pageURL)
        guard rpID == passkey.rpID else { throw PasskeyError.badRelyingParty(passkey.rpID) }
        if let allowed = request.allowCredentials, !allowed.isEmpty, !allowed.contains(passkey.credentialIDText) {
            throw PasskeyError.notFound
        }
        let authData = try authenticatorData(rpID: rpID)
        let clientData = clientDataJSON(type: "webauthn.get", challenge: request.challenge, origin: site.origin)
        let signature = try passkey.signingKey().signature(for: authData + Data(SHA256.hash(data: clientData)))
        return PasskeyCredential(
            id: passkey.credentialIDText,
            clientDataJSON: Base64URL.encode(clientData),
            authenticatorData: Base64URL.encode(authData),
            signature: Base64URL.encode(signature.derRepresentation),
            userHandle: Base64URL.encode(passkey.userHandle)
        )
    }
}

extension VaultContents {
    public func passkeyItems(for request: PasskeyRequest, pageURL: String) throws -> [Item] {
        let (_, rpID) = try WebAuthn.relyingParty(request.rpID, pageURL: pageURL)
        let allowed = Set(request.allowCredentials ?? [])
        return browserItems
            .filter { item in
                guard let passkey = item.passkey, passkey.rpID == rpID else { return false }
                return allowed.isEmpty || allowed.contains(passkey.credentialIDText)
            }
            .sorted {
                if $0.favorite != $1.favorite { return $0.favorite }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    @discardableResult
    public mutating func savePasskey(_ request: PasskeyRequest, pageURL: String, at date: Date = Date()) throws -> (Item, PasskeyCredential) {
        let (site, rpID) = try WebAuthn.relyingParty(request.rpID, pageURL: pageURL)
        let excluded = Set(request.excludeCredentials ?? [])
        if !excluded.isEmpty, activeItems.contains(where: { $0.passkey.map { $0.rpID == rpID && excluded.contains($0.credentialIDText) } ?? false }) {
            throw PasskeyError.excluded
        }
        let (passkey, credential) = try WebAuthn.register(request, pageURL: pageURL, at: date)
        let userName = passkey.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = URLMatcher.items(in: self, for: site.origin, forFilling: false).filter {
            $0.category == .login && $0.passkey == nil && !userName.isEmpty && $0.username.caseInsensitiveCompare(userName) == .orderedSame
        }
        if var item = candidates.first {
            item.passkey = passkey
            try update(item, at: date)
            return (self.item(id: item.id) ?? item, credential)
        }
        let title = rpID.hasPrefix("www.") ? String(rpID.dropFirst(4)) : rpID
        let item = Item(category: .login, title: title, username: userName, urls: [site.origin], createdAt: date, passkey: passkey)
        add(item)
        return (item, credential)
    }
}
