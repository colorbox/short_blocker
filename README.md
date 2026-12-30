# Short Blocker

YouTube ショートなどのショート動画を Safari でブロックする。仕組みとしては「特定ドメインの特定パス」をブロックする汎用のブロッカー。
（仕様書と初期のコミットでは旧称の PathBlock と呼んでいる。）

ドメイン単位ではなく **URL パス単位**で Safari の利用を制御する iOS / iPadOS アプリ（例: YouTube の `/shorts` 以下だけをブロック）。
仕様は [docs/PathBlock_技術仕様書_v0.1.md](docs/PathBlock_技術仕様書_v0.1.md)。

## 構成

| ディレクトリ | 内容 |
| --- | --- |
| `App/` | SwiftUI アプリ（ルール管理、ブロックできるサイト一覧、「ブロックされるか試す」、設定ガイド、状態の表示） |
| `Shared/` | 3 つのターゲットで共有するロジック（モデル、検証、判定、コンパイラ、App Group ストレージ、適用フロー） |
| `ContentBlocker/` | Safari Content Blocker。共有領域の `rules/active.json` を Safari に渡す |
| `WebExtension/` | Safari Web Extension「Short Blocker サイト内ガード」。ページを読み込み直さない画面遷移の検知・復帰、YouTube のショートへの入口の非表示、ポップアップからのルール追加 |
| `Tests/` | Swift のユニットテスト、JavaScript のテスト（`*.test.js`）、Swift と JavaScript で共有するフィクスチャ |
| `UITests/` | App Store 用スクリーンショットを撮る UI テスト |
| `Config/` | Bundle ID と App Group を決める xcconfig |
| `Design/`・`scripts/` | アイコンの元データと、アイコン・スクリーンショットの書き出しスクリプト |
| `fastlane/` | テスト・スクリーンショット・ビルド・申請のレーンと、ストアの掲載文 |
| `docs/` | 仕様書、プライバシーポリシー |
| `.github/workflows/` | CI（JavaScript のテスト、Xcode プロジェクトの食い違い検出、Swift のテスト） |

