# ShortBlock

YouTube ショートなどのショート動画を Safari でブロックする。仕組みとしては「特定ドメインの特定パス」を遮断する汎用のブロッカー。
（仕様書と初期のコミットでは旧称の PathBlock と呼んでいる。）

ドメイン単位ではなく **URL パス単位**で Safari の利用を制御する iOS / iPadOS アプリ（例: YouTube の `/shorts` 以下だけを遮断）。
仕様は [docs/PathBlock_技術仕様書_v0.1.md](docs/PathBlock_技術仕様書_v0.1.md)。

## 構成

| ディレクトリ | 内容 |
| --- | --- |
| `App/` | SwiftUI アプリ（ルール管理、プリセット、判定プレビュー、初期設定、適用状態の表示） |
| `Shared/` | 3 つのターゲットで共有するロジック（モデル、検証、判定、コンパイラ、App Group ストレージ、適用フロー） |
| `ContentBlocker/` | Safari Content Blocker。共有領域の `rules/active.json` を Safari に渡す |
| `WebExtension/` | Safari Web Extension。SPA 内遷移の検知・復帰、YouTube の Shorts 導線の非表示、ポップアップからのルール追加 |
| `Tests/` | Swift のユニットテスト、`matcher.js` のテスト、共通フィクスチャ |

