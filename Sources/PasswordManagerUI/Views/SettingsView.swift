import AppKit
import PasswordManagerCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("一般", systemImage: "gearshape") }
            SecuritySettings()
                .tabItem { Label("セキュリティ", systemImage: "lock.shield") }
            BackupSettings()
                .tabItem { Label("バックアップ", systemImage: "clock.arrow.circlepath") }
            AgentActivitySettings()
                .tabItem { Label("利用履歴", systemImage: "list.bullet.rectangle") }
        }
        .frame(width: 480)
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(SettingsKey.clipboardSeconds) var clipboardSeconds = 90
    @AppStorage(SettingsKey.copyCodeAfterFill) var copyCodeAfterFill = true

    var body: some View {
        Form {
            Picker("コピーした内容を消すまで", selection: $clipboardSeconds) {
                Text("30秒").tag(30)
                Text("90秒").tag(90)
                Text("3分").tag(180)
                Text("消さない").tag(0)
            }
            Toggle("Chrome で入力したあと、ワンタイムパスワードをコピーする", isOn: $copyCodeAfterFill)
            Text("コードの欄が次のページにあるときに、貼り付けるだけで済みます。")
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("クイックアクセス") {
                Text("⌥⌘\\").font(.body.monospaced())
            }
            Toggle("サイトのアイコンを出す", isOn: Binding(
                get: { model.siteIconsEnabled },
                set: { model.siteIconsEnabled = $0 }
            ))
            Text("ログインの URL のサイトから直接取り、保管庫の鍵で暗号化してこの Mac に置きます。切るとアイコンを消します。")
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("保管庫の場所") {
                Text(model.vaultPath)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
            HStack {
                Spacer()
                Button("Finder で表示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.vaultPath)])
                }
                Button("移す…") { chooseFolder() }
                    .disabled(!model.canRelocateVault || model.phase != .unlocked)
            }
            if !model.canRelocateVault {
                Text("PM_VAULT で場所を決めているので、ここからは移せません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("iCloud Drive などのフォルダに移すと、別の Mac でも同じ保管庫を使えます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "ここに移す"
        panel.message = "保管庫を移すフォルダを選んでください"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.moveVault(to: url)
    }
}

struct SecuritySettings: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(SettingsKey.autoLockMinutes) var autoLockMinutes = 10
    @AppStorage(SettingsKey.lockOnSleep) var lockOnSleep = true
    @AppStorage(SettingsKey.touchID) var touchID = true
    @AppStorage(SettingsKey.appleWatch) var appleWatch = false
    @AppStorage(SettingsKey.quickUnlockHours) var quickUnlockHours = 12
    @AppStorage(SettingsKey.cliIntegration) var cliIntegration = false
    @AppStorage(SettingsKey.sshAgent) var sshAgent = false
    @State var newPassword = ""
    @State var confirmation = ""
    @State var changed = false

    var body: some View {
        Form {
            Section("ロック") {
                Picker("操作がないとロック", selection: $autoLockMinutes) {
                    Text("1分").tag(1)
                    Text("5分").tag(5)
                    Text("10分").tag(10)
                    Text("30分").tag(30)
                    Text("1時間").tag(60)
                    Text("しない").tag(0)
                }
                Toggle("スリープや画面ロックでロック", isOn: $lockOnSleep)
            }
            Section {
                Toggle("Touch ID で開く", isOn: $touchID)
                    .disabled(!model.biometricsAvailable)
                    .onChange(of: touchID) { _, enabled in
                        if !enabled { model.forgetQuickUnlock() }
                    }
                Toggle("Apple Watch でも開く", isOn: $appleWatch)
                    .disabled(!touchID || !SystemBiometrics.watchAvailable)
                    .onChange(of: appleWatch) { _, _ in model.refreshLockState() }
                Picker("マスターパスワードを聞き直す間隔", selection: $quickUnlockHours) {
                    Text("4時間").tag(4)
                    Text("12時間").tag(12)
                    Text("24時間").tag(24)
                    Text("72時間").tag(72)
                }
                .disabled(!touchID)
            } header: {
                Text("Touch ID と Apple Watch")
            } footer: {
                Text(model.biometricsAvailable
                     ? "Apple Watch は、ロックを解除して腕に着けていれば、サイドボタンを2回押して開けます。アプリを終了すると、次はマスターパスワードが要ります。"
                     : "この Mac では Touch ID が使えません。Apple Watch で開くには、システム設定の「Touch ID とパスワード」で Apple Watch を入れます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("pm コマンドと Chrome 拡張からこのアプリの保管庫を使う", isOn: $cliIntegration)
                    .onChange(of: cliIntegration) { _, _ in model.updateAgentServer() }
                if cliIntegration {
                    HStack {
                        Text(model.cliAgentGrants.isEmpty
                             ? "許可しているターミナル・ブラウザーはありません"
                             : "許可しているもの: \(model.cliAgentGrants.map(grantLabel).sorted().joined(separator: ", "))")
                        Spacer()
                        Button("許可を取り消す") { model.revokeAgentGrants() }
                            .disabled(model.cliAgentGrants.isEmpty)
                    }
                    if let problem = model.agentProblem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            } header: {
                Text("pm コマンドと Chrome 拡張")
            } footer: {
                Text("アプリが開いている間は、ターミナルや Chrome ごとに Touch ID かログインパスワードで1回許可すると、pm get・read・run と Chrome 拡張がマスターパスワードなしで動きます。10分使わないか12時間たつか、ロックすると許可は消えます。AI エージェントの中からは許可した項目の値だけを使え、別の項目の値にはもう一度許可が要ります。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("SSH エージェントを使う", isOn: $sshAgent)
                    .onChange(of: sshAgent) { _, _ in model.updateSSHAgentServer() }
                if sshAgent {
                    LabeledContent("ソケット") {
                        Text(model.sshAgentPath)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    Button("~/.ssh/config に書く行をコピー") {
                        model.copy("Host *\n  IdentityAgent \"\(model.sshAgentPath)\"\n")
                    }
                    HStack {
                        Text(model.sshAgentGrants.isEmpty
                             ? "許可しているターミナルはありません"
                             : "許可しているもの: \(model.sshAgentGrants.map(\.session.name).sorted().joined(separator: ", "))")
                        Spacer()
                        Button("許可を取り消す") { model.revokeSSHAgentGrants() }
                            .disabled(model.sshAgentGrants.isEmpty)
                    }
                    if let problem = model.sshAgentProblem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            } header: {
                Text("SSH")
            } footer: {
                Text("「SSH キー」の項目の鍵で ssh や git が署名できます。秘密鍵は保管庫から出ません。ターミナルごとに Touch ID かログインパスワードで1回許可します。ロック中は鍵を見せません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if model.phase == .unlocked {
                Section {
                    if model.contents.envMounts.isEmpty {
                        Text("マウントした .env はありません")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.contents.envMounts, id: \.path) { mount in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((mount.path as NSString).abbreviatingWithTildeInPath)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                Text("参照 \(mount.references.count)件・" + (EnvMountFile.kind(of: mount.path) == .pipe ? "パイプ" : "パイプがない"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("外す") { model.unmountEnv(mount.path) }
                        }
                    }
                } header: {
                    Text(".env のマウント")
                } footer: {
                    Text("pm env mount で .env を名前付きパイプにすると、アプリを開いているあいだ、読まれるたびに保管庫の値を渡します。ロックを解除したあと最初に読まれたときに Touch ID で許可します。外すと、参照だけのふつうのファイルに戻します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("マスターパスワードを変える") {
                    SecureField("新しいマスターパスワード", text: $newPassword)
                    SecureField("もう一度", text: $confirmation)
                    if !newPassword.isEmpty {
                        StrengthMeter(password: newPassword)
                    }
                    HStack {
                        if changed {
                            Label("変えました", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Button("変える") {
                            Task {
                                changed = await model.changePassword(to: newPassword, confirmation: confirmation)
                                if changed {
                                    newPassword = ""
                                    confirmation = ""
                                }
                            }
                        }
                        .disabled(newPassword.isEmpty || model.isWorking)
                    }
                }
                Section("緊急キット") {
                    HStack {
                        Text("Secret Key をもう一度見る、印刷する")
                        Spacer()
                        Button("表示…") { model.showEmergencyKit() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    func grantLabel(_ grant: AgentGrant) -> String {
        guard let titles = model.agentGrantItemTitles(grant) else { return grant.session.name }
        return grant.session.name + "（" + (titles.isEmpty ? "値はまだ使っていない" : titles.joined(separator: "・")) + "）"
    }
}

struct BackupSettings: View {
    @EnvironmentObject var model: AppModel
    @State var restoring: VaultSnapshot?

    var body: some View {
        Form {
            Section {
                ForEach(model.snapshots.prefix(10), id: \.url) { snapshot in
                    HStack {
                        Text(snapshot.date.formatted(date: .abbreviated, time: .shortened))
                        Spacer()
                        Button("戻す…") { restoring = snapshot }
                            .disabled(model.phase != .unlocked)
                    }
                }
                if model.snapshots.isEmpty {
                    Text("まだありません")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("バックアップ")
            } footer: {
                Text("保存するたびに、1日1回まで暗号化したままの保管庫を backups フォルダーに残します。新しい30個を残します。戻すときは、戻す前の状態もバックアップに残します。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("今すぐ作る") { model.makeSnapshot() }
                        .disabled(model.phase == .setup)
                    Spacer()
                    Button("Finder で表示") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.vaultPath)])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear { model.refreshSnapshots() }
        .confirmationDialog(
            "このバックアップの中身に戻しますか？",
            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
            presenting: restoring
        ) { snapshot in
            Button("戻す", role: .destructive) { model.restore(snapshot) }
        } message: { snapshot in
            Text("\(snapshot.date.formatted(date: .abbreviated, time: .shortened)) の項目に戻ります。いまの状態もバックアップに残すので、あとで戻せます。")
        }
    }
}
