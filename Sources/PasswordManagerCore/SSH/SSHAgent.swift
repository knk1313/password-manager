#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

public enum SSHAgentRequest: Equatable, Sendable {
    case requestIdentities
    case sign(keyBlob: Data, data: Data, flags: UInt32)
    case unsupported(UInt8)
}

public enum SSHAgentProtocol {
    static let failure: UInt8 = 5
    static let requestIdentities: UInt8 = 11
    static let identitiesAnswer: UInt8 = 12
    static let signRequest: UInt8 = 13
    static let signResponse: UInt8 = 14
    public static let maxMessageBytes = 256 * 1024

    public static func parse(_ body: Data) -> SSHAgentRequest? {
        guard let type = body.first else { return nil }
        var reader = SSHWireReader(body.dropFirst())
        switch type {
        case requestIdentities:
            return .requestIdentities
        case signRequest:
            guard let blob = try? reader.string(), let data = try? reader.string(), let flags = try? reader.uint32() else { return nil }
            return .sign(keyBlob: blob, data: data, flags: flags)
        default:
            return .unsupported(type)
        }
    }

    public static var failureReply: Data { Data([failure]) }

    public static func identities(_ keys: [SSHKey]) -> Data {
        var body = Data([identitiesAnswer]) + SSHWire.uint32(UInt32(keys.count))
        for key in keys {
            body += SSHWire.string(key.publicKeyBlob) + SSHWire.string(key.comment)
        }
        return body
    }

    public static func signed(_ signature: Data) -> Data {
        Data([signResponse]) + SSHWire.string(signature)
    }

    public static func frame(_ body: Data) -> Data {
        SSHWire.uint32(UInt32(body.count)) + body
    }

    public static func length(of header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        return Int(header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }
}

public enum SSHAgentSocket {
    public static func defaultPath(for store: VaultStore) -> String {
        store.url.deletingLastPathComponent().appendingPathComponent("ssh-agent.sock").path
    }
}

final class ReplyBox: @unchecked Sendable {
    let lock = NSLock()
    var stored: Data?

    func set(_ data: Data) {
        lock.lock()
        if stored == nil { stored = data }
        lock.unlock()
    }

    func take() -> Data {
        lock.lock()
        defer { lock.unlock() }
        let value = stored ?? SSHAgentProtocol.failureReply
        stored = value
        return value
    }
}

public final class SSHAgentServer: @unchecked Sendable {
    public typealias Handler = @Sendable (SSHAgentRequest, AgentPeer, @escaping @Sendable (Data) -> Void) -> Void

    let listener: SocketListener

    public init(path: String, handler: @escaping Handler) {
        listener = SocketListener(path: path, name: "password-manager.ssh-agent") { client in
            SSHAgentServer.serve(client, handler: handler)
        }
    }

    public var path: String { listener.path }
    public func start() throws { try listener.start() }
    public func stop() { listener.stop() }
    public var isRunning: Bool { listener.isRunning }

    static func serve(_ client: Int32, handler: Handler) {
        defer { close(client) }
        AgentSocket.setTimeout(client, seconds: 300)
        guard let peer = AgentSocket.peer(of: client), peer.uid == getuid() else { return }
        while let header = AgentSocket.readExact(client, 4),
              let length = SSHAgentProtocol.length(of: header),
              length > 0, length <= SSHAgentProtocol.maxMessageBytes,
              let body = AgentSocket.readExact(client, length) {
            let reply: Data
            if let request = SSHAgentProtocol.parse(body) {
                if case .unsupported = request {
                    reply = SSHAgentProtocol.failureReply
                } else {
                    let box = ReplyBox()
                    let done = DispatchSemaphore(value: 0)
                    handler(request, peer) { data in
                        box.set(data)
                        done.signal()
                    }
                    _ = done.wait(timeout: .now() + 120)
                    reply = box.take()
                }
            } else {
                reply = SSHAgentProtocol.failureReply
            }
            guard AgentSocket.writeAll(client, SSHAgentProtocol.frame(reply)) else { return }
        }
    }
}
