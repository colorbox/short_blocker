# PathBlock — iOS Safari URLパスブロッカー 企画・技術仕様書

- バージョン: 0.1
- 作成日: 2026-12-28
- ステータス: 実装前ドラフト
- 対象: iPhone / iPad の Safari
- 開発形態: 個人開発、端末内完結
- 製品名: PathBlock（仮称）

> 本書は実装方針を定めるものであり、実機での動作確認済み仕様ではない。特に WebKit の正規表現、対象 iOS バージョン、SPA の遷移検知は技術検証をリリース前の必須条件とする。

## 1. 背景・目的

既存のサイトブロッカーの多くはドメイン単位でサイトを遮断する。しかしユーザーは、サイト全体ではなく、時間を浪費しやすい特定の機能だけを制限したい場合がある。

例えば YouTube の通常動画、検索、登録チャンネルは引き続き利用しながら、Shorts の閲覧画面だけを遮断したい。

本製品は、**ドメイン単位ではなく URL パス単位で Safari の利用を制御する**ことを中心価値とする。

### 1.1 利用例

| サイト | ブロックするパス | 引き続き利用する機能 |
| --- | --- | --- |
| YouTube | /shorts 以下 | 通常動画、検索、登録チャンネル |
| X | /explore 以下 | ホーム、通知、個別投稿 |
| Instagram | /reels、/explore 以下 | その他の許可されたページ |
| Reddit | /r/all、/r/popular 以下 | 個別コミュニティ |

サイトのパス構造は変更され得るため、プリセット値は実機検証・更新対象とする。

### 1.2 対象と対象外

- 対象: Safari における HTTP/HTTPS のトップレベルページへのアクセス、対応サイトにおける SPA 内遷移。
- 対象外: YouTube 公式アプリ等のネイティブアプリ、他ブラウザ、他アプリ内 WebView、端末全体のネットワーク制御。
- 自己管理用途とし、ユーザーによる拡張機能の無効化を防ぐ保護者向け強制制御は提供しない。
- URLだけでは判別できないコンテンツ種別の完全検出は保証しない。特に YouTube Shorts が通常の /watch?v=... で再生されるケースは対象外（将来の追加検討）。

## 2. 機能要件

| ID | 機能 | 優先度 | 要件 |
| --- | --- | --- | --- |
| FR-01 | URL パス遮断 | P0 | 指定ホスト・パスに一致するトップレベルのネットワークナビゲーションを遮断 |
| FR-02 | ルール管理 | P0 | 追加、編集、削除、有効・無効、一覧表示 |
| FR-03 | パス一致方式 | P0 | 完全一致、パス自身とその配下の一致 |
| FR-04 | ホスト一致方式 | P0 | 指定ホストのみ、指定ホストとそのサブドメイン |
| FR-05 | 一括停止 | P0 | すべてのルールを一時的に無効化し、設定自体は保持 |
| FR-06 | 判定プレビュー | P0 | 任意の URL に対し一致ルールと遮断可否を表示 |
| FR-07 | 適用状態表示 | P0 | 拡張機能の有効化状況、ルール適用状態・失敗を表示 |
| FR-08 | SPA への対応 | P0 | 対応サイトでリンク遷移を阻止し、その他の禁止 URL 遷移を検知・復帰 |
| FR-09 | YouTube プリセット | P0 | Shorts 画面用 URL ルールをワンタップで登録 |
| FR-10 | 誘導 UI の非表示 | P1 | YouTube の Shorts タブ、リンク、棚などを非表示 |
| FR-11 | その他のプリセット | P1 | X、Instagram、Reddit 等を追加 |
| FR-12 | Safari 内から追加 | P1 | 拡張機能のポップアップから現在の URL をルール登録 |
| FR-13 | エクスポート・インポート | P2 | JSON 設定ファイルでバックアップ・復元 |
| FR-14 | 時間帯・iCloud 同期 | P2 | 将来拡張。初期リリース対象外 |

P0 = 初回リリース必須、P1 = 初回リリース後または余力があれば対応、P2 = 将来検討。初期実装は FR-01〜07 を先行し、FR-08〜09 の実機検証後にリリース候補とする。

