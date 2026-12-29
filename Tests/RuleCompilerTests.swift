import WebKit
import XCTest

final class RuleCompilerTests: XCTestCase {
    func testSpecExampleFilters() throws {
        let exactHost = BlockingRule(host: "www.youtube.com", includeSubdomains: false, path: "/shorts", match: .subtree)
        XCTAssertEqual(try RuleCompiler.urlFilters(for: exactHost), [
            #"^https?://([^/?#]*@)?www\.youtube\.com/shorts$"#,
            #"^https?://([^/?#]*@)?www\.youtube\.com/shorts[/?#]"#,
        ])

        XCTAssertEqual(try RuleCompiler.urlFilters(for: youtubeShortsRule), [
            #"^https?://([^/?#]*@)?([^/?#@:]+\.)?youtube\.com/shorts$"#,
            #"^https?://([^/?#]*@)?([^/?#@:]+\.)?youtube\.com/shorts[/?#]"#,
        ])

        let exactPath = BlockingRule(host: "example.com", includeSubdomains: false, path: "/feed", match: .exact)
        XCTAssertEqual(try RuleCompiler.urlFilters(for: exactPath), [
            #"^https?://([^/?#]*@)?example\.com/feed$"#,
            #"^https?://([^/?#]*@)?example\.com/feed[?#]"#,
        ])

        let root = BlockingRule(host: "example.com", includeSubdomains: false, path: "/", match: .subtree)
        XCTAssertEqual(try RuleCompiler.urlFilters(for: root), [#"^https?://([^/?#]*@)?example\.com/"#])
    }

    func testMetaCharactersAreEscaped() throws {
        let rule = BlockingRule(host: "example.com", includeSubdomains: false, path: "/a.b+c(1)/$x[y]{z}|^*?", match: .exact)
        XCTAssertEqual(
            try RuleCompiler.urlFilters(for: rule).first,
            #"^https?://([^/?#]*@)?example\.com/a\.b\+c\(1\)/\$x\[y\]\{z\}\|\^\*\?$"#
        )
    }

    func testCompiledJSONStructure() throws {
        var configuration = RuleConfiguration.empty
        configuration.rules = [youtubeShortsRule, BlockingRule(host: "x.com", path: "/explore", isEnabled: false)]

        let data = try RuleCompiler.compile(configuration)
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(entries.count, 2, "無効なルールは含めない")
        for entry in entries {
            let trigger = try XCTUnwrap(entry["trigger"] as? [String: Any])
            XCTAssertEqual(trigger["resource-type"] as? [String], ["top-document"])
            XCTAssertEqual(trigger["url-filter-is-case-sensitive"] as? Bool, true)
            XCTAssertEqual((entry["action"] as? [String: String])?["type"], "block")
        }
    }

    func testDisabledOrEmptyConfigurationCompilesToPlaceholderOnly() throws {
        var configuration = RuleConfiguration.empty
        configuration.rules = [youtubeShortsRule]
        configuration.isEnabled = false

        for candidate in [configuration, .empty] {
            let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: RuleCompiler.compile(candidate)) as? [[String: Any]])
            XCTAssertEqual(entries.count, 1)
            XCTAssertEqual((entries[0]["trigger"] as? [String: Any])?["url-filter"] as? String, RuleCompiler.placeholderFilter)
        }
    }

    func testNonASCIIRuleIsRejected() {
        let rule = BlockingRule(host: "example.com", path: "/カテゴリ")
        XCTAssertThrowsError(try RuleCompiler.urlFilters(for: rule))
    }

    func testStructureValidationRejectsBrokenData() {
        XCTAssertThrowsError(try RuleCompiler.validateStructure(Data("[]".utf8)))
        XCTAssertThrowsError(try RuleCompiler.validateStructure(Data("{}".utf8)))
        XCTAssertThrowsError(try RuleCompiler.validateStructure(Data("[{\"trigger\":{}}]".utf8)))
        XCTAssertThrowsError(try RuleCompiler.validateStructure(Data("[{\"trigger\":{\"url-filter\":\"a\"".utf8)))
    }

    /// 生成した正規表現が、判定器と同じ結果になること（一般的な正規表現エンジンでの確認）。
    func testFiltersAgreeWithSharedFixtures() throws {
        for group in try MatchingFixtures.load().groups {
            // この確認が示すのは「コンパイラと判定器が同じ結果になること」まで。
            // WebKit が実際にそのとおり遮断することは WebKitBlockingTests で確認する。
            let rule = group.blockingRule
            let options: NSRegularExpression.Options = rule.caseInsensitivePath ? [.caseInsensitive] : []
            let expressions = try RuleCompiler.urlFilters(for: rule).map { try NSRegularExpression(pattern: $0, options: options) }
            for testCase in group.cases {
                guard let canonical = canonicalURLString(testCase.url) else {
                    XCTAssertFalse(testCase.expectsBlock, "解釈できない URL は ALLOW のはず: \(testCase.url)")
                    continue
                }
                let range = NSRange(canonical.startIndex..., in: canonical)
                let blocked = expressions.contains { $0.firstMatch(in: canonical, range: range) != nil }
                XCTAssertEqual(blocked, testCase.expectsBlock, "\(group.name): \(testCase.url) → \(canonical)")
            }
        }
    }

    /// 生成した JSON を、実際の WebKit のコンテンツブロッカーコンパイラが受理すること。
    /// 正規表現の対応範囲と top-document の受理を確認する（実機 Safari での遮断確認の代わりにはならない）。
    @MainActor
    func testWebKitAcceptsCompiledRules() async throws {
        var configuration = RuleConfiguration.empty
        configuration.rules = try MatchingFixtures.load().groups.map(\.blockingRule) + [
            youtubeShortsRule,
            BlockingRule(host: "example.com", includeSubdomains: false, path: "/a.b+c(1)/$x[y]{z}|^*?", match: .exact),
        ]

        for candidate in [configuration, .empty] {
            let json = try XCTUnwrap(String(data: RuleCompiler.compile(candidate), encoding: .utf8))
            let identifier = "ShortBlockTests-\(UUID().uuidString)"
            let store = try XCTUnwrap(WKContentRuleListStore.default())
            let list = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
            XCTAssertNotNil(list)
            try await store.removeContentRuleList(forIdentifier: identifier)
        }
    }

    /// Safari がコンテンツブロッカーに渡す形（正規化済みの URL 文字列）を組み立てる。
    private func canonicalURLString(_ raw: String) -> String? {
        guard case .success(let url) = ParsedURL.parse(raw) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let afterScheme = trimmed.range(of: "://").map { trimmed[$0.upperBound...] } ?? Substring(trimmed)
        let suffix = afterScheme.firstIndex(where: { $0 == "?" || $0 == "#" }).map { String(afterScheme[$0...]) } ?? ""
        let port = url.port.map { ":\($0)" } ?? ""
        let userInfo = url.hasUserInfo ? "user@" : ""
        return "\(url.scheme)://\(userInfo)\(url.host)\(port)\(url.path)\(suffix)"
    }
}
