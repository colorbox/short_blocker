import XCTest

final class RulePipelineTests: XCTestCase {
    private var storage: SharedStorage!
    private var reloader: MockReloader!
    private var pipeline: RulePipeline!

    override func setUp() {
        storage = makeTemporaryStorage()
        reloader = MockReloader()
        pipeline = RulePipeline(storage: storage, reloader: reloader)
    }

    private func data(at url: URL) throws -> Data {
        try XCTUnwrap(try storage.read(url))
    }

    func testCommitAndApplySuccess() async throws {
        XCTAssertEqual(pipeline.loadConfiguration(), .missing)

        let committed = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        XCTAssertEqual(committed.configuration.revision, 1)
        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(committed.configuration))
        XCTAssertEqual(try data(at: storage.activeRulesURL), committed.compiledRules)
        XCTAssertNil(pipeline.loadAppliedState(), "再読み込みが終わるまでは適用済みにしない")

        let state = await pipeline.apply(committed)
        XCTAssertEqual(state.status, .applied)
        XCTAssertEqual(state.appliedRevision, 1)
        XCTAssertEqual(pipeline.loadAppliedState(), state)
        XCTAssertEqual(try data(at: storage.lastKnownGoodURL), committed.compiledRules)
        XCTAssertEqual(reloader.callCount, 1)
    }

    func testInvalidRuleKeepsPreviousConfiguration() async throws {
        let first = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        await pipeline.apply(first)

        XCTAssertThrowsError(try pipeline.commit { $0.rules.append(BlockingRule(host: "bad host", path: "x")) })
        XCTAssertThrowsError(try pipeline.commit { $0.rules.append(youtubeShortsRule) }, "同じ条件の重複")

        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(first.configuration))
        XCTAssertEqual(try data(at: storage.activeRulesURL), first.compiledRules)
        XCTAssertEqual(pipeline.loadAppliedState()?.appliedRevision, 1)
    }

    func testReloadFailureRestoresLastKnownGood() async throws {
        let first = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        await pipeline.apply(first)

        let second = try pipeline.commit { $0.rules.append(BlockingRule(host: "x.com", path: "/explore")) }
        reloader.failNext(1)
        let state = await pipeline.apply(second)

        XCTAssertEqual(state.status, .failed)
        XCTAssertEqual(state.appliedRevision, 1, "Safari に残っているのは前回のリビジョン")
        XCTAssertEqual(state.attemptedRevision, 2)
        XCTAssertNotNil(state.message)
        XCTAssertEqual(try data(at: storage.activeRulesURL), first.compiledRules, "候補を直近の正常なルールに戻す")
        XCTAssertEqual(try data(at: storage.lastKnownGoodURL), first.compiledRules)
        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(second.configuration), "設定自体は保持する")
        XCTAssertEqual(reloader.callCount, 3, "適用 1 回 + 失敗 1 回 + 復旧の再読み込み 1 回")

        // 再試行すれば反映できる。
        let retried = await pipeline.apply(try pipeline.recompile())
        XCTAssertEqual(retried.status, .applied)
        XCTAssertEqual(retried.appliedRevision, 2)
        XCTAssertEqual(try data(at: storage.lastKnownGoodURL), second.compiledRules)
    }

    func testRecoveryFailureIsReportedAsUnknown() async throws {
        let committed = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        reloader.failNext(2)
        let state = await pipeline.apply(committed)

        XCTAssertEqual(state.status, .unknown)
        XCTAssertNil(state.appliedRevision)
        // 正常なルールがまだ一つもない場合は、何も遮断しないルールに戻す。
        XCTAssertEqual(try data(at: storage.activeRulesURL), RuleCompiler.placeholderData)
    }

    func testGlobalDisableKeepsRulesButCompilesPlaceholder() async throws {
        _ = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        let disabled = try pipeline.commit { $0.isEnabled = false }

        XCTAssertEqual(disabled.configuration.rules.count, 1)
        XCTAssertEqual(disabled.compiledRules, RuleCompiler.placeholderData)
        let state = await pipeline.apply(disabled)
        XCTAssertEqual(state.status, .applied)
    }

    func testCorruptedConfigurationIsDetectedAndCanBeReset() async throws {
        let first = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        await pipeline.apply(first)
        try storage.write(Data("{ broken".utf8), to: storage.configurationURL)

        guard case .corrupted = pipeline.loadConfiguration() else { return XCTFail("破損を検出できていない") }
        XCTAssertThrowsError(try pipeline.commit { $0.isEnabled = false })
        XCTAssertEqual(try data(at: storage.activeRulesURL), first.compiledRules, "適用済みのルールは壊さない")

        let reset = try pipeline.resetConfiguration()
        XCTAssertEqual(reset.configuration.rules, [])
        XCTAssertGreaterThan(reset.configuration.revision, first.configuration.revision)
        XCTAssertEqual(try data(at: storage.corruptedConfigurationURL), Data("{ broken".utf8))
        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(reset.configuration))
    }

    func testNewerSchemaIsNotOverwritten() throws {
        try storage.write(Data(#"{"schemaVersion": 99, "future": true}"#.utf8), to: storage.configurationURL)
        XCTAssertEqual(pipeline.loadConfiguration(), .unsupportedSchema(99))
        XCTAssertThrowsError(try pipeline.commit { $0.isEnabled = false })
        XCTAssertEqual(try data(at: storage.configurationURL), Data(#"{"schemaVersion": 99, "future": true}"#.utf8))
    }

    func testStaleApplyDoesNotOverwriteNewerState() async throws {
        let first = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        let second = try pipeline.commit { $0.rules.append(BlockingRule(host: "x.com", path: "/explore")) }
        await pipeline.apply(second)
        let stale = await pipeline.apply(first)

        XCTAssertEqual(stale.appliedRevision, 2)
        XCTAssertEqual(pipeline.loadAppliedState()?.appliedRevision, 2)
    }

    /// T20: 連続・並行した編集でも JSON が壊れず、すべての変更が残る。
    func testConcurrentCommitsAreSerialized() throws {
        let pipeline = try XCTUnwrap(self.pipeline)
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            _ = try? pipeline.commit { $0.rules.append(BlockingRule(host: "site\(index).example", path: "/p")) }
        }
        guard case .loaded(let configuration) = pipeline.loadConfiguration() else { return XCTFail("設定が壊れた") }
        XCTAssertEqual(configuration.revision, 40)
        XCTAssertEqual(configuration.rules.count, 40)
        XCTAssertNoThrow(try RuleCompiler.validateStructure(try data(at: storage.activeRulesURL)))
    }

    func testPresetIsNotAddedTwice() throws {
        var rules = Preset.youtubeShorts.rulesToAdd(to: [])
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].host, "youtube.com")
        XCTAssertEqual(rules[0].path, "/shorts")

        // ユーザーが編集していても、同じプリセット由来のルールがあれば再追加しない。
        rules[0].path = "/shorts/custom"
        XCTAssertTrue(Preset.youtubeShorts.rulesToAdd(to: rules).isEmpty)
        // プリセット由来でなくても、同じ条件のルールがあれば追加しない。
        XCTAssertTrue(Preset.youtubeShorts.rulesToAdd(to: [youtubeShortsRule]).isEmpty)

        for preset in Preset.all {
            XCTAssertNoThrow(try preset.makeRules().map(RuleValidator.normalized), preset.id)
        }
    }
}