## 3. システム構成

### 3.1 推奨構成

```mermaid
flowchart TD
    A["iOS アプリ: SwiftUI / 設定・ルール管理"]
    S["App Group: 設定とコンパイル済みルール"]
    C["Safari Content Blocker"]
    N["Safari Web Extension: Native Handler"]
    B["Background Script / ローカルキャッシュ"]
    J["Content Script / サイト別 Adapter"]
    W["Safari"]
    A --> S
    A -->|reloadContentBlocker| C
    S --> C
    S --> N
    B <-->|Native Messaging| N
    B <-->|Runtime Messaging| J
    C -->|ネットワーク遷移を遮断| W
    J -->|SPA 遷移制御・UI 非表示| W
```

| 構成要素 | 役割 | 使用技術 |
| --- | --- | --- |
| App | ルール管理・初期設定・状態表示 | Swift, SwiftUI, SafariServices |
| Content Blocker Extension | URL に基づく宣言的遮断 | JSON Content Blocking Rules |
| Web Extension | 同一文書内の SPA 遷移対策、表示制御 | JavaScript / CSS, WebExtensions |
| Native Handler | Web Extension と共有設定の橋渡し | SafariWebExtensionHandler, App Groups |
| Shared Store | ルール、リビジョン、コンパイル済み成果物 | Codable, JSON, 原子的ファイル更新 |

バックエンド、ユーザーアカウント、VPN、DNS プロキシ、TLS 復号は使用しない。

### 3.2 技術選択理由

| 方式 | パス単位 | SPA | 評価 |
| --- | --- | --- | --- |
| Content Blocker | 可能 | 単独では不十分 | ネットワーク遮断の主実装。アプリから公式 API でルールの再読み込みが可能 |
| Safari Web Extension | 宣言的ネットワーク遮断も可能 | Content Script で補助可能 | SPA・UI 制御に利用 |
| DNS ベース | 不可 | 不可 | ホスト単位の遮断が中心のため不採用 |
| VPN / パケットフィルタ | HTTPS URL パスは通常見えない | 不適 | 不採用 |
| 独自 WKWebView ブラウザ | 可能 | 追加実装 | Safari で使うという要件を満たさない |

単一の Safari Web Extension で declarativeNetRequest（DNR）と Content Script を併用する代替案もある。ただしネイティブアプリからの即時反映・バックグラウンド起動制約を考慮し、本案は Content Blocker を基盤とする。二つの拡張機能を有効化する必要があることは UX 上の欠点であり、技術検証後に単一拡張方式との比較を改めて行う。

## 4. URL マッチング仕様

### 4.1 ルールの論理モデル

一つのルールは以下を指定する。

- ホスト名（スキーム、ポート、パスを含まない）。
- ホストの一致方式: exact / includeSubdomains。
- URL パス（先頭は /）。
- パスの一致方式: exact / subtree。
- 有効・無効。

複数ルールのうち有効な一つでも一致すればブロックする（OR）。初期バージョンでは許可例外や優先順位、任意の正規表現入力は提供しない。

### 4.2 正規化

- HTTP / HTTPS のみ対象とし、ホスト名は小文字化・IDNA の ASCII 表現へ正規化する。
- サブドメインはホスト自身またはドット区切りの子ホストのみ。悪意の有無にかかわらず、youtube.com.evil.example や notyoutube.com は一致しない。
- パスは大小文字を区別する。subtree では末尾の / を取り除く（ルート / を除く）。
- URL を構造的に解析し、クエリ・フラグメントをパスの一部として扱わない。
- パス内のパーセントエンコードは保持し、%2F を / として一律に復号しない。UTF-8 非 ASCII パスは正規化時に URL 表現へ変換する。
- 不正な URL、ユーザー情報付き URL、非標準ポートを持つ入力は初期実装では登録対象外とし、理由を表示する。通常の HTTP/HTTPS デフォルトポートの正規化は実機テスト対象。
- ドットセグメント、エスケープ表現、末尾ドット付きホストなどの正規化差は Safari の実際の URL マッチングと照合する。不一致が判明した表現は対応範囲を明示し、無条件で同一と扱わない。
- クエリ値を条件にする機能は追加候補とし、初期バージョンでは提供しない。