Xcode プロジェクトは [XcodeGen](https://github.com/yonaskolb/XcodeGen) の `project.yml` から生成する。`project.yml` を変えたら `xcodegen generate` を実行し、生成結果もコミットする（CI が食い違いを検出する）。

## ビルドとテスト

必要なもの: Xcode（iOS 18 以降の SDK）、XcodeGen 2.46 以降、Node.js 22 以降。fastlane を使う場合は Ruby（`.ruby-version`）と Bundler。

```sh
xcodegen generate
open ShortBlock.xcodeproj

# Swift のテスト（シミュレータ）
xcodebuild -project ShortBlock.xcodeproj -scheme Short Blocker \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test

# JavaScript のテスト（判定器、拡張機能のスクリプト、設定値の食い違い）
node --test Tests/*.test.js
```

テストの役割分担:

- `Tests/fixtures/url-matching.json` は「この URL はブロックされるべきか」の一覧で、Swift の判定器・JavaScript の判定器・コンパイルした正規表現・実際の WebKit の 4 つを同じ期待値で確かめる。
- `Tests/WebKitBlockingTests.swift` だけが WebKit の実際の挙動を確かめる（http / https の全ケース。それ以外のスキームはページ遷移として試せないので対象外）。`RuleCompilerTests` が示すのは、コンパイラと判定器が互いに一致することまで。
- `Tests/manifest.test.js` は、対応サイトの一覧（`manifest.json` と `SupportedSites`）、アプリと拡張機能のバージョン、Bundle ID の既定値が食い違っていないことを確かめる。

### 識別子と署名

Bundle ID と App Group は `Config/Shared.xcconfig` で決まる（既定は `com.colorboxstudio.shortblock` / `group.com.colorboxstudio.shortblock`）。
実機で動かすときは `Config/Local.xcconfig`（Git 管理外）を作って上書きする。

```
SB_BUNDLE_PREFIX = com.yourname.shortblock
DEVELOPMENT_TEAM = ABCDE12345
```

App Group は 3 ターゲットすべての Capability に登録されている必要がある。

## アイコン

元データは `Design/icon.svg.template`（分かれ道の片方だけを塞ぐ図案）。配色やパスを変えたら次を実行して PNG を書き出し直す。

```sh
scripts/generate-icons.sh   # rsvg-convert が必要（brew install librsvg）
```

アプリ用（通常・ダーク・色合い調整）は `App/Assets.xcassets/AppIcon.appiconset/`、Web Extension 用は `WebExtension/Resources/icon-*.png` に出力される。

## App Store への申請（fastlane）

```sh
bundle install
cp fastlane/.env.example fastlane/.env   # チーム ID と App Store Connect API キーを記入
```

| コマンド | 内容 |
| --- | --- |
| `bundle exec fastlane ios test` | Swift と JavaScript のテスト |
| `bundle exec fastlane ios screenshots` | スクリーンショットを撮り（`fastlane/screenshots-raw/`、Git 管理外）、見出しと背景を付けて `fastlane/screenshots/` に書き出す |
| `bundle exec fastlane ios register apple_id:<Apple ID>` | 初回だけ。App ID・App Group・App Store Connect のアプリを登録する |
| `bundle exec fastlane ios build` | 提出用の ipa を `build/` に作る（自動署名） |
| `bundle exec fastlane ios beta` | テスト → ビルド → TestFlight へアップロード |
| `bundle exec fastlane ios metadata` | メタデータとスクリーンショットだけを送る |
| `bundle exec fastlane ios submit build_number:<番号>` | TestFlight で確認済みのビルドを、ビルドし直さずに審査へ提出する |
| `bundle exec fastlane ios release` | テスト → 新しくビルド → ビルドとメタデータを送る。`submit:true` を付けると審査に提出する |

- ストアの掲載文は `fastlane/metadata/`（日本語のみ）、プライバシーポリシーは `docs/privacy-policy.md`。
- 見出しの文言と並び順は `scripts/frame-screenshots.sh` にある（ImageMagick が必要）。App Store の検索結果には先頭の 3 枚が並ぶので、01〜03 に訴求したい内容を置いている。
- API キーの `.p8` は `fastlane/AuthKey_<キー ID>.p8` に置けば自動で使う（`*.p8` と `fastlane/.env` は Git 管理外）。
- 審査メモ（英語）は `fastlane/metadata/review_information/notes.txt`。審査担当者からの連絡先は `fastlane/.env` の `REVIEW_*` に入れると一緒に送られる（リポジトリには置かない）。
- スクリーンショットは UI テスト（`UITests/`）が撮る。アプリを `-SBScreenshots` 付きで起動すると、見本のルールと「すべて有効」の状態を表示する（Debug ビルドのみ。`App/Services/ScreenshotMode.swift`）。

`test` と `screenshots` は実行済み。`build` は署名の手前まで確認した: API キーによる自動署名で 3 つの Bundle ID と
プロファイルは作られたが、App Group（`group.com.colorboxstudio.shortblock`）が未登録のためアーカイブに失敗する。
`register`・`beta`・`metadata`・`submit`・`release` は**まだ一度も実行していない**。

申請までに必要な手作業:

1. App Group とアプリの登録（API キーではできない）。どちらかの方法で行う。
   - `bundle exec fastlane ios register apple_id:<Apple ID>` を実行する（2 ファクタ認証の入力が必要）。
   - または、Xcode に Apple ID でサインインして実機向けにビルドし（App Group が自動で作られる）、
     App Store Connect の Web でアプリ（Bundle ID `com.colorboxstudio.shortblock`、名前「Short Blocker」）を新規登録する。
     名前がすでに使われていた場合は別の名前に変える（`fastlane/metadata/ja/name.txt` も合わせる）。
2. `bundle exec fastlane ios beta` で TestFlight に上げ、実機の Safari で受入試験（仕様書 12 章）を行う。
3. App Store Connect の「App のプライバシー」で、Firebase Analytics が収集するデータ（利用状況、識別子。いずれも解析目的・利用者に紐付けない・トラッキングなし）を申告する。審査用の連絡先は `fastlane/.env` の `REVIEW_*` に入れるか、App Store Connect で入力する。
4. `bundle exec fastlane ios submit build_number:<確認したビルド番号>` で、確認したビルドをそのまま審査に提出する。

サポート URL は GitHub の Issues にしている。GitHub アカウントのない利用者は連絡できないので、公開前にメールアドレスか問い合わせフォームを用意するのが望ましい（`fastlane/metadata/ja/support_url.txt` と `docs/privacy-policy.md`）。

## 実装範囲

- P0（FR-01〜09）: 実装済み。
- P1: FR-10（YouTube のショートへの入口の非表示）、FR-11（Instagram / Facebook のリール、TikTok、X、Reddit のプリセット。YouTube 以外の URL 構造は実際のサイトと照合していない）、FR-12（ポップアップからの追加）を実装済み。
- P2（エクスポート・インポート、時間帯、iCloud 同期）と課金: 未実装。

## 仕様書からの変更点・検証で分かったこと

`Tests/WebKitBlockingTests.swift` は、コンパイルしたルールを実際の WebKit（WKWebView）に読み込ませ、
共通フィクスチャ（`Tests/fixtures/url-matching.json`）の全 URL についてブロック・通過を確かめる。そこで分かったこと:

- **`top-document` とサブドメイン用の正規表現は WebKit に受理される**（iOS 26.5 シミュレータ）。
- **ユーザー情報付き URL のすり抜け**: 仕様書 6.1 の正規表現のままだと `https://user@www.youtube.com/shorts` がブロックされない。
  そのため url-filter の先頭を `^https?://([^/?#]*@)?` としている。
- **HSTS**: HSTS 対象ホストでは `http://www.youtube.com:443/shorts` が https に昇格してから照合され、ブロックされる。
  論理判定（プレビュー）は「非標準ポートは対象外」として ALLOW と表示するため、この場合だけ結果が食い違う。
- **URL に書けない記号**: `^` `{` `}` `|` などはブラウザがパーセントエンコードしてから照合する。ルール側も同じ形に正規化しているので一致する（フィクスチャで確認済み）。
- **サブドメイン**: 仕様書の `([a-z0-9-]+\.)*` では `my_sub.youtube.com` のような名前が漏れるため、`([^/?#@:]+\.)?` としている。
- **空のルール一覧**: Safari は空配列を受理しないため、一括停止時は実在しないホスト（`shortblock-placeholder.invalid`）だけを対象にしたルールを 1 件置く。

対応範囲として決めたこと:

- 非標準ポートの URL はルールの対象外（一致しない）。ルールとしても登録できない。
- 末尾ドット付きホスト（`www.youtube.com.`）は一致しない。ルールとしても登録できない。
- パーセントエンコードは復号も大文字・小文字の統一もしない（`%2F` と `%2f` は別物）。
- パスの大文字・小文字は既定で区別する。区別しないサイト（Reddit の `/r/All`、X の `/Explore`）向けに、ルールごとに「大文字と小文字を区別しない」を選べる（該当するプリセットは最初からオン）。
- `//shorts` や `/shorts;x=1` は `/shorts` に一致しない（サーバーが同じページを返すかどうかはサイト次第なので、広げていない）。
- ルールは 500 件まで。
- `.` / `..` を含むパスはルールとして登録できない。判定対象の URL 側はブラウザと同じように解決してから比較する。

## Web Extension（Short Blocker サイト内ガード）について

シミュレータの Safari（iOS 26.5）で実際に確かめた結果:

- 「Short Blocker サイト内ガード」をオンにし、youtube.com を「許可」にした状態では、モバイル版 YouTube の下部タブからショートを開くとトップページへ戻される。
- サイトの権限が既定の「確認」のままだと Content Script が動かず、同じ操作でショートがそのまま再生される。直接 URL を開いた場合だけ Content Blocker がブロックする。
- 「設定」の機能拡張一覧では、Content Blocker は「Short Blocker」、Web Extension は「Short Blocker サイト内ガード」と表示される。

設計上の決めごと:

- **動作確認の表示**: iOS には、Web Extension が有効か、サイトが「許可」かをアプリから問い合わせる API がない。そこで、Content Script が同期のときにページのホスト名を添え、Native Handler が対応サイトごとに「最後に動いた時刻」を記録する（多くても 1 時間に 1 回。7 日で「未確認」に戻す）。アプリはルールのある対応サイトごとに確認済み・未確認を表示する。
- **ページ側からの妨害への備え**: 偽のイベント（`isTrusted` でないもの）では動かない。復帰回数の記録は sessionStorage に置くが、形が不正なら信用しない。オーバーレイやスタイルをページに取り除かれたら付け直す。直前に見ていた URL はメモリにだけ持つ。
- **同期の頻度**: ページからの同期は 30 秒に 1 回までに間引く。ポップアップを開いたときとルールを追加したときは必ず取り直す。
- **`shortblock://`**: ポップアップからアプリを開くためだけに使う。Web ページからも呼び出せるので、リンクの内容でルールを作る機能は持たせていない。
- 対応サイトの一覧は `manifest.json`（`matches` と `host_permissions`）と `Shared/Models/BlockingRule.swift` の `SupportedSites` の 2 か所にあり、テストで一致を確かめている。

## 実装しなかったこと

- **「15 分だけ停止」のような一時停止**: Safari のコンテンツブロッカーは、アプリか拡張機能が動いているときにしか読み込み直せない。アプリを閉じたまま時間が来ても自動では再開できず、「再開されたはずなのにブロックされない」状態を作るため見送った。
- **Instagram / Facebook の別形式の URL**（`/<ユーザー名>/reel/<ID>`、`/share/reel/…`、`fb.watch` など）: 実際のサイトで確かめられていないため、プリセットには入れていない。必要なら URL からルールを追加できる。

## 未検証の事項

シミュレータと WKWebView までで確認しており、**実機の Safari では未検証**。仕様書 12 章の受入試験（T01〜T22）は実機で行う必要がある。特に:

- Safari 本体でのブロック（T01〜T05、T16）。WKWebView での一致は確認済みだが、Safari の Content Blocker 経由では未確認。
- Web Extension（T06〜T08、T12、T22）。シミュレータの Safari で「ショートのタブを開くとトップへ戻る」ことだけ、以前の版で確認した。今回の改修後（復帰の回数制限、オーバーレイ、再生の停止、同期の間引き、ポップアップの警告、サイトごとの動作確認の記録）は、Node 上のテストだけで、**Safari では動かしていない**。
- YouTube の DOM セレクター（`WebExtension/Resources/adapters/youtube.js`）は実際のページと照合していない。
- Native Handler（拡張機能プロセス）からの `SFContentBlockerManager.reloadContentBlocker` が成功するか。
  失敗しても設定は保存され、次にアプリを開いたときに再適用される。
- 最低対応 OS（暫定で iOS 18）での動作。
- 拡張機能プロセスが共有領域のロックを持ったまま一時停止された場合の挙動（iOS がプロセスを終了させることがある）。ロックの待ち時間は約 2 秒で打ち切る。
- CI（`.github/workflows/test.yml`）は一度も実行していない。GitHub のランナーに入っている Xcode とシミュレータの名前に合わせた調整が必要になる可能性がある。
- `fastlane ios submit`（`build_number` を指定した提出）と、`REVIEW_*` による連絡先の送信。

## 利用状況の計測（Firebase Analytics）

アプリ本体だけが Firebase Analytics で利用状況を送る（機能拡張には入れていない）。広告用の識別子を使わない `FirebaseAnalyticsCore` を使う。

- 設定ファイル `App/GoogleService-Info.plist` は Git 管理外。Firebase コンソール（プロジェクト `short-blocker-colorbox`）から取得して置く。ないときは計測なしでビルドされる。
- 送るイベントは `App/Services/AppAnalytics.swift` にあるものだけ（初期設定の完了、プリセットの追加、ルールの追加、一括オン・オフ）。ルールの内容や URL は送らない。
- テストとスクリーンショット撮影では計測を始めない。

## App Store のクリエイティブアセット

プロダクトページのヘッダと検索結果に出す画像（iOS 27 / iPadOS 27 以降で表示）。

```sh
scripts/generate-creative-assets.sh        # fastlane/creative-assets/<言語>/ に書き出す
bundle exec fastlane ios creative_assets   # アセットライブラリに入れ、編集中のバージョンに配置する
```

| ファイル | 用途 | 大きさ |
|---|---|---|
| `header-21x9.png` | プロダクトページのヘッダ | 3840 x 1646 |
| `search-3x2.png` | 検索結果 | 3840 x 2560 |
| `universal-16x9.png` | ヘッダと検索結果の兼用（レーンでは使っていない予備） | 5244 x 2950 |

絵と文字は Apple の定めるセーフエリアに収めてある。`creative_assets` レーンは審査への提出はしない。実際の見え方は App Store Connect のプレビューで確認する。

## 多言語対応

対応言語は日本語、英語、中国語（簡体字・繁体字）、韓国語、スペイン語、フランス語、ドイツ語、イタリア語、ポルトガル語（ブラジル）。それ以外の言語では英語になる。

| 対象 | 場所 |
|---|---|
| アプリと機能拡張の文言（Swift） | `Shared/Localizable.xcstrings` |
| Web 機能拡張の文言（JavaScript） | `WebExtension/Resources/_locales/<ロケール>/messages.json` |
| App Store の掲載文 | `fastlane/metadata/<ロケール>/`（地域違いを含む 16 ロケール） |
| スクリーンショットとクリエイティブアセットの見出し | `Design/captions.tsv` |

スクリーンショットは 10 言語で撮り、地域違いのロケール（en-GB、es-MX など）には元の言語の画像を複製する。翻訳は機械的に作ったもので、各言語の話者による確認は受けていない。
