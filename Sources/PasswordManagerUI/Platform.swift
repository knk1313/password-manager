import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import LocalAuthentication
import PasswordManagerCore

public protocol BiometricAuthenticator {
    var isAvailable: Bool { get }
    func authenticate(reason: String) async throws
    func authorize(reason: String) async throws
}

extension BiometricAuthenticator {
    public func authorize(reason: String) async throws {
        try await authenticate(reason: reason)
    }
}

public struct SystemBiometrics: BiometricAuthenticator {
    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var policy: LAPolicy {
        defaults.bool(forKey: SettingsKey.appleWatch) ? .deviceOwnerAuthenticationWithBiometricsOrWatch : .deviceOwnerAuthenticationWithBiometrics
    }

    public static var touchIDAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    public static var watchAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithWatch, error: nil)
    }

    public var isAvailable: Bool {
        LAContext().canEvaluatePolicy(policy, error: nil)
    }

    public func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        _ = try await context.evaluatePolicy(policy, localizedReason: reason)
    }

    public func authorize(reason: String) async throws {
        _ = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }
}

public struct TerminalSession: Equatable, Sendable {
    public var key: String
    public var name: String

    public init(key: String, name: String) {
        self.key = key
        self.name = name
    }

    static func processInfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func command(of info: kinfo_proc) -> String {
        var comm = info.kp_proc.p_comm
        return withUnsafeBytes(of: &comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    public static func of(_ peer: AgentPeer) -> TerminalSession {
        guard let info = processInfo(peer.pid) else {
            return TerminalSession(key: "pid:\(peer.pid)", name: "pid \(peer.pid)")
        }
        let parent = info.kp_eproc.e_ppid
        let name = processInfo(parent).map(command(of:)) ?? "pid \(parent)"
        let tty = info.kp_eproc.e_tdev
        if tty != -1 {
            return TerminalSession(key: "tty:\(tty)", name: name)
        }
        return TerminalSession(key: "pid:\(parent)", name: name)
    }
}

public final class ClipboardManager {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")

    let pasteboard: NSPasteboard
    private var ownedChangeCount: Int?
    private var generation = 0

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func copy(_ value: String, clearAfter seconds: Int) {
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        pasteboard.setData(Data(), forType: ClipboardManager.concealedType)
        pasteboard.setString(Bundle.main.bundleIdentifier ?? "com.knk1313.password-manager", forType: ClipboardManager.sourceType)
        let change = pasteboard.changeCount
        ownedChangeCount = change
        generation += 1
        let current = generation
        guard seconds > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            guard let self, self.generation == current else { return }
            self.clearNowIfOwned()
        }
    }

    public func clearNowIfOwned() {
        guard let owned = ownedChangeCount, pasteboard.changeCount == owned else { return }
        pasteboard.clearContents()
        ownedChangeCount = nil
    }
}

public final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void

    public init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.action() }
            return noErr
        }, 1, &spec, context, &handlerRef)
        guard installed == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x504D_4752), id: 1)
        let registered = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard registered == noErr else { return nil }
    }

    public static func quickAccess(action: @escaping () -> Void) -> GlobalHotKey? {
        GlobalHotKey(keyCode: UInt32(kVK_ANSI_Backslash), modifiers: UInt32(optionKey | cmdKey), action: action)
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

public enum AutoTypeStep: Equatable, Sendable {
    case text(String)
    case tab
}

public enum AutoType {
    public static func steps(for item: Item) -> [AutoTypeStep] {
        guard item.category != .sshKey else { return [] }
        switch (item.username.isEmpty, item.password.isEmpty) {
        case (false, false): return [.text(item.username), .tab, .text(item.password)]
        case (true, false): return [.text(item.password)]
        case (false, true): return [.text(item.username)]
        case (true, true): return []
        }
    }

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    public static func askForTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public static func type(_ steps: [AutoTypeStep], into pid: pid_t, completion: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let source = CGEventSource(stateID: .hidSystemState)
            let presses: [String?] = steps.flatMap { step -> [String?] in
                switch step {
                case .tab: return [nil]
                case .text(let text): return text.map { String($0) }
                }
            }
            for text in presses {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    completion(false)
                    return
                }
                press(source: source, key: text == nil ? CGKeyCode(kVK_Tab) : 0, text: text)
            }
            completion(true)
        }
    }

    static func press(source: CGEventSource?, key: CGKeyCode, text: String?) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            if let text {
                let units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event.flags = []
            event.post(tap: .cghidEventTap)
            usleep(6_000)
        }
    }
}

public struct SecretAsk: Equatable, Sendable {
    public var requester: String
    public var command: String
    public var item: String
    public var field: String
    public var note: String?
    public var replacing: Bool

    public init(requester: String, command: String, item: String, field: String, note: String?, replacing: Bool) {
        self.requester = requester
        self.command = command
        self.item = item
        self.field = field
        self.note = note
        self.replacing = replacing
    }

    public var title: String {
        "\(requester) が「\(item)」の \(field) を求めている"
    }

    public var detail: String {
        var lines = ["「\(command)」からの求め。"]
        if let note, !note.isEmpty { lines.append("エージェントが書いた理由: \(note)") }
        lines.append(replacing ? "いまの値を上書きする（前の値は履歴に残る）。" : "入れた値は保管庫に保存する。")
        lines.append("エージェントには値でなく参照だけを返す。マスターパスワードはここに入れない。")
        return lines.joined(separator: "\n")
    }
}

public enum SecretPrompt {
    @MainActor
    public static func ask(_ ask: SecretAsk) async -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = ask.title
        alert.informativeText = ask.detail
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = ask.field
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "断る")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