### 4.3 マッチング定義

ホスト一致:
- exact: URL の hostname == rule.host
- includeSubdomains: 上記、または hostname が "." + rule.host で終わる。

パス一致:
- exact: URL の pathname == rule.path
- subtree: pathname == rule.path、または pathname が rule.path + "/" で始まる。rule.path が "/" の場合は全パス。

設定されたホストとパスの両方が一致したときにのみ遮断する。

### 4.4 期待結果

条件: host = youtube.com、includeSubdomains = true、path = /shorts、match = subtree。

| URL | 結果 |
| --- | --- |
| https://youtube.com/shorts | BLOCK |
| https://www.youtube.com/shorts/ | BLOCK |
| https://m.youtube.com/shorts/abc | BLOCK |
| https://www.youtube.com/shorts?foo=1 | BLOCK |
| https://www.youtube.com/shorts#abc | BLOCK |
| https://www.youtube.com/watch?v=abc | ALLOW |
| https://www.youtube.com/shorts_archive | ALLOW |
| https://www.youtube.com/shortstuff | ALLOW |
| https://www.youtube.com/foo/shorts | ALLOW |
| https://www.youtube.com/Shorts | ALLOW |
| https://notyoutube.com/shorts | ALLOW |
| https://youtube.com.evil.example/shorts | ALLOW |

## 5. データモデルと永続化

```swift
import Foundation

enum PathMatch: String, Codable {
    case exact
    case subtree
}

struct BlockingRule: Codable, Identifiable {
    var id: UUID
    var name: String
    var host: String
    var includeSubdomains: Bool
    var path: String
    var match: PathMatch
    var isEnabled: Bool
    var presetID: String?
    var createdAt: Date
    var updatedAt: Date
}

struct RuleConfiguration: Codable {
    var schemaVersion: Int
    var revision: Int
    var isEnabled: Bool
    var rules: [BlockingRule]
    var enabledAdapters: [String]
}
```

共有領域: App Group（識別子は開発者アカウントに合わせて設定）。

```text
AppGroup/
  configuration.json
  applied-state.json
  rules/
    active.json
    last-known-good.json
```

- 設定変更ごとに revision を増加させる。
- 一時ファイル作成・原子的置換を用い、読み込み中の破損を回避する。
- アプリ本体を設定の主な書き込み主体とする。Web Extension からの書き込みを追加する場合も Native Handler 経由で直列化し、競合を検出する。
- 設定、生成済みルール、適用済みリビジョンを区別する。
- schemaVersion によるマイグレーションを行う。破損時は直近の有効な成果物を利用し、状態を明示する。
- 動画視聴履歴やアクセス URL のログは保存しない。

## 6. Safari Content Blocker

### 6.1 ルール生成

汎用ルールを Safari が受理する正規表現にコンパイルする。

例: www.youtube.com の /shorts と配下を遮断する。

```json
[
  {
    "trigger": {
      "url-filter": "^https?://www\\.youtube\\.com/shorts$",
      "url-filter-is-case-sensitive": true,
      "resource-type": ["top-document"]
    },
    "action": {"type": "block"}
  },
  {
    "trigger": {
      "url-filter": "^https?://www\\.youtube\\.com/shorts[/?#]",
      "url-filter-is-case-sensitive": true,
      "resource-type": ["top-document"]
    },
    "action": {"type": "block"}
  }
]
```

