import AppKit
import PasswordManagerCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let model = AppModel()
    lazy var quickAccess = QuickAccessController(model: model)
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.startMonitoring()
        hotKey = GlobalHotKey.quickAccess { [weak self] in
            Task { @MainActor in self?.quickAccess.toggle() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.prepareForQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.phase {
            case .setup:
                SetupView()
            case .locked:
                LockView()
            case .unlocked:
                MainView()
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .sheet(isPresented: Binding(
            get: { model.emergencyKit != nil },
            set: { if !$0 { model.emergencyKit = nil } }
        )) {
            if let key = model.emergencyKit {
                EmergencyKitView(key: key)
                    .environmentObject(model)
                    .interactiveDismissDisabled()
            }
        }
        .alert("読み込みました", isPresented: Binding(
            get: { model.importMessage != nil },
            set: { if !$0 { model.importMessage = nil } }
        )) {
            Button("OK") { model.importMessage = nil }
        } message: {
            Text(model.importMessage ?? "")
        }
        .alert("書き出しました", isPresented: Binding(
            get: { model.exportMessage != nil },
            set: { if !$0 { model.exportMessage = nil } }
        )) {
            Button("OK") { model.exportMessage = nil }
        } message: {
            Text(model.exportMessage ?? "")
        }
        .alert("別の Mac の変更をまとめました", isPresented: Binding(
            get: { model.syncMessage != nil },
            set: { if !$0 { model.syncMessage = nil } }
        )) {
            Button("OK") { model.syncMessage = nil }
        } message: {
            Text(model.syncMessage ?? "")
        }
        .sheet(isPresented: $model.showingExport) {
            ExportView()
                .environmentObject(model)
        }
    }
}

struct VaultCommands: Commands {
    @ObservedObject var model: AppModel
    let quickAccess: () -> Void

    var body: some Commands {
        CommandMenu("保管庫") {
            Button("クイックアクセス") { quickAccess() }
                .keyboardShortcut("\\", modifiers: [.command, .option])
            Divider()
            Button("ロック") { model.lock() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(model.phase != .unlocked)
            Button("緊急キットを表示…") { model.showEmergencyKit() }
                .disabled(model.phase != .unlocked)
            Divider()
            Button("項目を複製") {
                if let item = model.selectedItem { model.duplicate(item.id) }
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(model.phase != .unlocked || model.selectedItem.map(\.isDeleted) != false)
            Button("パスワードを大きく表示") {
                if let item = model.selectedItem { model.showLargeType("\(item.title) のパスワード", item.password) }
            }
            .keyboardShortcut("y", modifiers: [.command, .shift])
            .disabled(model.phase != .unlocked || (model.selectedItem?.password.isEmpty ?? true) || model.selectedItem?.category == .sshKey)
        }
        CommandGroup(after: .importExport) {
            Button("パスワードを CSV から読み込む…") { chooseCSV() }
                .disabled(model.phase != .unlocked)
            Button("1Password から読み込む…") { choose1PUX() }
                .disabled(model.phase != .unlocked)
            Button("保管庫を書き出す…") { model.showingExport = true }
                .disabled(model.phase != .unlocked)
            Button("共有ファイルを開く…") { model.showingReceiveShare = true }
                .disabled(model.phase != .unlocked)
            Button("認証アプリの QR コードを画面から取り込む") {
                Task { await model.importOneTimeCodes() }
            }
            .disabled(model.phase != .unlocked)
        }
    }

    func choose1PUX() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: OnePUXImporter.fileExtension) ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "1Password の「書き出す」で 1PUX を選んで作ったファイルを選ぶ"
        if panel.runModal() == .OK, let url = panel.url {
            model.import1PUX(from: url)
        }
    }

    func chooseCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.message = "1Password・Apple パスワード・Chrome・Bitwarden・Firefox から書き出した CSV を選ぶ"
        if panel.runModal() == .OK, let url = panel.url {
            model.importCSV(from: url)
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) var openWindow
    let quickAccess: () -> Void

    var body: some View {
        Button("クイックアクセス…") { quickAccess() }
            .keyboardShortcut("\\", modifiers: [.command, .option])
        Button("Password Manager を開く") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        Divider()
        Button("パスワードを作る…") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "generator")
        }
        Button("パスワードを作ってコピー") {
            model.copyGenerated(PasswordGenerator.generate(GeneratorOptions()))
        }
        if model.phase == .unlocked {
            Button("ロック") { model.lock() }
        }
        Divider()
        Button("終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

public struct PasswordManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    public init() {}

    public var body: some Scene {
        WindowGroup("Password Manager", id: "main") {
            RootView()
                .environmentObject(delegate.model)
        }
        .commands {
            VaultCommands(model: delegate.model) { delegate.quickAccess.toggle() }
        }
        Window("パスワードを作る", id: "generator") {
            GeneratorView()
                .environmentObject(delegate.model)
        }
        .windowResizability(.contentSize)
        Settings {
            SettingsView()
                .environmentObject(delegate.model)
        }
        MenuBarExtra("Password Manager", systemImage: "key.fill") {
            MenuBarContent { delegate.quickAccess.toggle() }
                .environmentObject(delegate.model)
        }
    }
}
