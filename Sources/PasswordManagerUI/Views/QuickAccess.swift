import AppKit
import PasswordManagerCore
import SwiftUI

final class QuickAccessPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickAccessController {
    let model: AppModel
    private var panel: QuickAccessPanel?
    private var target: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
    }

    func toggle() {
        if let panel, panel.isVisible {
            close()
        } else {
            show()
        }
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let frontmost = NSWorkspace.shared.frontmostApplication
        target = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        panel.contentView = NSHostingView(
            rootView: QuickAccessView(
                close: { [weak self] in self?.close() },
                targetName: target?.localizedName,
                targetApp: target?.bundleIdentifier,
                fill: { [weak self] item in
                    guard let self else { return "入力できませんでした" }
                    return self.fill(item)
                }
            ).environmentObject(model)
        )
        panel.center()
        if let frame = panel.screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    func fill(_ item: Item) -> String? {
        guard let target, !target.isTerminated else { return "入力先のアプリがありません" }
        let steps = AutoType.steps(for: item)
        guard !steps.isEmpty else { return "ユーザー名もパスワードもありません" }
        guard AutoType.isTrusted else {
            AutoType.askForTrust()
            return "システム設定の「アクセシビリティ」で Password Manager を許可してから、もう一度押してください"
        }
        model.markUsed(item.id, app: target.bundleIdentifier)
        close()
        NSApp.hide(nil)
        _ = target.activate()
        let pid = target.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            AutoType.type(steps, into: pid) { _ in }
        }
        return nil
    }

    func makePanel() -> QuickAccessPanel {
        let panel = QuickAccessPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        return panel
    }
}

struct QuickAccessView: View {
    @EnvironmentObject var model: AppModel
    let close: () -> Void
    var targetName: String? = nil
    var targetApp: String? = nil
    var fill: (Item) -> String? = { _ in nil }
    @State var query = ""
    @State var selection = 0
    @State var copiedMessage: String?
    @FocusState var searchFocused: Bool

    var results: [Item] { Array(model.quickAccessItems(query: query, app: targetApp).prefix(50)) }

    var rememberedID: UUID? { model.rememberedItem(forApp: targetApp) }

    var body: some View {
        Group {
            if model.phase == .unlocked {
                unlocked
            } else {
                LockView(compact: true)
                    .padding()
            }
        }
        .frame(width: 560, height: 380)
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }

    var unlocked: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("項目を探す", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit(submit)
                    .onKeyPress(.downArrow) {
                        selection = min(selection + 1, max(results.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        selection = max(selection - 1, 0)
                        return .handled
                    }
            }
            .padding(12)
            Divider()
            if results.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollViewReader { proxy in
                    List(Array(results.enumerated()), id: \.element.id) { index, item in
                        QuickAccessRow(item: item, selected: index == selection, rememberedFor: item.id == rememberedID ? targetName : nil)
                            .id(index)
                            .contextMenu {
                                if item.id == rememberedID, let targetApp {
                                    Button("\(targetName ?? "このアプリ") で先に出すのをやめる") { model.forgetApp(targetApp) }
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = index
                                copyPassword()
                            }
                    }
                    .listStyle(.plain)
                    .onChange(of: selection) { _, value in proxy.scrollTo(value) }
                }
            }
            Divider()
            HStack(spacing: 14) {
                if let copiedMessage {
                    Label(copiedMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("↩ パスワード").foregroundStyle(.secondary)
                    Text("⇧↩ ユーザー名").foregroundStyle(.secondary)
                    Text("⌥↩ ワンタイム").foregroundStyle(.secondary)
                    Text("⌃↩ サイトを開く").foregroundStyle(.secondary)
                    if let targetName {
                        Text("⌘↩ \(targetName) に入力").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("esc 閉じる").foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(8)
        }
        .onAppear { searchFocused = true }
        .onChange(of: query) { selection = 0 }
    }

    func submit() {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if let item = current, let problem = fill(item) {
                copiedMessage = problem
            }
        } else if flags.contains(.shift) {
            copy(\.username, label: "ユーザー名")
        } else if flags.contains(.option) {
            copyOneTimeCode()
        } else if flags.contains(.control) {
            openSite()
        } else {
            copyPassword()
        }
    }

    var current: Item? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    func copyPassword() {
        if let item = current, item.category == .sshKey {
            guard let key = item.sshKey else {
                copiedMessage = "秘密鍵を読み取れません"
                return
            }
            model.copy(key.authorizedKey)
            finish("\(item.title) の公開鍵をコピーした")
            return
        }
        if let item = current, let signIn = item.signInWith {
            copiedMessage = "\(item.title) は \(signIn.displayText) でサインインする"
            return
        }
        copy(\.password, label: "パスワード")
    }

    func copy(_ keyPath: KeyPath<Item, String>, label: String) {
        guard let item = current else { return }
        let value = item[keyPath: keyPath]
        guard !value.isEmpty else {
            copiedMessage = "\(label)がありません"
            return
        }
        model.copy(value, from: item.id)
        finish("\(item.title) の\(label)をコピーした")
    }

    func openSite() {
        guard let item = current,
              let url = item.urls.lazy.compactMap({ URL(string: $0) }).first(where: { ["https", "http"].contains($0.scheme?.lowercased() ?? "") })
        else {
            copiedMessage = "開ける URL がありません"
            return
        }
        model.markUsed(item.id)
        close()
        NSWorkspace.shared.open(url)
    }

    func copyOneTimeCode() {
        guard let item = current, let totp = TOTPConfiguration(parsing: item.totp) else {
            copiedMessage = "ワンタイムパスワードがありません"
            return
        }
        model.copy(totp.code(at: Date()), from: item.id)
        finish("\(item.title) のワンタイムパスワードをコピーした")
    }

    func finish(_ message: String) {
        copiedMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            close()
            NSApp.hide(nil)
        }
    }
}

struct QuickAccessRow: View {
    let item: Item
    let selected: Bool
    var rememberedFor: String? = nil

    var body: some View {
        HStack {
            ItemIcon(item: item, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.caption).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            Spacer()
            if let rememberedFor {
                Text("\(rememberedFor) で前に入力").font(.caption).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            if item.favorite {
                Image(systemName: "star.fill").font(.caption)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
    }
}
