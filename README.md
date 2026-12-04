# password-manager

自分用のパスワードマネージャー。Mac アプリと、`.env` のトークンを差し込む CLI `pm` からなる。保管庫は Mac の中の1つのファイルで、クラウドには送らない。

- マスターパスワードと Secret Key の2つから鍵を作る（1Password と同じ考え方）
- 保管庫のファイルは、項目の名前も含めて全体を暗号化する
- `.env` に平文のトークンを置かず、`pm://項目/フィールド` の参照にして `pm run` で差し込む

設計は [docs/design.md](docs/design.md)、調べたことは [docs/research.md](docs/research.md) にある。

## 必要なもの

- macOS 14 以降
- Xcode か Command Line Tools（Swift 5.10 以降）

## Mac アプリを作る

```bash
scripts/build-app.sh
cp -R "dist/Password Manager.app" /Applications/
cp dist/pm /usr/local/bin/pm
```

`dist/` に `Password Manager.app` と `pm` ができる。どちらも自分の Mac 用に ad-hoc 署名する。初めて開くときに「開発元を確認できない」と出たら、Finder でアプリを右クリックして「開く」を選ぶ。

### アプリの使い方

- 初回は保管庫を作る。表示される緊急キットを印刷するか PDF で保存して、Secret Key を控える
- 2回目からはマスターパスワードで開く。アプリを終了するまでは Touch ID でも開ける。設定で「Apple Watch でも開く」を入れると、Apple Watch のサイドボタンでも開ける
- どのアプリにいても `⌥⌘\` でクイックアクセスを開き、探して `↩` でパスワード、`⇧↩` でユーザー名、`⌥↩` でワンタイムパスワードをコピーする。`⌘↩` なら、開く前に使っていたアプリにユーザー名・Tab・パスワードを打ち込む（初回はシステム設定の「アクセシビリティ」で許可する）。一度 `⌘↩` で入れた項目は、次にそのアプリの上で開くと先頭に出る（覚えるのは項目の id とアプリのバンドル ID だけ。行の右クリックで外す）。`⌃↩` はログインの URL を既定のブラウザで開くので、Chrome なら続けて `⇧⌘L` で入れられる
- コピーした値は90秒後にクリップボードから消える。クリップボード履歴アプリには残さない印を付ける
- 操作がないまま10分たつか、スリープや画面ロックで、保管庫をロックする
- 「設定 > セキュリティ > pm コマンドと Chrome 拡張からこのアプリの保管庫を使う」を入れると、アプリが開いている間は `pm ls`・`pm get`・`pm read`・`pm run` がマスターパスワードを聞かない。ターミナルごとに最初の1回だけ Touch ID かログインパスワードで許可する

Watchtower、取り込みと書き出し、バックアップ、SSH エージェント、カードや Wi-Fi の項目、Google などでサインインするサービスの管理は [docs/app.md](docs/app.md) にまとめた。

### Chrome 拡張

Chrome のログイン画面に、アプリの保管庫からユーザー名とパスワードを入力する。新しいログインの保存と、登録画面でのパスワード作成、購入画面へのカードと住所の入力もできる。パスキーも保管庫に作ってサインインに使える。仕組みは [docs/browser.md](docs/browser.md) と [docs/passkeys.md](docs/passkeys.md)。

1. `scripts/build-app.sh` でアプリと `pm` を作る
2. `scripts/install-chrome-host.sh` を実行し、`pm` を Chrome から呼べるようにする（`pm` が別の場所なら、パスを引数で渡す）
3. Chrome で `chrome://extensions` を開き、デベロッパーモードを入れ、「パッケージ化されていない拡張機能を読み込む」で `extensions/chrome` を選ぶ
4. アプリの「設定 > セキュリティ > pm コマンドと Chrome 拡張からこのアプリの保管庫を使う」を入れる
5. ログイン画面で `⌘⇧X`（または拡張のアイコン）を押し、項目を選ぶ。初回は Touch ID かログインパスワードで Chrome を許可する
6. 新しいサイトでは、送信する前にポップアップの「このページのログインを保存」を押す。登録画面では「パスワードを作って入れる」で、強いパスワードを保存してから入れる

ページの URL と項目に保存した URL が合うときだけ、一覧に出て入力される。

アプリと `pm` は同じ保管庫とキーチェーンの Secret Key を使う。アプリを作り直すと、キーチェーンの読み出しを許すかをもう一度聞かれる。

