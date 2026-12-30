import Foundation

enum RuleField: String, Sendable {
    case url
    case host
    case path
    case general
}

struct RuleValidationIssue: Error, Equatable, Sendable {
    let field: RuleField
    let message: String
}

struct RuleValidationError: LocalizedError, Equatable {
    let issues: [RuleValidationIssue]

    var errorDescription: String? {
        issues.map(\.message).joined(separator: "\n")
    }
}

/// ルール入力の検証と正規化（仕様書 4.2）。
enum RuleValidator {
    static let maxPathLength = 1024
    static let maxNameLength = 100
    /// ルールの上限。Web Extension 側（matcher.js の MAX_RULES）はこれ以上の件数を受け取れる必要がある。
    static let maxRules = 500
    static let maxAdapters = 20

    static func normalizeHost(_ raw: String) -> Result<String, RuleValidationIssue> {
        func fail(_ message: String) -> Result<String, RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .host, message: message))
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fail(String(localized: "サイト名を入力してください（例: youtube.com）。")) }
        if trimmed.contains("://") || trimmed.contains("/") {
            return fail(String(localized: "サイト名だけを入力してください（例: youtube.com）。https:// や / 以降は不要です。"))
        }
        if trimmed.contains("@") { return fail(String(localized: "「@」を含むアドレスは登録できません。")) }
        if trimmed.contains(":") { return fail(String(localized: "「:8080」のような番号付きのアドレスは登録できません。")) }
        if trimmed.hasPrefix("*.") {
            return fail(String(localized: "「*.」は使えません。「www. や m. が付いたアドレスも対象にする」をオンにしてください。"))
        }
        if trimmed.hasSuffix(".") { return fail(String(localized: "末尾の「.」を削除してください。")) }

        guard let host = HostNormalizer.asciiHost(trimmed) else {
            return fail(String(localized: "サイト名に使えない文字が含まれています（例: youtube.com）。"))
        }
        guard host.utf8.count <= 253 else { return fail(String(localized: "サイト名が長すぎます。")) }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        // ドットのない名前（com や me など）を許すと、サブドメイン込みで無関係なサイトまで対象になる。
        guard labels.count >= 2 else { return fail(String(localized: "サイト名は youtube.com のように「.」を含む形で入力してください。")) }
        for label in labels {
            let valid = !label.isEmpty
                && label.utf8.count <= 63
                && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { byte in
                    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                        || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                        || byte == UInt8(ascii: "-")
                }
            if !valid { return fail(String(localized: "サイト名の形式が正しくありません（例: youtube.com）。")) }
        }
        return .success(host)
    }

    static func normalizePath(_ raw: String, match: PathMatch) -> Result<String, RuleValidationIssue> {
        func fail(_ message: String) -> Result<String, RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .path, message: message))
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return fail(String(localized: "ページの場所は / から始めてください（例: /shorts）。")) }
        if trimmed.contains("?") || trimmed.contains("#") {
            return fail(String(localized: "「?」や「#」より後ろは指定できません。その手前までを入力してください。"))
        }
        if trimmed.contains("\\") { return fail(String(localized: "「\\」は使えません。「/」で区切ってください。")) }

        var path = PathEncoding.encode(trimmed)
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains(where: { PathEncoding.dotSegmentKind(String($0)) != nil }) {
            return fail(String(localized: "「/./」や「/../」を含む場所は登録できません。"))
        }
        if match == .subtree {
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        }
        guard path.utf8.count <= maxPathLength else { return fail(String(localized: "ページの場所が長すぎます。")) }
        return .success(path)
    }

    /// 貼り付けられた URL からホストとパスを取り出す。スキーム省略時は https とみなす。
    static func extract(fromURL raw: String) -> Result<(host: String, path: String), RuleValidationIssue> {
        func fail(_ message: String) -> Result<(host: String, path: String), RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .url, message: message))
        }

        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return fail(String(localized: "URL を入力してください。")) }
        if text.utf8.count > 4096 { return fail(String(localized: "URL が長すぎます。")) }

        switch ParsedURL.parseAssumingHTTPS(text) {
        case .failure(.unsupportedScheme):
            return fail(String(localized: "http または https の URL のみ登録できます。"))
        case .failure:
            return fail(String(localized: "URL として解釈できません。"))
        case .success(let url):
            if url.hasUserInfo { return fail(String(localized: "「@」を含むアドレスは登録できません。")) }
            if url.port != nil { return fail(String(localized: "「:8080」のような番号付きのアドレスは登録できません。")) }
            switch normalizeHost(url.host) {
            case .failure(let issue):
                return fail(issue.message)
            case .success(let host):
                return .success((host, url.path))
            }
        }
    }

    /// ルールを検証し、正規化した値を返す。問題があれば項目別のエラーを投げる。
    static func normalized(_ rule: BlockingRule) throws -> BlockingRule {
        var issues: [RuleValidationIssue] = []
        var result = rule
        result.name = String(rule.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))

        switch normalizeHost(rule.host) {
        case .success(let host): result.host = host
        case .failure(let issue): issues.append(issue)
        }
        switch normalizePath(rule.path, match: rule.match) {
        case .success(let path): result.path = path
        case .failure(let issue): issues.append(issue)
        }
        guard issues.isEmpty else { throw RuleValidationError(issues: issues) }
        return result
    }

    /// 設定全体を検証・正規化する。同じ条件のルールの重複は許可しない。
    static func normalized(_ configuration: RuleConfiguration) throws -> RuleConfiguration {
        var result = configuration
        guard configuration.rules.count <= maxRules else {
            throw RuleValidationError(issues: [
                RuleValidationIssue(field: .general, message: String(localized: "ルールは \(maxRules) 件までです。使っていないルールを削除してください。"))
            ])
        }
        result.rules = try configuration.rules.map(normalized)
        for (index, rule) in result.rules.enumerated() {
            if result.rules[..<index].contains(where: { $0.hasSameCondition(as: rule) }) {
                throw RuleValidationError(issues: [
                    RuleValidationIssue(field: .general, message: String(localized: "このルールはすでに登録されています（\(rule.host)\(rule.path)）。一覧で有効になっているか確認してください。"))
                ])
            }
        }
        var seen = Set<String>()
        result.enabledAdapters = Array(
            configuration.enabledAdapters
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.utf8.count <= 64 && seen.insert($0).inserted }
                .prefix(maxAdapters)
        )
        return result
    }
}
