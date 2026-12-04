import Foundation

struct CompletionEntry: Equatable {
    let name: String
    let summary: String
    let words: [String]
}

enum Completion {
    static let shells = ["zsh", "bash", "fish"]

    static let summaries: [(name: String, summary: String)] = [
        ("init", "保管庫を作り Secret Key を発行する"),
        ("ls", "項目の一覧（値は出さない）"),
        ("tag", "タグを出す・付ける・外す"),
        ("get", "値を出す"),
        ("read", "参照の値を出す"),
        ("ref", "参照を出す（値は出さない）"),
        ("agent-rules", "AI エージェント向けのルールを出す・書く"),
        ("doctor", "AI エージェントに使わせる準備を確かめる"),
        ("add", "項目を足す"),
        ("edit", "タイトル・ユーザー名・URL を変える"),
        ("set", "フィールドの値を設定する"),
        ("rm", "項目を削除する"),
        ("mv", "項目を別のフォルダに移す"),
        ("link", "関連する項目を出す・つなぐ"),
        ("unlink", "つながりを外す"),
        ("duplicate", "項目を複製する"),
        ("folder", "フォルダを作る・変える・消す"),
        ("trash", "最近削除した項目"),
        ("history", "前の値を出す・戻す"),
        ("activity", "アプリ経由で保管庫を使った記録を出す"),
        ("versions", "以前の内容を出す・戻す"),
        ("expire", "期限を付ける・外す"),
        ("autofill", "Chrome で入力する範囲"),
        ("watchtower", "弱い・使い回しなどの問題を出す"),
        ("expiring", "期限が近い項目を出す"),
        ("attach", "ファイルを項目に入れる"),
        ("detach", "項目からファイルを外す"),
        ("file", "項目のファイルを出す"),
        ("gen", "パスワードを作る"),
        ("share", "項目を合言葉で暗号化して渡す"),
        ("import-env", ".env を取り込む"),
        ("scan", "平文のトークンを探す"),
        ("sign-ins", "Google や Apple でサインインするサービス"),
        ("env", ".env をマウントする"),
        ("otp", "2段階認証のコードを取り込む"),
        ("import-csv", "CSV を取り込む"),
        ("export", "保管庫を平文で書き出す"),
        ("import-1pux", "1Password の 1PUX を取り込む"),
        ("import-json", "JSON の書き出しを取り込む"),
        ("run", "参照を解決してコマンドを実行する"),
        ("mcp", "AI エージェント向けの MCP サーバーを標準入出力で動かす"),
        ("ask", "値を本人にアプリで入れてもらい参照を出す"),
        ("plugin", "CLI に保管庫のトークンを渡す"),
        ("inject", "ひな形の参照を値に置き換える"),
        ("passwd", "マスターパスワードを変える"),
        ("secret-key", "Secret Key を表示する"),
        ("vault", "保管庫の場所を出す・移す"),
        ("sync", "競合した版をまとめる"),
        ("emergency-kit", "緊急キットを出す"),
        ("backup", "バックアップを作る"),
        ("backups", "バックアップの一覧"),
        ("restore", "バックアップに戻す"),
        ("accept-older", "古い保管庫を使う"),
        ("completion", "シェルの補完を出す"),
        ("help", "使い方を出す"),
        ("version", "版を出す"),
    ]

    static let subcommands: [String: [String]] = [
        "folder": ["ls", "create", "rename", "autofill", "agents", "rm"],
        "trash": ["restore", "empty"],
        "history": ["restore"],
        "versions": ["restore"],
        "watchtower": ["ignore", "unignore"],
        "gen": ["history", "rm", "clear"],
        "share": ["open"],
        "env": ["mount", "unmount", "ls"],
        "otp": ["import"],
        "plugin": ["list", "init", "clear", "aliases", "run"],
        "vault": ["move", "use"],
        "autofill": ["anywhere", "host", "never"],
        "export": ["csv", "json"],
        "completion": Completion.shells,
    ]

