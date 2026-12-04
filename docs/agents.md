# AI エージェントから使う

Claude Code や Codex などの AI エージェントに、トークンの値を見せずにトークンを使わせる。エージェントが扱うのは `pm://項目/フィールド` の参照だけにし、値は `pm` がコマンドに直接渡す。

## エージェントの中では値を出さない

`pm` は、AI エージェントの中で動いていると分かったら「エージェントモード」になる。エージェントモードでは、値を標準出力・ファイル・クリップボードに出すコマンドを断り、終了コード 3 で終わる。

| 断るもの | 代わりに使うもの |
|---|---|
| `pm get`、`pm read`、`pm get --json --reveal` | `pm run --env-file .env -- コマンド` |
| `pm inject` | `pm run` で環境変数として渡す |
| `pm file`、`pm share`、`pm export` | 本人がふつうのターミナルで行う |
| `pm history --reveal`、`pm gen history --reveal` | 本人がふつうのターミナルで行う |
| `pm secret-key`、`pm emergency-kit` | 本人がふつうのターミナルで行う |
| `pm env mount` | `pm run --env-file .env -- コマンド` |

使えるもの：

- 値を出さないコマンド：`pm ls`、`pm get --json`（`--reveal` なし）、`pm ref`、`pm scan`、`pm watchtower`、`pm expiring` など
- 項目を足す・変える：`pm add`、`pm set`（値は標準入力から）、`pm edit`、`pm tag`
- `pm run` と `pm plugin run`：出力の中の秘密の値を必ず `<concealed by pm>` に置き換える（`--mask` を付けたのと同じ）

アプリの保管庫を使うときは、許可を求める画面に「Claude Code から pm run node」のように、どのエージェントからの求めかを出す。

## エージェントの見分け方

次の環境変数のどれかがあれば、エージェントモードにする。エージェントが自分で付ける変数で、各エージェントの公式な仕様ではないため、版によっては付かないことがある。

| エージェント | 環境変数 |
|---|---|
| Claude Code | `CLAUDECODE`、`CLAUDE_CODE_ENTRYPOINT` |
| OpenCode | `OPENCODE` |
| Codex | `CODEX_THREAD_ID` |
| Gemini CLI | `GEMINI_CLI=1` |
| Qwen Code | `QWEN_CODE=1` |
| Amp | `AMP_CURRENT_THREAD_ID` |
| Auggie | `AUGMENT_AGENT=1` |
| Crush | `CRUSH=1` |

上にないエージェントや自作のエージェントでは、`PM_AGENT` を付ける。`PM_AGENT=1` で「AI エージェント」、`PM_AGENT=名前` でその名前を許可の画面に出す。`PM_AGENT=0` は付けていないのと同じで、上の変数があればエージェントモードのままにする。

自分で `pm get` を使いたいときは、エージェントの外のふつうのターミナルで打つ。エージェントが開いたシェルの中で打ったコマンドは、本人が打ってもエージェントの中として扱う。

## エージェントへの指示の例

プロジェクトの `AGENTS.md` や `CLAUDE.md` に、次のように書いておく。

```markdown
- 秘密の値を .env やコードに書かない。.env には pm://項目/フィールド の参照だけを書く
- 秘密が要るコマンドは `pm run --env-file .env -- コマンド` で動かす
- 参照は `pm ls` と `pm ref 項目` で調べる。値は出さない
- 新しいトークンは `pm set 項目 フィールド --create` に標準入力で渡して保存し、参照を .env に書く
```

## 守れないこと

エージェントモードは、エージェントがうっかり値を出力し、会話の記録やモデルの提供元に送ってしまうのを防ぐためのもの。悪意のあるエージェントは止められない。

- エージェントは環境変数を消して `pm` を動かせる。そのときはふつうの `pm` と同じに動く
- `pm run` の子プロセスは値を受け取る。`pm run -- sh -c 'echo $TOKEN | base64'` のように形を変えた値は伏せられない
- 本人がマウントした `.env` は、エージェントも読める

値を渡すかを最後に決めるのは、アプリの許可（ターミナルごとの Touch ID）である。エージェントを動かすターミナルを許可するときは、そのターミナルの中のエージェントにも値が渡ることを踏まえる。
