import AppKit
import PasswordManagerCore
import SwiftUI

struct ExportView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat = .csv
    @State private var password = ""
    @State private var problem: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("保管庫を書き出す")
                .font(.headline)
            Text("書き出したファイルにはパスワードが平文で入ります。ほかのアプリに移し終えたら、すぐにゴミ箱に入れて空にしてください。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("形式", selection: $format) {
                ForEach(ExportFormat.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .pickerStyle(.radioGroup)
            SecureField("マスターパスワード", text: $password)
                .onSubmit { start() }
            if let problem {
                Text(problem)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("書き出す…") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || working)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    func start() {
        guard !password.isEmpty, !working else { return }
        Task { await run() }
    }

    func run() async {
        working = true
        defer { working = false }
        let result: VaultExportResult
        do {
            result = try await model.exportVault(format: format, password: password)
        } catch VaultError.wrongPasswordOrSecretKey {
            problem = "マスターパスワードが違います"
            return
        } catch {
            problem = error.localizedDescription
            return
        }
        password = ""
        problem = nil
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "password-manager-export.\(format.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.saveExport(result, to: url)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
