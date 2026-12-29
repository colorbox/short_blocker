import XCTest

final class ExtensionMessageRouterTests: XCTestCase {
    private var storage: SharedStorage!
    private var pipeline: RulePipeline!
    private var router: ExtensionMessageRouter!

    override func setUp() {
        storage = makeTemporaryStorage()
        pipeline = RulePipeline(storage: storage, reloader: MockReloader())
        router = ExtensionMessageRouter(pipeline: pipeline)
    }

    func testConfigurationContainsOnlyActiveRules() async throws {
        _ = try pipeline.commit { configuration in
            configuration.rules = [youtubeShortsRule, BlockingRule(host: "x.com", path: "/explore", isEnabled: false)]
            configuration.enabledAdapters = ["youtube"]
        }

        var response = await router.handle(["type": "getConfiguration"])
        var configuration = try XCTUnwrap(response["configuration"] as? [String: Any])
        let rules = try XCTUnwrap(configuration["rules"] as? [[String: Any]])
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertEqual(configuration["revision"] as? Int, 1)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0]["host"] as? String, "youtube.com")
        XCTAssertEqual(rules[0]["match"] as? String, "subtree")
        XCTAssertEqual(configuration["enabledAdapters"] as? [String], ["youtube"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(response))

        // 一括停止中は、ルールも Adapter も渡さない。
        _ = try pipeline.commit { $0.isEnabled = false }
        response = await router.handle(["type": "getConfiguration"])
        configuration = try XCTUnwrap(response["configuration"] as? [String: Any])
        XCTAssertEqual((configuration["rules"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(configuration["enabledAdapters"] as? [String], [])
    }

    func testMissingConfigurationReturnsEmpty() async throws {
        let response = await router.handle(["type": "getConfiguration"])
        let configuration = try XCTUnwrap(response["configuration"] as? [String: Any])
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertEqual(configuration["revision"] as? Int, 0)
        XCTAssertEqual((configuration["rules"] as? [[String: Any]])?.count, 0)
        XCTAssertNil(try storage.read(storage.extensionContactURL), "ホスト名のない通信では記録を作らない")
    }

    func testContactIsRecordedPerSupportedSiteAndThrottled() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let time = TestClock(start)
        var clock: Date {
            get { time.now }
            set { time.now = newValue }
        }
        let router = ExtensionMessageRouter(pipeline: pipeline, now: { time.now })
        func contact() -> ExtensionContact? { storage.readJSON(ExtensionContact.self, from: storage.extensionContactURL) }

        _ = await router.handle(["type": "getConfiguration", "host": "www.youtube.com"])
        XCTAssertEqual(contact()?.sites, ["youtube.com": clock])

        // 対応サイト以外・不正な値は記録しない（閲覧したサイトの一覧を作らない）。
        for host in ["example.com", "notyoutube.com", "youtube.com.evil.example", ""] as [Any] + [1] {
            _ = await router.handle(["type": "getConfiguration", "host": host])
        }
        XCTAssertEqual(contact()?.sites.keys.sorted(), ["youtube.com"])

        // 1 時間以内は時刻を書き換えない。
        let first = clock
        clock = first.addingTimeInterval(600)
        _ = await router.handle(["type": "getConfiguration", "host": "youtube.com"])
        XCTAssertEqual(contact()?.sites["youtube.com"], first)

        clock = first.addingTimeInterval(ExtensionContact.minimumUpdateInterval + 1)
        _ = await router.handle(["type": "getConfiguration", "host": "mobile.twitter.com"])
        _ = await router.handle(["type": "getConfiguration", "host": "youtube.com"])
        XCTAssertEqual(contact()?.sites, ["youtube.com": clock, "x.com": clock])
    }

    func testUnreadableConfigurationsAreReportedNotReplaced() async throws {
        try storage.write(Data("{ broken".utf8), to: storage.configurationURL)
        var response = await router.handle(["type": "getConfiguration"])
        XCTAssertEqual(response["ok"] as? Bool, false)
        XCTAssertEqual(response["error"] as? String, "corrupted")
        let rejected = await router.handle(["type": "addRule", "host": "youtube.com", "path": "/shorts"])
        XCTAssertEqual(rejected["ok"] as? Bool, false)
        XCTAssertEqual(try storage.read(storage.configurationURL), Data("{ broken".utf8))

        try storage.write(Data(#"{"schemaVersion": 99}"#.utf8), to: storage.configurationURL)
        response = await router.handle(["type": "getConfiguration"])
        XCTAssertEqual(response["error"] as? String, "unsupported-schema")
        XCTAssertFalse((response["message"] as? String ?? "").isEmpty)
    }

    /// Safari への反映に失敗しても、ルール自体は保存され、その旨が返る。
    func testAddRuleReportsWhenNotApplied() async throws {
        let reloader = MockReloader()
        reloader.failNext(.max)
        let router = ExtensionMessageRouter(pipeline: RulePipeline(storage: storage, reloader: reloader))
        let response = await router.handle(["type": "addRule", "host": "youtube.com", "path": "/shorts"])
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertEqual(response["applied"] as? Bool, false)
        guard case .loaded(let configuration) = pipeline.loadConfiguration() else { return XCTFail() }
        XCTAssertEqual(configuration.rules.count, 1)
    }

    func testAddRuleValidatesInput() async throws {
        let added = await router.handle(["type": "addRule", "host": "YouTube.com", "path": "/shorts/", "includeSubdomains": true])
        XCTAssertEqual(added["ok"] as? Bool, true)
        XCTAssertEqual(added["applied"] as? Bool, true)

        let rejected: [[String: Any]] = [
            ["type": "addRule", "host": "youtube.com", "path": "/shorts"],
            ["type": "addRule", "host": "bad host", "path": "/a"],
            ["type": "addRule", "host": "example.com", "path": "relative"],
            ["type": "addRule", "host": 1, "path": "/a"],
            ["type": "addRule", "host": String(repeating: "a", count: 5000), "path": "/a"],
        ]
        for message in rejected {
            let response = await router.handle(message)
            XCTAssertEqual(response["ok"] as? Bool, false, "\(message)")
        }

        guard case .loaded(let configuration) = pipeline.loadConfiguration() else { return XCTFail() }
        XCTAssertEqual(configuration.rules.map(\.host), ["youtube.com"])
        XCTAssertEqual(configuration.rules.map(\.path), ["/shorts"])
    }

    func testInvalidMessagesAreRejected() async {
        for message in [nil, "text", ["no": "type"], ["type": 1], ["type": "deleteEverything"]] as [Any?] {
            let response = await router.handle(message)
            XCTAssertEqual(response["ok"] as? Bool, false)
        }
    }
}

/// テストから進められる時計。
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
