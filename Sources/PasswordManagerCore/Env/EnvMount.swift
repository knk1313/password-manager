import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct EnvMount: Codable, Equatable, Sendable {
    public var path: String
    public var template: String
    public var createdAt: Date

    public init(path: String, template: String, createdAt: Date = Date()) {
        self.path = path
        self.template = template
        self.createdAt = createdAt
    }

    public var references: [SecretReference] {
        ((try? EnvFile.parse(template)) ?? []).compactMap { variable in
            SecretReference.isReference(variable.value) ? try? SecretReference(parsing: variable.value) : nil
        }
    }
}

public enum EnvMountError: Error, Equatable, LocalizedError {
    case notRegularFile(String)
    case alreadyMounted(String)
    case notMounted(String)
    case pipeFailed(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .notRegularFile(let path): return "\(path) はふつうのファイルではない"
        case .alreadyMounted(let path): return "\(path) はもうマウントしている"
        case .notMounted(let path): return "\(path) はマウントしていない"
        case .pipeFailed(let path, let code): return "\(path) に名前付きパイプを作れない（\(String(cString: strerror(code)))）"
        }
    }
}

public enum EnvFileKind: Equatable, Sendable {
    case missing
    case regular
    case pipe
    case other
}

public enum EnvMountFile {
    public static let lockedText = "# Password Manager がロック中なので、値を出していない\n"
    public static let deniedText = "# この .env を読むことは許可されていない\n"

    public static func standardPath(_ path: String, relativeTo directory: String = FileManager.default.currentDirectoryPath) -> String {
        let absolute = path.hasPrefix("/") ? path : (directory as NSString).appendingPathComponent(path)
        return URL(fileURLWithPath: absolute).standardizedFileURL.path
    }

