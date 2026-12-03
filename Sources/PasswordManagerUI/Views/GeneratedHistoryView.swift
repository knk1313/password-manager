import PasswordManagerCore
import SwiftUI

struct GeneratedHistoryView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var reveal = false
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("作ったパスワードの履歴")
                    .font(.headline)
                Spacer()
                Button(reveal ? "隠す" : "表示") { reveal.toggle() }
                    .buttonStyle(.borderless)
                Button("すべて消す…") { confirmClear = true }
                    .buttonStyle(.borderless)
            }
            Text("コピーや入力に使ったものを30日・50件まで残す。保存しそびれたときはここから戻せる。")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(model.generatedPasswords) { entry in
                        row(entry)
                    }
                }
            }
            .frame(maxHeight: 180)
        }
        .confirmationDialog("作ったパスワードの履歴をすべて消しますか", isPresented: $confirmClear) {
            Button("すべて消す", role: .destructive) { model.forgetAllGenerated() }
        } message: {
            Text("保存していないパスワードは戻せなくなります。")
        }
    }

    func row(_ entry: GeneratedPassword) -> some View {
        let saved = model.contents.isSaved(entry)
        let details: [String?] = [entry.site, entry.createdAt.formatted(date: .abbreviated, time: .shortened), saved ? "保存済み" : nil]
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(reveal ? entry.value : String(repeating: "•", count: 12))
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(details.compactMap { $0 }.joined(separator: "・"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.copy(entry.value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("コピー")
            if !saved {
                Button {
                    model.saveGeneratedAsLogin(entry)
                    openWindow(id: "main")
                } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.borderless)
                .help("ログインとして保存")
            }
            Button {
                model.forgetGenerated(entry.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("履歴から消す")
        }
    }
}
