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

- 初回は保管庫を作る。表示される緊急キットの Secret Key を控える
- 2回目からはマスターパスワードで開く。アプリを終了するまでは Touch ID でも開ける（設定で変えられる）
- どのアプリにいても `⌥⌘\` でクイックアクセスを開き、探して `↩` でパスワード、`⇧↩` でユーザー名、`⌥↩` でワンタイムパスワードをコピーする。`⌘↩` なら、開く前に使っていたアプリにユーザー名・Tab・パスワードを打ち込む（初回はシステム設定の「アクセシビリティ」で許可する）
- コピーした値は90秒後にクリップボードから消える。クリップボード履歴アプリには残さない印を付ける
- 操作がないまま10分たつか、スリープや画面ロックで、保管庫をロックする
- Watchtower で、弱い・使い回し・`http://` のパスワードを見つける。「漏えいを確認」を押すと、パスワードのハッシュの先頭5文字だけを Have I Been Pwned に送って照合する。「2段階認証を確認」を押すと、ワンタイムパスワードを使えるサイトの一覧を [2fa.directory](https://2fa.directory/) から丸ごと取り、まだワンタイムパスワードを入れていないログインを知らせる（保管庫の中身は送らない。一覧は7日間使い回す）
- 「ファイル > 保管庫を書き出す」で、CSV（ほかのパスワードマネージャー向け）か JSON（添付も含めてすべて）に書き出す。ロックを解いていても、マスターパスワードをもう一度聞く
- 「ファイル > パスワードを CSV から読み込む」で、1Password・Apple パスワード・Chrome・Bitwarden・Firefox から書き出した CSV を取り込む。取り込んだあとは CSV を消す
- 保存のたびに、1日1回まで暗号化したままのバックアップを残す（新しい30個）。「設定 > バックアップ」から戻せる
- 保管庫のファイルが前に開いたものより古くなっていたら（同期やバックアップで戻ったとき）、開く前に知らせる
- メニューバーの鍵アイコンから、クイックアクセスとパスワードの生成を使える
- 「SSH キー」の項目の鍵を、SSH エージェントとして `ssh` と `git` に使わせる（設定で入れたときだけ）。秘密鍵は保管庫から出ない。設定は [docs/ssh.md](docs/ssh.md)
- トークンや証明書に期限を付けると、切れる14日前から Watchtower が知らせる。`pm expiring` でも一覧できる
- 証明書や `.env` などのファイルを、どの項目にも添付できる（「書類」の項目も作れる）。説明は [docs/documents.md](docs/documents.md)
- 「設定 > セキュリティ > pm コマンドと Chrome 拡張からこのアプリの保管庫を使う」を入れると、アプリが開いている間は `pm get`・`pm read`・`pm run` がマスターパスワードを聞かない。ターミナルごとに最初の1回だけ Touch ID かログインパスワードで許可する

### Chrome 拡張

Chrome のログイン画面に、アプリの保管庫からユーザー名とパスワードを入力する。新しいログインの保存と、登録画面でのパスワード作成もできる。仕組みは [docs/browser.md](docs/browser.md)。

1. `scripts/build-app.sh` でアプリと `pm` を作る
2. `scripts/install-chrome-host.sh` を実行する。`pm` を Chrome から呼べるようにする設定ファイルを書く（`pm` を別の場所に置いたなら、そのパスを引数で渡す）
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
pm ls                                                          # 一覧（値は出さない）
pm get GitHub                                                  # パスワードを出す
pm get GitHub --copy                                           # クリップボードに写し、90秒後に消す
pm get GitHub --field otp                                      # ワンタイムパスワード
pm add "GitHub SSH" --category ssh --generate                   # Ed25519 の鍵を作り、公開鍵を出す
pm add "myapp 証明書" --category document --file server.pem     # ファイルごと保管する
pm file "myapp 証明書" --out server.pem                          # ファイルを書き出す（0600）
pm expire "GitHub token" 2027-03-01                            # 期限を付ける（none で外す）
pm gen --length 32                                             # 保存せずに作るだけ
```

### トークンを .env から移す

```bash
pm import-env .env --item myapp > .env.pm
mv .env.pm .env
pm run --env-file .env -- npm run dev
```

`import-env` は、`.env` の値を `myapp` という API クレデンシャルの項目に移し、値を `pm://myapp/GITHUB_TOKEN` のような参照に置き換えた内容を出す。参照だけの `.env` は、Git に入れても秘密は漏れない（それでも入れないほうがよい）。

1つのトークンを足すときは、標準入力から渡す。

```bash
pbpaste | pm set myapp GITHUB_TOKEN --create
```

### 設定ファイルに埋め込む

`.env` 以外の設定ファイルは、`{{ pm://項目/フィールド }}` を書いたひな形を作り、`pm inject` で値を入れる。ひな形は Git に入れてよい。書き出したファイルは本人だけが読める（0600）。`{{ }}` の中が `pm://` でなければそのまま残す。

```bash
pm inject --in config.yml.tpl --out config.yml
```

### そのほか

| コマンド | すること |
|---|---|
| `pm read pm://項目/フィールド` | 参照の値を出す |
| `pm set 項目 フィールド` | フィールドの値を変える（標準入力か端末から） |
| `pm rm 項目` | アーカイブに移す（`--permanent` で完全に消す） |
| `pm import-csv FILE` | ほかのパスワードマネージャーの CSV を取り込む（`--dry-run` で確かめるだけ） |
| `pm export --format csv --out F` | 保管庫を平文で書き出す。毎回マスターパスワードを聞く。CSV はほかのパスワードマネージャー向けで、添付は入らない。`--format json` は添付も含めてすべて |
| `pm import-json FILE` | `pm export --format json` で書いたファイルを取り込む。同じ項目はもうあれば飛ばす |
| `pm passwd` | マスターパスワードを変える |
| `pm secret-key` | Secret Key を表示する |
| `pm backups` / `pm backup` | バックアップの一覧を出す / いま作る（保存のたびに1日1回は自動で作る） |
| `pm restore 名前` | バックアップの中身に戻す（戻す前の状態も残す） |
| `pm accept-older` | 前に開いたものより古い保管庫を、自分で戻したものとして使う |
| `pm run --mask -- コマンド` | 子プロセスの出力の中の秘密を伏せる |

保管庫の場所は `~/Library/Application Support/PasswordManager/vault.pmvault`。`PM_VAULT` で変えられる。アプリに頼まずに毎回マスターパスワードで開くときは `PM_NO_AGENT=1` を付ける。
