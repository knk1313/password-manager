# シェルプラグイン

`gh` や `aws` などの CLI を打つと、保管庫のトークンを環境変数で渡してから動かす。1Password のシェルプラグインにならった。トークンを `~/.config` やシェルの設定に平文で置かなくてよい。

## 使い始める

```bash
pm set GitHub password --create          # トークンを保管庫に入れる（標準入力か端末から）
pm plugin init gh --item GitHub          # gh に GH_TOKEN として渡す
echo 'eval "$(pm plugin aliases)"' >> ~/.zshrc
```

新しいシェルで `gh pr list` を打つと、`pm plugin run -- gh pr list` が動く。アプリの連携を入れていれば、ターミナルごとに最初の1回だけ Touch ID で許可する。入れていなければ毎回マスターパスワードを聞く。

`pm plugin init` は、参照が保管庫で見つかるかを確かめてから設定を書く。項目のフィールドの名前が違うときは `--field` で選ぶ。

```bash
pm plugin init gh --item myapp --field GH_TOKEN=GITHUB_TOKEN
```

## 対応している CLI

| 名前 | コマンド | 渡す環境変数（既定のフィールド） |
|---|---|---|
| gh | `gh` | `GH_TOKEN`（password） |
| glab | `glab` | `GITLAB_TOKEN`（password） |
| aws | `aws` | `AWS_ACCESS_KEY_ID`（username）、`AWS_SECRET_ACCESS_KEY`（password） |
| doctl | `doctl` | `DIGITALOCEAN_ACCESS_TOKEN`（password） |
| flyctl | `flyctl`、`fly` | `FLY_API_TOKEN`（password） |
| hcloud | `hcloud` | `HCLOUD_TOKEN`（password） |
| wrangler | `wrangler` | `CLOUDFLARE_API_TOKEN`（password） |
| heroku | `heroku` | `HEROKU_API_KEY`（password） |
| stripe | `stripe` | `STRIPE_API_KEY`（password） |
| huggingface-cli | `huggingface-cli`、`hf` | `HF_TOKEN`（password） |
| openai | `openai` | `OPENAI_API_KEY`（password） |

`pm plugin list` で、どれを設定したかを出す。外すときは `pm plugin clear gh`。

## 仕組み

- 設定は Mac ごとの置き場所の `plugins.json`（0600）。中身は `pm://` の参照だけで、値は入らない
- 知らないプラグイン、プラグインが使わない環境変数、参照でない値があれば、設定ファイルを使わずに止まる。名前と環境変数の組み合わせはコードに固定してあり、設定ファイルからは足せない
- `pm plugin run` は、コマンドのファイル名（パスの最後）でプラグインを選ぶ。設定がなければ何も解決せずにそのまま実行する
- 渡すのはプラグインの環境変数だけ。シェルのほかの環境変数に `pm://` があっても解決せず、外してから実行する
- 実行は `execve` で置き換えるので、子プロセスの出力はそのまま出る。AI エージェントの中では子プロセスとして動かし、出力の中の秘密を伏せる
- エイリアスは対話シェルでしか効かない。スクリプトや `make` から使うときは `pm plugin run -- gh …` と書く
