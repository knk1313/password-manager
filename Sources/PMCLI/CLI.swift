import Foundation
import PasswordManagerCore

public protocol ProcessRunner {
    func exec(_ command: [String], environment: [String: String]) throws -> Int32
    func runMasked(_ command: [String], environment: [String: String], secrets: [String]) throws -> Int32
    func capture(_ command: [String], environment: [String: String], directory: String?, timeout: TimeInterval) throws -> CapturedOutput
}

public struct CapturedOutput {
    public static let limit = 4 * 1024 * 1024

    public var exitCode: Int32
    public var output: Data
    public var timedOut: Bool

    public init(exitCode: Int32, output: Data, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.output = output
        self.timedOut = timedOut
    }
}

public protocol ClipboardWriter {
    func copy(_ value: String, clearAfter seconds: Int) throws
}

public protocol AgentConnecting {
    func send(_ request: AgentRequest) throws -> AgentResponse?
}

extension AgentClient: AgentConnecting {}

public struct CLIEnvironment {
    public var readStdin: () -> Data
    public var readLine: () -> String?
    public var writeOut: (String) -> Void
    public var writeErr: (String) -> Void
    public var stdinIsTTY: Bool
    public var stdoutIsTTY: Bool
    public var prompt: (String) throws -> String
    public var store: VaultStore
    public var secretKeys: SecretKeyStore
    public var processEnvironment: [String: String]
    public var runner: ProcessRunner
    public var clipboard: ClipboardWriter?
    public var now: () -> Date
    public var iterations: Int
    public var minimumIterations: Int
    public var readFile: (String) throws -> String
    public var readData: (String) throws -> Data
    public var writeNewFile: (String, Data, Bool) throws -> Void
    public var writeTextFile: (String, String) throws -> Void = { path, text in
        let permissions = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions]
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        if let permissions { try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path) }
    }
    public var writeOutData: (Data) -> Void
    public var makeExecutable: (String) throws -> Void = { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: $0) }
    public var agent: AgentConnecting?
    public var nativePort: NativeMessagePort?
    public var version: String

    public init(
        readStdin: @escaping () -> Data,
        writeOut: @escaping (String) -> Void,
        writeErr: @escaping (String) -> Void,
        stdinIsTTY: Bool,
        stdoutIsTTY: Bool,
        prompt: @escaping (String) throws -> String,
        store: VaultStore,
        secretKeys: SecretKeyStore,
        processEnvironment: [String: String],
        runner: ProcessRunner,
        clipboard: ClipboardWriter?,
        now: @escaping () -> Date = { Date() },
        iterations: Int = KDFParameters.defaultIterations,
        minimumIterations: Int = KDFParameters.minimumIterations,
        readFile: @escaping (String) throws -> String = { try String(contentsOfFile: $0, encoding: .utf8) },
        readData: @escaping (String) throws -> Data = { try Data(contentsOf: URL(fileURLWithPath: $0)) },
        writeNewFile: @escaping (String, Data, Bool) throws -> Void = CLIEnvironment.writePrivateFile,
        writeOutData: @escaping (Data) -> Void = { FileHandle.standardOutput.write($0) },
        agent: AgentConnecting? = nil,
        nativePort: NativeMessagePort? = nil,
        readLine: @escaping () -> String? = { Swift.readLine(strippingNewline: true) },
        version: String
    ) {
        self.readStdin = readStdin
        self.readLine = readLine
        self.writeOut = writeOut
        self.writeErr = writeErr
        self.stdinIsTTY = stdinIsTTY
        self.stdoutIsTTY = stdoutIsTTY
        self.prompt = prompt
        self.store = store
        self.secretKeys = secretKeys
        self.processEnvironment = processEnvironment
        self.runner = runner
        self.clipboard = clipboard
        self.now = now
        self.iterations = iterations
        self.minimumIterations = minimumIterations
        self.readFile = readFile
        self.readData = readData
        self.writeNewFile = writeNewFile
        self.writeOutData = writeOutData
        self.agent = agent
        self.nativePort = nativePort
        self.version = version
    }

    public static func writePrivateFile(_ path: String, _ data: Data, _ overwrite: Bool) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: path) {
            guard overwrite else { throw UsageError(message: "\(path) はもうある（上書きするなら --force）") }
            try manager.removeItem(atPath: path)
        }
        guard manager.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw UsageError(message: "\(path) に書けない")
        }
    }
}

struct CodingAgentRefusal: Error, LocalizedError {
    let agent: String
    let what: String
    var message: String {
        "\(agent) の中なので\(what)は出さない。値はコマンドに渡す: pm run --env-file .env -- コマンド（使い方は docs/agents.md）"
    }
    var errorDescription: String? { message }
}

struct AgentDenied: Error, LocalizedError {
    let message: String?
    var errorDescription: String? { message ?? "Password Manager アプリで許可されなかった" }
}

public struct CLI {
    public static let clipboardClearSeconds = 90

    var env: CLIEnvironment

    public init(environment: CLIEnvironment) {
        self.env = environment
    }

    static let help = """
    pm: パスワードとトークンを一か所で暗号化して管理する

    使い方:
      pm init                                保管庫を作り、Secret Key を発行する
      pm ls [検索語] [--archived] [--folder F] [--category C]... [--tag T]... [--favorite] [--json]
                                             項目の一覧（値は出さない。--json は id・タイトル・種類・フォルダ・タグなど）
      pm tag 項目 [--add T]... [--remove T]...   タグを出す・付ける・外す
      pm get 項目 [--field F] [--copy]        値を出す（F の既定は password。username・notes・url・otp・public-key・カスタムフィールド名）
      pm get 項目 --json [--reveal]           項目をフィールドと参照つきの JSON で出す（値は --reveal のときだけ）
      pm read pm://項目/フィールド [--copy]     参照の値を出す
      pm ref 項目 [フィールド]                  .env や pm run に書く参照（pm://項目/フィールド）を出す。値は出さない
      pm agent-rules [--write [ファイル]]       AI エージェント向けの pm の使い方のルールを出す（--write で AGENTS.md か CLAUDE.md に書く）
      pm add タイトル [--category C] [--username U] [--url U] [--tag T]... [--generate] [--length N]
                                             項目を足す（パスワードは端末で入力するか標準入力で渡す）
                                             C は login・password・api・note・ssh・document・card・identity・db・server・wifi・bank・license・membership・id（ssh と --generate で Ed25519 の鍵を作り、公開鍵を出す）
                                             --file F... でファイルも入れる。--expires YYYY-MM-DD で期限を付ける
                                             --sign-in-with google:メール で、パスワードでなく Google などでサインインするログインにする
                                             --folder F でフォルダに入れる（項目は pm://F/項目/フィールド でも指せる）
      pm edit 項目 [--title T] [--username U] [--url U]... [--add-url U]... [--remove-url U]...
                                             タイトル・ユーザー名・URL を変える（--url は全部置き換える）
      pm set 項目 フィールド [--create] [--section S]  フィールドの値を設定する（--create で項目がなければ API クレデンシャルとして作る）
      pm set 項目 フィールド --generate [--length N] [--no-symbols] [--create]
                                             ランダムな値を作って設定し、値は出さずに参照を出す（既定32文字）
      pm ask 項目 フィールド [--note 理由]       値を本人にアプリで入れてもらって保存し、参照を出す（AI エージェント向け。値は通らない）
      pm rm 項目 [--archive | --permanent]     項目を「最近削除した項目」に移す（30日で消える。--archive でアーカイブに、--permanent で完全に消す）
      pm mv 項目 フォルダ                      項目を別のフォルダに移す（既定のフォルダは「個人」）
      pm link 項目 [つなぐ項目]                 関連する項目を出す / 2つの項目をつなぐ（サーバーと SSH キーなど）
      pm unlink 項目 つないだ項目               つながりを外す
      pm duplicate 項目 [--title T]            項目を同じフォルダに複製する（既定のタイトルは「項目 のコピー」。パスキーと履歴は写さない）
      pm folder [ls | create 名前 [--no-autofill] | rename 名前 新しい名前 | autofill 名前 on|off | agents 名前 on|off | rm 名前]
                                             フォルダを作る・変える・消す（autofill off で Chrome に、agents off で AI エージェントに出さない）
      pm trash [restore 項目 | empty]          最近削除した項目を出す / 元に戻す / 全部完全に消す
      pm history 項目 [--field F] [--reveal]   上書きしたパスワード・トークンなどの前の値を出す（--reveal で値も出す）
      pm history restore 項目 番号             前の値に戻す（いまの値も履歴に残す）
      pm versions 項目                          タイトル・ユーザー名・URL・メモ・タグの以前の内容を出す
      pm versions restore 項目 番号            以前の内容に戻す（値はそのまま、いまの内容も残す）
      pm activity [--agent 名前] [--limit N] [--json] | --clear
                                             AI エージェント・pm・Chrome 拡張がアプリ経由で保管庫を使った記録（値は出ない）
      pm expire 項目 YYYY-MM-DD|none          項目の期限を付ける・外す（その日から期限切れ）
      pm autofill 項目 [anywhere|host|never]   Chrome で入力する範囲を出す・変える（サイト全体・そのホストだけ・入力しない）
      pm watchtower [--ignored | --score]      弱い・使い回し・http・期限・2段階認証・漏えいしたサイトの問題を出す（--score で 1000点満点のスコア）
      pm watchtower ignore 項目 問題... | unignore 項目 [問題...]
                                             項目の警告を無視する / 戻す（問題は weak・reused・http・2fa など）
      pm expiring [--days N]                   期限切れと、N 日以内（既定14日）に切れる項目を出す
      pm attach 項目 ファイル... [--name 名前]   ファイルを項目に入れる（1つ2 MB、保管庫全体で10 MB まで）
      pm detach 項目 名前                      項目からファイルを外す
      pm file 項目 [名前] [--out パス] [--force] 項目のファイルを出す（--out は 0600 で書く）
      pm gen [--length N] [--no-symbols] [--memorable] [--pin] [--rules "決まり"] [--remember [--site URL]]
                                             パスワードを作って出す（--remember で作った履歴に残す）
      pm gen history [--reveal] | 番号 | rm 番号 | clear
                                             作ったパスワードの履歴（30日・50件まで）を出す、消す
      pm share 項目 --out FILE [--days N] [--no-files]
                                             項目を合言葉で暗号化したファイルにする（合言葉を出す。既定7日で開けなくなる）
      pm share open FILE [--folder F]         共有ファイルを合言葉で開き、保管庫に入れる
      pm import-env FILE --item タイトル [--force] [--write]
                                             .env の値を1つの項目に取り込み、参照に置き換えた .env を出す（--write でその場で置き換える）
      pm scan [DIR...] [--vault]              .env と .npmrc に平文で残ったトークンを探す（--vault で保管庫と同じ値か調べる）
      pm doctor                               AI エージェントに使わせる準備（アプリ・ルール・フック・.env）を確かめる
      pm scan --staged | --install-hook       git でステージした変更に平文の秘密があれば止める（--install-hook で pre-commit に入れる）
      pm sign-ins [アカウント]                 Google や Apple でサインインするサービスを、アカウントごとに出す
      pm env mount .env [--item 名前]          .env を名前付きパイプにし、アプリが読むたびに値を渡す（--item で値を保管庫に移す）
      pm env unmount .env | ls                マウントを外して参照だけのファイルに戻す / 一覧を出す
      pm otp import [--dry-run]               otpauth:// や認証アプリの書き出し（otpauth-migration://）を標準入力から取り込む
      pm import-csv FILE [--dry-run]          1Password・Apple パスワード・Chrome・Bitwarden・Firefox の CSV を取り込む
      pm export --format csv|json [--out F] [--force]
                                             保管庫を平文で書き出す（毎回マスターパスワードを聞く。--out は 0600）
      pm import-1pux FILE [--dry-run]         1Password の 1PUX の書き出しを、保管庫をフォルダに分けて取り込む
      pm import-json FILE [--dry-run]         pm export --format json で書いたファイルを取り込む
      pm run [--env-file F]... [--mask] -- CMD [ARGS...]
                                             pm:// の参照を解決して CMD を実行する
      pm mcp                                 AI エージェント向けの MCP サーバー（list_items・run_command・env_status。値は渡さない。docs/agents.md）
      pm plugin list|init|clear|aliases|run  gh・aws などの CLI に保管庫のトークンを渡す（docs/plugins.md）
      pm inject [--in F] [--out F] [--force]   ひな形の {{ pm://項目/フィールド }} を値に置き換えて出す（--out は 0600）
      pm passwd                              マスターパスワードを変える
      pm secret-key                          Secret Key を表示する（緊急キットの作り直し用）
      pm vault                               保管庫の場所を出す
      pm vault move フォルダ                  保管庫を別のフォルダ（iCloud Drive など）に移す
      pm vault use ファイル                   別の Mac で移した保管庫のファイルを使う
      pm sync                                同じフォルダにある競合した版（iCloud Drive などが作る）を項目ごとにまとめる
      pm emergency-kit [--out FILE.pdf] [--force]  緊急キットを出す（.pdf なら印刷用の PDF。Mac だけ）
      pm backup                              いまの保管庫のバックアップを作る（保存のたびに1日1回は自動で作る）
      pm backups                             バックアップの一覧
      pm restore 名前                         バックアップの中身に戻す（戻す前の状態もバックアップに残す）
      pm accept-older                        前に開いたものより古い保管庫を、自分で戻したものとして使う
      pm completion zsh|bash|fish            シェルの補完を出す（docs/cli.md）
      pm version

    保管庫の場所: $PM_VAULT、なければ pm vault move で移した場所（最初は \(VaultStore.supportDirectory().appendingPathComponent(VaultStore.fileName).path)）
    """