    public static func kind(of path: String) -> EnvFileKind {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .missing }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .regular
        case S_IFIFO: return .pipe
        default: return .other
        }
    }

    public static func makePipe(at path: String) throws {
        guard mkfifo(path, 0o600) == 0 else { throw EnvMountError.pipeFailed(path, errno) }
    }

    public static func render(_ template: String, contents: VaultContents, at date: Date = Date()) -> String {
        guard let variables = try? EnvFile.parse(template) else { return "# テンプレートを読めない\n" }
        var lines: [String] = []
        for variable in variables {
            guard SecretReference.isReference(variable.value) else {
                lines.append("\(variable.key)=\(quote(variable.value))")
                continue
            }
            do {
                let value = try SecretReference(parsing: variable.value).resolve(in: contents, at: date)
                lines.append("\(variable.key)=\(quote(value))")
            } catch {
                lines.append("# \(variable.key): \(variable.value) を読めない")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func quote(_ value: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-./:@+,%"))
        if value.unicodeScalars.allSatisfy({ $0.isASCII && plain.contains($0) }) { return value }
        if !value.contains("'") && !value.contains("\n") { return "'\(value)'" }
        var out = "\""
        for character in value {
            switch character {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            default: out.append(character)
            }
        }
        return out + "\""
    }
}

public final class EnvPipeServer: @unchecked Sendable {
    public let path: String
    let content: @Sendable () -> String
    let lock = NSLock()
    var stopped = false
    var readCount = 0
    let finished = DispatchSemaphore(value: 0)

    public init(path: String, content: @escaping @Sendable () -> String) {
        self.path = path
        self.content = content
    }

    public var reads: Int {
        lock.lock()
        defer { lock.unlock() }
        return readCount
    }

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    public func start() {
        signal(SIGPIPE, SIG_IGN)
        let thread = Thread { [self] in
            serve()
            finished.signal()
        }
        thread.name = "env-pipe"
        thread.start()
    }

    func serve() {
        while !isStopped {
            guard EnvMountFile.kind(of: path) == .pipe else { return }
            let descriptor = open(path, O_WRONLY | O_NOFOLLOW)
            if descriptor < 0 {
                if errno == EINTR { continue }
                return
            }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFIFO, !isStopped else {
                close(descriptor)
                return
            }
            let bytes = Array(content().utf8)
            var offset = 0
            while offset < bytes.count {
                let written = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
                if written < 0 {
                    if errno == EINTR { continue }
                    break
                }
                offset += written
            }
            lock.lock()
            readCount += 1
            lock.unlock()
            close(descriptor)
            usleep(50_000)
        }
    }

    public func stop() {
        lock.lock()
        let already = stopped
        stopped = true
        lock.unlock()
        guard !already else { return }
        let reader = open(path, O_RDONLY | O_NONBLOCK)
        _ = finished.wait(timeout: .now() + 1)
        if reader >= 0 { close(reader) }
    }
}

public enum EnvMountList {
    public static let fileName = "env-mounts.json"

    public static func encode(_ mounts: [EnvMount]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(mounts.map(\.path).sorted())
    }

    public static func decode(_ data: Data) -> [String] {
        ((try? JSONDecoder().decode([String].self, from: data)) ?? []).filter { $0.hasPrefix("/") }
    }
}

public final class EnvMountService: @unchecked Sendable {
    public typealias Authorize = @Sendable (EnvMount) -> Bool

    let lock = NSLock()
    var servers: [String: EnvPipeServer] = [:]
    var mounts: [String: EnvMount] = [:]
    var contents: VaultContents?
    var granted: Set<String> = []
    var denied: Set<String> = []
    let authorize: Authorize?
    let now: @Sendable () -> Date

    public init(authorize: Authorize? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.authorize = authorize
        self.now = now
    }

    public func update(_ contents: VaultContents?) {
        lock.lock()
        self.contents = contents
        if contents == nil {
            granted = []
            denied = []
        }
        let wanted = Dictionary((contents?.envMounts ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        if contents != nil { mounts = wanted }
        lock.unlock()
        refresh()
    }

    public func serveWhileLocked(_ paths: [String]) {
        lock.lock()
        if contents == nil {
            for path in paths where mounts[path] == nil {
                mounts[path] = EnvMount(path: path, template: "")
            }
        }
        lock.unlock()
        refresh()
    }

    public func refresh() {
        lock.lock()
        let wanted = mounts
        var starting: [EnvPipeServer] = []
        var stopping: [EnvPipeServer] = []
        for (path, server) in servers where wanted[path] == nil || EnvMountFile.kind(of: path) != .pipe {
            stopping.append(server)
            servers[path] = nil
        }
        for path in wanted.keys where servers[path] == nil && EnvMountFile.kind(of: path) == .pipe {
            let server = EnvPipeServer(path: path) { [weak self] in self?.output(for: path) ?? EnvMountFile.lockedText }
            servers[path] = server
            starting.append(server)
        }
        lock.unlock()
        stopping.forEach { $0.stop() }
        starting.forEach { $0.start() }
    }

    public func stopAll() {
        lock.lock()
        let all = Array(servers.values)
        servers = [:]
        mounts = [:]
        lock.unlock()
        all.forEach { $0.stop() }
    }

    public var serving: [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return servers.mapValues(\.reads)
    }

    func output(for path: String) -> String {
        lock.lock()
        guard let contents, let mount = mounts[path] else {
            lock.unlock()
            return EnvMountFile.lockedText
        }
        if denied.contains(path) {
            lock.unlock()
            return EnvMountFile.deniedText
        }
        let needsGrant = authorize != nil && !granted.contains(path)
        lock.unlock()
        if needsGrant, let authorize {
            let allowed = authorize(mount)
            lock.lock()
            if allowed { granted.insert(path) } else { denied.insert(path) }
            let current = self.contents
            lock.unlock()
            guard allowed else { return EnvMountFile.deniedText }
            guard let current else { return EnvMountFile.lockedText }
            return EnvMountFile.render(mount.template, contents: current, at: now())
        }
        return EnvMountFile.render(mount.template, contents: contents, at: now())
    }
}
