import Foundation

enum AgentRules {
    static let heading = "## 秘密の値（pm）"
    static let candidates = ["AGENTS.md", "CLAUDE.md"]

    static let section = """
    \(heading)

    - 秘密の値を .env・コード・チャット・コミットに書かない。.env には `pm://項目/フィールド` の参照だけを書く
    - 秘密が要るコマンドは `pm run --env-file .env -- コマンド` で動かす
    - 参照は `pm ls` と `pm ref 項目` で調べる
    - 新しいトークンが要るときは、チャットに貼ってもらわず `pm ask 項目 フィールド --note 理由` で本人にアプリで入れてもらい、出た参照を .env に書く
    - 自分で決めるパスワード（ローカルの DB など）は `pm set 項目 フィールド --generate --create` で作り、出た参照を使う
    - 平文の値が残った .env は `pm import-env .env --item 項目 --write` で移す。残っていないかは `pm scan` で調べる
    - コミットが `pm scan --staged` に止められたら、`--no-verify` で飛ばさずに値を移す
    - `pm` が終了コード 3 で断ったら、ほかの方法で値を取らずに本人に頼む

    """

    enum Change: Equatable {
        case created
        case added
        case updated
        case unchanged
    }

    static func merged(into text: String?) -> (text: String, change: Change) {
        guard let text, !text.isEmpty else { return (section, .created) }
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == heading }) else {
            let base = text.hasSuffix("\n") ? text : text + "\n"
            return (base + "\n" + section, .added)
        }
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") || $0.hasPrefix("# ") } ?? lines.endIndex
        let replacement = section.components(separatedBy: "\n").dropLast()
        var tail = Array(lines[end...])
        if !tail.isEmpty { tail.insert("", at: 0) }
        lines.replaceSubrange(start..<lines.endIndex, with: Array(replacement) + tail)
        var result = lines.joined(separator: "\n")
        if !result.hasSuffix("\n") { result += "\n" }
        return (result, result == text ? .unchanged : .updated)
    }
}
