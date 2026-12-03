import Foundation
import PasswordManagerCore

public protocol NativeMessagePort {
    func readMessage() -> Data?
    func writeMessage(_ data: Data)
}

public enum NativeMessaging {
    public static let maxIncomingBytes = 64 * 1024

    public static func frame(_ payload: Data) -> Data {
        var length = UInt32(payload.count).littleEndian
        return Data(bytes: &length, count: 4) + payload
    }

    public static func length(of header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let value = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return Int(UInt32(littleEndian: value))
    }
}

struct BrowserMessage: Decodable {
    var kind: AgentRequest.Kind
    var url: String?
    var itemID: String?
    var username: String?
    var password: String?
    var passkey: PasskeyRequest?
}

extension CLI {
    static let browserCommand = "Chrome 拡張"
    static let browserKinds: [AgentRequest.Kind] = [.list, .fill, .save, .listForms, .fillForm, .passkeyList, .passkeyGet, .passkeyCreate, .copyCode]

    func nativeHost(origin: String) -> Int32 {
        guard let port = env.nativePort else {
            env.writeErr("pm: ブラウザー拡張からだけ使う\n")
            return 2
        }
        while let message = port.readMessage() {
            port.writeMessage(answerBrowser(message))
        }
        return 0
    }

    func answerBrowser(_ message: Data) -> Data {
        let response: AgentResponse
        if message.count > NativeMessaging.maxIncomingBytes {
            response = AgentResponse(status: .error, message: "依頼が大きすぎる")
        } else if let decoded = try? JSONDecoder().decode(BrowserMessage.self, from: message), CLI.browserKinds.contains(decoded.kind) {
            var credentials: AgentCredentials?
            if decoded.kind == .save {
                credentials = AgentCredentials(username: decoded.username ?? "", password: decoded.password ?? "", oneTimeCode: nil)
            }
            let request = AgentRequest(
                kind: decoded.kind,
                command: CLI.browserCommand,
                url: decoded.url,
                itemID: decoded.itemID,
                credentials: credentials,
                passkey: decoded.passkey
            )
            if let agent = env.agent, let answer = try? agent.send(request) {
                response = answer
            } else {
                response = AgentResponse(status: .locked, message: "Password Manager アプリを開いて、設定で「pm コマンドと Chrome 拡張からこのアプリの保管庫を使う」を入れる")
            }
        } else {
            response = AgentResponse(status: .error, message: "依頼の形が違う")
        }
        return (try? JSONEncoder().encode(response)) ?? Data("{\"status\":\"error\"}".utf8)
    }
}
