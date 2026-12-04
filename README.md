# password-manager

自分用のパスワードマネージャー。パスワード・トークン・パスキー・SSH キーなどを、Mac の中の1つの暗号化ファイル（保管庫）にまとめる。クラウドのサーバーは使わない。

- マスターパスワードと Secret Key の2つから鍵を作る（1Password と同じ考え方）。保管庫のファイルだけが漏れても、まず開けない
- 保管庫は、項目の名前も含めて全体を暗号化する
- `.env` に平文のトークンを置かず、`pm://項目/フィールド` という参照にして、実行するときだけ値を差し込む

## 何が入っているか

| 部品 | すること |
|---|---|
| Mac アプリ「Password Manager」 | 保管庫を作る・開く・編集する。どのアプリからでも呼べるクイックアクセス、弱いパスワードや漏えいを知らせる Watchtower、バックアップ |
| CLI `pm` | ターミナルから項目を出し入れし、`.env` や設定ファイルにトークンを差し込む |
| Chrome 拡張 | ログイン画面にユーザー名とパスワードを入れる。ログインの保存、カードと住所の入力、パスキーもできる |
| AI エージェント向けの仕組み | Claude Code や Codex に、値を見せずにトークンを使わせる。MCP サーバー（`pm mcp`）もある |

ふだんはアプリを開いておき、`pm` と Chrome 拡張はアプリの保管庫を借りて動く。

## 必要なもの

- macOS 14 以降
- Xcode か Command Line Tools（Swift 5.10 以降）

## 入れる

```bash
scripts/build-app.sh
cp -R "dist/Password Manager.app" /Applications/
cp dist/pm /usr/local/bin/pm
```

`dist/` に `Password Manager.app` と `pm` ができる。どちらも自分の Mac 用に ad-hoc 署名する。初めて開くときに「開発元を確認できない」と出たら、Finder でアプリを右クリックして「開く」を選ぶ。

CLI だけを使うなら、次でよい。

```bash
swift build -c release
cp .build/release/pm /usr/local/bin/pm
```

## 使い始める

入れたら、[使い方ガイド](docs/getting-started.md)の順に進める。保管庫を作るところから、ほかのパスワードマネージャーからの移行、ふだんの使い方、Chrome とターミナルにつなぐところまでを説明している。

## ドキュメント

| 知りたいこと | 文書 |
|---|---|
| 初めて使う・ふだんの使い方 | [使い方ガイド](docs/getting-started.md) |
| ターミナルでトークンを扱う（`.env`、`gh`・`aws`、設定ファイル） | [ターミナルで使う](docs/terminal.md) |
| うまく動かないとき | [困ったとき](docs/troubleshooting.md) |
| アプリの機能の一覧 | [アプリでできること](docs/app.md) |
| `pm` のコマンドの一覧 | [pm のコマンド](docs/cli.md) |
| Chrome 拡張の仕組み | [Chrome 拡張](docs/browser.md)、[パスキー](docs/passkeys.md) |
| AI エージェントに使わせる | [AI エージェントから使う](docs/agents.md) |
| `.env` を名前付きパイプにする | [.env のマウント](docs/env.md) |
| `gh`・`aws` などにトークンを渡す | [シェルプラグイン](docs/plugins.md) |
| SSH エージェントと git の署名 | [SSH エージェント](docs/ssh.md) |
| 項目にファイルを添付する | [書類とファイル](docs/documents.md) |
| 2台の Mac で使う | [2台の Mac で使う](docs/sync.md) |
| バックアップから戻す | [バックアップと巻き戻しの検出](docs/backups.md) |
| 暗号・保管庫の形式・守るもの | [設計](docs/design.md) |
| 作る前に調べたこと | [調査](docs/research.md) |

## 開発

Swift Package Manager のパッケージ。ビルドとテストのコマンド、変更するときの決まりは [AGENTS.md](AGENTS.md)、レビューで見ることは [REVIEW.md](REVIEW.md) にある。

| 場所 | 中身 |
|---|---|
| `Sources/PasswordManagerCore/` | 暗号、保管庫、項目、`.env`・SSH・パスキーなど。アプリと `pm` の両方が使う |
| `Sources/PMCLI/`、`Sources/pm/` | CLI `pm`。MCP サーバーと、Chrome 拡張のネイティブメッセージングの相手も含む |
| `Sources/PasswordManagerUI/`、`Sources/PasswordManager/` | Mac アプリ（SwiftUI） |
| `extensions/chrome/` | Chrome 拡張 |
| `scripts/` | アプリを作るスクリプトと、Chrome から `pm` を呼べるようにするスクリプト |
| `Tests/` | Core・CLI・アプリのテスト |