@MainActor
final class RuleStoreTests: XCTestCase {
    private func makeStore() -> (RuleStore, MockReloader, SharedStorage) {
        let storage = makeTemporaryStorage()
        let reloader = MockReloader()
        let store = RuleStore(pipeline: RulePipeline(storage: storage, reloader: reloader), stateChecker: reloader)
        return (store, reloader, storage)
    }

    func testEditsAreAppliedAndPersisted() async throws {
        let (store, reloader, storage) = makeStore()
        XCTAssertEqual(store.applyStatus, .notSaved)

        try store.addPreset(.youtubeShorts)
        XCTAssertEqual(store.applyStatus, .applying)
        await store.waitUntilIdle()
        XCTAssertEqual(store.applyStatus, .applied(revision: 1))

        let rule = try XCTUnwrap(store.configuration.rules.first)
        try store.setRuleEnabled(id: rule.id, false)
        try store.setGlobalEnabled(false)
        try store.setAdapterEnabled("youtube", true)
        await store.waitUntilIdle()

        XCTAssertEqual(store.applyStatus, .applied(revision: 4))
        XCTAssertFalse(store.configuration.rules[0].isEnabled)
        XCTAssertEqual(store.configuration.enabledAdapters, ["youtube"])

        // 別のインスタンス（アプリの再起動に相当）でも同じ状態を読める。
        let relaunched = RuleStore(pipeline: RulePipeline(storage: storage, reloader: reloader), stateChecker: reloader)
        XCTAssertEqual(relaunched.configuration, store.configuration)
        XCTAssertEqual(relaunched.applyStatus, .applied(revision: 4))

        try store.deleteRules(ids: [rule.id])
        await store.waitUntilIdle()
        XCTAssertTrue(store.configuration.rules.isEmpty)
    }

