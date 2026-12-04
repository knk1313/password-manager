# 2台の Mac で使う

1Password のようなサーバーは持たず、保管庫のファイルを iCloud Drive などの同期フォルダに置いて、2台の Mac で同じ保管庫を開く。

## 移し方

1台目の Mac で次のどちらかをする。

- アプリの「設定 > 一般 > 保管庫の場所」で「移す…」を押し、iCloud Drive の中のフォルダ（たとえば `iCloud Drive/PasswordManager`）を選ぶ
- ターミナルで `pm vault move ~/Library/Mobile\ Documents/com~apple~CloudDocs/PasswordManager`

保管庫、`.bak`、バックアップを新しいフォルダに写し、開けることを確かめてから元の場所のものを消す。移した先に別の保管庫があれば移さない。

2台目の Mac では、同期が終わってから次のどちらかをする。

- アプリの最初の画面かロック画面で「別の Mac の保管庫を開く…」を押し、同期された `vault.pmvault` を選ぶ
- ターミナルで `pm vault use ~/Library/Mobile\ Documents/com~apple~CloudDocs/PasswordManager/vault.pmvault`

開くときは1台目の Secret Key が要る。緊急キットか、1台目で `pm secret-key` を見て入れる。2台目では次からキーチェーンに覚える。2台目の Mac にすでに別の保管庫があった場合は消さずに残す。

`pm vault` で、いま使っている保管庫の場所を出せる。

## 同期フォルダに置かないもの

次のものは Mac ごとの場所（`~/Library/Application Support/PasswordManager`）に残す。

- 保管庫の場所を書いた `location`
- SSH エージェントと CLI 連携のソケット
- `.env` の名前付きパイプの一覧、シェルプラグインの設定、2fa.directory の一覧

ソケットの場所は変わらないので、`SSH_AUTH_SOCK` などを設定し直さなくてよい。

## 同時に変えたとき

2台で同じ時間に保存すると、同期フォルダが「vault 2.pmvault」のような競合した版を作ることがある。ロックを解いたとき、アプリに戻ったとき、`pm sync` を打ったときに、項目ごとにまとめる。

- 同じ項目を両方で変えたときは、あとで変えたほうを残す。もう一方のパスワードやトークンは「以前の値」に、タイトルなどは「以前の内容」に入れるので戻せる
- 片方で完全に削除した項目は消したままにする。削除のあとでもう一方が変えていれば残す
- まとめた版は `backups/merged` に移す

## 気をつけること

- 保管庫は Mac の外では暗号化したまま。開くにはマスターパスワードと Secret Key の両方が要る
- 古い版に戻されたことの検出は Mac ごとに数える。同期が遅れて古い版が届いたときも、開く前に知らせる
- `PM_VAULT` を設定していると、その場所を使い、ここで書いた方法では移せない
