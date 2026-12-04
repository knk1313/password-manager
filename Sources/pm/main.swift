#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
#if canImport(AppKit)
import AppKit
#endif
import PasswordManagerCore
import PMCLI

let version = "0.1.0"

enum TTYError: Error, LocalizedError {
    case unavailable
    case cancelled
    var errorDescription: String? {
        switch self {
        case .unavailable: return "端末がない。パスワードは端末から入力する"
        case .cancelled: return "入力が取り消された"
        }
    }
}

func promptHidden(_ message: String) throws -> String {
    let fd = open("/dev/tty", O_RDWR)
    guard fd >= 0 else { throw TTYError.unavailable }
    defer { close(fd) }
    _ = message.withCString { write(fd, $0, strlen($0)) }
    var original = termios()
    let hasTermios = tcgetattr(fd, &original) == 0
    if hasTermios {
        var silent = original
        silent.c_lflag &= ~tcflag_t(ECHO)
        tcsetattr(fd, TCSAFLUSH, &silent)
    }
    defer {
        if hasTermios { tcsetattr(fd, TCSAFLUSH, &original) }
        _ = "\n".withCString { write(fd, $0, 1) }
    }
    var bytes: [UInt8] = []
    var byte: UInt8 = 0
    while true {
        let n = read(fd, &byte, 1)
        if n <= 0 { throw TTYError.cancelled }
        if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { break }
        bytes.append(byte)
    }
    defer { for i in bytes.indices { bytes[i] = 0 } }
    return String(decoding: bytes, as: UTF8.self)
}

func findExecutable(_ name: String, path: String?) -> String? {
    if name.contains("/") { return name }
    for dir in (path ?? "/usr/bin:/bin").split(separator: ":") {
        let candidate = String(dir) + "/" + name
        if access(candidate, X_OK) == 0 { return candidate }
    }
    return nil
}

struct CommandNotFound: Error, LocalizedError {
    let name: String
    var errorDescription: String? { "コマンドが見つからない: \(name)" }
}

struct SystemRunner: ProcessRunner {
    func exec(_ command: [String], environment: [String: String]) throws -> Int32 {
        guard let path = findExecutable(command[0], path: environment["PATH"]) else {
            throw CommandNotFound(name: command[0])
        }
        let argv = command.map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        execve(path, argv, envp)
        throw POSIXError(.init(rawValue: errno) ?? .ENOENT)
    }

    func runMasked(_ command: [String], environment: [String: String], secrets: [String]) throws -> Int32 {
        guard let path = findExecutable(command[0], path: environment["PATH"]) else {
            throw CommandNotFound(name: command[0])
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = Array(command.dropFirst())
        process.environment = environment
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.standardInput
        try process.run()
        let group = DispatchGroup()
        for (pipe, target) in [(outPipe, FileHandle.standardOutput), (errPipe, FileHandle.standardError)] {
            group.enter()
            DispatchQueue.global().async {
                var masker = OutputMasker(secrets: secrets)
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    target.write(masker.feed(chunk))
                }
                target.write(masker.finish())
                group.leave()
            }
        }
        process.waitUntilExit()
        group.wait()
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    func capture(_ command: [String], environment: [String: String], directory: String?, timeout: TimeInterval) throws -> CapturedOutput {
        var name = command[0]
        if let directory, name.contains("/"), !name.hasPrefix("/") {
            name = (directory as NSString).appendingPathComponent(name)
        }
        guard let path = findExecutable(name, path: environment["PATH"]) else {
            throw CommandNotFound(name: command[0])
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = Array(command.dropFirst())
        process.environment = environment
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let collected = CapturedBuffer()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                collected.append(chunk)
            }
            finished.signal()
        }
        let timer = DispatchWorkItem {
            guard process.isRunning else { return }
            collected.markTimedOut()
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        process.waitUntilExit()
        timer.cancel()
        _ = finished.wait(timeout: .now() + 5)
        let status = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
        return collected.result(exitCode: status)
    }
}

final class CapturedBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var timedOut = false

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard data.count < CapturedOutput.limit else { return }
        data.append(chunk.prefix(CapturedOutput.limit - data.count))
    }

    func markTimedOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
    }

    func result(exitCode: Int32) -> CapturedOutput {
        lock.lock()
        defer { lock.unlock() }
        return CapturedOutput(exitCode: exitCode, output: data, timedOut: timedOut)
    }
}

#if canImport(AppKit)
let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

struct PasteboardWriter: ClipboardWriter {
    func copy(_ value: String, clearAfter seconds: Int) throws {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(value, forType: .string)
        board.setString("", forType: concealedType)
        let change = board.changeCount
        let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let clearer = Process()
        clearer.executableURL = me
        clearer.arguments = ["__clear-clipboard", String(change), String(seconds)]
        clearer.standardOutput = FileHandle.nullDevice
        clearer.standardError = FileHandle.nullDevice
        try clearer.run()
    }
}

func clearClipboardLater(change: Int, seconds: Int) -> Int32 {
    setsid()
    sleep(UInt32(max(0, seconds)))
    let board = NSPasteboard.general
    if board.changeCount == change {
        board.clearContents()
    }
    return 0
}
#endif

var arguments = Array(CommandLine.arguments.dropFirst())
#if canImport(AppKit)
if arguments.first == "__clear-clipboard", arguments.count == 3,
   let change = Int(arguments[1]), let seconds = Int(arguments[2]) {
    exit(clearClipboardLater(change: change, seconds: seconds))
}
#endif

let processEnvironment = ProcessInfo.processInfo.environment
let clipboard: ClipboardWriter?
#if canImport(AppKit)
clipboard = PasteboardWriter()
#else
clipboard = nil
#endif

struct StandardNativePort: NativeMessagePort {
    func readMessage() -> Data? {
        let header = FileHandle.standardInput.readData(ofLength: 4)
        guard let length = NativeMessaging.length(of: header), length <= NativeMessaging.maxIncomingBytes else { return nil }
        let body = FileHandle.standardInput.readData(ofLength: length)
        return body.count == length ? body : nil
    }

    func writeMessage(_ data: Data) {
        FileHandle.standardOutput.write(NativeMessaging.frame(data))
    }
}

let store = VaultStore.standard(
    environment: processEnvironment,
    revisions: RevisionStores.platformDefault(environment: processEnvironment)
)
let agent: AgentConnecting? = processEnvironment["PM_NO_AGENT"] == "1"
    ? nil
    : AgentClient(path: AgentSocket.defaultPath(for: store))

let environment = CLIEnvironment(
    readStdin: { FileHandle.standardInput.readDataToEndOfFile() },
    writeOut: { FileHandle.standardOutput.write(Data($0.utf8)) },
    writeErr: { FileHandle.standardError.write(Data($0.utf8)) },
    stdinIsTTY: isatty(STDIN_FILENO) == 1,
    stdoutIsTTY: isatty(STDOUT_FILENO) == 1,
    prompt: promptHidden,
    store: store,
    secretKeys: SecretKeyStores.platformDefault(environment: processEnvironment),
    processEnvironment: processEnvironment,
    runner: SystemRunner(),
    clipboard: clipboard,
    agent: agent,
    nativePort: StandardNativePort(),
    version: version
)

exit(CLI(environment: environment).run(arguments))