    func testUpdateRuleKeepsIdentityAndNormalizes() async throws {
        let (store, _, _) = makeStore()
        try store.addRule(youtubeShortsRule)
        var edited = try XCTUnwrap(store.configuration.rules.first)
        edited.host = "M.YouTube.com"
        edited.path = "/shorts/"
        try store.updateRule(edited)
        await store.waitUntilIdle()

        XCTAssertEqual(store.configuration.rules.count, 1)
        XCTAssertEqual(store.configuration.rules[0].id, youtubeShortsRule.id)
        XCTAssertEqual(store.configuration.rules[0].host, "m.youtube.com")
        XCTAssertEqual(store.configuration.rules[0].path, "/shorts")
    }

    func testFailedApplyIsShownAndRetriedOnRefresh() async throws {
        let (store, reloader, _) = makeStore()
        reloader.failNext(1)
        try store.addRule(youtubeShortsRule)
        await store.waitUntilIdle()

        guard case .failed = store.applyStatus else { return XCTFail("失敗が表示されていない: \(store.applyStatus)") }
        XCTAssertEqual(store.configuration.rules.count, 1)

        await store.refresh()
        XCTAssertEqual(store.applyStatus, .applied(revision: 1))
        XCTAssertEqual(store.contentBlockerEnabled, true)
    }

    func testRefreshPicksUpChangesMadeByExtension() async throws {
        let (store, reloader, storage) = makeStore()
        try store.addRule(youtubeShortsRule)
        await store.waitUntilIdle()

        let router = ExtensionMessageRouter(pipeline: RulePipeline(storage: storage, reloader: reloader))
        let response = await router.handle(["type": "addRule", "host": "x.com", "path": "/explore"])
        XCTAssertEqual(response["ok"] as? Bool, true)

        await store.refresh()
        XCTAssertEqual(store.configuration.rules.map(\.host), ["youtube.com", "x.com"])
        XCTAssertEqual(store.applyStatus, .applied(revision: 2))
        XCTAssertNotNil(store.extensionLastContact)
    }

    func testCorruptedConfigurationBlocksEditsUntilReset() async throws {
        let (store, _, storage) = makeStore()
        try store.addRule(youtubeShortsRule)
        await store.waitUntilIdle()
        try storage.write(Data("not json".utf8), to: storage.configurationURL)

        store.reload()
        guard case .corrupted = store.loadProblem else { return XCTFail("破損が表示されていない") }
        XCTAssertThrowsError(try store.setGlobalEnabled(false))

        try store.resetConfiguration()
        await store.waitUntilIdle()
        XCTAssertNil(store.loadProblem)
        XCTAssertTrue(store.configuration.rules.isEmpty)
        XCTAssertEqual(store.applyStatus, .applied(revision: store.configuration.revision))
    }
}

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
        XCTAssertEqual(response["ok"] as? Bool, true)
        XCTAssertNotNil(storage.readJSON(ExtensionContact.self, from: storage.extensionContactURL))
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
