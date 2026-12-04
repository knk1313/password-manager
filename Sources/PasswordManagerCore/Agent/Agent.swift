#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

public struct AgentRequest: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case resolve
        case list
        case fill
        case file
        case save
        case listForms
        case fillForm
        case passkeyList
        case passkeyGet
        case passkeyCreate
        case copyCode
        case metadata
        case store
        case ask
        case status
    }

    public var version: Int
    public var kind: Kind?
    public var references: [String]
    public var command: String
    public var url: String?
    public var itemID: String?
    public var name: String?
    public var credentials: AgentCredentials?
    public var passkey: PasskeyRequest?
    public var value: String?
    public var create: Bool?
    public var agent: String?

    public init(references: [String], command: String) {
        self.version = 1
        self.kind = nil
        self.references = references
        self.command = command
    }

    public init(
        kind: Kind,
        command: String,
        url: String? = nil,
        itemID: String? = nil,
        name: String? = nil,
        credentials: AgentCredentials? = nil,
        passkey: PasskeyRequest? = nil,
        references: [String] = [],
        value: String? = nil,
        create: Bool? = nil
    ) {
        self.version = 1
        self.kind = kind
        self.references = references
        self.value = value
        self.create = create
        self.command = command
        self.url = url
        self.itemID = itemID
        self.name = name
        self.credentials = credentials
        self.passkey = passkey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind)
        references = try container.decodeIfPresent([String].self, forKey: .references) ?? []
        command = try container.decode(String.self, forKey: .command)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        itemID = try container.decodeIfPresent(String.self, forKey: .itemID)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        credentials = try container.decodeIfPresent(AgentCredentials.self, forKey: .credentials)
        passkey = try container.decodeIfPresent(PasskeyRequest.self, forKey: .passkey)
        agent = try container.decodeIfPresent(String.self, forKey: .agent)
        value = try container.decodeIfPresent(String.self, forKey: .value)
        create = try container.decodeIfPresent(Bool.self, forKey: .create)
    }
}

extension AgentRequest {
    public var readsValues: Bool {
        switch kind ?? .resolve {
        case .resolve, .fill, .fillForm, .file, .copyCode, .passkeyGet: return true
        case .metadata, .list, .listForms, .save, .passkeyList, .passkeyCreate, .store, .ask, .status: return false
        }
    }
}

public struct AgentFile: Codable, Equatable, Sendable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public struct AgentItem: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var username: String
    public var hasPassword: Bool
    public var hasOneTimeCode: Bool
    public var kind: String?
    public var signInWith: String?

    public init(_ item: Item) {
        id = item.id.uuidString
        title = item.title
        username = ItemTemplate.isForm(item.category) ? item.subtitle : item.username
        hasPassword = !item.password.isEmpty
        hasOneTimeCode = TOTPConfiguration(parsing: item.totp) != nil
        kind = item.category.rawValue
        signInWith = item.signInWith?.displayText
    }
}

public struct AgentCredentials: Codable, Equatable, Sendable {
    public var username: String
    public var password: String
    public var oneTimeCode: String?

    public init(username: String, password: String, oneTimeCode: String?) {
        self.username = username
        self.password = password
        self.oneTimeCode = oneTimeCode
    }
}

