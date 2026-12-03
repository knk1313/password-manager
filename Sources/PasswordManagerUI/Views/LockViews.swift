import AppKit
import PasswordManagerCore
import SwiftUI

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State var password = ""
    @State var confirmation = ""

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("保管庫を作る")
                .font(.largeTitle.bold())
            Text("マスターパスワードと、このあと表示する Secret Key の両方で保管庫を暗号化します。マスターパスワードは誰にも保存されず、忘れると開けません。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            VStack(alignment: .leading, spacing: 10) {
                SecureField("マスターパスワード（10文字以上）", text: $password)
                SecureField("もう一度", text: $confirmation)
                    .onSubmit(create)
                if !password.isEmpty {
                    StrengthMeter(password: password)
                }
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 340)
            ErrorBanner()
                .frame(maxWidth: 420)
            Button(action: create) {
                if model.isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text("保管庫を作る")
                }
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
            .disabled(password.isEmpty || confirmation.isEmpty || model.isWorking)
        }
        .padding(40)
        .frame(minWidth: 560, minHeight: 480)
    }

    func create() {
        Task { await model.createVault(password: password, confirmation: confirmation) }
    }
}

struct LockView: View {
    @EnvironmentObject var model: AppModel
    @State var password = ""
    @State var secretKey = ""
    @FocusState var passwordFocused: Bool
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 12 : 20) {
            Image(systemName: "lock.fill")
                .font(.system(size: compact ? 32 : 48))
                .foregroundStyle(.tint)
            if !compact {
                Text("保管庫はロックされています")
                    .font(.title2.bold())
            }
            VStack(spacing: 10) {
                if model.needsSecretKey {
                    TextField("Secret Key（P1-…）", text: $secretKey)
                        .font(.body.monospaced())
                }
                SecureField("マスターパスワード", text: $password)
                    .focused($passwordFocused)
                    .onSubmit(unlock)
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 320)
            ErrorBanner()
                .frame(maxWidth: 380)
                .alert(
                    "保管庫が前より古くなっています",
                    isPresented: Binding(get: { model.olderVaultMessage != nil }, set: { _ in })
                ) {
                    Button("この版を使う", role: .destructive) { model.acceptOlderVault() }
                    Button("開かない", role: .cancel) { model.rejectOlderVault() }
                } message: {
                    Text(model.olderVaultMessage ?? "")
                }
            HStack {
                if model.quickUnlockAvailable {
                    Button {
                        Task { await model.unlockWithBiometrics() }
                    } label: {
                        Label("Touch ID", systemImage: "touchid")
                    }
                }
                Button(action: unlock) {
                    if model.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("ロックを解除")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || model.isWorking)
            }
        }
        .padding(compact ? 20 : 40)
        .frame(minWidth: compact ? 0 : 520, minHeight: compact ? 0 : 420)
        .onAppear {
            passwordFocused = true
            if model.quickUnlockAvailable {
                Task { await model.unlockWithBiometrics() }
            }
        }
    }

    func unlock() {
        let typed = password
        password = ""
        Task { await model.unlock(password: typed, secretKeyText: secretKey) }
    }
}

struct EmergencyKitView: View {
    @EnvironmentObject var model: AppModel
    let key: SecretKey
    @State var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("緊急キット", systemImage: "cross.case")
                .font(.title2.bold())
            Text("別の Mac や、この Mac を初期化したあとに保管庫を開くには、Secret Key とマスターパスワードの両方が要ります。下の Secret Key を紙に書くか印刷して、Mac とは別の安全な場所に保管してください。マスターパスワードは書き添えずに覚えておきます。")
                .fixedSize(horizontal: false, vertical: true)
            Text(key.formatted)
                .font(.title3.monospaced().bold())
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text("保管庫の場所").font(.caption).foregroundStyle(.secondary)
                Text(model.vaultPath).font(.caption.monospaced()).textSelection(.enabled)
            }
            Toggle("Secret Key を控えた", isOn: $confirmed)
            HStack {
                Button("印刷…") { print() }
                Spacer()
                Button("閉じる") { model.emergencyKit = nil }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!confirmed)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    func print() {
        let text = """
        Password Manager 緊急キット

        Secret Key:
        \(key.formatted)

        マスターパスワード:
        ________________________________（手で書くか、覚えておく）

        保管庫の場所:
        \(model.vaultPath)

        作った日: \(Date().formatted(date: .long, time: .omitted))
        """
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        view.string = text
        view.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        NSPrintOperation(view: view).run()
    }
}
