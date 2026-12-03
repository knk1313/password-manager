#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import PasswordManagerCore
import XCTest

final class PasskeyTests: XCTestCase {
    let challenge = Base64URL.encode(Data("dummy-challenge-0123456789".utf8))
    let userID = Base64URL.encode(Data("dummy-user-id".utf8))

    func creation(rpID: String? = "example.com", exclude: [String]? = nil, algorithms: [Int]? = [-8, -7]) -> PasskeyRequest {
        PasskeyRequest(
            rpID: rpID,
            rpName: "Example",
            userID: userID,
            userName: "dummy@example.com",
            userDisplayName: "Dummy",
            challenge: challenge,
            algorithms: algorithms,
            excludeCredentials: exclude
        )
    }

    func testCBORAndBase64URL() {
        XCTAssertEqual(CBOR.int(10).encoded, Data([0x0a]))
        XCTAssertEqual(CBOR.int(500).encoded, Data([0x19, 0x01, 0xf4]))
        XCTAssertEqual(CBOR.int(-7).encoded, Data([0x26]))
        XCTAssertEqual(CBOR.int(-300).encoded, Data([0x39, 0x01, 0x2b]))
        XCTAssertEqual(CBOR.text("fmt").encoded, Data([0x63, 0x66, 0x6d, 0x74]))
        XCTAssertEqual(CBOR.bytes(Data([1, 2])).encoded, Data([0x42, 0x01, 0x02]))
        XCTAssertEqual(CBOR.map([(.int(-1), .int(1)), (.int(3), .int(-7)), (.int(1), .int(2))]).encoded, Data([0xa3, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01]))
        XCTAssertEqual(CBOR.map([(.text("authData"), .int(0)), (.text("fmt"), .int(0))]).encoded.prefix(2), Data([0xa2, 0x63]))
        XCTAssertEqual(Base64URL.encode(Data([0xfb, 0xff])), "-_8")
        XCTAssertEqual(Base64URL.decode("-_8"), Data([0xfb, 0xff]))
        XCTAssertNil(Base64URL.decode("a+b/"))
    }

    func testRelyingPartyMustMatchSecurePage() throws {
        XCTAssertEqual(try WebAuthn.relyingParty(nil, pageURL: "https://login.example.com/path").rpID, "login.example.com")
        XCTAssertEqual(try WebAuthn.relyingParty("example.com", pageURL: "https://login.example.com/").site.origin, "https://login.example.com")
        XCTAssertEqual(try WebAuthn.relyingParty(nil, pageURL: "http://localhost:3000/").site.origin, "http://localhost:3000")
        XCTAssertThrowsError(try WebAuthn.relyingParty(nil, pageURL: "http://example.com/")) { XCTAssertEqual($0 as? PasskeyError, .insecureOrigin) }
        XCTAssertThrowsError(try WebAuthn.relyingParty("other.com", pageURL: "https://example.com/"))
        XCTAssertThrowsError(try WebAuthn.relyingParty("ample.com", pageURL: "https://example.com/"))
        XCTAssertThrowsError(try WebAuthn.relyingParty("com", pageURL: "https://example.com/"))
        XCTAssertThrowsError(try WebAuthn.relyingParty("0.1", pageURL: "https://10.0.0.1/"))
        XCTAssertEqual(PasskeyError.excluded.domExceptionName, "InvalidStateError")
        XCTAssertEqual(PasskeyError.badRelyingParty("x").domExceptionName, "SecurityError")
    }