public struct AgentResponse: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case ok
        case locked
        case denied
        case error
    }

    public var status: Status
    public var values: [String?]?
    public var message: String?
    public var items: [AgentItem]?
    public var credentials: AgentCredentials?
    public var file: AgentFile?
    public var fields: [String: String]?
    public var passkeys: [PasskeyChoice]?
    public var passkeyCredential: PasskeyCredential?
    public var errorName: String?
    public var contents: VaultContents?

    public init(
        status: Status,
        values: [String?]? = nil,
        message: String? = nil,
        items: [AgentItem]? = nil,
        credentials: AgentCredentials? = nil,
        file: AgentFile? = nil,
        fields: [String: String]? = nil,
        passkeys: [PasskeyChoice]? = nil,
        passkeyCredential: PasskeyCredential? = nil,
        errorName: String? = nil,
        contents: VaultContents? = nil
    ) {
        self.status = status
        self.values = values
        self.message = message
        self.items = items
        self.credentials = credentials
        self.file = file
        self.fields = fields
        self.passkeys = passkeys
        self.passkeyCredential = passkeyCredential
        self.errorName = errorName
        self.contents = contents
    }

    public static func answering(_ request: AgentRequest, in vault: VaultContents, at date: Date = Date()) -> AgentResponse {
        if let refusal = vault.agentRefusal(for: request) { return refusal }
        let contents = request.agent == nil ? vault : vault.forAgents()
        switch request.kind ?? .resolve {
        case .resolve:
            return resolving(request, in: contents, at: date)
        case .metadata:
            return AgentResponse(status: .ok, contents: contents.withoutSecrets())
        case .list:
            guard let url = request.url, URLMatcher.isFillable(url) else {
                return AgentResponse(status: .error, message: "このページには入力できない")
            }
            return AgentResponse(status: .ok, items: URLMatcher.items(in: contents, for: url).map(AgentItem.init))
        case .fill:
            guard let url = request.url, URLMatcher.isFillable(url),
                  let id = request.itemID.flatMap(UUID.init(uuidString:)),
                  let item = contents.item(id: id), contents.isInBrowser(item)
            else {
                return AgentResponse(status: .error, message: "項目が見つからない")
            }
            guard URLMatcher.matches(item, pageURL: url) else {
                return AgentResponse(status: .error, message: "この項目に保存した URL と、ページの URL が違う")
            }
            let code = TOTPConfiguration(parsing: item.totp)?.code(at: date)
            return AgentResponse(
                status: .ok,
                credentials: AgentCredentials(username: item.username, password: item.password, oneTimeCode: code)
            )
        case .copyCode:
            guard let url = request.url, URLMatcher.isFillable(url),
                  let id = request.itemID.flatMap(UUID.init(uuidString:)),
                  let item = contents.item(id: id), contents.isInBrowser(item), URLMatcher.matches(item, pageURL: url)
            else {
                return AgentResponse(status: .error, message: "項目が見つからない")
            }
            guard let code = TOTPConfiguration(parsing: item.totp)?.code(at: date) else {
                return AgentResponse(status: .error, message: "この項目にはワンタイムパスワードがない")
            }
            return AgentResponse(status: .ok, credentials: AgentCredentials(username: "", password: "", oneTimeCode: code))
        case .file:
            do {
                let item = try contents.find(request.itemID ?? "")
                let attachment = try item.attachment(named: request.name)
                return AgentResponse(status: .ok, file: AgentFile(name: attachment.name, data: attachment.data))
            } catch {
                return AgentResponse(status: .error, message: error.localizedDescription)
            }
        case .save:
            return AgentResponse(status: .error, message: "ログインの保存は Password Manager アプリが開いているときだけ")
        case .store, .ask:
            return AgentResponse(status: .error, message: "値の保存は Password Manager アプリが開いているときだけ")
        case .status:
            return AgentResponse(status: .ok)
        case .listForms:
            guard let url = request.url, URLMatcher.isFillable(url) else {
                return AgentResponse(status: .error, message: "このページには入力できない")
            }
            let items = contents.browserItems
                .filter { ItemTemplate.isForm($0.category) }
                .filter { $0.category != .creditCard || URLMatcher.isSecure(url) }
                .sorted {
                    if $0.category != $1.category { return $0.category == .creditCard }
                    if $0.favorite != $1.favorite { return $0.favorite }
                    return $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
            return AgentResponse(status: .ok, items: items.map(AgentItem.init))
        case .fillForm:
            guard let url = request.url, URLMatcher.isFillable(url),
                  let id = request.itemID.flatMap(UUID.init(uuidString:)),
                  let item = contents.item(id: id), contents.isInBrowser(item), ItemTemplate.isForm(item.category)
            else {
                return AgentResponse(status: .error, message: "項目が見つからない")
            }
            if item.category == .creditCard && !URLMatcher.isSecure(url) {
                return AgentResponse(status: .error, message: "カードは https のページにだけ入力する")
            }
            return AgentResponse(status: .ok, fields: item.autofillFields)
        case .passkeyList:
            guard let url = request.url, let passkey = request.passkey else {
                return AgentResponse(status: .error, message: "依頼の形が違う")
            }
            do {
                let items = try contents.passkeyItems(for: passkey, pageURL: url)
                return AgentResponse(status: .ok, passkeys: items.map {
                    PasskeyChoice(itemID: $0.id.uuidString, title: $0.title, userName: $0.passkey?.displayName ?? $0.username)
                })
            } catch {
                return failure(error)
            }
        case .passkeyGet:
            guard let url = request.url, let passkey = request.passkey,
                  let id = request.itemID.flatMap(UUID.init(uuidString:)),
                  let item = contents.item(id: id), contents.isInBrowser(item), let stored = item.passkey
            else {
                return AgentResponse(status: .error, message: PasskeyError.notFound.localizedDescription, errorName: "NotAllowedError")
            }
            do {
                return AgentResponse(status: .ok, passkeyCredential: try WebAuthn.assert(stored, request: passkey, pageURL: url))
            } catch {
                return failure(error)
            }
        case .passkeyCreate:
            return AgentResponse(status: .error, message: "パスキーの保存は Password Manager アプリが開いているときだけ")
        }
    }

    public static func failure(_ error: Error) -> AgentResponse {
        AgentResponse(
            status: .error,
            message: error.localizedDescription,
            errorName: (error as? PasskeyError)?.domExceptionName ?? "NotAllowedError"
        )
    }

    public static func creatingPasskey(_ request: AgentRequest, in contents: inout VaultContents, at date: Date = Date()) -> AgentResponse {
        guard let url = request.url, let passkey = request.passkey else {
            return AgentResponse(status: .error, message: "依頼の形が違う")
        }
        do {
            let (item, credential) = try contents.savePasskey(passkey, pageURL: url, at: date)
            return AgentResponse(status: .ok, message: "「\(item.title)」にパスキーを保存した", items: [AgentItem(item)], passkeyCredential: credential)
        } catch {
            return failure(error)
        }
    }

    public static func saving(_ request: AgentRequest, in contents: inout VaultContents, at date: Date = Date()) -> AgentResponse {
        guard let url = request.url, let credentials = request.credentials else {
            return AgentResponse(status: .error, message: "依頼の形が違う")
        }
        do {
            let outcome = try contents.saveLogin(pageURL: url, username: credentials.username, password: credentials.password, at: date)
            return AgentResponse(status: .ok, message: outcome.message, items: [AgentItem(outcome.item)])
        } catch {
            return AgentResponse(status: .error, message: error.localizedDescription)
        }
    }

    public static func resolving(_ request: AgentRequest, in contents: VaultContents, at date: Date = Date()) -> AgentResponse {
        var values: [String?] = []
        for text in request.references {
            guard let reference = try? SecretReference(parsing: text) else {
                return AgentResponse(status: .error, message: ReferenceError.malformed(text).localizedDescription)
            }
            values.append(try? reference.resolve(in: contents, at: date))
        }
        return AgentResponse(status: .ok, values: values)
    }
}

