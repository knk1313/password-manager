# pm のコマンド

README で触れていないものも含めたコマンドの一覧。オプションまで含めた全体は `pm help` で出る。

| コマンド | すること |
|---|---|
| `pm ls --category C --tag T --favorite` | 種類・タグ・お気に入りで絞る。`--category` と `--tag` は重ねて書ける。`--json` で JSON で出す（値は出さない） |
| `pm tag 項目 [--add T] [--remove T]` | タグを付ける・外す。何も付けなければいまのタグを出す |
| `pm read pm://項目/フィールド` | 参照の値を出す |
| `pm ref 項目 [フィールド]` | その項目の参照を `ラベル\t参照` で出す（値は出さない）。空白などは `%20` にする |
| `pm agent-rules [--write [ファイル]]` | AI エージェント向けのルールを出す。`--write` で AGENTS.md か CLAUDE.md（なければ AGENTS.md）に書く |
| `pm doctor` | エージェントに使わせる準備（アプリ・ルール・フック・.env）を確かめる |
| `pm get 項目 --json [--reveal]` | 項目を `pm ls --json` と同じ形に、フィールドごとのラベル・参照を足した JSON で出す。値は `--reveal` のときだけ入れる |
| `pm add 名前 --category card\|identity` | クレジットカードか個人情報の項目を、空の欄つきで作る。値は `pm set` で入れる |
| `pm add 名前 --category db\|server\|wifi` | データベース・サーバー・Wi-Fi の項目を作る。パスワードを聞き、ホストなどの欄は `pm set` で入れる |
| `pm add 名前 --category bank\|license\|membership\|id` | 銀行口座・ソフトウェアライセンス・会員証・身分証の項目を作る。欄は `pm set` で入れる（身分証の `有効期限` は YYYY-MM-DD） |
| `pm read pm://DB/connection-url` | データベースの項目から `postgres://ユーザー:パスワード@ホスト:ポート/名前` の形の接続URLを作って出す。`DATABASE_URL` にそのまま使える |
| `pm set 項目 フィールド` | フィールドの値を変える（標準入力か端末から）。`--section S` でセクションに。`--generate` でランダムな値（既定32文字）を作り、値は出さず参照を出す |
| `pm rm 項目` | 最近削除した項目に移す（30日で消える。`--archive` でアーカイブに、`--permanent` で完全に消す） |
| `pm folder` | フォルダの一覧を出す。`create 名前 [--no-autofill]`・`rename 名前 新しい名前`・`autofill 名前 on\|off`・`agents 名前 on\|off`・`rm 名前` で作る・変える・消す |
| `pm mv 項目 フォルダ` | 項目を別のフォルダに移す。`pm add --folder F` で最初から入れ、`pm ls --folder F` で絞る |
| `pm read pm://フォルダ/項目/フィールド` | フォルダ名を前に付けて項目を指す。同じ名前の項目が別のフォルダにあるときに使う |
| `pm trash` | 最近削除した項目と、消えるまでの日数を出す（`restore 項目` で戻す、`empty` で全部消す） |
| `pm history 項目` | 上書きしたトークンやパスワードの前の値を番号付きで出す（値は `--reveal` のときだけ。`--field F` で絞る。`restore 項目 番号` で戻す） |
| `pm edit 項目 --title T --username U --url U` | タイトル・ユーザー名・URL を変える。`--add-url` `--remove-url` で1つずつ足す・外す |
| `pm versions 項目` | タイトル・URL・メモなどの以前の内容を出す。`restore 項目 番号` で戻す |
| `pm duplicate 項目` | 項目を同じフォルダに複製する（`--title T` でタイトルを決める。パスキーと履歴は写さない） |
| `pm link 項目 [つなぐ項目]` | 2つの項目を両方向につなぐ。1つだけ渡すとつながっている項目を `タイトル\t種類\tid` で出す |
| `pm unlink 項目 つないだ項目` | つながりを外す |
| `pm otp import` | 標準入力の `otpauth://` と、Google 認証システムの書き出し（`otpauth-migration://`）を取り込む。名前が合うログインに入れ、なければ作る（`--dry-run` で確かめるだけ） |
| `pm import-csv FILE` | ほかのパスワードマネージャーの CSV を取り込む（`--dry-run` で確かめるだけ） |
| `pm import-1pux FILE` | 1Password の 1PUX を取り込む。個人以外の保管庫は同名のフォルダに入れ、ワンタイムパスワード・履歴・セクション・2 MB までの書類も写す（`--dry-run` で確かめるだけ） |
| `pm export --format csv\|json --out F` | 平文で書き出す（毎回マスターパスワードを聞く。添付は JSON だけ） |
| `pm import-json FILE` | JSON で書き出したものを取り込む（同じ項目は飛ばす） |
| `pm passwd` | マスターパスワードを変える |
| `pm secret-key` | Secret Key を表示する |
| `pm emergency-kit` | 緊急キットを出す。`--out kit.pdf` なら印刷用の PDF（Mac だけ）、ほかの拡張子なら文字で書く。印刷したらファイルは消す |
| `pm backups` / `pm backup` | バックアップの一覧を出す / いま作る |
| `pm restore 名前` | バックアップの中身に戻す（戻す前の状態も残す） |
| `pm vault` | 保管庫の場所を出す。`pm vault move フォルダ` で iCloud Drive などに移し、別の Mac では `pm vault use ファイル` で指す。[sync.md](sync.md) |
| `pm watchtower [--score]` | 弱い・使い回し・http・期限・2段階認証・漏えいしたサイトの問題を `タイトル\t問題\tid` で出す。`--score` は 1000点満点で `点\t評価\t件数` を出す |
| `pm watchtower ignore 項目 問題...` | その項目のその警告を出さない。問題は `weak`・`reused`・`http`・`compromised`・`breached-site`・`2fa`・`expired`・`expiring`。`unignore 項目 [問題...]` で戻し、`--ignored` で一覧を出す |
| `pm autofill 項目 [anywhere\|host\|never]` | Chrome で入力する範囲を出す・変える。`host` はそのホストだけ（サブドメインに出さない）、`never` は一覧にも出さない |
| `pm gen --rules "決まり" [--length N]` | サイトの決まり（Apple の `passwordrules` の書き方）に合うパスワードを作る。`required`・`allowed`・`minlength`・`maxlength`・`max-consecutive` を読む |
| `pm gen ... --remember [--site URL]` | 作ったパスワードを出し、保管庫の履歴にも残す（30日・50件まで） |
| `pm gen history [--reveal]` | 作ったパスワードの履歴を `番号\t日時\t保存済みか\tサイト\t値` で出す。値は `--reveal` のときだけ。`番号`・`rm 番号`・`clear` も使える |
| `pm share 項目 --out FILE [--days N] [--no-files]` | 項目を合言葉で暗号化した共有ファイルにし、合言葉を標準出力に出す。N 日（既定7、1〜30）を過ぎると開けない |
| `pm share open FILE [--folder F]` | 共有ファイルを合言葉で開き、新しい項目として保管庫に入れる |
| `pm sync` | 保管庫のフォルダにある競合した版を項目ごとにまとめ、まとめた版を `backups/merged` に移す。競合した版があると、ほかのコマンドでも知らせる |
| `pm accept-older` | 前に開いたものより古い保管庫を、自分で戻したものとして使う |
| `pm run --mask -- コマンド` | 子プロセスの出力の中の秘密を伏せる |
| `pm sign-ins [アカウント]` | Google や Apple などでサインインするサービスを、アカウントごとに出す（足すときは `pm add 名前 --sign-in-with google:メール`） |
| `pm env mount .env [--item 名前]` / `unmount` / `ls` | `.env` を名前付きパイプにして、アプリが値を渡す。[env.md](env.md) |
| `pm scan [DIR...] [--vault]` | `.env` と `.npmrc` に平文で残ったトークンを探す。値は先頭の数文字だけ出す |
| `pm scan --staged` | git でステージした変更に平文の秘密があれば止める。`--install-hook` で pre-commit に入れる |
| `pm plugin list` / `pm plugin clear 名前` | シェルプラグインの一覧を出す / 外す。[plugins.md](plugins.md) |
| `pm completion zsh\|bash\|fish` | シェルの補完を出す。コマンド・サブコマンド・オプションを補い、項目名は補わない（保管庫を開かない） |

