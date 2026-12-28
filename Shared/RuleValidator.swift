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

    static func normalizeHost(_ raw: String) -> Result<String, RuleValidationIssue> {
        func fail(_ message: String) -> Result<String, RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .host, message: message))
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fail("ホスト名を入力してください。") }
        if trimmed.contains("://") || trimmed.contains("/") {
            return fail("ホスト名のみを入力してください（スキームやパスは含めません）。")
        }
        if trimmed.contains("@") { return fail("ユーザー情報付きのホストは登録できません。") }
        if trimmed.contains(":") { return fail("ポート番号付きのホストは登録できません。") }
        if trimmed.hasPrefix("*.") {
            return fail("ワイルドカードは使えません。「サブドメインを含める」を利用してください。")
        }
        if trimmed.hasSuffix(".") { return fail("末尾がドットのホスト名には対応していません。") }

        guard let host = HostNormalizer.asciiHost(trimmed) else {
            return fail("ホスト名に使用できない文字が含まれています。")
        }
        guard host.utf8.count <= 253 else { return fail("ホスト名が長すぎます。") }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        for label in labels {
            let valid = !label.isEmpty
                && label.utf8.count <= 63
                && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { byte in
                    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                        || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                        || byte == UInt8(ascii: "-")
                }
            if !valid { return fail("ホスト名の形式が正しくありません（例: youtube.com）。") }
        }
        return .success(host)
    }

    static func normalizePath(_ raw: String, match: PathMatch) -> Result<String, RuleValidationIssue> {
        func fail(_ message: String) -> Result<String, RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .path, message: message))
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return fail("パスは / から始めてください（例: /shorts）。") }
        if trimmed.contains("?") || trimmed.contains("#") {
            return fail("クエリ（?）やフラグメント（#）は条件に指定できません。")
        }
        if trimmed.contains("\\") { return fail("パスにバックスラッシュは使えません。") }

        var path = PathEncoding.encode(trimmed)
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains(where: { PathEncoding.dotSegmentKind(String($0)) != nil }) {
            return fail("「.」や「..」だけの区切りを含むパスは登録できません。")
        }
        if match == .subtree {
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        }
        guard path.utf8.count <= maxPathLength else { return fail("パスが長すぎます。") }
        return .success(path)
    }

    /// 貼り付けられた URL からホストとパスを取り出す。スキーム省略時は https とみなす。
    static func extract(fromURL raw: String) -> Result<(host: String, path: String), RuleValidationIssue> {
        func fail(_ message: String) -> Result<(host: String, path: String), RuleValidationIssue> {
            .failure(RuleValidationIssue(field: .url, message: message))
        }

        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return fail("URL を入力してください。") }
        if !text.contains("://") { text = "https://" + text }

        switch ParsedURL.parse(text) {
        case .failure(.unsupportedScheme):
            return fail("http または https の URL のみ登録できます。")
        case .failure:
            return fail("URL として解釈できません。")
        case .success(let url):
            if url.hasUserInfo { return fail("ユーザー情報（user@）付きの URL は登録できません。") }
            if url.port != nil { return fail("標準以外のポートを指定した URL は登録できません。") }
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
        result.rules = try configuration.rules.map(normalized)
        for (index, rule) in result.rules.enumerated() {
            if result.rules[..<index].contains(where: { $0.hasSameCondition(as: rule) }) {
                throw RuleValidationError(issues: [
                    RuleValidationIssue(field: .general, message: "同じ条件のルールがすでに登録されています（\(rule.host)\(rule.path)）。")
                ])
            }
        }
        var seen = Set<String>()
        result.enabledAdapters = configuration.enabledAdapters.filter { seen.insert($0).inserted }
        return result
    }
}
