# 調査

2026年12月3日に、1Password の設計と、ほかのパスワードマネージャー・事故・研究を調べた（検索は約26件）。この設計で採ったものと、採らなかったものをまとめる。

## 1Password

- **Two-Secret Key Derivation**：マスターパスワード（前後の空白を取り NFKD）を PBKDF2-HMAC-SHA256 650,000回で引き延ばし、Secret Key を HKDF したものと XOR して AUK にする。AUK で鍵の束を包み、保管庫の鍵は乱数（[Security Design](https://agilebits.github.io/security-design/deepKeys.html)）→ 採った
- **Secret Key**：128ビット強の乱数を、紛らわしい文字を除いた31種の文字で表す。サーバーが漏れても総当たりできなくする仕組みで、端末が乗っ取られたときは守れない（[apsk](https://agilebits.github.io/security-design/apsk.html)）→ 採った。クラウドに同期しないこのアプリでは、保管庫のファイルがバックアップなどで外に出たときに効く
- **緊急キット**：Secret Key を印刷し、マスターパスワードは手で書く欄にする → 採った（印刷用の PDF も出せる）
- **項目の暗号化**：概要（名前、URL、タグ）も詳細も暗号化する → 採った（全体を1つの暗号文にする）
- **Touch ID（Mac）**：Secure Enclave の鍵で包んだ秘密をディスクに置き、決めた時間が過ぎるか指紋が変わると消す（[サポート](https://support.1password.com/touch-id-apple-watch-security-mac/)）→ 同じことには App ID の署名が要るため、まずはアプリが動いている間だけ使う方式にする
- **自動ロック**：スリープ・画面ロック・無操作の時間でロック（[サポート](https://support.1password.com/unlock-auto-lock/)）→ 採る
- **クリップボード**：90秒で消す（既定でオン）（[サポート](https://support.1password.com/copy-passwords)）→ 採った
- **Quick Access**：⌥⌘\ で開く検索窓から、コピーや自動入力をする（[サポート](https://support.1password.com/quick-access/)）→ 採る（自動入力は除く）
- **Watchtower**：弱い・使い回し・http・期限切れを手元で調べる。漏洩の確認は SHA-1 の先頭5文字だけを Have I Been Pwned に送る（[サポート](https://support.1password.com/watchtower-privacy/)）→ 採った。漏えいがあったサイトは、鍵の要らない一覧（[API](https://haveibeenpwned.com/API/v3)、CC BY 4.0）を丸ごと取って手元で照らす
- **項目の種類**：ログイン、パスワード、セキュアノート、API クレデンシャル、クレジットカード、ID、SSH 鍵など22種。カスタムフィールドとセクション（[サポート](https://support.1password.com/item-categories)）→ まず4種とカスタムフィールド
- **アーカイブと削除**：アーカイブ、最近削除（30日）、完全に削除。項目の履歴（[サポート](https://support.1password.com/archive-delete-items/)）→ アーカイブ、最近削除（30日）を採った。履歴はパスワードに加え、隠すフィールドとワンタイムパスワードの前の値も残し、戻せるようにした
- **CLI の参照**：`op://保管庫/項目/[セクション/]フィールド`、`?attribute=otp`、`op run`・`op inject`（[参照の書き方](https://www.1password.dev/cli/secret-reference-syntax.md)）→ `pm://[フォルダ/]項目/フィールド` と `pm run` にした。保管庫は1つにし、1Password の保管庫にあたるものはフォルダにした
- **SSH エージェント**：秘密鍵を外に出さず、署名のたびにアプリで承認する → 採った

## ほかのツール

- **Bitwarden**：PBKDF2-SHA256（下限600,000回）か Argon2id。ストレッチした鍵で利用者の鍵を包み、項目ごとに鍵を持つ（[KDF](https://bitwarden.com/help/kdf-algorithms/)、[暗号の説明](https://contributing.bitwarden.com/architecture/cryptography/crypto-guide)）
- **KeePassXC（KDBX 4）**：Argon2id を勧める。ヘッダーを HMAC で守り、本体は1 MiBのブロックごとに暗号化してから MAC。保存のたびにソルトを作り直す（[KDBX 4](https://keepass.info/help/kb/kdbx_4.html)）
- **KeePassXC の Touch ID**：乱数の鍵で合成鍵をメモリ上で暗号化し、その乱数の鍵だけを生体認証つきでキーチェーンに置く。アプリが動いている間だけ使える → 採る
- **KeePassXC の監査（2022年）**：メモリダンプにメモが残る、古い形式を拒むべき、巻き戻しを検出するため認証つきの履歴を手元に持つべき、と指摘（[報告書](https://KeePassXC.org/assets/pdf/KeePassXC-Review-V1-Molotnikov.pdf)）

## 事故と研究

- **LastPass（2022年）**：盗まれたバックアップで URL が平文だった。古いアカウントは反復回数が1〜500回のまま残っていた（[発表](https://blog.lastpass.com/posts/2022/12/notice-of-recent-security-incident)、[Krebs](https://krebsonsecurity.com/2023/09/lastpass-horse-gone-barn-bolted-is-strong-password/)）→ メタデータも暗号化し、反復回数に下限を設けた
- **Scarlata ほか（USENIX Security 2026）**：悪意のあるサーバーを想定し、Bitwarden・LastPass・Dashlane・1Password で攻撃を示した（[ePrint 2026/058](https://eprint.iacr.org/2026/058)）
  - 暗号文が項目のどのフィールドかに結びついておらず、パスワードを URL の欄に移して漏らせる
  - KDF の設定が認証されておらず、反復回数を1や3に下げられる
  - MAC のない古いモードに落とせる
  - 完全性がフィールドごとで保管庫全体ではないため、切り貼りや巻き戻しができる
  - → 全体を1つの AEAD にし、ヘッダー（KDF の設定を含む）を関連データにして、下限を手元で強制する。知らない版は開かない。巻き戻しは前に開いた版を覚えて検出する

## 鍵導出の強さ

- OWASP：PBKDF2-HMAC-SHA256 は600,000回、Argon2id は m=19 MiB・t=2・p=1 などを下限に勧める（[Password Storage Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html)）
- RFC 9106：Argon2id t=1・p=4・m=2 GiB か、t=3・p=4・m=64 MiB（[RFC 9106](https://www.rfc-editor.org/rfc/rfc9106)）
- macOS の CryptoKit に PBKDF2・scrypt・Argon2 はない。CommonCrypto に PBKDF2 がある
- → 依存を足さずに済む PBKDF2-HMAC-SHA256 650,000回（1Password と同じ）にした。Secret Key があるため、ファイルだけの総当たりには鍵導出の強さに頼らない。Argon2id は、依存を足すかを決めてから検討する

## macOS

- 生体認証つきのキーチェーン項目と Secure Enclave の鍵は、データ保護キーチェーンを使い、App ID とプロビジョニングプロファイルで署名したアプリでしか作れない。無料の Personal Team でもよいが、アドホック署名では -34018 で失敗する（[TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains.md)、[DTS の回答](https://developer.apple.com/forums/thread/740164)）
- クリップボード：`org.nspasteboard.ConcealedType` を付けると、クリップボードの履歴を残すアプリが保存しない（[nspasteboard.org](https://nspasteboard.org/)）。期限で消す公式の仕組みはないため、`changeCount` が変わっていなければ自分で消す

## 確かめられなかったこと

- 1Password の生成器の細かい設定、無操作でロックするまでの既定の時間
- 無料の Personal Team で作ったプロファイルが macOS で期限切れになるか