    func testRegistrationMakesVerifiableAttestation() throws {
        let (passkey, credential) = try WebAuthn.register(creation(), pageURL: "https://login.example.com/signup")
        XCTAssertEqual(passkey.rpID, "example.com")
        XCTAssertEqual(passkey.userHandle, Data("dummy-user-id".utf8))
        XCTAssertEqual(credential.id, passkey.credentialIDText)
        XCTAssertEqual(credential.publicKeyAlgorithm, -7)

        let clientData = try XCTUnwrap(Base64URL.decode(credential.clientDataJSON))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: clientData) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "webauthn.create")
        XCTAssertEqual(json["challenge"] as? String, challenge)
        XCTAssertEqual(json["origin"] as? String, "https://login.example.com")

        let authData = try XCTUnwrap(Base64URL.decode(credential.authenticatorData))
        XCTAssertEqual(authData.prefix(32), Data(SHA256.hash(data: Data("example.com".utf8))))
        XCTAssertEqual(authData[32], 0x5d)
        XCTAssertEqual(authData.subdata(in: 33..<37), Data(count: 4))
        XCTAssertEqual(authData.subdata(in: 53..<55), Data([0, 16]))
        XCTAssertEqual(authData.subdata(in: 55..<71), passkey.credentialID)
        let cose = authData.subdata(in: 71..<authData.count)
        XCTAssertEqual(cose.prefix(7), Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01]))

        let attestation = try XCTUnwrap(Base64URL.decode(try XCTUnwrap(credential.attestationObject)))
        XCTAssertEqual(attestation.prefix(1), Data([0xa3]))
        XCTAssertTrue(attestation.range(of: Data("none".utf8)) != nil)
        XCTAssertEqual(attestation.suffix(authData.count), authData)

        let der = try XCTUnwrap(Base64URL.decode(try XCTUnwrap(credential.publicKey)))
        let publicKey = try P256.Signing.PublicKey(derRepresentation: der)
        XCTAssertEqual(publicKey.x963Representation.subdata(in: 1..<33), cose.subdata(in: 10..<42))
    }

    func testAssertionSignsAuthDataAndClientData() throws {
        let (passkey, credential) = try WebAuthn.register(creation(), pageURL: "https://example.com/")
        let get = PasskeyRequest(rpID: "example.com", challenge: challenge, allowCredentials: [passkey.credentialIDText])
        let assertion = try WebAuthn.assert(passkey, request: get, pageURL: "https://www.example.com/login")
        let authData = try XCTUnwrap(Base64URL.decode(assertion.authenticatorData))
        XCTAssertEqual(authData.count, 37)
        XCTAssertEqual(authData[32], 0x1d)
        let clientData = try XCTUnwrap(Base64URL.decode(assertion.clientDataJSON))
        XCTAssertTrue(String(decoding: clientData, as: UTF8.self).contains("\"type\":\"webauthn.get\""))
        XCTAssertEqual(assertion.userHandle, userID)

        let publicKey = try P256.Signing.PublicKey(derRepresentation: try XCTUnwrap(Base64URL.decode(try XCTUnwrap(credential.publicKey))))
        let signature = try P256.Signing.ECDSASignature(derRepresentation: try XCTUnwrap(Base64URL.decode(try XCTUnwrap(assertion.signature))))
        XCTAssertTrue(publicKey.isValidSignature(signature, for: authData + Data(SHA256.hash(data: clientData))))
        XCTAssertFalse(publicKey.isValidSignature(signature, for: authData + Data(SHA256.hash(data: Data("dummy-other".utf8)))))

        XCTAssertThrowsError(try WebAuthn.assert(passkey, request: PasskeyRequest(challenge: challenge), pageURL: "https://evil.example.net/"))
        XCTAssertThrowsError(try WebAuthn.assert(passkey, request: PasskeyRequest(rpID: "example.com", challenge: challenge, allowCredentials: ["AAAA"]), pageURL: "https://example.com/"))
        XCTAssertThrowsError(try WebAuthn.assert(passkey, request: PasskeyRequest(rpID: "example.com", challenge: "c2hvcnQ"), pageURL: "https://example.com/"))
    }

    func testUnsupportedRequestsAreRefused() {
        XCTAssertThrowsError(try WebAuthn.register(creation(algorithms: [-257]), pageURL: "https://example.com/")) {
            XCTAssertEqual($0 as? PasskeyError, .unsupportedAlgorithm)
        }
        var noUser = creation()
        noUser.userID = nil
        XCTAssertThrowsError(try WebAuthn.register(noUser, pageURL: "https://example.com/"))
        var long = creation()
        long.userName = String(repeating: "d", count: 2000)
        XCTAssertThrowsError(try WebAuthn.register(long, pageURL: "https://example.com/")) { XCTAssertEqual($0 as? PasskeyError, .tooLong) }
    }

    func testSavingAttachesToMatchingLoginAndHonorsExclusions() throws {
        let login = Item(category: .login, title: "example", username: "Dummy@example.com", password: "dummy-password", urls: ["https://example.com"])
        let other = Item(category: .login, title: "other", username: "dummy@example.com", urls: ["https://other.com"])
        var contents = VaultContents(items: [login, other])
        let (item, credential) = try contents.savePasskey(creation(), pageURL: "https://example.com/")
        XCTAssertEqual(item.id, login.id)
        XCTAssertEqual(contents.item(id: login.id)?.password, "dummy-password")
        XCTAssertEqual(contents.item(id: login.id)?.passkey?.credentialIDText, credential.id)

        XCTAssertThrowsError(try contents.savePasskey(creation(exclude: [credential.id]), pageURL: "https://example.com/")) {
            XCTAssertEqual($0 as? PasskeyError, .excluded)
        }
        let (second, _) = try contents.savePasskey(creation(), pageURL: "https://example.com/")
        XCTAssertNotEqual(second.id, login.id)
        XCTAssertEqual(second.title, "example.com")
        XCTAssertEqual(second.urls, ["https://example.com"])
        XCTAssertEqual(second.password, "")

        let found = try contents.passkeyItems(for: PasskeyRequest(rpID: "example.com", challenge: challenge), pageURL: "https://example.com/")
        XCTAssertEqual(Set(found.map(\.id)), [login.id, second.id])
        let allowed = try contents.passkeyItems(for: PasskeyRequest(challenge: challenge, allowCredentials: [credential.id]), pageURL: "https://example.com/")
        XCTAssertEqual(allowed.map(\.id), [login.id])
        XCTAssertEqual(try contents.passkeyItems(for: PasskeyRequest(challenge: challenge), pageURL: "https://other.com/"), [])

        let decoded = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents))
        XCTAssertEqual(decoded.item(id: login.id)?.passkey, contents.item(id: login.id)?.passkey)
    }

    func testAgentListsAndSignsButCreatesOnlyInApp() throws {
        var contents = VaultContents()
        let created = AgentResponse.creatingPasskey(
            AgentRequest(kind: .passkeyCreate, command: "Chrome 拡張", url: "https://example.com/", passkey: creation()),
            in: &contents
        )
        XCTAssertEqual(created.status, .ok)
        let id = try XCTUnwrap(created.passkeyCredential?.id)

        let get = PasskeyRequest(rpID: "example.com", challenge: challenge)
        let list = AgentResponse.answering(AgentRequest(kind: .passkeyList, command: "Chrome 拡張", url: "https://example.com/", passkey: get), in: contents)
        XCTAssertEqual(list.passkeys?.map(\.userName), ["dummy@example.com"])
        let itemID = try XCTUnwrap(list.passkeys?.first?.itemID)
        let signed = AgentResponse.answering(AgentRequest(kind: .passkeyGet, command: "Chrome 拡張", url: "https://example.com/", itemID: itemID, passkey: get), in: contents)
        XCTAssertEqual(signed.passkeyCredential?.id, id)
        XCTAssertNotNil(signed.passkeyCredential?.signature)

        let elsewhere = AgentResponse.answering(AgentRequest(kind: .passkeyGet, command: "Chrome 拡張", url: "https://evil.example.net/", itemID: itemID, passkey: PasskeyRequest(challenge: challenge)), in: contents)
        XCTAssertEqual(elsewhere.status, .error)
        XCTAssertEqual(elsewhere.errorName, "SecurityError")
        XCTAssertNil(elsewhere.passkeyCredential)

        let again = AgentResponse.creatingPasskey(
            AgentRequest(kind: .passkeyCreate, command: "Chrome 拡張", url: "https://example.com/", passkey: creation(exclude: [id])),
            in: &contents
        )
        XCTAssertEqual(again.errorName, "InvalidStateError")
        let outsideApp = AgentResponse.answering(AgentRequest(kind: .passkeyCreate, command: "Chrome 拡張", url: "https://example.com/", passkey: creation()), in: contents)
        XCTAssertEqual(outsideApp.status, .error)
    }
}
