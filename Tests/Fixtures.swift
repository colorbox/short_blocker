import Foundation
import XCTest

/// Tests/fixtures/url-matching.json。Swift・JavaScript・WebKit で同じ期待値を検証する。
struct MatchingFixtures: Decodable {
    struct Group: Decodable {
        struct RuleSpec: Decodable {
            let host: String
            let includeSubdomains: Bool
            let path: String
            let match: PathMatch
            let caseInsensitivePath: Bool?
        }

        struct Case: Decodable {
            let url: String
            let expected: String

            var expectsBlock: Bool { expected == "BLOCK" }
        }

        let name: String
        let rule: RuleSpec
        let cases: [Case]

        var blockingRule: BlockingRule {
            BlockingRule(host: rule.host, includeSubdomains: rule.includeSubdomains, path: rule.path, match: rule.match, caseInsensitivePath: rule.caseInsensitivePath ?? false)
        }
    }

    let groups: [Group]

    static func load() throws -> MatchingFixtures {
        let url = try XCTUnwrap(Bundle(for: FixtureBundleMarker.self).url(forResource: "url-matching", withExtension: "json"))
        return try JSONDecoder().decode(MatchingFixtures.self, from: Data(contentsOf: url))
    }
}

private final class FixtureBundleMarker {}

/// 呼び出し回数と失敗させる回数を制御できる、再読み込みの代役。
final class MockReloader: ContentBlockerReloading, ContentBlockerStateChecking, @unchecked Sendable {
    struct ReloadError: LocalizedError {
        var errorDescription: String? { "reload failed (mock)" }
    }

    private let lock = NSLock()
    private var _callCount = 0
    private var _remainingFailures = 0

    var callCount: Int { lock.withLock { _callCount } }

    func failNext(_ count: Int) {
        lock.withLock { _remainingFailures = count }
    }

    func reloadContentBlocker() async throws {
        let shouldFail: Bool = lock.withLock {
            _callCount += 1
            if _remainingFailures > 0 {
                _remainingFailures -= 1
                return true
            }
            return false
        }
        if shouldFail { throw ReloadError() }
    }

    func contentBlockerIsEnabled() async -> Bool? { true }
}

extension XCTestCase {
    /// テストごとの一時ディレクトリを共有領域として使う。
    func makeTemporaryStorage() -> SharedStorage {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ShortBlockTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return SharedStorage(baseURL: url)
    }
}

let youtubeShortsRule = BlockingRule(name: "YouTube Shorts", host: "youtube.com", includeSubdomains: true, path: "/shorts", match: .subtree)
