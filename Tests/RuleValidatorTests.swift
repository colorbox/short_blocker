import XCTest

final class RuleValidatorTests: XCTestCase {
    func testHostNormalization() throws {
        XCTAssertEqual(try RuleValidator.normalizeHost("  YouTube.COM ").get(), "youtube.com")
        XCTAssertEqual(try RuleValidator.normalizeHost("日本語.jp").get(), "xn--wgv71a119e.jp")
        XCTAssertEqual(try RuleValidator.normalizeHost("sub-1.example.co.jp").get(), "sub-1.example.co.jp")
    }

    func testHostRejections() {
        let invalid = [
            "", "https://youtube.com", "youtube.com/shorts", "user@youtube.com", "youtube.com:8080",
            "*.youtube.com", "youtube.com.", "you tube.com", "-bad.com", "bad-.com", "a..b", "a_b.com", "[::1]",
        ]
        for host in invalid {
            guard case .failure(let issue) = RuleValidator.normalizeHost(host) else {
                XCTFail("受理されてしまった: \(host)")
                continue
            }
            XCTAssertEqual(issue.field, .host)
            XCTAssertFalse(issue.message.isEmpty)
        }
    }

    func testPathNormalization() throws {
        XCTAssertEqual(try RuleValidator.normalizePath("/shorts/", match: .subtree).get(), "/shorts")
        XCTAssertEqual(try RuleValidator.normalizePath("/shorts///", match: .subtree).get(), "/shorts")
        XCTAssertEqual(try RuleValidator.normalizePath("/", match: .subtree).get(), "/")
        XCTAssertEqual(try RuleValidator.normalizePath("/shorts/", match: .exact).get(), "/shorts/")
        XCTAssertEqual(try RuleValidator.normalizePath("/Shorts", match: .subtree).get(), "/Shorts")
        XCTAssertEqual(try RuleValidator.normalizePath("/カテゴリ", match: .subtree).get(), "/%E3%82%AB%E3%83%86%E3%82%B4%E3%83%AA")
        XCTAssertEqual(try RuleValidator.normalizePath("/a b", match: .exact).get(), "/a%20b")
        // 既存のパーセントエンコードは復号も大文字化もしない。
        XCTAssertEqual(try RuleValidator.normalizePath("/a%2Fb%2f", match: .exact).get(), "/a%2Fb%2f")
    }

    func testPathRejections() {
        for path in ["", "shorts", "/a?b=1", "/a#b", "/a\\b", "/a/../b", "/a/./b", "/a/%2E%2e", "/" + String(repeating: "a", count: 2000)] {
            guard case .failure(let issue) = RuleValidator.normalizePath(path, match: .subtree) else {
                XCTFail("受理されてしまった: \(path)")
                continue
            }
            XCTAssertEqual(issue.field, .path)
        }
    }

    func testExtractFromURL() throws {
        let full = try RuleValidator.extract(fromURL: "https://WWW.YouTube.com/shorts/abc?x=1#y").get()
        XCTAssertEqual(full.host, "www.youtube.com")
        XCTAssertEqual(full.path, "/shorts/abc")

        let noScheme = try RuleValidator.extract(fromURL: "m.youtube.com/shorts").get()
        XCTAssertEqual(noScheme.host, "m.youtube.com")
        XCTAssertEqual(noScheme.path, "/shorts")

        XCTAssertEqual(try RuleValidator.extract(fromURL: "https://example.com").get().path, "/")
    }

    func testExtractRejectsUnsupportedURLs() {
        for url in ["", "ftp://example.com/a", "https://user:pw@example.com/a", "https://example.com:8443/a", "https://example.com./a", "https://"] {
            guard case .failure(let issue) = RuleValidator.extract(fromURL: url) else {
                XCTFail("受理されてしまった: \(url)")
                continue
            }
            XCTAssertEqual(issue.field, .url)
        }
    }

    func testRuleReportsIssuesPerField() {
        let rule = BlockingRule(host: "bad host", path: "no-slash")
        XCTAssertThrowsError(try RuleValidator.normalized(rule)) { error in
            let fields = (error as? RuleValidationError)?.issues.map(\.field)
            XCTAssertEqual(fields, [.host, .path])
        }
    }

    func testConfigurationRejectsDuplicateConditions() throws {
        var configuration = RuleConfiguration.empty
        configuration.rules = [
            BlockingRule(host: "YouTube.com", path: "/shorts/"),
            BlockingRule(host: "youtube.com", path: "/shorts"),
        ]
        XCTAssertThrowsError(try RuleValidator.normalized(configuration))

        // 一致方式が違えば別の条件として扱う。
        configuration.rules[1].match = .exact
        let normalized = try RuleValidator.normalized(configuration)
        XCTAssertEqual(normalized.rules.map(\.host), ["youtube.com", "youtube.com"])
        XCTAssertEqual(normalized.rules.map(\.path), ["/shorts", "/shorts"])
    }
}
