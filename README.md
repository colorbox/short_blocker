# PathBlock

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
open PathBlock.xcodeproj

# Swift のテスト（シミュレータ）
xcodebuild -project PathBlock.xcodeproj -scheme PathBlock \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test

# JavaScript 判定器のテスト
node --test Tests/matcher.test.js
```

### 識別子と署名

Bundle ID と App Group は `Config/Shared.xcconfig` で決まる（既定は `com.colorbox.pathblock` / `group.com.colorbox.pathblock`）。
実機で動かすときは `Config/Local.xcconfig`（Git 管理外）を作って上書きする。

```
PB_BUNDLE_PREFIX = com.yourname.pathblock
DEVELOPMENT_TEAM = ABCDE12345
```

App Group は 3 ターゲットすべての Capability に登録されている必要がある。

## 実装範囲

- P0（FR-01〜09）: 実装済み。
- P1: FR-10（YouTube の誘導 UI 非表示）、FR-11（X / Instagram / Reddit のプリセット）、FR-12（ポップアップからの追加）を実装済み。
- P2（エクスポート・インポート、時間帯、iCloud 同期）と課金: 未実装。
- アプリアイコン・拡張機能アイコン: 未作成。

## 仕様書からの変更点・検証で分かったこと

`Tests/WebKitBlockingTests.swift` は、コンパイルしたルールを実際の WebKit（WKWebView）に読み込ませ、
共通フィクスチャ（`Tests/fixtures/url-matching.json`）の全 URL について遮断・通過を確かめる。そこで分かったこと:

- **`top-document` とサブドメイン用の正規表現は WebKit に受理される**（iOS 26.5 シミュレータ）。
- **ユーザー情報付き URL のすり抜け**: 仕様書 6.1 の正規表現のままだと `https://user@www.youtube.com/shorts` が遮断されない。
  そのため url-filter の先頭を `^https?://([^/?#]*@)?` としている。
- **HSTS**: HSTS 対象ホストでは `http://www.youtube.com:443/shorts` が https に昇格してから照合され、遮断される。
  論理判定（プレビュー）は「非標準ポートは対象外」として ALLOW と表示するため、この場合だけ結果が食い違う。
- **空のルール一覧**: Safari は空配列を受理しないため、一括停止時は実在しないホスト（`pathblock-placeholder.invalid`）だけを対象にしたルールを 1 件置く。

対応範囲として決めたこと:

- 非標準ポートの URL はルールの対象外（一致しない）。ルールとしても登録できない。
- 末尾ドット付きホスト（`www.youtube.com.`）は一致しない。ルールとしても登録できない。
- パーセントエンコードは復号も大文字・小文字の統一もしない（`%2F` と `%2f` は別物）。
- `.` / `..` を含むパスはルールとして登録できない。判定対象の URL 側はブラウザと同じように解決してから比較する。

## 未検証の事項

シミュレータと WKWebView までで確認しており、**実機の Safari では未検証**。仕様書 12 章の受入試験（T01〜T22）は実機で行う必要がある。特に:

- Safari 本体での遮断（T01〜T05、T16）。WKWebView での一致は確認済みだが、Safari の Content Blocker 経由では未確認。
- Web Extension 全体（T06〜T08、T12、T22）。JavaScript は構文チェックと判定器のテストのみで、Safari 上での動作は未確認。
- YouTube の DOM セレクター（`WebExtension/Resources/adapters/youtube.js`）は実際のページと照合していない。
- Native Handler（拡張機能プロセス）からの `SFContentBlockerManager.reloadContentBlocker` が成功するか。
  失敗しても設定は保存され、次にアプリを開いたときに再適用される。
- 最低対応 OS（暫定で iOS 18）での動作。
