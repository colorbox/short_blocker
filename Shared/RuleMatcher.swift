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

    static func parse(_ input: String) -> Result<ParsedURL, ParseError> {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        text.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard !text.isEmpty else { return .failure(.empty) }

        guard let colon = text.firstIndex(of: ":") else { return .failure(.invalid) }
        let scheme = text[..<colon].lowercased()
        guard let first = scheme.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic,
              scheme.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)) || "+-.".unicodeScalars.contains($0)) })
        else { return .failure(.invalid) }
        guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme) }

        var rest = text[text.index(after: colon)...]
        while let head = rest.first, head == "/" || head == "\\" { rest = rest.dropFirst() }

        let authorityEnd = rest.firstIndex(where: { "/\\?#".contains($0) }) ?? rest.endIndex
        var authority = rest[..<authorityEnd]
        let remainder = rest[authorityEnd...]

        var hasUserInfo = false
        if let at = authority.lastIndex(of: "@") {
            hasUserInfo = true
            authority = authority[authority.index(after: at)...]
        }

        var port: Int?
        if let portColon = authority.lastIndex(of: ":") {
            let portText = authority[authority.index(after: portColon)...]
            guard portText.allSatisfy({ $0.isASCII && $0.isNumber }) else { return .failure(.invalid) }
            if !portText.isEmpty {
                guard let value = Int(portText), value <= 65535 else { return .failure(.invalid) }
                port = value
            }
            authority = authority[..<portColon]
        }
        if port == (scheme == "https" ? 443 : 80) { port = nil }

        guard let host = HostNormalizer.asciiHost(String(authority)) else { return .failure(.invalid) }

        let pathEnd = remainder.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? remainder.endIndex
        var path = String(remainder[..<pathEnd]).replacingOccurrences(of: "\\", with: "/")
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

    /// 変換できない、またはホストとして不正な文字を含む場合は nil。末尾ドットは保持する。
    static func asciiHost(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.rangeOfCharacter(from: forbidden) == nil else { return nil }
        let lowered = raw.lowercased()
        if lowered.unicodeScalars.allSatisfy(\.isASCII) { return lowered }

        var components = URLComponents()
        components.scheme = "https"
        components.host = lowered
        guard let encoded = components.encodedHost?.lowercased(),
              !encoded.isEmpty,
              encoded.unicodeScalars.allSatisfy(\.isASCII),
              !encoded.contains("%")
        else { return nil }
        return encoded
    }
}

/// URL とルールの論理判定（仕様書 4.3）。Safari の実際の遮断とは別に、アプリ内のプレビューで使う。
enum RuleMatcher {
    static func hostMatches(_ rule: BlockingRule, hostname: String) -> Bool {
        if hostname == rule.host { return true }
        return rule.includeSubdomains && hostname.hasSuffix("." + rule.host)
    }

    static func pathMatches(_ rule: BlockingRule, pathname: String) -> Bool {
        switch rule.match {
        case .exact:
            return pathname == rule.path
        case .subtree:
            if rule.path == "/" { return true }
            return pathname == rule.path || pathname.hasPrefix(rule.path + "/")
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
    static func evaluate(_ urlString: String, rules: [BlockingRule]) -> Result<Evaluation, ParsedURL.ParseError> {
        ParsedURL.parse(urlString).map { url in
            Evaluation(url: url, matchedRules: rules.filter { $0.isEnabled && matches($0, url) })
        }
    }

    static func evaluate(_ urlString: String, configuration: RuleConfiguration) -> Result<Evaluation, ParsedURL.ParseError> {
        evaluate(urlString, rules: configuration.activeRules)
    }
}
