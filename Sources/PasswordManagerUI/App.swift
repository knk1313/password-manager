import AppKit
import PasswordManagerCore
import SwiftUI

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
            model.copy(PasswordGenerator.generate(GeneratorOptions()))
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
