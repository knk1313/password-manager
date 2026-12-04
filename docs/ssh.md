# SSH エージェント

「SSH キー」の項目の鍵で、`ssh` や `git` が署名できるようにする。秘密鍵は保管庫とアプリのメモリから出ない。

## 使い始める

1. アプリの「設定 > セキュリティ > SSH エージェントを使う」を入れる
2. 「~/.ssh/config に書く行をコピー」を押し、`~/.ssh/config` の先頭に貼る

```text
Host *
  IdentityAgent "~/Library/Application Support/PasswordManager/ssh-agent.sock"
```

`PM_VAULT` で保管庫の場所を変えたときは、ソケットも保管庫の隣になる。設定画面に出るパスを使う。`pm vault move` で iCloud Drive などに移したときは、ソケットの場所は変わらない。

`ssh-add -L` や `git` の署名は `~/.ssh/config` を読まないので、シェルの設定で環境変数も渡す。

```bash
export SSH_AUTH_SOCK="$HOME/Library/Application Support/PasswordManager/ssh-agent.sock"
```

## 鍵を作る・取り込む

- アプリで「SSH キー」の項目を作ると、Ed25519 の鍵を新しく作る。詳細に公開鍵とフィンガープリントが出る。`⇧⌘C` とクイックアクセスの `↩` は公開鍵をコピーする
- `pm add 名前 --category ssh --generate` は鍵を作り、公開鍵を出す
- 手元の鍵は `pm add 名前 --category ssh < ~/.ssh/id_ed25519` で取り込む。取り込んだら元のファイルは消してよい
- パスフレーズ付きの鍵は読めない。写しを作り、`ssh-keygen -p -N "" -f 写し` で外して取り込み、写しは消す
- 公開鍵は `pm get 名前 --field public-key` で出す

対応は Ed25519 だけ。RSA と ECDSA の鍵は取り込めない。

## 許可

- 鍵の一覧（公開鍵とコメント）は許可なしで返す
- 署名は、ターミナルごとに最初の1回だけ Touch ID かログインパスワードで許可する。`pm` の許可とは別に数える
- 許可は10分使わないか12時間たつか、ロックで消える。「設定 > セキュリティ」の「許可を取り消す」でも消せる
- ロック中は鍵を1つも見せない。`ssh` はほかの鍵やパスワードでの認証に進む
- アーカイブした項目と、読めない鍵の項目は出さない

## 鍵が多いとき

サーバーは数回の失敗で接続を切る。鍵が多いときは、ホストごとに使う鍵を決める。公開鍵をファイルに書き、`IdentityFile` で指す。

```text
Host github.com
  IdentityFile ~/.ssh/github.pub
  IdentitiesOnly yes
```

## git の署名

```bash
git config --global gpg.format ssh
git config --global user.signingkey "key::$(pm get 名前 --field public-key)"
git config --global commit.gpgsign true
```

## 仕組み

- アプリが Mac ごとの置き場所（`PM_VAULT` のときは保管庫の隣）に `ssh-agent.sock`（0600）を開く。接続相手の uid が自分と違えば切る
- OpenSSH のエージェントプロトコルのうち、鍵の一覧（11）と署名（13）に答える。鍵の追加・削除・ロックなど、ほかの要求には失敗（5）を返す
- 1つの要求は256 KB まで
- 署名の前に、保管庫のファイルを読み直す。`pm` で足した鍵もすぐに使える
- 秘密鍵は OpenSSH 形式（暗号化なし）で項目のパスワードの欄に入る。保管庫ごと暗号化される
