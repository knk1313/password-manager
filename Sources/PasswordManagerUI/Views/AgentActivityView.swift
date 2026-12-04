import PasswordManagerCore
import SwiftUI

struct AgentActivitySettings: View {
    @EnvironmentObject var model: AppModel
    @State private var filter = ""
    @State private var confirmClear = false

    var entries: [AgentActivity] {
        model.agentActivity.filtered(requester: filter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("ターミナル・コマンドで絞り込む", text: $filter)
                    .textFieldStyle(.roundedBorder)
                Button("すべて消す…") { confirmClear = true }
                    .disabled(model.agentActivity.entries.isEmpty)
            }
            Text("pm コマンド・AI エージェント・Chrome 拡張がこのアプリ経由で保管庫を使った記録。値は残さず、どの項目かと許可したかだけを90日・1000件まで暗号化して残す。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.phase != .unlocked {
                Text("ロックを解除すると見られます。")
                    .foregroundStyle(.secondary)
            } else if entries.isEmpty {
                Text("まだ記録はありません。")
                    .foregroundStyle(.secondary)
            } else {
                List(entries) { entry in
                    row(entry)
                }
                .frame(minHeight: 260)
            }
        }
        .padding()
        .onAppear { model.loadAgentActivity() }
        .confirmationDialog("利用履歴をすべて消しますか", isPresented: $confirmClear) {
            Button("すべて消す", role: .destructive) { model.clearAgentActivity() }
        }
    }

    func row(_ entry: AgentActivity) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.kind)
                    .font(.callout.weight(.medium))
                Text(entry.outcome.label)
                    .font(.caption)
                    .foregroundStyle(entry.outcome == .allowed ? Color.secondary : Color.red)
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !entry.targets.isEmpty {
                Text(entry.targetText)
                    .font(.caption.monospaced())
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Text([entry.requester, entry.command, entry.message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "・"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}