## CLI だけを入れる

```bash
swift build -c release
cp .build/release/pm /usr/local/bin/pm
```

## 使い方

### 保管庫を作る

```bash
pm init
```

マスターパスワードを2回入れると、Secret Key（`P1-` で始まる）が表示される。紙に書いて Mac と別の場所に保管する。Mac ではキーチェーンにも保存され、ふだんはマスターパスワードだけで開ける。

### 項目を足す・出す

```bash
pm add GitHub --username knk1313 --url https://github.com   # パスワードを2回入力する
pm add "Wi-Fi" --category password --generate                  # パスワードを作って保存する
pm ls                                                          # 一覧（値は出さない）。'tag:work -type:api' のように絞れる
pm get GitHub                                                  # パスワードを出す
pm get GitHub --copy                                           # クリップボードに写し、90秒後に消す
pm get GitHub --field otp                                      # ワンタイムパスワード
pm add "GitHub SSH" --category ssh --generate                   # Ed25519 の鍵を作り、公開鍵を出す
pm expire "GitHub token" 2027-03-01                            # 期限を付ける（none で外す）
pm gen --length 32                                             # 保存せずに作るだけ
```

### トークンを .env から移す

`pm scan ~/code` で、平文のトークンが残った `.env` と `.npmrc` を探す（値は先頭の数文字だけ出す。`--vault` で保管庫と同じ値かも調べる）。見つけたものを移す。

```bash
pm import-env .env --item myapp --write
pm run --env-file .env -- npm run dev
```

`import-env` は、`.env` の値を `myapp` という API クレデンシャルの項目に移し、`.env` の値をその場で `pm://myapp/GITHUB_TOKEN` のような参照に書き換える（コメントは残す。`--write` がなければ書き換えた内容を出すだけ）。参照だけなら、漏れても秘密は出ない。

別のプロジェクトで同じトークンを使うときは、アプリの項目の「参照をコピー」か `pm ref 項目` で参照を出して `.env` に貼る。

`.env` を直接読むツール（Next.js や docker compose）には `pm env mount .env --item myapp`。`.env` を名前付きパイプにし、読まれるたびにアプリが値を渡す（[docs/env.md](docs/env.md)）。

1つのトークンを足すときは、標準入力から渡す。

```bash
pbpaste | pm set myapp GITHUB_TOKEN --create
```

### gh や aws にトークンを渡す

```bash
pm plugin init gh --item GitHub
echo 'eval "$(pm plugin aliases)"' >> ~/.zshrc
```

`gh` を打つと、保管庫のトークンを `GH_TOKEN` で渡して動かす。対応する CLI と仕組みは [docs/plugins.md](docs/plugins.md)。

### 設定ファイルに埋め込む

`.env` 以外の設定ファイルは、`{{ pm://項目/フィールド }}` を書いたひな形を作り、`pm inject` で値を入れる。ひな形は Git に入れてよい。書き出したファイルは本人だけが読める（0600）。`{{ }}` の中が `pm://` でなければそのまま残す。

```bash
pm inject --in config.yml.tpl --out config.yml
```

### AI エージェントに使わせる

Claude Code や Codex の中で `pm` を動かすと、値を出すコマンドを断り、`pm run` の出力の秘密を伏せる。エージェントには参照と `pm run` だけを使わせる（[docs/agents.md](docs/agents.md)）。新しいトークンは `pm ask` で本人にアプリで入れてもらい、エージェントには参照だけを返す。`pm mcp` で MCP サーバーとしても使える。`pm agent-rules --write` でプロジェクトの AGENTS.md にルールを書け、`pm doctor` で準備ができているかを確かめられる。許可は項目ごとで、別の項目の値を使うときはもう一度許可を求める。触らせたくない項目はフォルダごとエージェントから外せ、何を使ったかは `pm activity` で見られる。

### そのほか

2台の Mac で同じ保管庫を使うときは、保管庫を iCloud Drive に移す（[docs/sync.md](docs/sync.md)）。

ほかのコマンドは [docs/cli.md](docs/cli.md) にまとめた。`pm help` でも出る。

保管庫の場所は `~/Library/Application Support/PasswordManager/vault.pmvault`。`PM_VAULT` で変えられる。アプリに頼まずに毎回マスターパスワードで開くときは `PM_NO_AGENT=1` を付ける。