    static func helpCommands(_ help: String) -> [String] {
        var names: [String] = []
        for line in help.split(separator: "\n") where line.first == " " {
            let parts = line.split(separator: " ")
            guard parts.count > 1, parts[0] == "pm" else { continue }
            let name = String(parts[1])
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    static func helpFlags(_ help: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        var current: String?
        for line in help.split(separator: "\n") {
            guard line.first == " " else {
                current = nil
                continue
            }
            let parts = line.split(separator: " ")
            if parts.count > 1, parts[0] == "pm" { current = String(parts[1]) }
            guard let command = current else { continue }
            for flag in flags(in: String(line)) where !(result[command] ?? []).contains(flag) {
                result[command, default: []].append(flag)
            }
        }
        return result
    }

    static func flags(in line: String) -> [String] {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        var found: [String] = []
        var token = ""
        for character in line + " " {
            if allowed.contains(character) {
                token.append(character)
                continue
            }
            if token.hasPrefix("--"), let third = token.dropFirst(2).first, third.isLetter, !found.contains(token) {
                found.append(token)
            }
            token = ""
        }
        return found
    }

    static func entries(help: String) -> [CompletionEntry] {
        let flags = helpFlags(help)
        return summaries.map { entry in
            CompletionEntry(
                name: entry.name,
                summary: entry.summary,
                words: (subcommands[entry.name] ?? []) + (flags[entry.name] ?? [])
            )
        }
    }

    static func script(shell: String, help: String) -> String? {
        let entries = entries(help: help)
        switch shell {
        case "bash": return bash(entries)
        case "zsh": return zsh(entries)
        case "fish": return fish(entries)
        default: return nil
        }
    }

    static func bash(_ entries: [CompletionEntry]) -> String {
        var lines: [String] = [
            "_pm() {",
            "  local cur=\"${COMP_WORDS[COMP_CWORD]}\"",
            "  local candidates=\"\"",
            "  if [ \"$COMP_CWORD\" -eq 1 ]; then",
            "    candidates=\"\(entries.map(\.name).joined(separator: " "))\"",
            "  else",
            "    case \"${COMP_WORDS[1]}\" in",
        ]
        for entry in entries where !entry.words.isEmpty {
            lines.append("      \(entry.name)) candidates=\"\(entry.words.joined(separator: " "))\" ;;")
        }
        lines += [
            "    esac",
            "  fi",
            "  COMPREPLY=($(compgen -W \"$candidates\" -- \"$cur\"))",
            "}",
            "complete -o default -F _pm pm",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    static func zsh(_ entries: [CompletionEntry]) -> String {
        var lines: [String] = [
            "#compdef pm",
            "_pm() {",
            "  local -a commands extra",
            "  commands=(",
        ]
        for entry in entries {
            lines.append("    '\(entry.name):\(entry.summary)'")
        }
        lines += [
            "  )",
            "  if (( CURRENT == 2 )); then",
            "    _describe -t commands 'pm のコマンド' commands",
            "    return",
            "  fi",
            "  case ${words[2]} in",
        ]
        for entry in entries where !entry.words.isEmpty {
            lines.append("    \(entry.name)) extra=(\(entry.words.joined(separator: " "))) ;;")
        }
        lines += [
            "  esac",
            "  (( ${#extra} )) && compadd -a extra",
            "  _files",
            "}",
            "if [ \"$funcstack[1]\" = \"_pm\" ]; then",
            "  _pm \"$@\"",
            "else",
            "  compdef _pm pm",
            "fi",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    static func fish(_ entries: [CompletionEntry]) -> String {
        var lines: [String] = ["complete -c pm -f"]
        for entry in entries {
            lines.append("complete -c pm -n __fish_use_subcommand -a \(entry.name) -d '\(entry.summary)'")
        }
        for entry in entries {
            let condition = "-n '__fish_seen_subcommand_from \(entry.name)'"
            for word in entry.words {
                if word.hasPrefix("--") {
                    lines.append("complete -c pm \(condition) -l \(word.dropFirst(2))")
                } else {
                    lines.append("complete -c pm \(condition) -a \(word)")
                }
            }
        }
        lines.append("complete -c pm -n 'not __fish_use_subcommand' -F")
        return lines.joined(separator: "\n") + "\n"
    }
}

extension CLI {
    func cmdCompletion(_ args: [String]) throws {
        guard args.count == 1, let script = Completion.script(shell: args[0], help: CLI.help) else {
            throw UsageError(message: "使い方: pm completion zsh|bash|fish")
        }
        env.writeOut(script)
    }
}