## 検索の書き方

`pm ls` とアプリの検索欄で使える。語は全部に合うものが残る。`"..."` は一続き、`-` は否定。`tag:work`（`work/` の下も含む）、`type:api`（種類名・表示名・`note` などの略）、`site:github.com`、`is:favorite`、`has:otp|file|passkey|url|expiry` が使える。

## シェルの補完

zsh は `~/.zshrc` の `compinit` のあとに `eval "$(pm completion zsh)"`、bash は `~/.bashrc` に `eval "$(pm completion bash)"` を足す。fish は `pm completion fish > ~/.config/fish/completions/pm.fish` で入れる。

## pm scan が見るもの

- ファイル名が `.env`、`.env.*`、`*.env`、`.npmrc` のもの。256 KB を超えるファイルは読まない
- `.git`、`node_modules`、`.build`、`vendor`、`.venv`、`Library` などは中に入らない。シンボリックリンクはたどらない
- GitHub・GitLab・npm・AWS・Slack・Anthropic・OpenAI・Stripe・Google・Hugging Face のトークンの形と、秘密鍵の先頭行
- 名前に `TOKEN`・`SECRET`・`PASSWORD`・`API_KEY` などを含み、8文字以上で、`changeme` や `${…}` のような仮の値でないもの。`.env.example` などのひな形では、名前だけでは知らせない
- `pm://` の参照は平文ではないので知らせない
- `--vault` を付けると、マスターパスワードで開き、同じ値を持つ項目の名前を出す。比べるのは手元のメモリの中だけ