Xcode プロジェクトは [XcodeGen](https://github.com/yonaskolb/XcodeGen) の `project.yml` から生成する。

## ビルドとテスト

```sh
xcodegen generate
open ShortBlock.xcodeproj

# Swift のテスト（シミュレータ）
xcodebuild -project ShortBlock.xcodeproj -scheme ShortBlock \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test

# JavaScript 判定器のテスト
node --test Tests/matcher.test.js
```

### 識別子と署名

Bundle ID と App Group は `Config/Shared.xcconfig` で決まる（既定は `com.colorbox.shortblock` / `group.com.colorbox.shortblock`）。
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
| `bundle exec fastlane ios release` | テスト → ビルド → ビルドとメタデータを送る。`submit:true` を付けると審査に提出する |

- ストアの掲載文は `fastlane/metadata/`（日本語のみ）、プライバシーポリシーは `docs/privacy-policy.md`。
- 見出しの文言と並び順は `scripts/frame-screenshots.sh` にある（ImageMagick が必要）。App Store の検索結果には先頭の 3 枚が並ぶので、01〜03 に訴求したい内容を置いている。
- API キーの `.p8` は `fastlane/AuthKey_<キー ID>.p8` に置けば自動で使う（`*.p8` と `fastlane/.env` は Git 管理外）。
- スクリーンショットは UI テスト（`UITests/`）が撮る。アプリを `-SBScreenshots` 付きで起動すると、見本のルールと「すべて有効」の状態を表示する（Debug ビルドのみ。`App/Services/ScreenshotMode.swift`）。

`test` と `screenshots` は実行済み。`build` は署名の手前まで確認した: API キーによる自動署名で 3 つの Bundle ID と
プロファイルは作られたが、App Group（`group.com.colorbox.shortblock`）が未登録のためアーカイブに失敗する。
`register`・`beta`・`metadata`・`release` は**まだ一度も実行していない**。

申請までに必要な手作業:

1. App Group とアプリの登録（API キーではできない）。どちらかの方法で行う。
   - `bundle exec fastlane ios register apple_id:<Apple ID>` を実行する（2 ファクタ認証の入力が必要）。
   - または、Xcode に Apple ID でサインインして実機向けにビルドし（App Group が自動で作られる）、
     App Store Connect の Web でアプリ（Bundle ID `com.colorbox.shortblock`、名前「ShortBlock」）を新規登録する。
2. `bundle exec fastlane ios beta` で TestFlight に上げ、実機の Safari で受入試験（仕様書 12 章）を行う。
3. App Store Connect の「App のプライバシー」で「データを収集しない」と回答し、審査用の連絡先（氏名・電話番号・メールアドレス）を入力する。リポジトリには置いていない。
4. `bundle exec fastlane ios release submit:true` で審査に提出する。

## 実装範囲

- P0（FR-01〜09）: 実装済み。
- P1: FR-10（YouTube の誘導 UI 非表示）、FR-11（Instagram / Facebook のリール、TikTok、X、Reddit のプリセット。YouTube 以外の URL 構造は実際のサイトと照合していない）、FR-12（ポップアップからの追加）を実装済み。
- P2（エクスポート・インポート、時間帯、iCloud 同期）と課金: 未実装。

## 仕様書からの変更点・検証で分かったこと

`Tests/WebKitBlockingTests.swift` は、コンパイルしたルールを実際の WebKit（WKWebView）に読み込ませ、
共通フィクスチャ（`Tests/fixtures/url-matching.json`）の全 URL について遮断・通過を確かめる。そこで分かったこと:

- **`top-document` とサブドメイン用の正規表現は WebKit に受理される**（iOS 26.5 シミュレータ）。
- **ユーザー情報付き URL のすり抜け**: 仕様書 6.1 の正規表現のままだと `https://user@www.youtube.com/shorts` が遮断されない。
  そのため url-filter の先頭を `^https?://([^/?#]*@)?` としている。
- **HSTS**: HSTS 対象ホストでは `http://www.youtube.com:443/shorts` が https に昇格してから照合され、遮断される。
  論理判定（プレビュー）は「非標準ポートは対象外」として ALLOW と表示するため、この場合だけ結果が食い違う。
- **空のルール一覧**: Safari は空配列を受理しないため、一括停止時は実在しないホスト（`shortblock-placeholder.invalid`）だけを対象にしたルールを 1 件置く。

対応範囲として決めたこと:

- 非標準ポートの URL はルールの対象外（一致しない）。ルールとしても登録できない。
- 末尾ドット付きホスト（`www.youtube.com.`）は一致しない。ルールとしても登録できない。
- パーセントエンコードは復号も大文字・小文字の統一もしない（`%2F` と `%2f` は別物）。
- `.` / `..` を含むパスはルールとして登録できない。判定対象の URL 側はブラウザと同じように解決してから比較する。

## Web Extension の有効化について

シミュレータの Safari（iOS 26.5）で実際に確かめた結果:

- 「ShortBlock SPA ガード」をオンにし、youtube.com を「許可」にした状態では、モバイル版 YouTube の下部タブから Shorts を開くとトップページへ戻される。
- サイトの権限が既定の「確認」のままだと Content Script が動かず、同じ操作で Shorts がそのまま再生される。直接 URL を開いた場合だけ Content Blocker が遮断する。
- 「設定」の機能拡張一覧では、Content Blocker は「ShortBlock」、Web Extension は「ShortBlock SPA ガード」と表示される。

## 未検証の事項

シミュレータと WKWebView までで確認しており、**実機の Safari では未検証**。仕様書 12 章の受入試験（T01〜T22）は実機で行う必要がある。特に:

- Safari 本体での遮断（T01〜T05、T16）。WKWebView での一致は確認済みだが、Safari の Content Blocker 経由では未確認。
- Web Extension（T06〜T08、T12、T22）。シミュレータの Safari で「Shorts タブを開くとトップへ戻る」ことだけ確認した。リンクのクリック阻止、戻る・進む、Shorts 導線の非表示、ポップアップからの追加、実機での動作は未確認。
- YouTube の DOM セレクター（`WebExtension/Resources/adapters/youtube.js`）は実際のページと照合していない。
- Native Handler（拡張機能プロセス）からの `SFContentBlockerManager.reloadContentBlocker` が成功するか。
  失敗しても設定は保存され、次にアプリを開いたときに再適用される。
- 最低対応 OS（暫定で iOS 18）での動作。