- 完全一致の場合は二番目のルールの境界を [?#] とし、配下の / は対象外にする。
- subtree ではパス直後の /、?、# または終端を許容する。ルート / は特別扱いする。
- ワイルドカードホストの候補式: `^https?://([a-z0-9-]+\.)*youtube\.com/shorts$`（JSON エンコード前の正規表現）。対応 Safari で受理されるか検証し、境界一致・負例を確認する。
- 入力値を正規表現の構文として扱わず、必要なメタ文字をエスケープする。
- WebKit Content Blocker は一般的な正規表現の部分集合のみをサポートする。複雑な正規表現・先読み・後読みへの依存は避ける。
- top-document の対応状況を最低対応 OS で確認する。document への安易なフォールバックは iframe 等へ影響を広げるため行わない。必要なら最低対応バージョンを変更する。
- アプリ全体を無効にする場合は空のルールセットを生成し、再読み込みが成功したことを確認する。

### 6.2 適用フロー

1. 入力検証、ルールコンパイル、JSON 構造検証を行う。
2. 新しい revision と候補ルールを共有領域へ原子的に保存する。
3. SFContentBlockerManager.reloadContentBlocker(withIdentifier:) を呼ぶ。
4. Content Blocker のリクエストハンドラは共有領域の候補ルールを Safari に提供する。
5. 成功時は appliedRevision を更新し、last-known-good を保持する。
6. 失敗時は直近の正常な成果物に戻し、必要に応じて再読み込みする。復旧自体が失敗した場合は「適用状態不明」と表示する。

Swift の API 呼び出し例:

```swift
import SafariServices

try await SFContentBlockerManager.reloadContentBlocker(
    withIdentifier: "com.example.pathblock.ContentBlocker"
)
```

アプリの再起動時に SFContentBlockerManager.getStateOfContentBlocker で有効化状態を確認する。この API は設定されたルールの個別判定の成功を保証するものではないため、実機テストを別途行う。

## 7. Safari Web Extension（SPA 対応）

### 7.1 なぜ必要か

SPA では、新規ドキュメントの読み込みを伴わず History API などで URL と画面が変化する。ネットワークのトップレベル文書リクエストだけを遮断しても経路を防げない。

Safari は WebExtensions の webNavigation.onHistoryStateUpdated をサポートしていないため、このイベントに依存しない。

### 7.2 権限

- YouTube 対応を初期サイトとし、対象サイトのホスト権限のみ要求する。
- 任意サイトの SPA 追加対応は必要になったサイトへの権限付与をユーザーに案内する。対応 API のバージョン要件は実機確認する。
- nativeMessaging、storage 等の必要最小限の権限を使用する。
- Content Script は Native Handler に直接通信せず、Background Script を経由する。
- 権限がないサイトも Content Blocker の適用範囲で通常の URL 遷移は遮断可能だが、SPA 遷移制御は未適用と明示する。

### 7.3 遷移制御

Content Script を document_start から実行する構成を候補とする。

1. 初期ロードで現在 URL を評価する。
2. capture phase のリンククリックを監視し、禁止対象のリンク遷移を可能な範囲で阻止する。
3. popstate、hashchange、pageshow、可視化イベントで URL を再評価する。
4. MutationObserver をデバウンスして URL 変化とサイト固有の UI を検査する。
5. DOM 変化のない SPA 遷移に備え、必要なら可視ページのみ低頻度の URL 比較を行う。バッテリー消費を実機評価する。
6. 禁止 URL を検出したら、再生中のメディアを停止可能な範囲で停止し、直前の許可 URL または対応サイトの安全なトップページへ location.replace 等で復帰する。
7. 復帰先を再評価し、禁止 URL へのリダイレクトループを防ぐ。安全な復帰先がない場合はページに遮断オーバーレイを表示する。

History API の直接フックを追加する場合は、Content Script とページの JavaScript 実行ワールドの分離を考慮し、MAIN world 等の Safari 対応状況を検証する。初期実装はこのフックに依存しない。

**制約:** SPA 対応はベストエフォート。画面が一瞬表示される、通信や再生を完全に事前防止できない場合がある。ブロック対象サイトを信頼できないコードの隔離機構として扱わない。

### 7.4 ルール同期

- Background Script は起動時、ポップアップ表示時、Content Script の初期接続時に Native Handler から設定リビジョンを取得する。
- アプリが終了していても Native Handler は App Group を参照する。
- 差分を browser.storage.local 等へ保存し、接続済みタブへ通知する。
- 表示中ページの設定更新は可視化・再読み込みなどの再同期契機を保証範囲とする。常時バックグラウンド動作やネイティブアプリからの即時 Push を前提にしない。
- 通常の Content Blocker は即時再読み込みを試みる一方、Web Extension 側は適用遅延を許容する。未同期を確実に判定できる場合は表示する。

## 8. サイトアダプター / プリセット

汎用の URL 判定器とサイト依存の DOM 操作を分離する。

```text
adapters/
  youtube.js
  x.js
  instagram.js
  reddit.js
```

### YouTube アダプター

- URL ルール: youtube.com とサブドメインの /shorts 以下。
- 対象 UI: Shorts タブ、ホームの Shorts セクション、検索結果・関連動画の Shorts 誘導リンク等。
- モバイル版・デスクトップ表示・ログイン済み/未ログイン状態を検証する。
- セレクターは局所的に指定し、通常動画や親コンテナ全体の誤非表示を避ける。
- 無効化時には独自 CSS・付与クラス等を解除できるようにする。
- youtu.be からのリダイレクトは最終 URL が禁止パスなら遮断する。通常の /watch に到達するものは URL ルールの対象外。
- /watch?v=... の動画内容が Shorts か否かを URL 単体では判断できない。この動作は製品説明でも明示する。

プリセットはユーザー編集可能なルールとして登録する。同じプリセットの再追加時は重複を避ける。更新によってユーザー編集内容を無断で上書きしない。

## 9. 画面仕様

### 9.1 初期設定

- Content Blocker を Safari の設定で有効化する手順を案内。
- SPA 対応を利用する場合は Web Extension の有効化、YouTube へのアクセス許可を案内。
- 権限不足時にも基本ブロックと追加ブロックを区別して表示。
- 実際の OS バージョンによる設定画面の差を考慮する。

### 9.2 ルール一覧（ホーム）

- 全体の有効・無効スイッチ。
- Content Blocker の稼働状態と Web Extension の確認可能な状態を区別して表示。
- ホスト別ルール一覧、各ルールの有効・無効、編集・削除。
- URL 追加ボタンとプリセットへの導線。
- 適用失敗、設定未反映、要権限などの状態を具体的に表示。

### 9.3 ルール編集

- URL 貼り付けでホストとパスを抽出、または個別入力。
- パス完全一致 / 指定パス以下。
- サブドメインを含めるチェック。
- 有効・無効。
- URL を入力して遮断判定を確認するプレビュー。
- 入力エラーを項目別に表示。プレビューは論理判定であり、Safari 実際の遮断状態とは区別する。

### 9.4 プリセット画面

- YouTube Shorts を初期実装。
- プリセットごとに遮断される URL と追加 UI 非表示項目を説明。
- ユーザー自身による選択で登録する。

### 9.5 Safari 拡張ポップアップ（P1）

- 現在 URL の取得（ユーザー操作に基づく権限を利用）。
- 現在のパスまたは親パスを選択してルール追加。
- 適用状態、アプリ設定への導線。

## 10. 非機能要件

| 分類 | 要件 |
| --- | --- |
| プライバシー | 設定は端末内に保存。閲覧履歴、ページ内容、URL を外部送信しない |
| 権限 | 全サイトへの Content Script 権限を初期状態で要求しない |
| オフライン | インストール済みルールの管理・判定はオフラインで可能 |
| パフォーマンス | 通常の URL 遮断は Safari の宣言的機構に任せ、DOM 監視は対象サイト限定・デバウンス |
| 安定性 | アプリクラッシュ・強制終了時も適用済み Content Blocker が保持されることを検証 |
| データ整合性 | 更新失敗で過去の正常なルールを破壊しない |
| セキュリティ | メッセージの型・サイズ・送信元を検証。設定データをコードとして実行しない |
| 保守性 | サイト固有処理を Adapter として分離。未知のサイト構造で通常 UI を破壊しない |
| アクセシビリティ | VoiceOver、Dynamic Type、ダークモードに対応 |

最低対応 OS は暫定で iOS / iPadOS 18 以降とする。top-document、Web Extension の必要 API、実機検証を踏まえて確定する。

## 11. プロジェクト構成案

```text
PathBlock/
├── App/
│   ├── Views/
│   │   ├── OnboardingView.swift
│   │   ├── RuleListView.swift
│   │   ├── RuleEditorView.swift
│   │   └── PresetListView.swift
│   └── Services/
│       ├── RuleStore.swift
│       └── ContentBlockerService.swift
├── Shared/
│   ├── Models/BlockingRule.swift
│   ├── RuleValidator.swift
│   ├── RuleMatcher.swift
│   ├── RuleCompiler.swift
│   └── SharedStorage.swift
├── ContentBlocker/
│   ├── ContentBlockerRequestHandler.swift
│   └── Info.plist
├── WebExtension/
│   ├── SafariWebExtensionHandler.swift
│   └── Resources/
│       ├── manifest.json
│       ├── background.js
│       ├── content.js
│       ├── matcher.js
│       └── adapters/youtube.js
└── Tests/
    ├── RuleMatcherTests.swift
    ├── RuleCompilerTests.swift
    ├── RuleStoreTests.swift
    ├── matcher.test.js
    └── fixtures/url-matching.json
```

Xcode で iOS App、Content Blocker Extension、Safari Web Extension のターゲットを作成する。共有 Swift コードは必要なターゲットに所属させる。Swift と JavaScript の判定差を避けるため共通の JSON テストフィクスチャを使う。

## 12. テスト仕様 / 受入条件

| ID | 試験 | 期待結果 |
| --- | --- | --- |
| T01 | Safari アドレスバーから /shorts を入力 | 遮断 |
| T02 | /shorts/abc?x=1 に直接遷移 | 遮断 |
| T03 | /watch?v=abc へ遷移 | 通常再生・ページ機能が動作 |
| T04 | www / m / apex のホスト違い | サブドメイン設定に従う |
| T05 | /shortstuff、類似ホスト | 誤遮断しない |
| T06 | SPA 内の Shorts タブをタップ | 遷移阻止または許可ページへ復帰 |
| T07 | SPA が直接 URL を書き換える | 対応範囲内で検知・復帰 |
| T08 | Safari の戻る、進む、タブ復元 | 禁止ページを再検査する |
| T09 | 検索、設定、登録チャンネル | 誤遮断・誤非表示がない |
| T10 | ルール編集、削除、全体停止 | 再読み込み後に新しい設定が反映 |
| T11 | アプリ強制終了、端末再起動 | 適用済み基本ルールが機能 |
| T12 | Web Extension のみ無効・権限なし | 基本 URL 遮断が維持され、SPA 対応不足を説明 |
| T13 | Content Blocker 無効 | 適用状態を誤表示しない |
| T14 | 不正なルールやコンパイル失敗 | 前の正常な設定を維持し、エラーが表示される |
| T15 | Unicode、% エンコード、ポート、末尾ドット、フラグメント | 定義した範囲に従い、判定器との不一致を記録 |
| T16 | リンク、タブ、新規ウィンドウ、HTTP リダイレクト | 対応する最終ネットワーク遷移を遮断 |
| T17 | 通常・プライベートブラウズ、複数プロファイル | 許可状況に応じた挙動、制約表示 |
| T18 | YouTube モバイル・デスクトップ表示・ログイン状態 | Shorts 遮断、通常機能が維持される |
| T19 | 同一 URL フィクスチャを Swift / JS / Safari で確認 | 対応範囲内で結果が一致 |
| T20 | ルール更新中のアプリ終了、連続編集 | JSON が破損せず復旧可能 |
| T21 | UI 非表示を無効化 | 独自 UI 変更が解除される（P1） |
| T22 | 設定直後の既存タブと新規タブ | 同期契機に従って反映、未反映の場合は誤った成功表示をしない |

実 Safari の遮断はユニットテストだけでは代替できない。最低対応 OS と最新サポート OS の iPhone 実機、および iPad 実機で確認する。シミュレータのみの成功を受入条件としない。

P0 の受入条件は T01〜T20 および T22 における対応範囲内の成功とする。期待した完全遮断が不可能なケースは仕様・製品説明に明記し、必要ならリリース条件を見直す。

## 13. 開発ロードマップ

1. 技術 PoC（2〜4 日目安）: Xcode の Content Blocker テンプレートで /shorts 遮断、通常動画への影響、ルール再読み込み、ワイルドカード、対象 OS を検証。
2. 基本アプリ（3〜5 日目安）: SwiftUI、ルール管理、コンパイラ、App Groups、適用状態、ユニットテスト。
3. SPA 対応（3〜5 日目安）: Web Extension、Native Messaging、YouTube アダプター、同期、実機での遷移検証。
4. P1 機能（3〜5 日目安）: UI 非表示、プリセット追加、Safari 内からの登録。
5. リリース準備（3〜5 日目安）: 実機網羅試験、権限説明、プライバシー表示、App Store 提出。

工数は個人開発の概算。MVP は約 1〜2 週間、公開品質は約 3〜5 週間を仮置きする。審査期間やサイト仕様変更への調査は含まない。

## 14. 収益化（暫定案）

サーバー不要のため買い切り型を第一候補とする。

- 無料版: 基本パスブロック、基本プリセット、最大 5 ルール。
- Pro: 無制限ルール、追加プリセット、UI 非表示など。
- 買い切り価格の仮説: 500〜1,000 円。競合・需要を調査して確定する。
- 基本的な Shorts パス遮断の成否は課金の有無に依存させない。

課金は初期 PoC の対象外。

## 15. リスク・未確定事項

| リスク | 対応 |
| --- | --- |
| SPA 内で URL の変化を事前に阻止できない | クリック阻止・遷移後検知を併用。完全保証を謳わない |
| Shorts が通常の /watch で再生される | URL ルールで識別不可と明示。将来の追加判定を検討 |
| サイトのパスや DOM の変更 | Adapter 分離、回帰テスト、プリセット更新 |
| Safari API の OS 差 | PoC で最低対応 OS と機能を確定 |
| 二つの拡張の有効化が煩雑 | オンボーディングで段階的に案内。単一 DNR 拡張案も比較 |
| Swift と JS の URL 正規化差 | 共通フィクスチャと実機照合 |
| ルール適用タイミングの差 | revision 管理、最後の成功状態、SPA 設定の遅延を明記 |
| ページが一瞬表示される、処理負荷 | capture listener、低頻度・デバウンス監視、性能計測 |
| 拡張機能を無効化される | 自己管理用途として明示、強制制御は対象外 |

### 実装開始前の決定チェック

- [ ] 最低対応 iOS/iPadOS を確定する。
- [ ] top-document の実機動作と正規表現の許容範囲を確認する。
- [ ] YouTube のネットワーク遷移・SPA 遷移双方が制御できるか確認する。
- [ ] 二拡張方式と単一 DNR 方式の権限・同期 UX を評価して最終決定する。
- [ ] 非標準ポートや特殊な URL 表現のサポート範囲を確定する。
- [ ] 設定変更時の同期タイミングを実機で検証する。

## 16. 技術資料

Apple / WebKit の公式ドキュメント（前回の設計時に確認した資料）:

- [Creating a content blocker](https://developer.apple.com/documentation/safariservices/creating-a-content-blocker)
- [SFContentBlockerManager](https://developer.apple.com/documentation/safariservices/sfcontentblockermanager)
- [Introduction to WebKit Content Blockers](https://webkit.org/blog/3476/content-blockers-first-look/)
- [Targeting Domains with Content Blockers](https://webkit.org/blog/4062/targeting-domains-with-content-blockers/)
- [Blocking content with your Safari web extension](https://developer.apple.com/documentation/safariservices/blocking-content-with-your-safari-web-extension)
- [Building and testing a Safari web extension](https://developer.apple.com/documentation/safariservices/building-and-testing-a-safari-web-extension)
- [Messaging between the app and JavaScript in a Safari web extension](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension)
- [Assessing your Safari web extension’s browser compatibility](https://developer.apple.com/documentation/safariservices/assessing-your-safari-web-extension-s-browser-compatibility)
- [Safari の Web 機能拡張のアクセス権の管理](https://developer.apple.com/jp/documentation/safariservices/managing-safari-web-extension-permissions)

---

本仕様書の製品名、収益化、対応 OS、UI 非表示の優先度、二拡張構成は暫定設計上の判断であり、技術検証および製品方針に応じて変更可能とする。
