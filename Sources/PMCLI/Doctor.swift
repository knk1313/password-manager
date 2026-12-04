import Foundation
import PasswordManagerCore

struct DoctorCheck: Equatable {
    enum State: String {
        case ok
        case todo = "要対応"
        case skipped = "-"
    }

    var state: State
    var name: String
    var detail: String
}

extension CLI {
    func cmdDoctor(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "使い方: pm doctor") }
        let checks = doctorChecks()
        for check in checks {
            env.writeOut("\(check.state.rawValue)\t\(check.name)\t\(check.detail)\n")
        }
        let todo = checks.filter { $0.state == .todo }.count
        env.writeErr(todo == 0 ? "AI エージェントに使わせる準備はできている\n" : "\(todo)件の要対応がある\n")
    }

    func doctorChecks() -> [DoctorCheck] {
        [doctorAgent(), doctorApp(), doctorRules(), doctorHook(), doctorEnv()]
    }

    func doctorAgent() -> DoctorCheck {
        if let agent = codingAgent {
            return DoctorCheck(state: .ok, name: "エージェントモード", detail: "\(agent) として動いている。値を出すコマンドは断る")
        }
        return DoctorCheck(state: .skipped, name: "エージェントモード", detail: "エージェントを見分けていない。自作のエージェントなら PM_AGENT=名前 を付ける")
    }

    func doctorApp() -> DoctorCheck {
        let name = "アプリ"
        guard let agent = env.agent else {
            return DoctorCheck(state: .todo, name: name, detail: "PM_NO_AGENT=1 でアプリを使わない設定になっている")
        }
        let response: AgentResponse?
        do {
            response = try sendToApp(agent, AgentRequest(kind: .status, command: requestLabel("pm doctor")))
        } catch {
            return DoctorCheck(state: .todo, name: name, detail: "アプリの返事を読めない。アプリを新しくする")
        }
        guard let response else {
            return DoctorCheck(state: .todo, name: name, detail: "つながらない。アプリを開き、設定 > セキュリティで pm からの利用を入れる")
        }
        switch response.status {
        case .ok:
            return DoctorCheck(state: .ok, name: name, detail: "解錠中。" + (response.message ?? ""))
        case .locked:
            return DoctorCheck(state: .todo, name: name, detail: "ロック中か、設定で pm からの利用が切れている")
        case .denied, .error:
            return DoctorCheck(state: .todo, name: name, detail: response.message ?? "アプリが断った")
        }
    }

    func doctorRules() -> DoctorCheck {
        let name = "エージェント向けのルール"
        for file in AgentRules.candidates {
            guard let text = try? env.readFile(file) else { continue }
            guard text.contains(AgentRules.heading) else { continue }
            if AgentRules.merged(into: text).change == .unchanged {
                return DoctorCheck(state: .ok, name: name, detail: "\(file) にある")
            }
            return DoctorCheck(state: .todo, name: name, detail: "\(file) のルールが古い。pm agent-rules --write で直す")
        }
        return DoctorCheck(state: .todo, name: name, detail: "AGENTS.md にも CLAUDE.md にもない。pm agent-rules --write で書く")
    }

    func doctorHook() -> DoctorCheck {
        let name = "pre-commit"
        guard let path = try? String(decoding: git(["rev-parse", "--git-path", "hooks/pre-commit"]), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return DoctorCheck(state: .skipped, name: name, detail: "git のリポジトリではない")
        }
        if let text = try? env.readFile(path), text.contains("pm scan --staged") {
            return DoctorCheck(state: .ok, name: name, detail: "コミットのたびに平文の秘密を調べる")
        }
        return DoctorCheck(state: .todo, name: name, detail: "平文の秘密が入ったコミットを止めていない。pm scan --install-hook で入れる")
    }

    func doctorEnv() -> DoctorCheck {
        let name = ".env"
        let path = ".env"
        if EnvMountFile.kind(of: path) == .pipe {
            return DoctorCheck(state: .ok, name: name, detail: "マウント中。読まれるたびにアプリが値を渡す")
        }
        guard let text = try? env.readFile(path) else {
            return DoctorCheck(state: .skipped, name: name, detail: "このフォルダにはない")
        }
        let found = SecretScanner.scan(text: text, path: path)
        if !found.isEmpty {
            let keys = found.map(\.key).joined(separator: ", ")
            return DoctorCheck(state: .todo, name: name, detail: "平文の秘密らしい値がある（\(keys)）。pm import-env .env --item 名前 --write で移す")
        }
        return DoctorCheck(state: .ok, name: name, detail: "平文の秘密らしい値はない")
    }
}