public struct AgentPeer: Equatable, Sendable {
    public var uid: uid_t
    public var pid: pid_t

    public init(uid: uid_t, pid: pid_t) {
        self.uid = uid
        self.pid = pid
    }
}

public enum AgentError: Error, Equatable, LocalizedError {
    case socketPathTooLong(String)
    case system(String, Int32)
    case malformed

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path): return "ソケットのパスが長すぎる: \(path)"
        case .system(let call, let code): return "\(call) に失敗した（\(code)）"
        case .malformed: return "アプリとのやりとりの形が違う"
        }
    }
}

public enum AgentSocket {
    public static let maxMessageBytes = 256 * 1024
    public static let maxResponseBytes = 16 * 1024 * 1024

    public static func defaultPath(for store: VaultStore) -> String {
        store.supportDirectory.appendingPathComponent("agent.sock").path
    }

    static func makeAddress(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw AgentError.socketPathTooLong(path) }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (i, byte) in bytes.enumerated() { buffer[i] = byte }
            buffer[bytes.count] = 0
        }
        return address
    }

    static func makeSocket() throws -> Int32 {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw AgentError.system("socket", errno) }
        return fd
    }

    static func withAddress<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func setTimeout(_ fd: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                #if canImport(Darwin)
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                #else
                let n = Glibc.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                #endif
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    static func readLine(_ fd: Int32, limit: Int = maxMessageBytes) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= limit {
            #if canImport(Darwin)
            let n = Darwin.read(fd, &buffer, buffer.count)
            #else
            let n = Glibc.read(fd, &buffer, buffer.count)
            #endif
            if n <= 0 { return nil }
            if let newline = buffer[0..<n].firstIndex(of: UInt8(ascii: "\n")) {
                data.append(contentsOf: buffer[0..<newline])
                return data
            }
            data.append(contentsOf: buffer[0..<n])
        }
        return nil
    }

    static func readExact(_ fd: Int32, _ count: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: min(max(count, 1), 64 * 1024))
        while data.count < count {
            let want = min(buffer.count, count - data.count)
            #if canImport(Darwin)
            let n = Darwin.read(fd, &buffer, want)
            #else
            let n = Glibc.read(fd, &buffer, want)
            #endif
            if n <= 0 { return nil }
            data.append(contentsOf: buffer[0..<n])
        }
        return data
    }

    static func peer(of fd: Int32) -> AgentPeer? {
        #if canImport(Darwin)
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else { return nil }
        return AgentPeer(uid: uid, pid: pid)
        #else
        var credentials: (Int32, UInt32, UInt32) = (0, 0, 0)
        var length = socklen_t(MemoryLayout<(Int32, UInt32, UInt32)>.size)
        guard getsockopt(fd, SOL_SOCKET, 17, &credentials, &length) == 0 else { return nil }
        return AgentPeer(uid: uid_t(credentials.1), pid: pid_t(credentials.0))
        #endif
    }
}

