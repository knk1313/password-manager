import AppKit
import PasswordManagerCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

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
            Button("別の Mac の保管庫を開く…") { openVaultFile(model) }
                .buttonStyle(.link)
        }
        .padding(40)
        .frame(minWidth: 560, minHeight: 480)
    }

    func create() {
        Task { await model.createVault(password: password, confirmation: confirmation) }
    }
}

@MainActor
func openVaultFile(_ model: AppModel) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if let type = UTType(filenameExtension: "pmvault") {
        panel.allowedContentTypes = [type]
    }
    panel.prompt = "この保管庫を使う"
    panel.message = "iCloud Drive などに移した vault.pmvault を選んでください"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    model.useVault(at: url)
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
            if !compact && model.canRelocateVault {
                Button("別の保管庫を開く…") { openVaultFile(model) }
                    .buttonStyle(.link)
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
                Button("PDF で保存…") { savePDF() }
                Spacer()
                Button("閉じる") { model.emergencyKit = nil }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!confirmed)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    var kit: EmergencyKit {
        EmergencyKit(secretKey: key, vaultPath: model.vaultPath, createdAt: Date())
    }

    func print() {
        guard let document = PDFDocument(data: kit.pdfData()),
              let operation = document.printOperation(for: nil, scalingMode: .pageScaleToFit, autoRotate: true) else { return }
        operation.run()
    }

    func savePDF() {
        let kit = kit
        let panel = NSSavePanel()
        panel.nameFieldStringValue = kit.fileName
        panel.allowedContentTypes = [.pdf]
        panel.message = "印刷したら、PDF は消すか、Mac とは別の安全な場所に移してください"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try kit.pdfData().write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            model.errorMessage = "PDF を保存できなかった（\(error.localizedDescription)）"
        }
    }
}
