import XCTest

final class RuleMatcherTests: XCTestCase {
    func testSharedFixtures() throws {
        for group in try MatchingFixtures.load().groups {
            for testCase in group.cases {
                let blocked: Bool
                switch RuleMatcher.evaluate(testCase.url, rules: [group.blockingRule]) {
                case .success(let evaluation): blocked = evaluation.verdict == .block
                case .failure: blocked = false
                }
                XCTAssertEqual(blocked, testCase.expectsBlock, "\(group.name): \(testCase.url)")
            }
        }
    }

    func testAnyEnabledRuleBlocks() throws {
        var disabled = BlockingRule(host: "x.com", path: "/explore")
        disabled.isEnabled = false
        let rules = [youtubeShortsRule, disabled]

        let shorts = try RuleMatcher.evaluate("https://m.youtube.com/shorts/abc", rules: rules).get()
        XCTAssertEqual(shorts.matchedRules.map(\.id), [youtubeShortsRule.id])
        XCTAssertEqual(try RuleMatcher.evaluate("https://x.com/explore", rules: rules).get().verdict, .allow)
    }

    func testGloballyDisabledConfigurationAllowsEverything() throws {
        var configuration = RuleConfiguration.empty
        configuration.rules = [youtubeShortsRule]
        XCTAssertEqual(try RuleMatcher.evaluate("https://youtube.com/shorts", configuration: configuration).get().verdict, .block)
        configuration.isEnabled = false
        XCTAssertEqual(try RuleMatcher.evaluate("https://youtube.com/shorts", configuration: configuration).get().verdict, .allow)
    }

    func testParseNormalizesURL() throws {
        let url = try ParsedURL.parse("  HTTPS://User:Pass@WWW.Example.COM:443/a/./b/../c d?q=/x#/y  ").get()
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.example.com")
        XCTAssertNil(url.port)
        XCTAssertEqual(url.path, "/a/c%20d")
        XCTAssertTrue(url.hasUserInfo)

        XCTAssertEqual(try ParsedURL.parse("http://example.com:8080").get().port, 8080)
        XCTAssertEqual(try ParsedURL.parse("http://example.com").get().path, "/")
        XCTAssertEqual(try ParsedURL.parse("https://example.com/a/b/..").get().path, "/a/")
        XCTAssertEqual(try ParsedURL.parse("https://example.com/../..").get().path, "/")
    }

    func testParseRejectsUnsupportedInput() {
        XCTAssertEqual(ParsedURL.parse(""), .failure(.empty))
        XCTAssertEqual(ParsedURL.parse("ftp://example.com/"), .failure(.unsupportedScheme))
        XCTAssertEqual(ParsedURL.parse("example.com/shorts"), .failure(.invalid))
        XCTAssertEqual(ParsedURL.parse("https:///"), .failure(.invalid))
        XCTAssertEqual(ParsedURL.parse("https://[::1]/"), .failure(.invalid))
        XCTAssertEqual(ParsedURL.parse("https://example.com:99999/"), .failure(.invalid))
        XCTAssertEqual(ParsedURL.parse("https://exa mple.com/"), .failure(.invalid))
    }
}