    public func run(_ args: [String]) -> Int32 {
        guard let command = args.first else {
            env.writeErr(CLI.help + "\n")
            return 2
        }
        if command.hasPrefix("chrome-extension://") {
            return nativeHost(origin: command)
        }
        let rest = Array(args.dropFirst())
        do {
            switch command {
            case "help", "-h", "--help":
                env.writeOut(CLI.help + "\n")
                return 0
            case "version", "--version":
                env.writeOut(env.version + "\n")
                return 0
            case "init": try cmdInit(rest)
            case "ls": try cmdList(rest)
            case "tag": try cmdTag(rest)
            case "get": try cmdGet(rest)
            case "read": try cmdRead(rest)
            case "ref": try cmdRef(rest)
            case "agent-rules": try cmdAgentRules(rest)
            case "add": try cmdAdd(rest)
            case "set": try cmdSet(rest)
            case "rm": try cmdRemove(rest)
            case "trash": try cmdTrash(rest)
            case "history": try cmdHistory(rest)
            case "versions": try cmdVersions(rest)
            case "activity": try cmdActivity(rest)
            case "edit": try cmdEdit(rest)
            case "duplicate", "dup": try cmdDuplicate(rest)
            case "share": try cmdShare(rest)
            case "link": try cmdLink(rest)
            case "unlink": try cmdUnlink(rest)
            case "mv": try cmdMove(rest)
            case "folder": try cmdFolder(rest)
            case "attach": try cmdAttach(rest)
            case "inject": try cmdInject(rest)
            case "expire": try cmdExpire(rest)
            case "autofill": try cmdAutofill(rest)
            case "expiring": try cmdExpiring(rest)
            case "watchtower": try cmdWatchtower(rest)
            case "detach": try cmdDetach(rest)
            case "file": try cmdFile(rest)
            case "gen": try cmdGen(rest)
            case "import-env": try cmdImportEnv(rest)
            case "import-csv": try cmdImportCSV(rest)
            case "import-json": try cmdImportJSON(rest)
            case "import-1pux": try cmdImport1PUX(rest)
            case "export": try cmdExport(rest)
            case "run": return try cmdRun(rest)
            case "mcp": try cmdMCP(rest)
            case "ask": try cmdAsk(rest)
            case "plugin": return try cmdPlugin(rest)
            case "scan": try cmdScan(rest)
            case "env": try cmdEnv(rest)
            case "sign-ins": try cmdSignIns(rest)
            case "otp": try cmdOTP(rest)
            case "passwd": try cmdPasswd(rest)
            case "secret-key": try cmdSecretKey(rest)
            case "emergency-kit": try cmdEmergencyKit(rest)
            case "backup": try cmdBackup(rest)
            case "sync": try cmdSync(rest)
            case "vault": try cmdVault(rest)
            case "backups": try cmdBackups(rest)
            case "restore": try cmdRestore(rest)
            case "accept-older": try cmdAcceptOlder(rest)
            case "completion": try cmdCompletion(rest)
            case "doctor": try cmdDoctor(rest)
            default:
                throw UsageError(message: "知らないコマンド: \(command)（pm help で一覧）")
            }
            return 0
        } catch let error as UsageError {
            env.writeErr("pm: \(error.message)\n")
            return 2
        } catch let error as CodingAgentRefusal {
            env.writeErr("pm: \(error.message)\n")
            return 3
        } catch {
            env.writeErr("pm: \(error.localizedDescription)\n")
            return 1
        }
    }

    func newMasterPassword() throws -> String {
        let first = try env.prompt("新しいマスターパスワード: ")
        try MasterPassword.validateNew(first)
        let second = try env.prompt("もう一度: ")
        guard first == second else { throw UsageError(message: "2回の入力が一致しない") }
        return first
    }

    func secretKey(for vaultID: String) throws -> SecretKey {
        if let key = try? env.secretKeys.load(vaultID: vaultID) {
            return key
        }
        let typed = try env.prompt("Secret Key（緊急キットに書いたもの）: ")
        guard let key = try? SecretKey(parsing: typed) else {
            throw UsageError(message: "Secret Key の形が違う（P1- で始まる）")
        }
        return key
    }

    func unlock(allowOlder: Bool = false) throws -> (VaultSession, SecretKey) {
        let file = try env.store.read()
        let key = try secretKey(for: file.vaultID)
        let password = try env.prompt("マスターパスワード: ")
        let session = try VaultSession.unlock(
            store: env.store, password: password, secretKey: key, minimumIterations: env.minimumIterations,
            allowOlder: allowOlder
        )
        if (try? env.secretKeys.load(vaultID: file.vaultID)) == nil {
            try? env.secretKeys.save(key, vaultID: file.vaultID)
        }
        if !env.store.conflictCopies().isEmpty {
            env.writeErr("保管庫のフォルダに競合した版がある。pm sync でまとめる\n")
        }
        return (session, key)
    }

    var codingAgent: String? { CodingAgent.detect(env.processEnvironment) }

    func refuseForCodingAgent(_ what: String) throws {
        guard let agent = codingAgent else { return }
        throw CodingAgentRefusal(agent: agent, what: what)
    }

    func sendToApp(_ agent: AgentConnecting, _ request: AgentRequest) throws -> AgentResponse? {
        var tagged = request
        tagged.agent = codingAgent
        return try agent.send(tagged)
    }

    func agentView(_ contents: VaultContents, references: [SecretReference] = []) throws -> VaultContents {
        guard let agent = codingAgent else { return contents }
        var request = AgentRequest(references: references.map(\.description), command: "")
        request.agent = agent
        if let refusal = contents.agentRefusal(for: request) {
            throw AgentDenied(message: refusal.message)
        }
        return contents.forAgents()
    }

    func requestLabel(_ command: String) -> String {
        codingAgent.map { "\($0) から \(command)" } ?? command
    }

    func resolve(_ references: [SecretReference], command: String) throws -> [Result<String, Error>] {
        if let agent = env.agent,
           let response = try? sendToApp(agent, AgentRequest(references: references.map(\.description), command: requestLabel(command))) {
            switch response.status {
            case .ok:
                if let values = response.values, values.count == references.count {
                    return zip(references, values).map { pair -> Result<String, Error> in
                        guard let value = pair.1 else {
                            return .failure(ReferenceError.fieldNotFound(pair.0.description))
                        }
                        return .success(value)
                    }
                }
            case .denied:
                throw AgentDenied(message: response.message)
            case .error:
                if let message = response.message { throw UsageError(message: message) }
            case .locked:
                env.writeErr("Password Manager アプリがロック中なので、マスターパスワードで開く\n")
            }
        }
        let (session, _) = try unlock()
        let now = env.now()
        let contents = try agentView(session.contents, references: references)
        return references.map { reference -> Result<String, Error> in
            Result { try reference.resolve(in: contents, at: now) }
        }
    }

    func appContents(command: String) throws -> VaultContents? {
        guard let agent = env.agent,
              let response = try? sendToApp(agent, AgentRequest(kind: .metadata, command: requestLabel(command))) else { return nil }
        switch response.status {
        case .ok:
            return response.contents
        case .denied:
            throw AgentDenied(message: response.message)
        case .error:
            if let message = response.message { throw UsageError(message: message) }
            return nil
        case .locked:
            env.writeErr("Password Manager アプリがロック中なので、マスターパスワードで開く\n")
            return nil
        }
    }

    func metadataContents(command: String) throws -> VaultContents {
        if let contents = try appContents(command: command) { return contents }
        return try agentView(unlock().0.contents).withoutSecrets()
    }

    func resolveOne(_ reference: SecretReference, command: String) throws -> String {
        try resolve([reference], command: command)[0].get()
    }

    func readSecretValue(label: String) throws -> String {
        if !env.stdinIsTTY {
            var text = String(decoding: env.readStdin(), as: UTF8.self)
            if text.hasSuffix("\n") { text.removeLast() }
            if text.hasSuffix("\r") { text.removeLast() }
            guard !text.isEmpty else { throw UsageError(message: "標準入力が空") }
            return text
        }
        let first = try env.prompt("\(label): ")
        let second = try env.prompt("もう一度: ")
        guard first == second else { throw UsageError(message: "2回の入力が一致しない") }
        guard !first.isEmpty else { throw UsageError(message: "値が空") }
        return first
    }

    func output(_ value: String, copy: Bool) throws {
        if copy {
            guard let clipboard = env.clipboard else {
                throw UsageError(message: "この環境ではクリップボードを使えない")
            }
            try clipboard.copy(value, clearAfter: CLI.clipboardClearSeconds)
            env.writeErr("クリップボードに写した。\(CLI.clipboardClearSeconds)秒後に消す\n")
            return
        }
        env.writeOut(env.stdoutIsTTY ? value + "\n" : value)
    }

