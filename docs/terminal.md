# ターミナルで使う

`pm` で、ターミナルからパスワードやトークンを出し入れし、プログラムに渡す。考え方は、トークンの値を `.env` や設定ファイルに書かず、`pm://項目/フィールド` という参照だけを書いておき、使うときに `pm` が値を差し込むこと。参照だけなら、ファイルが漏れても秘密は出ない。

コマンドの一覧は [cli.md](cli.md)（`pm help` でも出る）。

## アプリとつなぐ

アプリの「設定 > セキュリティ」で「pm コマンドと Chrome 拡張からこのアプリの保管庫を使う」を入れる。アプリが開いている間は、`pm ls`・`pm get`・`pm read`・`pm run` がマスターパスワードを聞かなくなる。ターミナルのウィンドウやタブごとに最初の1回だけ、Touch ID か Mac のログインパスワードで許可する。許可は、10分使わないか12時間たつか、ロックすると消える。

アプリが閉じている・ロック中のときは、`pm` がマスターパスワードを聞いて自分で開く。アプリに頼まずに毎回マスターパスワードで開くときは、`PM_NO_AGENT=1 pm get GitHub` のように環境変数を付ける。

アプリを使わずに `pm` だけで始めるときは、`pm init` で保管庫を作る。マスターパスワードを2回入れると Secret Key（`P1-` で始まる）が出るので、紙に書いて Mac と別の場所に保管する。Mac ではキーチェーンにも保存され、ふだんはマスターパスワードだけで開ける。

## 項目を足す・出す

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

トークンを項目のフィールドとして足すときは、`pm set 項目 フィールド` に標準入力から渡す。`--create` を付けると、項目がなければ API クレデンシャル（トークン用の種類）の項目として作る。値がシェルの履歴に残らない。

```bash
pbpaste | pm set myapp GITHUB_TOKEN --create
```

## .env のトークンを移す

1. `pm scan ~/code` で、平文のトークンが残った `.env` と `.npmrc` を探す。値は先頭の数文字だけ出す（`--vault` を付けると、保管庫と同じ値かも調べる）
2. 見つけた `.env` を保管庫に移す

   ```bash
   pm import-env .env --item myapp --write
   ```

   `.env` の値を、変数名をフィールド名にして `myapp` という API クレデンシャルの項目に移す。`.env` の値は、その場で `pm://myapp/GITHUB_TOKEN` のような参照に書き換える。コメントは残す。`--write` がなければ、書き換えた内容を出すだけ

3. 参照を値に置き換えてプログラムを動かす

   ```bash
   pm run --env-file .env -- npm run dev
   ```

別のプロジェクトで同じトークンを使うときは、アプリの項目の「参照をコピー」か `pm ref 項目` で参照を出し、その `.env` に貼る。

`pm run` で起動できず、`.env` を直接読むツール（Next.js や docker compose など）には、`pm env mount .env --item myapp` を使う。`.env` を名前付きパイプ（読まれたときに中身を渡す特別なファイル）にし、読まれるたびにアプリが値を渡す（[env.md](env.md)）。

平文の秘密をうっかりコミットしないように、いまいるリポジトリで `pm scan --install-hook` を動かし、git の pre-commit フックに検査を入れる。

## gh などの CLI にトークンを渡す

```bash
pm plugin init gh --item GitHub
echo 'eval "$(pm plugin aliases)"' >> ~/.zshrc
```

新しいターミナルを開くと、`gh` を打ったときに保管庫のトークンを `GH_TOKEN` で渡して動かす。`aws` なども同じように設定する。対応する CLI と仕組みは [plugins.md](plugins.md)。

## 設定ファイルに埋め込む

`.env` 以外の設定ファイルは、`{{ pm://項目/フィールド }}` を書いたひな形を作り、`pm inject` で値を入れる。ひな形は Git に入れてよい。書き出したファイルは本人だけが読める（0600）。`{{ }}` の中が `pm://` でなければそのまま残す。

```bash
pm inject --in config.yml.tpl --out config.yml
```

## AI エージェントに使わせる

Claude Code や Codex の中で `pm` を動かすと、値を出すコマンド（`pm get`・`pm read` など）を断り、`pm run` の出力の中の秘密を伏せる。エージェントには参照と `pm run` だけを使わせる。

- `pm agent-rules --write` で、「値を書かず参照と `pm run` を使う」というルールをプロジェクトの AGENTS.md に書く
- `pm doctor` で、アプリ・ルール・pre-commit フック・`.env` の準備ができているかを確かめる
- 新しいトークンは `pm ask` で本人にアプリで入れてもらい、エージェントには参照だけを返す
- `pm mcp` で、エージェントがツールとして呼べる MCP サーバーとしても使える
- アプリは、エージェントが使う項目ごとに本人の許可を求める。触らせたくない項目は `pm folder agents フォルダ名 off` でフォルダごと外せ、何を使ったかは `pm activity` で見られる

詳しくは [agents.md](agents.md)。

## 保管庫の場所

既定は `~/Library/Application Support/PasswordManager/vault.pmvault`。`pm vault` で、いま使っている場所を出す。`PM_VAULT` を設定すると、その場所を使う。2台の Mac で使うときは [sync.md](sync.md)。
