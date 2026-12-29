import Foundation

/// URL パスのパーセントエンコード（WHATWG URL の path percent-encode set 相当）。
/// 既存の `%XX` は保持し、復号しない。
enum PathEncoding {
    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    static func needsEncoding(_ byte: UInt8) -> Bool {
        if byte <= 0x20 || byte >= 0x7F { return true }
        switch byte {
        case UInt8(ascii: "\""), UInt8(ascii: "#"), UInt8(ascii: "<"), UInt8(ascii: ">"),
             UInt8(ascii: "?"), UInt8(ascii: "^"), UInt8(ascii: "`"), UInt8(ascii: "{"), UInt8(ascii: "}"):
            return true
        default:
            return false
        }
    }

    static func encode(_ path: String) -> String {
        var out = [UInt8]()
        out.reserveCapacity(path.utf8.count)
        for byte in path.utf8 {
            if needsEncoding(byte) {
                out.append(UInt8(ascii: "%"))
                out.append(hexDigits[Int(byte >> 4)])
                out.append(hexDigits[Int(byte & 0x0F)])
            } else {
                out.append(byte)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `.` / `..` およびそのパーセントエンコード表現かどうか。
    static func dotSegmentKind(_ segment: String) -> DotSegment? {
        let lowered = segment.lowercased().replacingOccurrences(of: "%2e", with: ".")
        switch lowered {
        case ".": return .single
        case "..": return .double
        default: return nil
        }
    }

    enum DotSegment { case single, double }

    /// ドットセグメントを解決する（ブラウザの URL 正規化と同じ結果になるようにする）。
    static func removeDotSegments(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var output: [String] = []
        for (index, segment) in segments.enumerated() {
            let isLast = index == segments.count - 1
            switch dotSegmentKind(segment) {
            case .double:
                if !output.isEmpty { output.removeLast() }
                if isLast { output.append("") }
            case .single:
                if isLast { output.append("") }
            case nil:
                output.append(segment)
            }
        }
        return "/" + output.joined(separator: "/")
    }
}

/// 判定に必要な部分だけを取り出した HTTP/HTTPS の URL。
/// Safari（WHATWG URL）の解釈に合わせるため、Foundation の URL 解析には依存しない。
struct ParsedURL: Equatable, Sendable {
    enum ParseError: Error, Equatable {
        case empty
        case unsupportedScheme
        case invalid
    }

    let scheme: String
    /// 小文字化・IDNA（ASCII）変換済みのホスト名。
    let host: String
    /// スキームのデフォルトポート以外が指定されている場合のみ値を持つ。
    let port: Int?
    /// パーセントエンコード・ドットセグメント解決済みのパス。クエリとフラグメントは含まない。
    let path: String
    let hasUserInfo: Bool

    /// スキームがなければ https とみなして解釈する（貼り付けられた `youtube.com/shorts` などのため）。
    /// クエリの中に `://` を含むだけの入力を、スキーム付きと誤認しない。
    static func parseAssumingHTTPS(_ input: String) -> Result<ParsedURL, ParseError> {
        parse(hasScheme(input) ? input : "https://" + input.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 先頭が `scheme:/` または `scheme:\` の形かどうか。`host:8080/path` はスキーム付きとみなさない。
    static func hasScheme(_ input: String) -> Bool {
        let scalars = Array(input.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars)
        guard let colon = scalars.firstIndex(of: ":"), colon > 0, colon + 1 < scalars.count else { return false }
        guard isSchemeName(scalars[..<colon]) else { return false }
        return scalars[colon + 1] == "/" || scalars[colon + 1] == "\\"
    }

    private static func isSchemeName(_ scalars: ArraySlice<Unicode.Scalar>) -> Bool {
        guard let first = scalars.first, isASCIILetter(first) else { return false }
        return scalars.allSatisfy { isASCIILetter($0) || ("0"..."9").contains($0) || $0 == "+" || $0 == "-" || $0 == "." }
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    /// 解析は Unicode スカラー単位で行う。Character 単位だと、CRLF（1 文字扱い）や
    /// 区切り文字に結合文字が続く場合を取りこぼし、ブラウザと解釈がずれる。
    static func parse(_ input: String) -> Result<ParsedURL, ParseError> {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let text = Array(trimmed.unicodeScalars).filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
        guard !text.isEmpty else { return .failure(.empty) }

        guard let colon = text.firstIndex(of: ":") else { return .failure(.invalid) }
        guard isSchemeName(text[..<colon]) else { return .failure(.invalid) }
        let scheme = String(String.UnicodeScalarView(text[..<colon])).lowercased()
        guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme) }

        var rest = text[(colon + 1)...]
        while let head = rest.first, head == "/" || head == "\\" { rest = rest.dropFirst() }

        let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        var authority = rest[..<authorityEnd]
        let remainder = rest[authorityEnd...]

        var hasUserInfo = false
        if let at = authority.lastIndex(of: "@") {
            hasUserInfo = true
            authority = authority[(at + 1)...]
        }

        var port: Int?
        if let portColon = authority.lastIndex(of: ":") {
            let portText = authority[(portColon + 1)...]
            guard portText.allSatisfy({ ("0"..."9").contains($0) }) else { return .failure(.invalid) }
            if !portText.isEmpty {
                guard let value = Int(String(String.UnicodeScalarView(portText))), value <= 65535 else { return .failure(.invalid) }
                port = value
            }
            authority = authority[..<portColon]
        }
        if port == (scheme == "https" ? 443 : 80) { port = nil }

        guard let host = HostNormalizer.asciiHost(String(String.UnicodeScalarView(authority))) else { return .failure(.invalid) }

        let pathEnd = remainder.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? remainder.endIndex
        var path = String(String.UnicodeScalarView(remainder[..<pathEnd])).replacingOccurrences(of: "\\", with: "/")
        if path.isEmpty { path = "/" }
        path = PathEncoding.removeDotSegments(PathEncoding.encode(path))

        return .success(ParsedURL(scheme: scheme, host: host, port: port, path: path, hasUserInfo: hasUserInfo))
    }
}

/// ホスト名の小文字化と IDNA（ASCII 表現）への変換。
enum HostNormalizer {
    private static let forbidden = CharacterSet(charactersIn: " #/<>?@[\\]^|%:")
        .union(.whitespacesAndNewlines)
        .union(.controlCharacters)

    /// IDNA が無視する文字（ソフトハイフンなど）。ブラウザは取り除いてから比較する。
    private static let ignored: Set<Unicode.Scalar> = ["\u{00AD}", "\u{034F}", "\u{200B}", "\u{2060}", "\u{FEFF}"]

    /// 変換できない、またはホストとして不正な文字を含む場合は nil。末尾ドットは保持する。
    /// ブラウザと同じく、ホスト中の `%XX` は復号してから扱う（`youtube%2Ecom` は `youtube.com`）。
    static func asciiHost(_ raw: String) -> String? {
        var text = raw
        if text.contains("%") {
            guard let decoded = text.removingPercentEncoding else { return nil }
            text = decoded
        }
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !ignored.contains($0) }))
        guard !text.isEmpty, text.rangeOfCharacter(from: forbidden) == nil else { return nil }

        var host = text.lowercased()
        if !host.unicodeScalars.allSatisfy(\.isASCII) {
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            guard let encoded = components.encodedHost?.lowercased(),
                  !encoded.isEmpty,
                  encoded.unicodeScalars.allSatisfy(\.isASCII),
                  !encoded.contains("%")
            else { return nil }
            host = encoded
        }
        return looksLikeNonCanonicalIPv4(host) ? nil : host
    }

    /// ブラウザは最後のラベルが数値のホストを IPv4 として解釈し、`1.2.3` を `1.2.0.3` のように書き換える。
    /// その変換は再現せず、正規形（10 進 4 組）以外は「解釈できない」として扱う。
    private static func looksLikeNonCanonicalIPv4(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last(where: { !$0.isEmpty }) else { return false }
        let isNumeric = last.allSatisfy(\.isNumber) || last.hasPrefix("0x")
        guard isNumeric else { return false }
        let canonical = labels.count == 4 && labels.allSatisfy { label in
            guard let value = Int(label), value <= 255 else { return false }
            return String(value) == label
        }
        return !canonical
    }
}

/// URL とルールの論理判定（仕様書 4.3）。Safari の実際の遮断とは別に、アプリ内のプレビューで使う。
enum RuleMatcher {
    static func hostMatches(_ rule: BlockingRule, hostname: String) -> Bool {
        if hostname == rule.host { return true }
        return rule.includeSubdomains && hostname.hasSuffix("." + rule.host)
    }

    static func pathMatches(_ rule: BlockingRule, pathname rawPathname: String) -> Bool {
        let path = rule.caseInsensitivePath ? rule.path.lowercased() : rule.path
        let pathname = rule.caseInsensitivePath ? rawPathname.lowercased() : rawPathname
        switch rule.match {
        case .exact:
            return pathname == path
        case .subtree:
            if path == "/" { return true }
            return pathname == path || pathname.hasPrefix(path + "/")
        }
    }

    /// 非標準ポートの URL はルールの対象外（一致しない）。
    static func matches(_ rule: BlockingRule, _ url: ParsedURL) -> Bool {
        url.port == nil
            && hostMatches(rule, hostname: url.host)
            && pathMatches(rule, pathname: url.path)
    }

    enum Verdict: Equatable {
        case block
        case allow
    }

    struct Evaluation: Equatable {
        let url: ParsedURL
        /// 一致した有効なルール。空なら ALLOW。
        let matchedRules: [BlockingRule]
        var verdict: Verdict { matchedRules.isEmpty ? .allow : .block }
    }

    /// 有効なルールのうち一つでも一致すれば BLOCK。
    /// スキームが省略されていれば https とみなす（ルール作成時の取り出しと同じ扱い）。
    static func evaluate(_ urlString: String, rules: [BlockingRule]) -> Result<Evaluation, ParsedURL.ParseError> {
        ParsedURL.parseAssumingHTTPS(urlString).map { url in
            Evaluation(url: url, matchedRules: rules.filter { $0.isEnabled && matches($0, url) })
        }
    }

    static func evaluate(_ urlString: String, configuration: RuleConfiguration) -> Result<Evaluation, ParsedURL.ParseError> {
        evaluate(urlString, rules: configuration.activeRules)
    }
}