public struct AgentClient: Sendable {
    public let path: String
    public var timeoutSeconds: Int

    public init(path: String, timeoutSeconds: Int = 120) {
        self.path = path
        self.timeoutSeconds = timeoutSeconds
    }

    public func send(_ request: AgentRequest) throws -> AgentResponse? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var address = try AgentSocket.makeAddress(path)
        let fd = try AgentSocket.makeSocket()
        defer { close(fd) }
        let connected = AgentSocket.withAddress(&address) { connect(fd, $0, $1) }
        guard connected == 0 else { return nil }
        AgentSocket.setTimeout(fd, seconds: timeoutSeconds)
        var payload = try JSONEncoder().encode(request)
        payload.append(UInt8(ascii: "\n"))
        guard AgentSocket.writeAll(fd, payload), let line = AgentSocket.readLine(fd, limit: AgentSocket.maxResponseBytes) else {
            throw AgentError.malformed
        }
        do {
            return try JSONDecoder().decode(AgentResponse.self, from: line)
        } catch {
            throw AgentError.malformed
        }
    }
}

final class SocketListener: @unchecked Sendable {
    let path: String
    let name: String
    let onClient: @Sendable (Int32) -> Void
    private let lock = NSLock()
    private var listener: Int32 = -1

    init(path: String, name: String, onClient: @escaping @Sendable (Int32) -> Void) {
        self.path = path
        self.name = name
        self.onClient = onClient
    }

    func start() throws {
        var address = try AgentSocket.makeAddress(path)
        unlink(path)
        let fd = try AgentSocket.makeSocket()
        let previous = umask(0o077)
        let bound = AgentSocket.withAddress(&address) { bind(fd, $0, $1) }
        umask(previous)
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw AgentError.system("bind", code)
        }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw AgentError.system("listen", code)
        }
        lock.lock()
        listener = fd
        lock.unlock()
        let thread = Thread { [weak self] in self?.acceptLoop(fd) }
        thread.name = name
        thread.start()
    }

    func stop() {
        lock.lock()
        let running = listener >= 0
        listener = -1
        lock.unlock()
        if running { unlink(path) }
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listener >= 0
    }

    func acceptLoop(_ fd: Int32) {
        defer { close(fd) }
        while true {
            lock.lock()
            let active = listener == fd
            lock.unlock()
            guard active else { return }
            var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, 200)
            if ready <= 0 { continue }
            let client = accept(fd, nil, nil)
            if client < 0 { continue }
            let onClient = self.onClient
            DispatchQueue.global(qos: .userInitiated).async {
                onClient(client)
            }
        }
    }
}

public final class AgentServer: @unchecked Sendable {
    public typealias Handler = @Sendable (AgentRequest, AgentPeer, @escaping @Sendable (AgentResponse) -> Void) -> Void

    let listener: SocketListener

    public init(path: String, handler: @escaping Handler) {
        listener = SocketListener(path: path, name: "password-manager.agent") { client in
            AgentServer.serve(client, handler: handler)
        }
    }

    public var path: String { listener.path }
    public func start() throws { try listener.start() }
    public func stop() { listener.stop() }
    public var isRunning: Bool { listener.isRunning }

    static func serve(_ client: Int32, handler: Handler) {
        AgentSocket.setTimeout(client, seconds: 120)
        let respond: @Sendable (AgentResponse) -> Void = { response in
            var data = (try? JSONEncoder().encode(response)) ?? Data()
            data.append(UInt8(ascii: "\n"))
            _ = AgentSocket.writeAll(client, data)
            close(client)
        }
        guard let peer = AgentSocket.peer(of: client), peer.uid == getuid() else {
            respond(AgentResponse(status: .denied, message: "別のユーザーからの接続は受けない"))
            return
        }
        guard let line = AgentSocket.readLine(client),
              let request = try? JSONDecoder().decode(AgentRequest.self, from: line),
              request.version == 1
        else {
            respond(AgentResponse(status: .error, message: AgentError.malformed.localizedDescription))
            return
        }
        handler(request, peer, respond)
    }
}