    func cmdInit(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "init は引数を取らない") }
        if env.store.exists { throw VaultError.alreadyExists(env.store.url.path) }
        let password = try newMasterPassword()
        let key = SecretKey.generate()
        let session = try VaultSession.create(store: env.store, password: password, secretKey: key, iterations: env.iterations)
        try env.secretKeys.save(key, vaultID: session.vaultID)
        env.writeErr("""
        保管庫を作った: \(env.store.url.path)

        ── 緊急キット ──
        Secret Key: \(key.formatted)
        この Secret Key とマスターパスワードの両方がないと、別の Mac では保管庫を開けない。
        紙に書くか印刷して、Mac とは別の安全な場所に保管する。
        マスターパスワードはここには書かない。

        """)
    }

    struct ListedItem: Encodable {
        var id: String
        var title: String
        var category: String
        var username: String
        var folder: String
        var tags: [String]
        var favorite: Bool
        var urls: [String]
        var updatedAt: String
    }

    func cmdList(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["folder", "category", "tag"], flags: ["archived", "favorite", "json"])
        guard parsed.positionals.count <= 1 else { throw UsageError(message: "ls に渡せる検索語は1つ") }
        let categories: Set<ItemCategory> = try Set(parsed.all("category").map { try CLI.category($0) })
        let tags = parsed.all("tag")
        let contents = try metadataContents(command: "pm ls")
        var items = parsed.has("archived") ? contents.archivedItems : contents.activeItems
        if let name = parsed.value("folder") {
            let folderID = try contents.resolveFolder(name)
            items = items.filter { contents.normalizedFolderID($0.folderID) == folderID }
        }
        if !categories.isEmpty { items = items.filter { categories.contains($0.category) } }
        for tag in tags {
            items = items.filter { $0.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
        }
        if parsed.has("favorite") { items = items.filter(\.favorite) }
        let query = parsed.positionals.first ?? ""
        let search = SearchQuery(query)
        let listed = items.filter(search.matches).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if parsed.has("json") {
            let formatter = ISO8601DateFormatter()
            let rows: [ListedItem] = listed.map { item in
                ListedItem(
                    id: item.id.uuidString.lowercased(), title: item.title, category: item.category.rawValue,
                    username: item.username, folder: contents.folderName(of: item), tags: item.tags,
                    favorite: item.favorite, urls: item.urls, updatedAt: formatter.string(from: item.updatedAt)
                )
            }
            try writeJSON(rows)
            return
        }
        for item in listed {
            env.writeOut("\(item.title)\t\(item.category.rawValue)\t\(item.username)\t\(item.id.uuidString.lowercased())\n")
        }
    }

    func cmdTag(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["add", "remove"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "pm tag 項目 [--add タグ]... [--remove タグ]...") }
        let adding = parsed.all("add").map { $0.trimmingCharacters(in: .whitespaces) }
        let removing = parsed.all("remove").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !adding.contains(where: \.isEmpty), !removing.contains(where: \.isEmpty) else {
            throw UsageError(message: "空のタグは付けられない")
        }
        let (session, _) = try unlock()
        if adding.isEmpty && removing.isEmpty {
            let item = try session.contents.find(parsed.positionals[0])
            for tag in item.tags { env.writeOut(tag + "\n") }
            return
        }
        var result: Item?
        try session.modify { contents in
            var item = try contents.find(parsed.positionals[0])
            item.tags.removeAll { tag in removing.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
            for tag in adding where !item.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                item.tags.append(tag)
            }
            try contents.update(item, at: env.now())
            result = contents.item(id: item.id)
        }
        guard let result else { return }
        env.writeErr(result.tags.isEmpty ? "\(result.title) のタグを全部外した\n" : "\(result.title) のタグ: \(result.tags.joined(separator: "・"))\n")
    }

    struct ItemField: Encodable {
        var label: String
        var field: String
        var reference: String
        var section: String?
        var value: String?
    }

    struct ItemDetail: Encodable {
        var id: String
        var title: String
        var category: String
        var username: String
        var folder: String
        var tags: [String]
        var favorite: Bool
        var urls: [String]
        var updatedAt: String
        var fields: [ItemField]
    }

    func writeJSON<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        env.writeOut(String(decoding: try encoder.encode(value), as: UTF8.self) + "\n")
    }

    func cmdGetJSON(_ name: String, reveal: Bool) throws {
        let contents: VaultContents
        if reveal {
            contents = try unlock().0.contents
        } else {
            contents = try metadataContents(command: "pm get --json")
        }
        let item = try contents.find(name)
        let now = env.now()
        let fields: [ItemField] = try contents.referenceFields(for: item).map { field in
            let reference = contents.reference(for: item, field: field.field)
            let value: String? = try reveal ? reference.resolve(in: contents, at: now) : nil
            let section: String? = item.customFields.first { $0.label == field.label }.map(\.section).flatMap { $0.isEmpty ? nil : $0 }
            return ItemField(label: field.label, field: field.field, reference: reference.description, section: section, value: value)
        }
        try writeJSON(ItemDetail(
            id: item.id.uuidString.lowercased(), title: item.title, category: item.category.rawValue,
            username: item.username, folder: contents.folderName(of: item), tags: item.tags,
            favorite: item.favorite, urls: item.urls, updatedAt: ISO8601DateFormatter().string(from: item.updatedAt),
            fields: fields
        ))
    }

    func cmdGet(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["field"], flags: ["copy", "json", "reveal"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "get には項目を1つ渡す") }
        if parsed.has("json") {
            guard parsed.value("field") == nil, !parsed.has("copy") else {
                throw UsageError(message: "--json は --field・--copy と一緒に使えない")
            }
            if parsed.has("reveal") { try refuseForCodingAgent("値") }
            try cmdGetJSON(parsed.positionals[0], reveal: parsed.has("reveal"))
            return
        }
        guard !parsed.has("reveal") else { throw UsageError(message: "--reveal は --json と一緒に使う") }
        try refuseForCodingAgent("値")
        let reference = SecretReference(item: parsed.positionals[0], field: parsed.value("field") ?? "password")
        try output(resolveOne(reference, command: "pm get"), copy: parsed.has("copy"))
    }

    func cmdRef(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard (1...2).contains(parsed.positionals.count) else { throw UsageError(message: "pm ref 項目 [フィールド]") }
        let contents = try metadataContents(command: "pm ref")
        let item = try contents.find(parsed.positionals[0])
        let fields = contents.referenceFields(for: item)
        if parsed.positionals.count == 2 {
            let reference = contents.reference(for: item, field: parsed.positionals[1])
            _ = try reference.resolve(in: contents, at: env.now())
            env.writeOut(reference.description + "\n")
            return
        }
        guard !fields.isEmpty else { throw UsageError(message: "\(item.title) には参照できるフィールドがない") }
        for field in fields {
            env.writeOut("\(field.label)\t\(contents.reference(for: item, field: field.field))\n")
        }
    }

    func cmdAgentRules(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["write"])
        let usage = UsageError(message: "pm agent-rules [--write [ファイル]]")
        guard parsed.positionals.count <= (parsed.has("write") ? 1 : 0) else { throw usage }
        guard parsed.has("write") else {
            env.writeOut(AgentRules.section)
            return
        }
        let path = parsed.positionals.first
            ?? AgentRules.candidates.first { (try? env.readFile($0)) != nil }
            ?? AgentRules.candidates[0]
        let existing = try? env.readFile(path)
        let (text, change) = AgentRules.merged(into: existing)
        guard change != .unchanged else {
            env.writeErr("\(path) の pm のルールはもう最新\n")
            return
        }
        try env.writeTextFile(path, text)
        switch change {
        case .created: env.writeErr("\(path) を作って pm のルールを書いた\n")
        case .added: env.writeErr("\(path) の最後に pm のルールを足した\n")
        case .updated, .unchanged: env.writeErr("\(path) の pm のルールを最新にした\n")
        }
    }

    func cmdRead(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["copy"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "read には参照を1つ渡す") }
        try refuseForCodingAgent("値")
        let reference = try SecretReference(parsing: parsed.positionals[0])
        try output(resolveOne(reference, command: "pm read"), copy: parsed.has("copy"))
    }

    static func category(_ name: String?) throws -> ItemCategory {
        switch name ?? "login" {
        case "login": return .login
        case "password": return .password
        case "api", "apiCredential": return .apiCredential
        case "note", "secureNote": return .secureNote
        case "ssh", "sshKey": return .sshKey
        case "document", "doc": return .document
        case "card", "creditCard": return .creditCard
        case "identity", "address": return .identity
        case "db", "database": return .database
        case "server": return .server
        case "wifi", "wi-fi": return .wifi
        case "bank", "bankAccount": return .bankAccount
        case "license", "softwareLicense": return .softwareLicense
        case "membership": return .membership
        case "id", "identityDocument": return .identityDocument
        default: throw UsageError(message: "--category は login・password・api・note・ssh・document・card・identity・db・server・wifi・bank・license・membership・id のどれか")
        }
    }

    func cmdAdd(_ args: [String]) throws {
        let parsed = try parseArguments(
            args, values: ["category", "username", "url", "tag", "length", "file", "expires", "sign-in-with", "folder"], flags: ["generate"]
        )
        let expiresAt = try parsed.value("expires").map(CLI.expiryDate)
        guard parsed.positionals.count == 1 else { throw UsageError(message: "add にはタイトルを1つ渡す") }
        let category = try CLI.category(parsed.value("category"))
        let signInWith = try parsed.value("sign-in-with").map { text -> SignInWith in
            guard let signIn = SignInWith(parsing: text) else {
                throw UsageError(message: "--sign-in-with は google:メール の形（google・apple・microsoft・github・facebook・x・line・yahoo・other）")
            }
            guard category == .login else { throw UsageError(message: "--sign-in-with はログインの項目だけに付ける") }
            return signIn
        }
        if parsed.value("length") != nil && !parsed.has("generate") {
            throw UsageError(message: "--length は --generate と一緒に使う")
        }
        let password: String
        if category == .sshKey {
            if parsed.has("generate") {
                password = SSHKey(comment: parsed.positionals[0]).openSSHPrivateKey
            } else {
                guard !env.stdinIsTTY else {
                    throw UsageError(message: "秘密鍵は標準入力から渡すか（pm add 名前 --category ssh < 鍵のファイル）、--generate で作る")
                }
                password = try readSecretValue(label: "秘密鍵")
            }
            _ = try SSHKey(parsing: password)
        } else if parsed.has("generate") {
            let length = Int(parsed.value("length") ?? "24") ?? 24
            guard PasswordGenerator.lengthRange.contains(length) else {
                throw UsageError(message: "長さは\(PasswordGenerator.lengthRange.lowerBound)〜\(PasswordGenerator.lengthRange.upperBound)にする")
            }
            password = PasswordGenerator.generate(GeneratorOptions(length: length))
        } else if [ItemCategory.secureNote, .document, .bankAccount, .softwareLicense, .membership, .identityDocument].contains(category) || ItemTemplate.isForm(category) || signInWith != nil {
            password = ""
        } else {
            password = try readSecretValue(label: "パスワード")
        }
        let attachments = try parsed.all("file").map { path in
            try Attachment(name: path, data: env.readData(path), addedAt: env.now())
        }
        let (session, _) = try unlock()
        let title = parsed.positionals[0]
        try session.modify { contents in
            let folderID = try parsed.value("folder").map { try contents.resolveFolder($0) } ?? nil
            if contents.items(inFolder: folderID).contains(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                throw UsageError(message: "\(title) はすでにある（値を変えるなら pm set）")
            }
            if let duplicate = Dictionary(grouping: attachments, by: \.name).first(where: { $0.value.count > 1 }) {
                throw AttachmentError.duplicate(duplicate.key)
            }
            contents.add(Item(
                category: category,
                title: title,
                username: parsed.value("username") ?? "",
                password: password,
                urls: parsed.all("url"),
                customFields: ItemTemplate.customFields(for: category),
                tags: parsed.all("tag"),
                createdAt: env.now(),
                expiresAt: expiresAt,
                attachments: attachments,
                signInWith: signInWith,
                folderID: folderID
            ))
            try contents.checkAttachmentLimits()
        }
        env.writeErr("\(title) を足した\n")
        if !ItemTemplate.fields(for: category).isEmpty {
            let labels = ItemTemplate.fields(for: category).map(\.label).joined(separator: "・")
            env.writeErr("値は pm set \(title) フィールド で入れる（\(labels)）\n")
        }
        if category == .sshKey, let key = try? SSHKey(parsing: password) {
            env.writeOut(key.authorizedKey + "\n")
        }
    }

    func cmdEdit(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["title", "username", "url", "add-url", "remove-url"])
        guard parsed.positionals.count == 1 else {
            throw UsageError(message: "使い方: pm edit 項目 [--title T] [--username U] [--url U]... [--add-url U]... [--remove-url U]...")
        }
        let title = parsed.value("title")?.trimmingCharacters(in: .whitespaces)
        let username = parsed.value("username")
        let replacing = parsed.all("url")
        let adding = parsed.all("add-url")
        let removing = parsed.all("remove-url")
        guard title != nil || username != nil || !replacing.isEmpty || !adding.isEmpty || !removing.isEmpty else {
            throw UsageError(message: "変えるものを --title・--username・--url・--add-url・--remove-url で書く")
        }
        guard replacing.isEmpty || (adding.isEmpty && removing.isEmpty) else {
            throw UsageError(message: "--url は URL を全部置き換える。--add-url・--remove-url とは一緒に使えない")
        }
        if let title, title.isEmpty { throw UsageError(message: "タイトルが空") }
        let (session, _) = try unlock()
        var changed: [String] = []
        var result: Item?
        try session.modify { contents in
            var item = try contents.find(parsed.positionals[0])
            if let title, title != item.title {
                let folderID = contents.normalizedFolderID(item.folderID)
                if contents.items(inFolder: folderID).contains(where: { $0.id != item.id && $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                    throw UsageError(message: "同じフォルダに \(title) がもうある")
                }
                item.title = title
                changed.append("タイトル")
            }
            if let username, username != item.username {
                item.username = username
                changed.append("ユーザー名")
            }
            var urls = replacing.isEmpty ? item.urls : replacing
            for url in removing {
                guard urls.contains(url) else { throw UsageError(message: "\(item.title) に URL \(url) はない") }
                urls.removeAll { $0 == url }
            }
            for url in adding where !urls.contains(url) { urls.append(url) }
            if urls != item.urls {
                item.urls = urls
                changed.append("URL")
            }
            guard !changed.isEmpty else { return }
            try contents.update(item, at: env.now())
            result = contents.item(id: item.id)
        }
        guard let result else {
            env.writeErr("変わったところはない\n")
            return
        }
        env.writeErr("\(result.title) の\(changed.joined(separator: "・"))を変えた（前の内容は pm versions \(result.title) で戻せる）\n")
    }

    func cmdSet(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["section", "length"], flags: ["create", "generate", "no-symbols"])
        guard parsed.positionals.count == 2 else { throw UsageError(message: "set には項目とフィールドを渡す") }
        let (title, field) = (parsed.positionals[0], parsed.positionals[1])
        let section = parsed.value("section")?.trimmingCharacters(in: .whitespaces)
        if section != nil, Item.builtInFields.contains(field.lowercased()) {
            throw UsageError(message: "--section は自分で足したフィールドにだけ付けられる")
        }
        let value: String
        if parsed.has("generate") {
            value = try CLI.generatedSecret(length: parsed.value("length"), symbols: !parsed.has("no-symbols"))
        } else {
            if parsed.value("length") != nil || parsed.has("no-symbols") {
                throw UsageError(message: "--length と --no-symbols は --generate と一緒に使う")
            }
            value = try readSecretValue(label: field)
        }
        let reference = SecretReference(item: title, field: field)
        if section == nil, try storeThroughApp(value, reference: reference, create: parsed.has("create"), command: "pm set \(title) \(field)") {
            if parsed.has("generate") { env.writeOut(reference.description + "\n") }
            return
        }
        let (session, _) = try unlock()
        _ = try agentView(session.contents, references: [SecretReference(item: title, field: field)])
        var stored: StoredField?
        try session.modify { contents in
            stored = try contents.store(value, item: title, field: field, section: section, create: parsed.has("create"), at: env.now())
        }
        env.writeErr(stored?.created == true ? "\(title) を作って \(field) を設定した\n" : "\(title) の \(field) を設定した\n")
        if parsed.has("generate") { env.writeOut(reference.description + "\n") }
    }

    static func generatedSecret(length text: String?, symbols: Bool) throws -> String {
        var options = GeneratorOptions(length: 32, symbols: symbols)
        if let text {
            guard let length = Int(text), PasswordGenerator.lengthRange.contains(length) else {
                throw UsageError(message: "--length は \(PasswordGenerator.lengthRange.lowerBound)〜\(PasswordGenerator.lengthRange.upperBound) の数にする")
            }
            options.length = length
        }
        return PasswordGenerator.generate(options)
    }

    func storeThroughApp(_ value: String, reference: SecretReference, create: Bool, command: String) throws -> Bool {
        guard let agent = env.agent,
              let response = try? sendToApp(agent, AgentRequest(
                kind: .store, command: requestLabel(command), references: [reference.description], value: value, create: create
              )) else { return false }
        switch response.status {
        case .ok:
            env.writeErr((response.message ?? "\(reference.item) の \(reference.field) を保存した") + "\n")
            return true
        case .denied:
            throw AgentDenied(message: response.message)
        case .error:
            if let message = response.message { throw UsageError(message: message) }
            return false
        case .locked:
            env.writeErr("Password Manager アプリがロック中なので、マスターパスワードで開く\n")
            return false
        }
    }

    func cmdAsk(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["note"])
        guard parsed.positionals.count == 2 else { throw UsageError(message: "使い方: pm ask 項目 フィールド [--note 理由]") }
        let reference = SecretReference(item: parsed.positionals[0], field: parsed.positionals[1])
        env.writeOut(try askThroughApp(reference, note: parsed.value("note"), command: "pm ask \(reference.item) \(reference.field)") + "\n")
    }

    func askThroughApp(_ reference: SecretReference, note: String?, command: String) throws -> String {
        guard let agent = env.agent else {
            throw UsageError(message: "Password Manager アプリにつながらない。アプリを開き、設定で pm コマンドから使うのを入れる")
        }
        guard let response = try? sendToApp(agent, AgentRequest(
            kind: .ask, command: requestLabel(command), name: note.map { String($0.prefix(200)) }, references: [reference.description]
        )) else {
            throw UsageError(message: "Password Manager アプリにつながらない。アプリを開き、設定で pm コマンドから使うのを入れる")
        }
        switch response.status {
        case .ok:
            if let message = response.message { env.writeErr(message + "\n") }
            return response.values?.first.flatMap { $0 } ?? reference.description
        case .denied:
            throw AgentDenied(message: response.message ?? "値は入れられなかった")
        case .locked:
            throw UsageError(message: "Password Manager アプリがロック中。解錠してからもう一度")
        case .error:
            throw UsageError(message: response.message ?? "Password Manager アプリで保存できなかった")
        }
    }

    static func expiryDate(_ text: String) throws -> Date {
        guard let date = Expiry.parse(text) else { throw UsageError(message: "日付は YYYY-MM-DD で書く: \(text)") }
        return date
    }

    func cmdAutofill(_ args: [String]) throws {
        let choices = AutofillBehavior.allCases.map(\.rawValue).joined(separator: "・")
        let parsed = try parseArguments(args)
        guard (1...2).contains(parsed.positionals.count) else {
            throw UsageError(message: "pm autofill 項目 [\(choices)]")
        }
        var behavior: AutofillBehavior?
        if parsed.positionals.count == 2 {
            guard let picked = AutofillBehavior(rawValue: parsed.positionals[1].lowercased()) else {
                throw UsageError(message: "入力する範囲は \(choices) のどれか: \(parsed.positionals[1])")
            }
            behavior = picked
        }
        let (session, _) = try unlock()
        guard let behavior else {
            let item = try session.contents.find(parsed.positionals[0])
            env.writeOut("\(item.autofill.rawValue)\t\(item.autofill.label)\n")
            return
        }
        var title = parsed.positionals[0]
        try session.modify { contents in
            var item = try contents.find(parsed.positionals[0])
            title = item.title
            item.autofill = behavior
            try contents.update(item, at: env.now())
        }
        env.writeErr("\(title) は「\(behavior.label)」にした\n")
    }

    func cmdExpire(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.count == 2 else { throw UsageError(message: "expire には項目と日付（外すなら none）を渡す") }
        let text = parsed.positionals[1]
        let expiry: Date? = try (text.lowercased() == "none" ? nil : CLI.expiryDate(text))
        let (session, _) = try unlock()
        var title = parsed.positionals[0]
        try session.modify { contents in
            var item = try contents.find(parsed.positionals[0])
            title = item.title
            item.expiresAt = expiry
            try contents.update(item, at: env.now())
        }
        if let expiry {
            env.writeErr("\(title) の期限を \(Expiry.describe(expiry, at: env.now())) にした\n")
        } else {
            env.writeErr("\(title) の期限を外した\n")
        }
    }

    func cmdWatchtowerIgnore(_ args: [String], ignore: Bool) throws {
        let kinds = WatchtowerIssue.allCases.map(\.rawValue).joined(separator: "・")
        guard let name = args.first, ignore ? args.count >= 2 : true else {
            throw UsageError(message: "pm watchtower ignore 項目 問題... / pm watchtower unignore 項目 [問題...]。問題は \(kinds)")
        }
        var picked: [WatchtowerIssue] = []
        for text in args.dropFirst() {
            guard let kind = WatchtowerIssue(rawValue: text.lowercased()) else {
                throw UsageError(message: "\(text) は問題の名前ではない。\(kinds) から選ぶ")
            }
            if !picked.contains(kind) { picked.append(kind) }
        }
        let (session, _) = try unlock()
        var title = name
        var remaining: [WatchtowerIssue] = []
        try session.modify { contents in
            var item = try contents.find(name)
            title = item.title
            if ignore {
                for kind in picked where !item.watchtowerIgnored.contains(kind) { item.watchtowerIgnored.append(kind) }
            } else if picked.isEmpty {
                item.watchtowerIgnored = []
            } else {
                item.watchtowerIgnored.removeAll { picked.contains($0) }
            }
            remaining = item.watchtowerIgnored
            try contents.update(item, at: env.now())
        }
        if remaining.isEmpty {
            env.writeErr("\(title) の Watchtower の警告をすべて出す\n")
        } else {
            env.writeErr("\(title) で無視している警告: \(remaining.map(\.label).joined(separator: "・"))\n")
        }
    }

    func cmdWatchtower(_ args: [String]) throws {
        if args.first == "ignore" { return try cmdWatchtowerIgnore(Array(args.dropFirst()), ignore: true) }
        if args.first == "unignore" { return try cmdWatchtowerIgnore(Array(args.dropFirst()), ignore: false) }
        let parsed = try parseArguments(args, flags: ["ignored", "score"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "watchtower は項目を受け取らない（無視するなら pm watchtower ignore 項目 問題）") }
        guard !(parsed.has("ignored") && parsed.has("score")) else { throw UsageError(message: "--ignored と --score は一緒に使えない") }
        let (session, _) = try unlock()
        let support = env.store.supportDirectory
        let twoFactor = (try? Data(contentsOf: support.appendingPathComponent("2fa-directory.json")))
            .flatMap { try? TwoFactorDirectory(parsing: $0) }
        let breaches = (try? Data(contentsOf: support.appendingPathComponent("breaches.json")))
            .flatMap { try? BreachedSites(parsing: $0) }
        let report = Watchtower.analyze(session.contents.items, twoFactor: twoFactor, breaches: breaches, now: env.now())
        let score = WatchtowerScore.compute(session.contents.items, report: report)
        if parsed.has("score") {
            guard let score else {
                env.writeErr("スコアを出せるパスワードがない\n")
                return
            }
            env.writeOut("\(score.value)\t\(score.label)\t\(score.counted)\n")
            return
        }
        if parsed.has("ignored") {
            let ignoredItems = session.contents.activeItems
                .filter { !$0.watchtowerIgnored.isEmpty }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            for item in ignoredItems {
                let labels: [String] = item.watchtowerIgnored.map { kind in
                    (report.ignored[item.id]?.contains(kind) ?? false) ? kind.rawValue : kind.rawValue + "（いまは出ていない）"
                }
                env.writeOut("\(item.title)\t\(labels.joined(separator: "・"))\t\(item.id.uuidString.lowercased())\n")
            }
            if ignoredItems.isEmpty { env.writeErr("無視している警告はない\n") }
            return
        }
        let flagged = session.contents.activeItems
            .filter { !report.issues(for: $0.id).isEmpty }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        for item in flagged {
            env.writeOut("\(item.title)\t\(report.issues(for: item.id).joined(separator: "・"))\t\(item.id.uuidString.lowercased())\n")
        }
        if flagged.isEmpty { env.writeErr("問題のある項目はない\n") }
        if let score { env.writeErr("スコア: \(score.summary)\n") }
        if report.ignoredCount > 0 {
            env.writeErr("ほかに \(report.ignoredCount)件の項目で警告を無視している（pm watchtower --ignored で出す）\n")
        }
        var missing: [String] = []
        if twoFactor == nil { missing.append("2段階認証") }
        if breaches == nil { missing.append("漏えいしたサイト") }
        if !missing.isEmpty {
            env.writeErr("\(missing.joined(separator: "と"))の一覧がまだない。アプリの Watchtower で確認すると、ここでも使う\n")
        } else if breaches != nil {
            env.writeErr("漏えいしたサイトの出典: \(BreachedSites.source)（\(BreachedSites.homepage)、\(BreachedSites.license)）\n")
        }
    }

    func cmdExpiring(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["days"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "expiring は項目を受け取らない") }
        let days = try parsed.value("days").map { text -> Int in
            guard let value = Int(text), (0...3650).contains(value) else { throw UsageError(message: "--days は0〜3650の数") }
            return value
        } ?? Expiry.warningDays
        let (session, _) = try unlock()
        let now = env.now()
        let due = session.contents.activeItems.compactMap { item -> (Item, Date)? in
            guard let expiry = item.expiresAt, Expiry.daysLeft(until: expiry, from: now) <= days else { return nil }
            return (item, expiry)
        }.sorted { $0.1 < $1.1 }
        if due.isEmpty {
            env.writeErr("\(days)日以内に期限が来る項目はない\n")
            return
        }
        for (item, expiry) in due {
            let left = Expiry.daysLeft(until: expiry, from: now)
            let state = left <= 0 ? "期限切れ" : "あと\(left)日"
            env.writeOut("\(Expiry.format(expiry))\t\(state)\t\(item.title)\t\(item.id.uuidString.lowercased())\n")
        }
    }

    func cmdAttach(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["name"])
        guard parsed.positionals.count >= 2 else { throw UsageError(message: "attach には項目とファイルを渡す") }
        let paths = Array(parsed.positionals.dropFirst())
        if parsed.value("name") != nil && paths.count != 1 {
            throw UsageError(message: "--name はファイルが1つのときだけ使える")
        }
        let files = try paths.map { path in (name: parsed.value("name") ?? path, data: try env.readData(path)) }
        let (session, _) = try unlock()
        let item = try session.contents.find(parsed.positionals[0])
        var added: [Attachment] = []
        try session.modify { contents in
            added = try files.map { try contents.attach(name: $0.name, data: $0.data, to: item.id, at: env.now()) }
        }
        for attachment in added {
            env.writeErr("\(item.title) に \(attachment.name)（\(attachment.sizeText)）を入れた\n")
        }
    }

    func cmdDetach(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.count == 2 else { throw UsageError(message: "detach には項目とファイル名を渡す") }
        let (session, _) = try unlock()
        let item = try session.contents.find(parsed.positionals[0])
        let attachment = try item.attachment(named: parsed.positionals[1])
        try session.modify { try $0.detach(named: attachment.name, from: item.id, at: env.now()) }
        env.writeErr("\(item.title) から \(attachment.name) を外した\n")
    }

    func cmdFile(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["out"], flags: ["force"])
        guard (1...2).contains(parsed.positionals.count) else { throw UsageError(message: "file には項目と、要ればファイル名を渡す") }
        if parsed.has("force") && parsed.value("out") == nil {
            throw UsageError(message: "--force は --out と一緒に使う")
        }
        let reference = parsed.positionals[0]
        let name = parsed.positionals.count == 2 ? parsed.positionals[1] : nil
        try refuseForCodingAgent("添付ファイル")
        let file = try fetchFile(item: reference, name: name)
        if let out = parsed.value("out") {
            try env.writeNewFile(out, file.data, parsed.has("force"))
            env.writeErr("\(file.name) を \(out) に書いた\n")
            return
        }
        if env.stdoutIsTTY && String(data: file.data, encoding: .utf8) == nil {
            throw UsageError(message: "\(file.name) は文字ではないので、--out で書き出す")
        }
        env.writeOutData(file.data)
    }

    func fetchFile(item reference: String, name: String?) throws -> AgentFile {
        if let agent = env.agent,
           let response = try? sendToApp(agent, AgentRequest(kind: .file, command: "pm file", itemID: reference, name: name)) {
            switch response.status {
            case .ok:
                if let file = response.file { return file }
            case .denied:
                throw AgentDenied(message: response.message)
            case .error:
                if let message = response.message { throw UsageError(message: message) }
            case .locked:
                env.writeErr("Password Manager アプリがロック中なので、マスターパスワードで開く\n")
            }
        }
        let (session, _) = try unlock()
        let attachment = try session.contents.find(reference).attachment(named: name)
        return AgentFile(name: attachment.name, data: attachment.data)
    }

    func cmdRemove(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["permanent", "archive"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "rm には項目を1つ渡す") }
        guard !(parsed.has("permanent") && parsed.has("archive")) else {
            throw UsageError(message: "--permanent と --archive は一緒に使えない")
        }
        let (session, _) = try unlock()
        let reference = parsed.positionals[0]
        let item: Item
        if parsed.has("permanent"), (try? session.contents.find(reference)) == nil {
            item = try session.contents.findInTrash(reference)
        } else {
            item = try session.contents.find(reference)
        }
        let date = env.now()
        try session.modify { contents in
            if parsed.has("permanent") {
                try contents.deletePermanently(item.id, at: date)
            } else if parsed.has("archive") {
                try contents.setArchived(item.id, true, at: date)
            } else {
                try contents.moveToTrash(item.id, at: date)
            }
        }
        if parsed.has("permanent") {
            env.writeErr("\(item.title) を完全に消した\n")
        } else if parsed.has("archive") {
            env.writeErr("\(item.title) をアーカイブに移した\n")
        } else {
            env.writeErr("\(item.title) を最近削除した項目に移した（30日で消える。戻すときは pm trash restore）\n")
        }
    }

    func cmdMove(_ args: [String]) throws {
        guard args.count == 2 else { throw UsageError(message: "pm mv 項目 フォルダ") }
        let (session, _) = try unlock()
        let item = try session.contents.find(args[0])
        let folderID = try session.contents.resolveFolder(args[1])
        let date = env.now()
        try session.modify { try $0.moveItem(item.id, toFolder: folderID, at: date) }
        env.writeErr("\(item.title) を\(session.contents.folder(id: folderID)?.name ?? Folder.personalName)に移した\n")
    }

    func cmdFolder(_ args: [String]) throws {
        let usage = UsageError(message: "pm folder [ls | create 名前 [--no-autofill] | rename 名前 新しい名前 | autofill 名前 on|off | agents 名前 on|off | rm 名前]")
        if args.first == "agents" { try refuseForCodingAgent("フォルダをエージェントに見せる設定") }
        let (session, _) = try unlock()
        func existing(_ name: String) throws -> UUID {
            guard let id = try session.contents.resolveFolder(name) else { throw FolderError.personal }
            return id
        }
        switch args.first {
        case nil, "ls":
            guard args.count <= 1 else { throw usage }
            let contents = session.contents
            env.writeOut("\(Folder.personalName)\t\(contents.items(inFolder: nil).count)\tautofill\tagents\n")
            for folder in contents.sortedFolders {
                let flags = [folder.autofill ? "autofill" : "no-autofill", folder.agents ? "agents" : "no-agents"]
                env.writeOut("\(folder.name)\t\(contents.items(inFolder: folder.id).count)\t\(flags.joined(separator: "\t"))\n")
            }
        case "create":
            let parsed = try parseArguments(Array(args.dropFirst()), flags: ["no-autofill"])
            guard parsed.positionals.count == 1 else { throw usage }
            let date = env.now()
            var created: Folder?
            try session.modify { created = try $0.createFolder(named: parsed.positionals[0], autofill: !parsed.has("no-autofill"), at: date) }
            env.writeErr("フォルダ「\(created?.name ?? "")」を作った\n")
        case "rename":
            guard args.count == 3 else { throw usage }
            let id = try existing(args[1])
            try session.modify { try $0.renameFolder(id, to: args[2]) }
            env.writeErr("フォルダ「\(args[1])」を「\(session.contents.folder(id: id)?.name ?? args[2])」にした\n")
        case "autofill":
            guard args.count == 3, ["on", "off"].contains(args[2]) else { throw usage }
            let id = try existing(args[1])
            try session.modify { try $0.setFolderAutofill(id, args[2] == "on") }
            env.writeErr(args[2] == "on" ? "「\(args[1])」の項目を Chrome に出す\n" : "「\(args[1])」の項目を Chrome に出さない\n")
        case "agents":
            guard args.count == 3, ["on", "off"].contains(args[2]) else { throw usage }
            let id = try existing(args[1])
            try session.modify { try $0.setFolderAgents(id, args[2] == "on") }
            env.writeErr(args[2] == "on" ? "「\(args[1])」の項目を AI エージェントに使わせる\n" : "「\(args[1])」の項目を AI エージェントに使わせない\n")
        case "rm":
            guard args.count == 2 else { throw usage }
            let id = try existing(args[1])
            try session.modify { try $0.deleteFolder(id, at: env.now()) }
            env.writeErr("フォルダ「\(args[1])」を消した\n")
        default:
            throw usage
        }
    }

    func cmdTrash(_ args: [String]) throws {
        switch args.first {
        case nil:
            let (session, _) = try unlock()
            let date = env.now()
            for item in session.contents.deletedItems where !(item.purgeDate.map { $0 <= date } ?? false) {
                let days = item.purgeDate.map { Int(ceil($0.timeIntervalSince(date) / 86_400)) } ?? 0
                env.writeOut("\(item.title)\t\(item.category.rawValue)\tあと\(days)日\t\(item.id.uuidString.lowercased())\n")
            }
        case "restore":
            guard args.count == 2 else { throw UsageError(message: "pm trash restore 項目") }
            let (session, _) = try unlock()
            let item = try session.contents.findInTrash(args[1])
            let date = env.now()
            try session.modify { try $0.restoreFromTrash(item.id, at: date) }
            env.writeErr("\(item.title) を元に戻した\n")
        case "empty":
            guard args.count == 1 else { throw UsageError(message: "pm trash empty は引数を取らない") }
            let (session, _) = try unlock()
            var removed = 0
            try session.modify { removed = $0.emptyTrash(at: env.now()) }
            env.writeErr("最近削除した項目を\(removed)件、完全に消した\n")
        default:
            throw UsageError(message: "pm trash [restore 項目 | empty]")
        }
    }

    func cmdLink(_ args: [String]) throws {
        guard (1...2).contains(args.count) else { throw UsageError(message: "使い方: pm link 項目 [つなぐ項目]") }
        let (session, _) = try unlock()
        let item = try session.contents.find(args[0])
        if args.count == 1 {
            for other in session.contents.relatedItems(of: item.id) {
                env.writeOut("\(other.title)\t\(other.category.rawValue)\t\(other.id.uuidString.lowercased())\n")
            }
            return
        }
        let other = try session.contents.find(args[1])
        let date = env.now()
        try session.modify { try $0.link(item.id, other.id, at: date) }
        env.writeErr("\(item.title) と \(other.title) をつないだ\n")
    }

    func cmdUnlink(_ args: [String]) throws {
        guard args.count == 2 else { throw UsageError(message: "使い方: pm unlink 項目 つないだ項目") }
        let (session, _) = try unlock()
        let item = try session.contents.find(args[0])
        guard let other = session.contents.relatedItems(of: item.id).first(where: {
            $0.id.uuidString.caseInsensitiveCompare(args[1]) == .orderedSame || $0.title.caseInsensitiveCompare(args[1]) == .orderedSame
        }) else {
            throw UsageError(message: "\(item.title) は \(args[1]) とつながっていない")
        }
        let date = env.now()
        try session.modify { try $0.unlink(item.id, other.id, at: date) }
        env.writeErr("\(item.title) と \(other.title) のつながりを外した\n")
    }

    func cmdDuplicate(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["title"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "使い方: pm duplicate 項目 [--title T]") }
        let (session, _) = try unlock()
        var copy: Item?
        try session.modify { contents in
            let item = try contents.find(parsed.positionals[0])
            copy = try contents.duplicate(item.id, title: parsed.value("title"), at: env.now())
        }
        if let copy {
            env.writeErr("\(copy.title) を作った\n")
            env.writeOut(copy.id.uuidString.lowercased() + "\n")
        }
    }

    func cmdShare(_ args: [String]) throws {
        if args.first == "open" { return try cmdShareOpen(Array(args.dropFirst())) }
        let usage = "使い方: pm share 項目 --out ファイル.pmshare [--days N] [--no-files] [--force] | pm share open ファイル [--folder F]"
        let parsed = try parseArguments(args, values: ["out", "days"], flags: ["no-files", "force"])
        guard parsed.positionals.count == 1, let out = parsed.value("out") else { throw UsageError(message: usage) }
        try refuseForCodingAgent("共有の合言葉")
        let days = try parsed.value("days").map { text -> Int in
            guard let days = Int(text), ItemShare.dayRange.contains(days) else {
                throw UsageError(message: "--days は\(ItemShare.dayRange.lowerBound)〜\(ItemShare.dayRange.upperBound)にする")
            }
            return days
        } ?? ItemShare.defaultDays
        let (session, _) = try unlock()
        let item = try session.contents.find(parsed.positionals[0])
        let passphrase = ItemShare.newPassphrase()
        let now = env.now()
        let data = try ItemShare.make(
            item, passphrase: passphrase, days: days, includeFiles: !parsed.has("no-files"),
            now: now, iterations: env.iterations
        )
        try env.writeNewFile(out, data, parsed.has("force"))
        let expires = ItemShare.dateText(now.addingTimeInterval(TimeInterval(days) * 24 * 60 * 60))
        env.writeErr("\(item.title) を \(out) に暗号化して書いた（\(expires) まで開ける）。合言葉はファイルとは別の手段で渡す\n")
        env.writeOut(passphrase + "\n")
    }

    func cmdShareOpen(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["folder"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "使い方: pm share open ファイル [--folder F]") }
        let data = try env.readData(parsed.positionals[0])
        let passphrase = try env.prompt("合言葉: ")
        let now = env.now()
        let shared = try ItemShare.open(data, passphrase: passphrase, now: now)
        let (session, _) = try unlock()
        var item = ItemShare.received(shared, now: now)
        try session.modify { contents in
            item.folderID = try parsed.value("folder").map { try contents.resolveFolder($0) } ?? nil
            contents.add(item)
        }
        env.writeErr("\(item.title) を保管庫に入れた（\(ItemShare.dateText(shared.sharedAt)) に共有されたもの）\n")
        env.writeOut(item.id.uuidString.lowercased() + "\n")
    }

    func cmdHistory(_ args: [String]) throws {
        if args.first == "restore" {
            let rest = Array(args.dropFirst())
            guard rest.count == 2, let number = Int(rest[1]) else { throw UsageError(message: "使い方: pm history restore 項目 番号") }
            let (session, _) = try unlock()
            var restored: FieldHistoryEntry?
            var title = rest[0]
            try session.modify { contents in
                let item = try contents.find(rest[0])
                title = item.title
                let history = item.valueHistory
                guard number >= 1, number <= history.count else {
                    throw UsageError(message: "\(item.title) の履歴は\(history.count)件。番号は pm history \(rest[0]) で確かめる")
                }
                let entry = history[number - 1]
                try contents.update(item.restoring(entry), at: env.now())
                restored = entry
            }
            if let restored {
                env.writeErr("\(title) の\(restored.displayLabel)を \(CLI.historyDate(restored.replacedAt)) までの値に戻した\n")
            }
            return
        }
        let parsed = try parseArguments(args, values: ["field"], flags: ["reveal"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "使い方: pm history 項目 [--field F] [--reveal] | restore 項目 番号") }
        if parsed.has("reveal") { try refuseForCodingAgent("前の値") }
        let (session, _) = try unlock()
        let item = try session.contents.find(parsed.positionals[0])
        let field = parsed.value("field")
        let reveal = parsed.has("reveal")
        var shown = 0
        for (offset, entry) in item.valueHistory.enumerated() {
            if let field, entry.label.caseInsensitiveCompare(field) != .orderedSame && entry.displayLabel != field { continue }
            let value = reveal ? entry.value : String(repeating: "•", count: 8)
            env.writeOut("\(offset + 1)\t\(entry.label)\t\(CLI.historyDate(entry.replacedAt))\t\(value)\n")
            shown += 1
        }
        if shown == 0 { env.writeErr("\(item.title) に前の値はない\n") }
    }

    struct ActivityRow: Encodable {
        var date: String
        var outcome: String
        var kind: String
        var targets: [String]
        var requester: String
        var command: String
        var message: String?

        init(_ entry: AgentActivity) {
            date = ISO8601DateFormatter().string(from: entry.date)
            outcome = entry.outcome.rawValue
            kind = entry.kind
            targets = entry.targets
            requester = entry.requester
            command = entry.command
            message = entry.message
        }
    }

    func cmdActivity(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["limit", "agent"], flags: ["json", "clear"])
        guard parsed.positionals.isEmpty else {
            throw UsageError(message: "使い方: pm activity [--agent 名前] [--limit N] [--json] | --clear")
        }
        if parsed.has("clear") { try refuseForCodingAgent("利用履歴の削除") }
        var limit = 50
        if let text = parsed.value("limit") {
            guard let number = Int(text), number > 0 else { throw UsageError(message: "--limit は1以上の数") }
            limit = number
        }
        let (session, _) = try unlock()
        let store = AgentActivityStore(directory: env.store.supportDirectory, vaultKeyData: session.vaultKeyData)
        if parsed.has("clear") {
            store.removeAll()
            env.writeErr("利用履歴を消した\n")
            return
        }
        let entries = Array(store.load().filtered(requester: parsed.value("agent")).prefix(limit))
        if parsed.has("json") {
            try writeJSON(entries.map(ActivityRow.init))
            return
        }
        if entries.isEmpty {
            env.writeErr("記録はまだない（アプリ経由の利用だけを残す）\n")
            return
        }
        for entry in entries {
            let columns = [CLI.historyDate(entry.date), entry.outcome.label, entry.kind, entry.targetText, entry.requester, entry.command]
            env.writeOut(columns.joined(separator: "\t") + "\n")
        }
    }

    func cmdVersions(_ args: [String]) throws {
        if args.first == "restore" {
            let rest = Array(args.dropFirst())
            guard rest.count == 2, let number = Int(rest[1]) else { throw UsageError(message: "使い方: pm versions restore 項目 番号") }
            let (session, _) = try unlock()
            var restored: ItemVersion?
            try session.modify { contents in
                let item = try contents.find(rest[0])
                guard number >= 1, number <= item.versions.count else {
                    throw UsageError(message: "\(item.title) の以前の内容は\(item.versions.count)件。番号は pm versions \(rest[0]) で確かめる")
                }
                let version = item.versions[number - 1]
                try contents.update(item.restoring(version), at: env.now())
                restored = version
            }
            if let restored {
                env.writeErr("\(restored.title) を \(CLI.historyDate(restored.replacedAt)) までの内容に戻した（パスワードなどの値はそのまま）\n")
            }
            return
        }
        let parsed = try parseArguments(args, values: [], flags: [])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "使い方: pm versions 項目 | restore 項目 番号") }
        let (session, _) = try unlock()
        let item = try session.contents.find(parsed.positionals[0])
        if item.versions.isEmpty {
            env.writeErr("\(item.title) に以前の内容はない\n")
            return
        }
        for (offset, version) in item.versions.enumerated() {
            let changed = version.changes(comparedWith: item)
            let summary = changed.isEmpty ? "いまと同じ" : changed.joined(separator: "・")
            env.writeOut("\(offset + 1)\t\(CLI.historyDate(version.replacedAt))\t\(version.title)\t\(summary)\n")
        }
    }

    static func historyDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    func cmdGen(_ args: [String]) throws {
        if args.first == "history" { return try cmdGenHistory(Array(args.dropFirst())) }
        let parsed = try parseArguments(args, values: ["length", "site", "rules"], flags: ["no-symbols", "memorable", "pin", "remember"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "gen は引数を取らない") }
        if parsed.value("site") != nil && !parsed.has("remember") {
            throw UsageError(message: "--site は --remember と一緒に使う")
        }
        if let text = parsed.value("rules") {
            if parsed.has("memorable") || parsed.has("pin") || parsed.has("no-symbols") {
                throw UsageError(message: "--rules は --memorable・--pin・--no-symbols と一緒に使えない")
            }
            var requested: Int?
            if let lengthText = parsed.value("length") {
                guard let length = Int(lengthText) else { throw UsageError(message: "--length は数にする") }
                requested = length
            }
            let value: String
            do {
                value = try PasswordRules(parsing: text).generate(length: requested)
            } catch let error as PasswordRulesError {
                throw UsageError(message: error.description)
            }
            try rememberIfAsked(value, parsed)
            env.writeOut(value + "\n")
            return
        }
        var options = GeneratorOptions()
        if parsed.has("memorable") { options.kind = .memorable }
        if parsed.has("pin") { options.kind = .pin; options.length = 6 }
        options.symbols = !parsed.has("no-symbols")
        if let text = parsed.value("length") {
            guard let length = Int(text) else { throw UsageError(message: "--length は数にする") }
            if options.kind == .memorable { options.wordCount = length } else { options.length = length }
        }
        let value = PasswordGenerator.generate(options)
        try rememberIfAsked(value, parsed)
        env.writeOut(value + "\n")
    }

    func rememberIfAsked(_ value: String, _ parsed: ParsedArguments) throws {
        guard parsed.has("remember") else { return }
        let (session, _) = try unlock()
        let now = env.now()
        try session.modify { $0.rememberGenerated(value, site: parsed.value("site"), now: now) }
    }

    func cmdGenHistory(_ args: [String]) throws {
        let usage = "pm gen history [--reveal] | pm gen history 番号 | pm gen history rm 番号 | pm gen history clear"
        let parsed = try parseArguments(args, flags: ["reveal"])
        if parsed.has("reveal") || parsed.positionals.first.flatMap({ Int($0) }) != nil {
            try refuseForCodingAgent("作ったパスワードの履歴")
        }
        let (session, _) = try unlock()
        let now = env.now()
        try session.modify { $0.pruneGenerated(now: now) }
        let entries = session.contents.generated
        func entry(_ text: String) throws -> GeneratedPassword {
            guard let number = Int(text), entries.indices.contains(number - 1) else {
                throw UsageError(message: "番号は pm gen history の一覧から選ぶ（1〜\(entries.count)）")
            }
            return entries[number - 1]
        }
        switch parsed.positionals.first {
        case nil:
            if entries.isEmpty { env.writeErr("作ったパスワードの履歴はない（pm gen --remember で残す）\n") }
            for (offset, item) in entries.enumerated() {
                let value = parsed.has("reveal") ? item.value : String(repeating: "•", count: 8)
                let state = session.contents.isSaved(item) ? "保存済み" : "未保存"
                env.writeOut("\(offset + 1)\t\(CLI.historyDate(item.createdAt))\t\(state)\t\(item.site ?? "-")\t\(value)\n")
            }
        case "rm":
            guard parsed.positionals.count == 2 else { throw UsageError(message: usage) }
            let target = try entry(parsed.positionals[1])
            try session.modify { $0.forgetGenerated([target.id], at: now) }
            env.writeErr("履歴から消した\n")
        case "clear":
            guard parsed.positionals.count == 1 else { throw UsageError(message: usage) }
            try session.modify { $0.forgetAllGenerated(at: now) }
            env.writeErr("履歴を空にした\n")
        case let text?:
            guard parsed.positionals.count == 1 else { throw UsageError(message: usage) }
            env.writeOut(try entry(text).value + "\n")
        }
    }

    func cmdOTP(_ args: [String]) throws {
        guard args.first == "import" else { throw UsageError(message: "pm otp import [--dry-run]（URI は標準入力で渡す）") }
        let parsed = try parseArguments(Array(args.dropFirst()), flags: ["dry-run"])
        guard parsed.positionals.isEmpty else {
            throw UsageError(message: "URI は引数でなく標準入力で渡す（シェルの履歴に残さないため）")
        }
        let text: String
        if env.stdinIsTTY {
            text = try env.prompt("otpauth:// か otpauth-migration:// の URI: ")
        } else {
            let data = env.readStdin()
            guard data.count <= OneTimeImport.maxTextBytes else { throw UsageError(message: "標準入力が大きすぎる") }
            text = String(decoding: data, as: UTF8.self)
        }
        let scan = try OneTimeImport.scan([text])
        for account in scan.accounts {
            env.writeOut("\(account.displayName)\t\(account.name)\n")
        }
        if scan.skipped > 0 {
            env.writeErr("\(scan.skipped) 件は取り込めない形（カウンター式か、対応していないハッシュ）なので飛ばした\n")
        }
        if parsed.has("dry-run") {
            env.writeErr("\(scan.accounts.count) 件見つかった（取り込んでいない）\n")
            return
        }
        let (session, _) = try unlock()
        var summary = OneTimeImportSummary()
        try session.modify { contents in
            summary = try contents.importOneTimeCodes(scan.accounts, at: env.now())
        }
        let parts = [
            summary.attached.isEmpty ? nil : "既存の項目に入れた: \(summary.attached.joined(separator: "、"))",
            summary.created.isEmpty ? nil : "新しく作った: \(summary.created.joined(separator: "、"))",
            summary.unchanged.isEmpty ? nil : "もう入っていた: \(summary.unchanged.joined(separator: "、"))",
        ].compactMap { $0 }
        env.writeErr(parts.joined(separator: "\n") + "\n")
    }

    func cmdScan(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["vault", "staged", "install-hook"])
        if parsed.has("install-hook") {
            guard parsed.positionals.isEmpty, !parsed.has("staged"), !parsed.has("vault") else { throw UsageError(message: "使い方: pm scan --install-hook") }
            return try installScanHook()
        }
        if parsed.has("staged") {
            guard parsed.positionals.isEmpty, !parsed.has("vault") else { throw UsageError(message: "使い方: pm scan --staged") }
            return try scanStaged()
        }
        let roots = parsed.positionals.isEmpty ? ["."] : parsed.positionals
        var result = SecretScanResult()
        for root in roots {
            let url = URL(fileURLWithPath: root).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { throw UsageError(message: "\(root) がない") }
            let part = SecretScanner.scan(directory: url)
            result.findings += part.findings
            result.filesScanned += part.filesScanned
            result.unreadable += part.unreadable
            result.truncated = result.truncated || part.truncated
        }
        var owners = [String?](repeating: nil, count: result.findings.count)
        if parsed.has("vault"), !result.findings.isEmpty {
            let (session, _) = try unlock()
            owners = SecretScanner.vaultMatches(result.findings, in: session.contents)
        }
        for (finding, owner) in zip(result.findings, owners) {
            var line = "\(finding.path):\(finding.line)\t\(finding.key)\t\(finding.kind)\t\(finding.hint)"
            if let owner { line += "\t保管庫の「\(owner)」と同じ値" }
            env.writeOut(line + "\n")
        }
        if result.findings.isEmpty {
            env.writeErr("平文のトークンは見つからなかった（\(result.filesScanned)個のファイルを調べた）\n")
        } else {
            env.writeErr("\(result.fileCount)個のファイルに、平文のトークンらしい値が\(result.findings.count)件ある。pm import-env ファイル --item 名前 で保管庫に移し、参照に置き換える\n")
        }
        if !result.unreadable.isEmpty {
            env.writeErr("読めなかったもの（大きすぎるか権限がない）: \(result.unreadable.count)件\n")
        }
        if result.truncated {
            env.writeErr("ファイルが多すぎるので、途中で止めた。フォルダーを絞って調べる\n")
        }
    }

    static let scanHook = """
    #!/bin/sh
    command -v pm >/dev/null 2>&1 || exit 0
    exec pm scan --staged

    """

    func git(_ arguments: [String]) throws -> Data {
        let captured = try env.runner.capture(["git"] + arguments, environment: env.processEnvironment, directory: nil, timeout: 30)
        guard captured.exitCode == 0 else {
            throw UsageError(message: "git \(arguments.first ?? "") が失敗した。git のリポジトリの中で動かす")
        }
        return captured.output
    }

    func scanStaged() throws {
        let names = String(decoding: try git(["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR"]), as: UTF8.self)
            .split(separator: "\0").map(String.init)
        var findings: [SecretFinding] = []
        for name in names {
            let data = try git(["show", ":" + name])
            guard data.count <= SecretScanner.maxFileBytes * 4 else { continue }
            findings += SecretScanner.scanStaged(text: String(decoding: data, as: UTF8.self), path: name)
        }
        for finding in findings {
            env.writeOut("\(finding.path):\(finding.line)\t\(finding.key)\t\(finding.kind)\t\(finding.hint)\n")
        }
        guard findings.isEmpty else {
            throw UsageError(message: "ステージした変更に平文の秘密らしい値が\(findings.count)件あるので、コミットを止めた。.env なら pm import-env ファイル --item 名前 --write で移し、コードなら値を消して pm:// の参照と pm run で渡す")
        }
        env.writeErr("ステージした\(names.count)個のファイルに、平文の秘密は見つからなかった\n")
    }

    func installScanHook() throws {
        let path = String(decoding: try git(["rev-parse", "--git-path", "hooks/pre-commit"]), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = try? env.readFile(path) {
            if existing.contains("pm scan --staged") {
                env.writeErr("\(path) はもう pm scan --staged を動かす\n")
                return
            }
            throw UsageError(message: "\(path) はもうある。その中に pm scan --staged || exit 1 の1行を足す")
        }
        try env.writeTextFile(path, CLI.scanHook)
        try env.makeExecutable(path)
        env.writeErr("\(path) を作った。コミットのたびに、ステージした変更に平文の秘密がないか調べる\n")
    }

    func cmdSignIns(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.count <= 1 else { throw UsageError(message: "使い方: pm sign-ins [アカウント]") }
        let filter = parsed.positionals.first
        let (session, _) = try unlock()
        let accounts = session.contents.signInAccounts.filter { account in
            guard let filter else { return true }
            return account.signIn.account.localizedCaseInsensitiveContains(filter)
                || account.signIn.provider.displayName.localizedCaseInsensitiveContains(filter)
        }
        guard !accounts.isEmpty else {
            env.writeErr("ほかのアカウントでサインインする項目はない（pm add 名前 --sign-in-with google:メール で足す）\n")
            return
        }
        for account in accounts {
            env.writeOut(account.signIn.displayText + "\n")
            for item in account.items {
                env.writeOut("  \(item.title)\t\(item.urls.first ?? "")\n")
            }
        }
    }

    var envMountListURL: URL {
        env.store.supportDirectory.appendingPathComponent(EnvMountList.fileName)
    }

    func cmdEnv(_ args: [String]) throws {
        let usage = "使い方: pm env mount .env [--item 名前] [--force] | unmount .env | ls"
        guard let sub = args.first else { throw UsageError(message: usage) }
        let rest = Array(args.dropFirst())
        switch sub {
        case "mount":
            try refuseForCodingAgent(".env のマウント")
            try cmdEnvMount(rest)
        case "unmount": try cmdEnvUnmount(rest)
        case "ls":
            guard let data = try? Data(contentsOf: envMountListURL) else {
                env.writeErr("マウントした .env はない\n")
                return
            }
            for path in EnvMountList.decode(data) {
                let state: String
                switch EnvMountFile.kind(of: path) {
                case .pipe: state = "パイプ"
                case .missing: state = "ない"
                case .regular: state = "ふつうのファイルに戻っている"
                case .other: state = "パイプでない"
                }
                env.writeOut("\(path)\t\(state)\n")
            }
        default: throw UsageError(message: usage)
        }
    }

    func cmdEnvMount(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["item"], flags: ["force"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "pm env mount には .env のパスを1つ渡す") }
        let path = EnvMountFile.standardPath(parsed.positionals[0])
        switch EnvMountFile.kind(of: path) {
        case .regular: break
        case .pipe: throw UsageError(message: EnvMountError.alreadyMounted(path).localizedDescription)
        default: throw UsageError(message: EnvMountError.notRegularFile(path).localizedDescription)
        }
        guard let data = FileManager.default.contents(atPath: path), data.count <= SecretScanner.maxFileBytes else {
            throw UsageError(message: "\(path) を読めない")
        }
        let text = String(decoding: data, as: UTF8.self)
        let vars: [EnvVar]
        do {
            vars = try EnvFile.parse(text)
        } catch let error as EnvFileError {
            throw UsageError(message: "\(path): \(error.localizedDescription)")
        }
        let title = parsed.value("item")
        if title == nil {
            let plain = SecretScanner.scan(text: text, path: path)
            if !plain.isEmpty {
                throw UsageError(message: "平文の秘密らしい値がある（\(plain.map(\.key).joined(separator: ", "))）。--item 名前 を付けると保管庫に移してからマウントする")
            }
        }
        let (session, _) = try unlock()
        var template: [String] = []
        var stored = 0
        try session.modify { contents in
            if contents.envMounts.contains(where: { $0.path == path }) {
                throw UsageError(message: EnvMountError.alreadyMounted(path).localizedDescription)
            }
            if let title {
                var item: Item
                var isNew = false
                do {
                    item = try contents.find(title)
                } catch VaultError.itemNotFound {
                    item = Item(category: .apiCredential, title: title, createdAt: env.now())
                    isNew = true
                }
                let conflicts = vars.filter { v in
                    !v.value.isEmpty && !SecretReference.isReference(v.value) && item.customFields.contains { $0.label == v.key }
                }
                if !conflicts.isEmpty && !parsed.has("force") {
                    throw UsageError(message: "\(title) にすでにあるフィールド（上書きするなら --force）: \(conflicts.map(\.key).joined(separator: ", "))")
                }
                for v in vars {
                    if v.value.isEmpty || SecretReference.isReference(v.value) {
                        template.append("\(v.key)=\(EnvMountFile.quote(v.value))")
                        continue
                    }
                    if let index = item.customFields.firstIndex(where: { $0.label == v.key }) {
                        item.customFields[index].value = v.value
                    } else {
                        item.customFields.append(CustomField(label: v.key, value: v.value))
                    }
                    stored += 1
                    template.append("\(v.key)=\(SecretReference(item: title, field: v.key))")
                }
                if isNew { contents.add(item) }
                try contents.update(item, at: env.now())
            } else {
                template = vars.map { "\($0.key)=\(EnvMountFile.quote($0.value))" }
            }
            contents.envMounts.append(EnvMount(path: path, template: template.joined(separator: "\n") + "\n", createdAt: env.now()))
        }
        try env.writeNewFile(envMountListURL.path, try EnvMountList.encode(session.contents.envMounts), true)
        do {
            try FileManager.default.removeItem(atPath: path)
            try EnvMountFile.makePipe(at: path)
        } catch {
            try? env.writeNewFile(path, Data((template.joined(separator: "\n") + "\n").utf8), true)
            throw UsageError(message: "\(error.localizedDescription)。\(path) には参照だけを書いた。pm env unmount \(parsed.positionals[0]) で登録を外せる")
        }
        if let title { env.writeErr("\(stored)件を \(title) に移した\n") }
        env.writeErr("\(path) を名前付きパイプにした。アプリのロックを解除しているあいだ、読むたびに値を渡す（最初の1回は Touch ID で許可する）\n")
    }

    func cmdEnvUnmount(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.count == 1 else { throw UsageError(message: "pm env unmount には .env のパスを1つ渡す") }
        let path = EnvMountFile.standardPath(parsed.positionals[0])
        let (session, _) = try unlock()
        var removed: EnvMount?
        try session.modify { contents in
            guard let index = contents.envMounts.firstIndex(where: { $0.path == path }) else {
                throw UsageError(message: EnvMountError.notMounted(path).localizedDescription)
            }
            removed = contents.envMounts.remove(at: index)
        }
        try env.writeNewFile(envMountListURL.path, try EnvMountList.encode(session.contents.envMounts), true)
        switch EnvMountFile.kind(of: path) {
        case .pipe, .missing:
            if EnvMountFile.kind(of: path) == .pipe { try FileManager.default.removeItem(atPath: path) }
            try env.writeNewFile(path, Data((removed?.template ?? "").utf8), true)
            env.writeErr("\(path) をふつうのファイルに戻した。中身は pm:// の参照で、pm run -- コマンド で使える\n")
        default:
            env.writeErr("登録を外した。\(path) はパイプでないので、そのままにした\n")
        }
    }

    struct ImportedEnv {
        var vars: [EnvVar]
        var stored: [String]
        var references: [String: String]
    }

    func cmdImportEnv(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["item"], flags: ["force", "write"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "import-env には .env のパスを1つ渡す") }
        let path = parsed.positionals[0]
        let title = parsed.value("item") ?? ""
        let imported = try importEnv(path, into: title, force: parsed.has("force"), write: parsed.has("write"), command: "pm import-env \(path)")
        if imported.stored.isEmpty {
            env.writeErr("\(path) に取り込む平文の値はない\n")
            if parsed.has("write") { return }
        } else if parsed.has("write") {
            env.writeErr("\(imported.stored.count)件を \(title) に取り込み、\(path) の値を参照に置き換えた\n")
            return
        }
        let lines = imported.vars.map { "\($0.key)=\(imported.references[$0.key] ?? $0.value)" }
        env.writeOut(lines.joined(separator: "\n") + "\n")
        if !imported.stored.isEmpty {
            env.writeErr("\(imported.stored.count)件を \(title) に取り込んだ。出力で \(path) を置き換え、平文の値を残さない（コメントは出力に含まれない。--write ならその場で置き換える）\n")
        }
    }

    func importEnv(_ path: String, into title: String, force: Bool, write: Bool, command: String) throws -> ImportedEnv {
        guard !title.isEmpty else {
            throw UsageError(message: "--item で取り込み先の項目名を決める（例: --item myapp）")
        }
        if EnvMountFile.kind(of: path) == .pipe {
            throw UsageError(message: "\(path) はマウントした .env。pm env unmount で戻してから取り込む")
        }
        let original = try env.readFile(path)
        let vars = try EnvFile.parse(original)
        let plain = vars.filter { !$0.value.isEmpty && !SecretReference.isReference($0.value) }
        var references: [String: String] = [:]
        for v in plain { references[v.key] = SecretReference(item: title, field: v.key).description }
        guard !plain.isEmpty else { return ImportedEnv(vars: vars, stored: [], references: [:]) }
        try storeEnv(plain, into: title, force: force, command: command)
        if write {
            try env.writeTextFile(path, EnvFile.replacingValues(in: original, with: references))
        }
        return ImportedEnv(vars: vars, stored: plain.map(\.key), references: references)
    }

    func storeEnv(_ plain: [EnvVar], into title: String, force: Bool, command: String) throws {
        func checkConflicts(_ item: Item?) throws {
            let conflicts = plain.filter { v in item?.customFields.contains { $0.label == v.key } ?? false }
            if !conflicts.isEmpty && !force {
                throw UsageError(message: "\(title) にすでにあるフィールド（上書きするなら --force）: \(conflicts.map(\.key).joined(separator: ", "))")
            }
        }
        if let contents = try appContents(command: command) {
            try checkConflicts(try? contents.find(title))
            for v in plain {
                let reference = SecretReference(item: title, field: v.key)
                guard try storeThroughApp(v.value, reference: reference, create: true, command: "\(command) \(v.key)") else {
                    throw UsageError(message: "途中で Password Manager アプリにつながらなくなった。\(v.key) から先は保存していない")
                }
            }
            return
        }
        let (session, _) = try unlock()
        try session.modify { contents in
            var item: Item
            var isNew = false
            do {
                item = try contents.find(title)
            } catch VaultError.itemNotFound {
                item = Item(category: .apiCredential, title: title, createdAt: env.now())
                isNew = true
            }
            try checkConflicts(isNew ? nil : item)
            for v in plain {
                if let index = item.customFields.firstIndex(where: { $0.label == v.key }) {
                    item.customFields[index].value = v.value
                } else {
                    item.customFields.append(CustomField(label: v.key, value: v.value))
                }
            }
            if isNew { contents.add(item) }
            try contents.update(item, at: env.now())
        }
    }

    func cmdImportCSV(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["dry-run"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "import-csv には CSV のパスを1つ渡す") }
        let path = parsed.positionals[0]
        let result: CSVImportResult
        do {
            result = try CSVImporter.importItems(fromCSV: env.readFile(path), now: env.now())
        } catch let error as CSVError {
            throw UsageError(message: "\(path): \(error.localizedDescription)")
        }
        if parsed.has("dry-run") {
            for item in result.items {
                env.writeOut("\(item.category.rawValue)\t\(item.title)\t\(item.username)\n")
            }
            env.writeErr("\(result.items.count)件を取り込める（空の行 \(result.skippedEmpty)件は飛ばす）。保管庫は変えていない\n")
            return
        }
        let (session, _) = try unlock()
        var counts = (added: 0, duplicates: 0)
        try session.modify { contents in
            counts = CSVImporter.merge(result.items, into: &contents)
        }
        env.writeErr("\(counts.added)件を取り込んだ（同じ項目 \(counts.duplicates)件と空の行 \(result.skippedEmpty)件は飛ばした）。平文の \(path) は消しておく\n")
    }

    func cmdExport(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["format", "out"], flags: ["force"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "使い方: pm export --format csv|json [--out FILE] [--force]") }
        try refuseForCodingAgent("書き出し")
        guard let name = parsed.value("format"), let format = ExportFormat(rawValue: name.lowercased()) else {
            throw UsageError(message: "--format で csv か json を選ぶ")
        }
        if parsed.has("force") && parsed.value("out") == nil {
            throw UsageError(message: "--force は --out と一緒に使う")
        }
        let out = parsed.value("out")
        if out == nil && env.stdoutIsTTY {
            throw UsageError(message: "平文のパスワードを画面には出さない。--out でファイルに書くか、パイプで渡す")
        }
        if let out, !parsed.has("force"), FileManager.default.fileExists(atPath: out) {
            throw UsageError(message: "\(out) はもうある（上書きするなら --force）")
        }
        env.writeErr("保管庫の中身を平文で書き出す。確かめるため、マスターパスワードを入れる\n")
        let (session, _) = try unlock()
        let result = try VaultExport.export(session.contents, as: format, at: env.now())
        if let out {
            try env.writeNewFile(out, result.data, parsed.has("force"))
        } else {
            env.writeOutData(result.data)
        }
        env.writeErr(result.summary + "\n")
    }

    func cmdImport1PUX(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["dry-run"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "import-1pux には 1Password で書き出した .1pux を1つ渡す") }
        let path = parsed.positionals[0]
        let result: OnePUXImportResult
        do {
            result = try OnePUXImporter.importItems(from: env.readData(path), now: env.now())
        } catch let error as OnePUXError {
            throw UsageError(message: "\(path): \(error.localizedDescription)")
        }
        let skipped = result.skippedFiles.isEmpty ? "" : "。入れられないファイル \(result.skippedFiles.count)件: \(result.skippedFiles.joined(separator: ", "))"
        if parsed.has("dry-run") {
            for entry in result.items {
                env.writeOut("\(entry.item.category.rawValue)\t\(entry.vaultName ?? Folder.personalName)\t\(entry.item.title)\t\(entry.item.username)\n")
            }
            env.writeErr("\(result.items.count)件を取り込める\(skipped)。保管庫は変えていない\n")
            return
        }
        let (session, _) = try unlock()
        var counts: (added: Int, duplicates: Int, skippedFiles: [String]) = (0, 0, [])
        try session.modify { contents in
            counts = try OnePUXImporter.merge(result.items, into: &contents, at: env.now())
        }
        let files = result.skippedFiles + counts.skippedFiles
        let fileNote = files.isEmpty ? "" : "。入れられなかったファイル \(files.count)件: \(files.joined(separator: ", "))"
        env.writeErr("\(counts.added)件を取り込んだ（同じ項目 \(counts.duplicates)件は飛ばした）\(fileNote)。平文の \(path) は消しておく\n")
    }

    func cmdImportJSON(_ args: [String]) throws {
        let parsed = try parseArguments(args, flags: ["dry-run"])
        guard parsed.positionals.count == 1 else { throw UsageError(message: "import-json には pm export --format json で書いたファイルを1つ渡す") }
        let path = parsed.positionals[0]
        let items: [Item]
        do {
            items = try VaultExport.items(fromJSON: env.readData(path))
        } catch let error as ExportFileError {
            throw UsageError(message: "\(path): \(error.localizedDescription)")
        }
        if parsed.has("dry-run") {
            for item in items {
                env.writeOut("\(item.category.rawValue)\t\(item.title)\t\(item.username)\n")
            }
            env.writeErr("\(items.count)件が入っている。保管庫は変えていない\n")
            return
        }
        let (session, _) = try unlock()
        var counts = (added: 0, existing: 0)
        try session.modify { contents in
            counts = try VaultExport.merge(items, into: &contents)
        }
        env.writeErr("\(counts.added)件を取り込んだ（もうある項目 \(counts.existing)件は飛ばした）。平文の \(path) は消しておく\n")
    }

    func cmdRun(_ args: [String]) throws -> Int32 {
        let parsed = try parseArguments(args, values: ["env-file"], flags: ["mask"])
        guard parsed.positionals.isEmpty, let command = parsed.afterDoubleDash, !command.isEmpty else {
            throw UsageError(message: "使い方: pm run [--env-file F]... [--mask] -- CMD [ARGS...]")
        }
        var environment = env.processEnvironment
        for path in parsed.all("env-file") {
            do {
                for v in try EnvFile.parse(env.readFile(path)) {
                    environment[v.key] = v.value
                }
            } catch let error as EnvFileError {
                throw UsageError(message: "\(path): \(error.localizedDescription)")
            }
        }
        return try execResolving(command, environment: environment, mask: parsed.has("mask") || codingAgent != nil, label: "pm run " + command.joined(separator: " "))
    }

    func execResolving(_ command: [String], environment base: [String: String], mask: Bool, label: String) throws -> Int32 {
        let (environment, secrets) = try resolvedEnvironment(base, label: label)
        if mask {
            return try env.runner.runMasked(command, environment: environment, secrets: secrets)
        }
        return try env.runner.exec(command, environment: environment)
    }

    func resolvedEnvironment(_ base: [String: String], label: String) throws -> ([String: String], [String]) {
        var environment = base
        var references: [String: SecretReference] = [:]
        for (key, value) in environment where SecretReference.isReference(value) {
            references[key] = try SecretReference(parsing: value)
        }
        var secrets: [String] = []
        if !references.isEmpty {
            let keys = references.keys.sorted()
            let results = try resolve(keys.map { references[$0]! }, command: label)
            var missing: [String] = []
            for (key, result) in zip(keys, results) {
                switch result {
                case .success(let value):
                    environment[key] = value
                    if !value.isEmpty { secrets.append(value) }
                case .failure:
                    missing.append("\(key)（\(references[key]!)）")
                }
            }
            if !missing.isEmpty {
                throw UsageError(message: "解決できない参照: \(missing.sorted().joined(separator: ", "))")
            }
        }
        return (environment, secrets)
    }

    var pluginConfigURL: URL {
        env.store.supportDirectory.appendingPathComponent(ShellPluginConfig.fileName)
    }

    func readPluginConfig() throws -> ShellPluginConfig {
        let url = pluginConfigURL
        guard FileManager.default.fileExists(atPath: url.path) else { return ShellPluginConfig() }
        do {
            return try ShellPluginConfig(parsing: Data(contentsOf: url))
        } catch let error as ShellPluginError {
            throw UsageError(message: "\(url.path): \(error.localizedDescription)")
        }
    }

    func writePluginConfig(_ config: ShellPluginConfig) throws {
        try env.writeNewFile(pluginConfigURL.path, try config.encoded(), true)
    }

    func shellPlugin(named name: String) throws -> ShellPlugin {
        guard let plugin = ShellPlugin.named(name) else {
            throw UsageError(message: ShellPluginError.unknownPlugin(name).localizedDescription)
        }
        return plugin
    }

    func cmdPlugin(_ args: [String]) throws -> Int32 {
        let usage = "使い方: pm plugin list | init 名前 --item 項目 [--field 変数=フィールド]... | clear 名前 | aliases | run -- CMD [ARGS...]"
        guard let sub = args.first else { throw UsageError(message: usage) }
        let rest = Array(args.dropFirst())
        switch sub {
        case "list":
            let config = try readPluginConfig()
            for plugin in ShellPlugin.all {
                var line = "\(plugin.name)\t\(plugin.title)\t"
                if let references = config.references(for: plugin) {
                    line += references.keys.sorted().map { "\($0)=\(references[$0]!)" }.joined(separator: " ")
                } else {
                    line += "未設定（" + plugin.credentials.map(\.variable).joined(separator: ", ") + "）"
                }
                env.writeOut(line + "\n")
            }
        case "init":
            let parsed = try parseArguments(rest, values: ["item", "field"])
            guard parsed.positionals.count == 1, let item = parsed.value("item"), !item.isEmpty else {
                throw UsageError(message: "使い方: pm plugin init 名前 --item 項目 [--field 変数=フィールド]...")
            }
            let plugin = try shellPlugin(named: parsed.positionals[0])
            var fields: [String: String] = [:]
            for pair in parsed.all("field") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                    throw UsageError(message: "--field は 変数=フィールド の形で書く（例: GH_TOKEN=credential）")
                }
                fields[parts[0]] = parts[1]
            }
            let references: [String: SecretReference]
            do {
                references = try ShellPluginConfig.references(for: plugin, item: item, fields: fields)
            } catch let error as ShellPluginError {
                throw UsageError(message: error.localizedDescription)
            }
            let keys = references.keys.sorted()
            let results = try resolve(keys.map { references[$0]! }, command: "pm plugin init \(plugin.name)")
            let missing = zip(keys, results).compactMap { pair -> String? in
                if case .failure = pair.1 { return "\(pair.0)（\(references[pair.0]!)）" }
                return nil
            }
            guard missing.isEmpty else {
                throw UsageError(message: "保管庫で見つからない: \(missing.joined(separator: ", "))")
            }
            var config = try readPluginConfig()
            config.set(plugin, references: references)
            try writePluginConfig(config)
            env.writeErr("\(plugin.title) に保管庫の値を渡すようにした。次の行をシェルの設定（~/.zshrc など）に足す\n")
            env.writeOut("eval \"$(pm plugin aliases)\"\n")
        case "clear":
            guard rest.count == 1 else { throw UsageError(message: "使い方: pm plugin clear 名前") }
            let plugin = try shellPlugin(named: rest[0])
            var config = try readPluginConfig()
            if config.clear(plugin) {
                try writePluginConfig(config)
                env.writeErr("\(plugin.title) の設定を外した\n")
            } else {
                env.writeErr("\(plugin.title) は設定されていない\n")
            }
        case "aliases":
            guard rest.isEmpty else { throw UsageError(message: "使い方: pm plugin aliases") }
            for line in try readPluginConfig().aliases {
                env.writeOut(line + "\n")
            }
        case "run":
            let parsed = try parseArguments(rest)
            guard parsed.positionals.isEmpty, let command = parsed.afterDoubleDash, let executable = command.first else {
                throw UsageError(message: "使い方: pm plugin run -- CMD [ARGS...]")
            }
            var environment = env.processEnvironment
            guard let plugin = ShellPlugin.forExecutable(executable),
                  let references = try readPluginConfig().references(for: plugin) else {
                return try env.runner.exec(command, environment: environment)
            }
            for (variable, reference) in references {
                environment[variable] = reference.description
            }
            environment = environment.filter { references[$0.key] != nil || !SecretReference.isReference($0.value) }
            return try execResolving(command, environment: environment, mask: codingAgent != nil, label: "pm plugin run " + command.joined(separator: " "))
        default:
            throw UsageError(message: usage)
        }
        return 0
    }

    func cmdInject(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["in", "out"], flags: ["force"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "inject はひな形を --in か標準入力で受け取る") }
        if parsed.has("force") && parsed.value("out") == nil {
            throw UsageError(message: "--force は --out と一緒に使う")
        }
        let text: String
        if let path = parsed.value("in") {
            text = try env.readFile(path)
        } else {
            guard !env.stdinIsTTY else { throw UsageError(message: "ひな形を --in か標準入力で渡す") }
            text = String(decoding: env.readStdin(), as: UTF8.self)
        }
        try refuseForCodingAgent("値を入れたひな形")
        let template: Template
        do {
            template = try Template(parsing: text)
        } catch let error as TemplateError {
            throw UsageError(message: (parsed.value("in").map { $0 + ": " } ?? "") + (error.errorDescription ?? ""))
        }
        if let out = parsed.value("out"), !parsed.has("force"), FileManager.default.fileExists(atPath: out) {
            throw UsageError(message: "\(out) はもうある（上書きするなら --force）")
        }
        let references = template.references
        var values: [String: String] = [:]
        if !references.isEmpty {
            let results = try resolve(references, command: "pm inject")
            var missing: [String] = []
            for (reference, result) in zip(references, results) {
                switch result {
                case .success(let value): values[reference.description] = value
                case .failure: missing.append(reference.description)
                }
            }
            if !missing.isEmpty {
                throw UsageError(message: "解決できない参照: \(missing.joined(separator: ", "))")
            }
        }
        let rendered = template.render(values)
        if let out = parsed.value("out") {
            try env.writeNewFile(out, Data(rendered.utf8), parsed.has("force"))
            env.writeErr("\(references.count)個の参照を置き換えて \(out) に書いた\n")
        } else {
            env.writeOut(rendered)
        }
    }

    func cmdPasswd(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "passwd は引数を取らない") }
        let (session, key) = try unlock()
        let password = try newMasterPassword()
        try session.changePassword(to: password, secretKey: key, iterations: env.iterations)
        env.writeErr("マスターパスワードを変えた（古いパスワードで開ける .bak は消した）\n")
    }

    func cmdSecretKey(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "secret-key は引数を取らない") }
        try refuseForCodingAgent("Secret Key")
        let (_, key) = try unlock()
        env.writeOut(key.formatted + "\n")
    }

    func cmdEmergencyKit(_ args: [String]) throws {
        let parsed = try parseArguments(args, values: ["out"], flags: ["force"])
        guard parsed.positionals.isEmpty else { throw UsageError(message: "使い方: pm emergency-kit [--out FILE.pdf] [--force]") }
        try refuseForCodingAgent("緊急キット")
        let out = parsed.value("out")
        if parsed.has("force") && out == nil { throw UsageError(message: "--force は --out と一緒に使う") }
        if let out, !parsed.has("force"), FileManager.default.fileExists(atPath: out) {
            throw UsageError(message: "\(out) はもうある（上書きするなら --force）")
        }
        let (_, key) = try unlock()
        let kit = EmergencyKit(secretKey: key, vaultPath: env.store.url.path, createdAt: env.now())
        guard let out else {
            env.writeOut(kit.text)
            return
        }
        if out.lowercased().hasSuffix(".pdf") {
            #if canImport(CoreText)
            try env.writeNewFile(out, kit.pdfData(), parsed.has("force"))
            #else
            throw UsageError(message: "PDF は Mac でだけ作れる。拡張子を .txt にすると文字で書く")
            #endif
        } else {
            try env.writeNewFile(out, Data(kit.text.utf8), parsed.has("force"))
        }
        env.writeErr("緊急キットを書いた: \(out)\n印刷したら、ファイルは消すか Mac とは別の安全な場所に移す\n")
    }

    func cmdVault(_ args: [String]) throws {
        let usage = UsageError(message: "使い方: pm vault [move フォルダ | use ファイル]")
        let store = env.store
        switch args.first {
        case nil:
            env.writeOut(store.url.path + "\n")
            if !store.canRelocate {
                env.writeErr("PM_VAULT で決めている\n")
            } else if !store.isAtDefaultLocation {
                env.writeErr("pm vault move か pm vault use で決めた場所\n")
            }
        case "move":
            guard args.count == 2 else { throw usage }
            guard store.canRelocate else { throw VaultLocationError.fixedByEnvironment }
            _ = try unlock()
            let directory = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath, isDirectory: true)
            let moved = try store.relocated(to: directory)
            env.writeErr("保管庫を移した: \(moved.url.path)\n別の Mac では、同期されたこのファイルを pm vault use か、アプリの「保管庫のファイルを開く…」で指す\n")
        case "use":
            guard args.count == 2 else { throw usage }
            guard store.canRelocate else { throw VaultLocationError.fixedByEnvironment }
            let url = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)
            _ = try VaultLocation.check(url)
            let previous = store.exists ? store.url.path : nil
            let target = try store.pointing(to: url)
            env.writeErr("これからは \(target.url.path) を使う\n")
            if let previous, previous != target.url.path {
                env.writeErr("前の保管庫 \(previous) は消さずに残した\n")
            }
        default:
            throw usage
        }
    }

    func cmdSync(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "sync は引数を取らない") }
        let (session, _) = try unlock()
        let report = try session.mergeConflictCopies(at: env.now())
        guard !report.copies.isEmpty else {
            env.writeErr("まとめる版はなかった\n")
            return
        }
        env.writeErr(report.text + "\nまとめた版は \(env.store.mergedDirectory.path) に移した\n")
    }

    func cmdBackup(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "backup は引数を取らない") }
        let snapshot = try env.store.makeSnapshot()
        env.writeErr("バックアップを作った: \(snapshot.name)\n")
    }

    func cmdBackups(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "backups は引数を取らない") }
        let snapshots = env.store.snapshots()
        if snapshots.isEmpty {
            env.writeErr("バックアップはまだない（\(env.store.snapshotsDirectory.path)）\n")
            return
        }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone.current
        for snapshot in snapshots {
            env.writeOut("\(snapshot.name)\t\(formatter.string(from: snapshot.date))\n")
        }
    }

    func cmdRestore(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.count == 1 else { throw UsageError(message: "restore にはバックアップの名前を1つ渡す（pm backups で一覧）") }
        let name = (parsed.positionals[0] as NSString).lastPathComponent
        guard let snapshot = env.store.snapshots().first(where: { $0.name == name }) else {
            throw UsageError(message: "そのバックアップはない: \(name)（pm backups で一覧）")
        }
        let (session, _) = try unlock(allowOlder: true)
        try session.restore(snapshot)
        env.writeErr("\(snapshot.name) の中身（\(session.contents.activeItems.count)件）に戻した。戻す前の状態もバックアップに残した\n")
    }

    func cmdAcceptOlder(_ args: [String]) throws {
        let parsed = try parseArguments(args)
        guard parsed.positionals.isEmpty else { throw UsageError(message: "accept-older は引数を取らない") }
        let (session, _) = try unlock(allowOlder: true)
        try session.adoptCurrentFile()
        env.writeErr("いまの保管庫（\(session.contents.activeItems.count)件）を最新として使う\n")
    }
}
