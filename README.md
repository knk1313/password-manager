# password-manager

自分用のパスワードマネージャー。Mac アプリと、`.env` のトークンを差し込む CLI `pm` からなる。保管庫は Mac の中の1つのファイルで、クラウドには送らない。

- マスターパスワードと Secret Key の2つから鍵を作る（1Password と同じ考え方）
- 保管庫のファイルは、項目の名前も含めて全体を暗号化する
- `.env` に平文のトークンを置かず、`pm://項目/フィールド` の参照にして `pm run` で差し込む

設計は [docs/design.md](docs/design.md)、調べたことは [docs/research.md](docs/research.md) にある。

## 必要なもの

- macOS 14 以降
- Xcode か Command Line Tools（Swift 5.10 以降）

## CLI を入れる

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

### そのほか

| コマンド | すること |
|---|---|
| `pm read pm://項目/フィールド` | 参照の値を出す |
| `pm set 項目 フィールド` | フィールドの値を変える（標準入力か端末から） |
| `pm rm 項目` | アーカイブに移す（`--permanent` で完全に消す） |
| `pm passwd` | マスターパスワードを変える |
| `pm secret-key` | Secret Key を表示する |
| `pm run --mask -- コマンド` | 子プロセスの出力の中の秘密を伏せる |

保管庫の場所は `~/Library/Application Support/PasswordManager/vault.pmvault`。`PM_VAULT` で変えられる。
