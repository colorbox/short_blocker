import Foundation

/// ルールを Safari Content Blocker の JSON にコンパイルする（仕様書 6.1）。
enum RuleCompiler {
    enum CompileError: LocalizedError, Equatable {
        case nonASCII(String)
        case invalidStructure(String)

        var errorDescription: String? {
            switch self {
            case .nonASCII(let value):
                return String(localized: "ルールに ASCII 以外の文字が残っています: \(value)")
            case .invalidStructure(let reason):
                return String(localized: "生成したルールの構造が不正です: \(reason)")
            }
        }
    }

    /// Safari は空のルール一覧を受理しないため、全体無効時は実在しないホストだけを対象にしたルールを置く。
    static let placeholderFilter = #"^https?://shortblock-placeholder\.invalid/"#

    private static let regexMetaCharacters = Set(#"\.*+?()[]{}^$|"#)

    /// 入力値を正規表現の構文として解釈させないためのエスケープ。
    static func escapeRegex(_ literal: String) -> String {
        var out = ""
        for character in literal {
            if regexMetaCharacters.contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// 1 件のルールに対応する url-filter（JSON エンコード前の正規表現）。
    /// WebKit が対応する正規表現の部分集合だけを使う（選言・先読みなどは使わない）。
    static func urlFilters(for rule: BlockingRule) throws -> [String] {
        guard rule.host.unicodeScalars.allSatisfy(\.isASCII) else { throw CompileError.nonASCII(rule.host) }
        guard rule.path.unicodeScalars.allSatisfy(\.isASCII) else { throw CompileError.nonASCII(rule.path) }

        // サブドメイン部分は、論理判定（末尾一致）が受け入れるものをすべて受け入れる。
        // 文字を [a-z0-9-] に限ると、my_sub.example.com のようなホストだけ Safari で遮断されない。
        let hostPattern = (rule.includeSubdomains ? #"([^/?#@:]+\.)?"# : "") + escapeRegex(rule.host)
        // WebKit は URL のユーザー情報（user@）を残したまま照合するため、それを読み飛ばす。
        // これがないと https://user@host/path の形で遮断をすり抜けられる（WebKitBlockingTests で確認）。
        let prefix = #"^https?://([^/?#]*@)?"# + hostPattern

        switch rule.match {
        case .subtree:
            // ルート以下はホスト配下の全パス。Safari の URL はホスト直後に必ず / を持つ。
            if rule.path == "/" { return [prefix + "/"] }
            let base = prefix + escapeRegex(rule.path)
            return [base + "$", base + "[/?#]"]
        case .exact:
            let base = prefix + escapeRegex(rule.path)
            return [base + "$", base + "[?#]"]
        }
    }

    static func entry(urlFilter: String, caseSensitive: Bool = true) -> [String: Any] {
        [
            "trigger": [
                "url-filter": urlFilter,
                "url-filter-is-case-sensitive": caseSensitive,
                "resource-type": ["top-document"],
            ] as [String: Any],
            "action": ["type": "block"],
        ]
    }

    /// 設定全体を Content Blocker の JSON データにする。一括停止中・有効ルールなしの場合はプレースホルダーのみ。
    static func compile(_ configuration: RuleConfiguration) throws -> Data {
        var entries: [[String: Any]] = []
        var seen = Set<String>()
        for rule in configuration.activeRules {
            let caseSensitive = !rule.caseInsensitivePath
            for filter in try urlFilters(for: rule) where seen.insert("\(caseSensitive)|\(filter)").inserted {
                entries.append(entry(urlFilter: filter, caseSensitive: caseSensitive))
            }
        }
        if entries.isEmpty { entries = [entry(urlFilter: placeholderFilter)] }

        let data = try JSONSerialization.data(
            withJSONObject: entries,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try validateStructure(data)
        return data
    }

    static var placeholderData: Data {
        // 固定の入力なので失敗しない。
        (try? compile(.empty)) ?? Data(#"[{"trigger":{"url-filter":"^https?://shortblock-placeholder\\.invalid/"},"action":{"type":"block"}}]"#.utf8)
    }

    /// Safari に渡す前の JSON 構造検証。
    static func validateStructure(_ data: Data) throws {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CompileError.invalidStructure(String(localized: "トップレベルがオブジェクトの配列ではありません"))
        }
        guard !array.isEmpty else { throw CompileError.invalidStructure(String(localized: "ルールが 1 件もありません")) }
        for item in array {
            guard let trigger = item["trigger"] as? [String: Any],
                  let filter = trigger["url-filter"] as? String, !filter.isEmpty,
                  filter.unicodeScalars.allSatisfy(\.isASCII)
            else { throw CompileError.invalidStructure(String(localized: "trigger.url-filter が不正です")) }
            guard let action = item["action"] as? [String: Any], action["type"] as? String == "block" else {
                throw CompileError.invalidStructure(String(localized: "action.type が不正です"))
            }
        }
    }
}
