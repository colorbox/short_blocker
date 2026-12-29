import Foundation

/// パスの一致方式（仕様書 4.1）。
enum PathMatch: String, Codable, CaseIterable, Sendable {
    /// パスが完全に一致する場合のみ。
    case exact
    /// パス自身と、その配下すべて。
    case subtree
}

/// 1 件のブロックルール。ホストとパスの両方が一致した URL を遮断する。
struct BlockingRule: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    /// スキーム・ポート・パスを含まない、正規化済みホスト名。
    var host: String
    var includeSubdomains: Bool
    /// 先頭が `/` の正規化済みパス。
    var path: String
    var match: PathMatch
    /// パスの大文字・小文字を区別しない（Reddit の /r/All のように、サイト側が区別しない場合のため）。
    var caseInsensitivePath: Bool
    var isEnabled: Bool
    /// プリセット由来のルールであれば、その識別子。
    var presetID: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String = "",
        host: String,
        includeSubdomains: Bool = true,
        path: String,
        match: PathMatch = .subtree,
        caseInsensitivePath: Bool = false,
        isEnabled: Bool = true,
        presetID: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.includeSubdomains = includeSubdomains
        self.path = path
        self.match = match
        self.caseInsensitivePath = caseInsensitivePath
        self.isEnabled = isEnabled
        self.presetID = presetID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// `caseInsensitivePath` は後から追加した項目なので、保存済みの設定にない場合は false とする。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        includeSubdomains = try container.decode(Bool.self, forKey: .includeSubdomains)
        path = try container.decode(String.self, forKey: .path)
        match = try container.decode(PathMatch.self, forKey: .match)
        caseInsensitivePath = try container.decodeIfPresent(Bool.self, forKey: .caseInsensitivePath) ?? false
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        presetID = try container.decodeIfPresent(String.self, forKey: .presetID)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    /// 論理的に同じ条件（ホスト・パス・一致方式）を指すかどうか。
    func hasSameCondition(as other: BlockingRule) -> Bool {
        host == other.host
            && includeSubdomains == other.includeSubdomains
            && path == other.path
            && match == other.match
    }

    /// 一覧などに表示する名前。未入力ならホストとパスから作る。
    var displayName: String {
        name.isEmpty ? host + path : name
    }
}

/// ユーザーが編集する設定全体（configuration.json）。
struct RuleConfiguration: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    /// 設定変更ごとに増加する。
    var revision: Int
    /// 全体の有効・無効（一括停止）。
    var isEnabled: Bool
    var rules: [BlockingRule]
    /// UI 非表示などサイト別の追加機能を有効にしている Adapter の ID。
    var enabledAdapters: [String]

    static let empty = RuleConfiguration(
        schemaVersion: currentSchemaVersion,
        revision: 0,
        isEnabled: true,
        rules: [],
        enabledAdapters: []
    )

    /// 実際に遮断へ使われるルール。一括停止中は空。
    var activeRules: [BlockingRule] {
        isEnabled ? rules.filter(\.isEnabled) : []
    }

    /// 実際に有効な Adapter。一括停止中は空。
    var activeAdapters: [String] {
        isEnabled ? enabledAdapters : []
    }
}

/// Safari への適用結果（applied-state.json）。設定そのものとは区別して保持する。
struct AppliedState: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        /// `attemptedRevision` が Safari に適用された。
        case applied
        /// 適用に失敗し、直近の正常なルールへ戻した。
        case failed
        /// 適用にも復旧にも失敗し、Safari が何を保持しているか分からない。
        case unknown
    }

    var status: Status
    /// Safari に適用済みと確認できた最後のリビジョン。
    var appliedRevision: Int?
    /// 最後に適用を試みたリビジョン。
    var attemptedRevision: Int
    var message: String?
    var updatedAt: Date
}

/// Web Extension がサイト上で動いたことの記録（extension-contact.json）。
/// iOS にはアプリから Web Extension の有効状態やサイトごとの許可を問い合わせる API がないため、
/// 「そのサイトのページから通信があった時刻」を目安として表示する。
struct ExtensionContact: Codable, Equatable, Sendable {
    /// この時間より古い記録は「未確認」として扱う。
    static let validity: TimeInterval = 7 * 24 * 60 * 60
    /// 記録を更新する最小間隔。閲覧のたびに時刻を書き換えない。
    static let minimumUpdateInterval: TimeInterval = 60 * 60

    /// 対応サイト（`SupportedSites`）ごとの、最後に確認できた時刻。
    var sites: [String: Date]

    init(sites: [String: Date] = [:]) {
        self.sites = sites
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sites = try container.decodeIfPresent([String: Date].self, forKey: .sites) ?? [:]
    }

    func isConfirmed(site: String, now: Date = Date()) -> Bool {
        guard let date = sites[site] else { return false }
        return now.timeIntervalSince(date) < Self.validity
    }
}

/// Web Extension が動作するサイト。manifest.json の matches / host_permissions と一致させる
/// （Tests/manifest.test.js で確認する）。
enum SupportedSites {
    static let hosts = ["youtube.com", "instagram.com", "facebook.com", "x.com", "twitter.com", "reddit.com"]

    /// ホスト名が属する対応サイト。対象外なら nil。
    /// twitter.com は x.com へ転送されるため、動作確認の単位としては x.com にまとめる。
    static func site(forHost host: String) -> String? {
        let lowered = host.lowercased()
        guard let matched = hosts.first(where: { lowered == $0 || lowered.hasSuffix("." + $0) }) else { return nil }
        return matched == "twitter.com" ? "x.com" : matched
    }
}
