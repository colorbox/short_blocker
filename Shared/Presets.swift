import Foundation

/// ワンタップで登録できるルールのひな形（仕様書 8）。
/// サイトのパス構造は変わり得るため、値は実機検証・更新の対象。
struct Preset: Identifiable, Sendable {
    struct RuleTemplate: Sendable {
        /// 再追加時の重複判定に使う識別子。
        let presetID: String
        let name: String
        let host: String
        let path: String
        /// サイト側がパスの大文字・小文字を区別しない場合に true。
        var caseInsensitivePath = false
    }

    let id: String
    let title: String
    let summary: String
    /// ブロックされる URL の説明。
    let blockedDescription: [String]
    /// 遮断できないケースなどの注意書き。
    let notes: [String]
    let templates: [RuleTemplate]
    /// UI 非表示に対応する Adapter の ID と、その説明。
    let adapterID: String?
    let adapterDescription: String?

    func makeRules(now: Date = Date()) -> [BlockingRule] {
        templates.map { template in
            BlockingRule(
                name: template.name,
                host: template.host,
                includeSubdomains: true,
                path: template.path,
                match: .subtree,
                caseInsensitivePath: template.caseInsensitivePath,
                isEnabled: true,
                presetID: template.presetID,
                createdAt: now,
                updatedAt: now
            )
        }
    }

    /// まだ登録されていないルールだけを返す。
    /// 同じプリセット由来のルールが残っていれば（ユーザーが編集済みでも）再追加しない。
    func rulesToAdd(to existing: [BlockingRule], now: Date = Date()) -> [BlockingRule] {
        makeRules(now: now).filter { candidate in
            !existing.contains { $0.presetID == candidate.presetID || $0.hasSameCondition(as: candidate) }
        }
    }

    func isFullyAdded(in existing: [BlockingRule]) -> Bool {
        rulesToAdd(to: existing).isEmpty
    }
}

extension Preset {
    static let youtubeShorts = Preset(
        id: "youtube-shorts",
        title: String(localized: "YouTube ショート"),
        summary: String(localized: "ショート動画の再生画面だけをブロックします。通常動画・検索・登録チャンネルはそのまま使えます。"),
        blockedDescription: [String(localized: "youtube.com とサブドメイン（www / m など）の /shorts 以下")],
        notes: [
            String(localized: "ショートの動画が通常の再生画面（/watch?v=...）で開かれた場合は、URL だけでは区別できないためブロックされません。"),
            String(localized: "YouTube 公式アプリには作用しません。"),
        ],
        templates: [
            .init(presetID: "youtube-shorts/shorts", name: String(localized: "YouTube ショート"), host: "youtube.com", path: "/shorts"),
        ],
        adapterID: "youtube",
        adapterDescription: String(localized: "ショートのタブ、ホームのショート棚、検索結果・関連動画のショートへのリンクを非表示にします（「Short Blocker サイト内ガード」の設定が必要）。")
    )

    static let xExplore = Preset(
        id: "x-explore",
        title: String(localized: "X の「話題を検索」"),
        summary: String(localized: "ホーム・通知・個別の投稿は使いつつ、/explore 以下だけをブロックします。"),
        blockedDescription: [String(localized: "x.com とサブドメインの /explore 以下"), String(localized: "twitter.com とサブドメインの /explore 以下")],
        notes: [],
        templates: [
            .init(presetID: "x-explore/x.com", name: String(localized: "X 話題を検索"), host: "x.com", path: "/explore", caseInsensitivePath: true),
            .init(presetID: "x-explore/twitter.com", name: String(localized: "X 話題を検索（twitter.com）"), host: "twitter.com", path: "/explore", caseInsensitivePath: true),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    static let instagramReels = Preset(
        id: "instagram-reels",
        title: String(localized: "Instagram リール"),
        summary: String(localized: "リールだけをブロックします。フィード・ストーリーズ・DM はそのまま使えます。"),
        blockedDescription: [
            String(localized: "instagram.com とサブドメインの /reels 以下（リールのタブ）"),
            String(localized: "instagram.com とサブドメインの /reel 以下（個別のリール）"),
        ],
        notes: [String(localized: "フィードに流れてくるリールは、URL が変わらないためブロックされません。")],
        templates: [
            .init(presetID: "instagram-reels/reels", name: String(localized: "Instagram リール"), host: "instagram.com", path: "/reels"),
            .init(presetID: "instagram-reels/reel", name: String(localized: "Instagram リール（個別）"), host: "instagram.com", path: "/reel"),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    static let facebookReels = Preset(
        id: "facebook-reels",
        title: String(localized: "Facebook リール"),
        summary: String(localized: "リールだけをブロックします。フィードやグループはそのまま使えます。"),
        blockedDescription: [
            String(localized: "facebook.com とサブドメインの /reel 以下"),
            String(localized: "facebook.com とサブドメインの /reels 以下"),
        ],
        notes: [String(localized: "フィードに流れてくるリールは、URL が変わらないためブロックされません。")],
        templates: [
            .init(presetID: "facebook-reels/reel", name: String(localized: "Facebook リール"), host: "facebook.com", path: "/reel"),
            .init(presetID: "facebook-reels/reels", name: String(localized: "Facebook リール（一覧）"), host: "facebook.com", path: "/reels"),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    static let tiktok = Preset(
        id: "tiktok",
        title: String(localized: "TikTok（サイト全体）"),
        summary: String(localized: "サイト全体がショート動画のため、tiktok.com をまるごとブロックします。"),
        blockedDescription: [String(localized: "tiktok.com とサブドメインのすべてのページ")],
        notes: [String(localized: "TikTok 公式アプリには作用しません。")],
        templates: [
            .init(presetID: "tiktok/all", name: "TikTok", host: "tiktok.com", path: "/"),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    static let instagramExplore = Preset(
        id: "instagram-explore",
        title: String(localized: "Instagram の発見タブ"),
        summary: String(localized: "おすすめが並ぶ発見タブだけをブロックします。"),
        blockedDescription: [String(localized: "instagram.com とサブドメインの /explore 以下")],
        notes: [],
        templates: [
            .init(presetID: "instagram-explore/explore", name: String(localized: "Instagram 発見"), host: "instagram.com", path: "/explore"),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    static let redditFeeds = Preset(
        id: "reddit-feeds",
        title: String(localized: "Reddit の r/all・r/popular"),
        summary: String(localized: "個別のコミュニティは使いつつ、全体フィードだけをブロックします。"),
        blockedDescription: [String(localized: "reddit.com とサブドメインの /r/all 以下"), String(localized: "reddit.com とサブドメインの /r/popular 以下")],
        notes: [],
        templates: [
            .init(presetID: "reddit-feeds/all", name: "Reddit r/all", host: "reddit.com", path: "/r/all", caseInsensitivePath: true),
            .init(presetID: "reddit-feeds/popular", name: "Reddit r/popular", host: "reddit.com", path: "/r/popular", caseInsensitivePath: true),
        ],
        adapterID: nil,
        adapterDescription: nil
    )

    /// ショート動画を先に、そのほかのおすすめフィードを後に並べる。
    static let all: [Preset] = [.youtubeShorts, .instagramReels, .facebookReels, .tiktok, .instagramExplore, .xExplore, .redditFeeds]
}
