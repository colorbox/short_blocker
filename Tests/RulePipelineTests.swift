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
        let backups = try FileManager.default.contentsOfDirectory(atPath: storage.baseURL.path)
            .filter { $0.hasPrefix("configuration.corrupt-") }
        XCTAssertEqual(backups.count, 1, "壊れたファイルは別名で退避する")
        XCTAssertEqual(try data(at: storage.baseURL.appendingPathComponent(backups[0])), Data("{ broken".utf8))
        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(reset.configuration))
    }

    /// 正常に読める設定は、初期化を求められても消さない。
    func testResetIsRefusedWhenConfigurationIsReadable() throws {
        let committed = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        XCTAssertThrowsError(try pipeline.resetConfiguration())
        XCTAssertEqual(pipeline.loadConfiguration(), .loaded(committed.configuration))
    }

    /// 壊れていてもリビジョンが読めるなら、初期化後の番号を後戻りさせない。
    func testResetKeepsRevisionMonotonic() throws {
        try storage.write(Data(#"{"schemaVersion": 1, "revision": 41, "rules": "broken"}"#.utf8), to: storage.configurationURL)
        guard case .corrupted = pipeline.loadConfiguration() else { return XCTFail("破損を検出できていない") }
        XCTAssertEqual(try pipeline.resetConfiguration().configuration.revision, 42)
    }

    /// 適用の途中で別の変更（Web Extension からの追加など）が保存された場合、
    /// 古い内容を「適用済み」や「直近の正常なルール」として記録しない。
    func testApplySupersededDuringReloadIsNotRecordedAsApplied() async throws {
        let first = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        let racing = RacingReloader()
        let racingPipeline = RulePipeline(storage: storage, reloader: racing)
        let other = RulePipeline(storage: storage, reloader: MockReloader())
        var second: RulePipeline.Committed?
        racing.onFirstReload = {
            second = try? other.commit { $0.rules.append(BlockingRule(host: "x.com", path: "/explore")) }
        }

        let state = await racingPipeline.apply(first)
        let latest = try XCTUnwrap(second)
        XCTAssertNotEqual(state.appliedRevision, 1, "上書きされた古いリビジョンを適用済みにしない")
        if state.status == .applied {
            XCTAssertEqual(state.appliedRevision, 2)
            XCTAssertEqual(try data(at: storage.lastKnownGoodURL), latest.compiledRules)
        }
        XCTAssertEqual(try data(at: storage.activeRulesURL), latest.compiledRules)
    }

    /// Content Blocker が読むファイルの選択（候補 → 直近の正常なルール → 同梱の既定）。
    func testFirstValidRulesURLFallsBackInOrder() async throws {
        let bundled = storage.baseURL.appendingPathComponent("bundled.json")
        XCTAssertEqual(storage.firstValidRulesURL(fallback: bundled), bundled, "何もなければ同梱の既定ルール")

        let committed = try pipeline.commit { $0.rules.append(youtubeShortsRule) }
        await pipeline.apply(committed)
        XCTAssertEqual(storage.firstValidRulesURL(fallback: bundled), storage.activeRulesURL)

        try storage.write(Data("[]".utf8), to: storage.activeRulesURL)
        XCTAssertEqual(storage.firstValidRulesURL(fallback: bundled), storage.lastKnownGoodURL, "候補が壊れていれば直近の正常なルール")

        try storage.write(Data("not json".utf8), to: storage.lastKnownGoodURL)
        XCTAssertEqual(storage.firstValidRulesURL(fallback: bundled), bundled)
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

    /// どのプリセットも、ひな形の数だけルールを追加し、2 回目は何も追加しない。
    func testEveryPresetAddsItsRulesExactlyOnce() throws {
        let presetIDs = Preset.all.flatMap { $0.makeRules().compactMap(\.presetID) }
        XCTAssertEqual(Set(presetIDs).count, presetIDs.count, "プリセット ID が重複している")
        XCTAssertEqual(Set(Preset.all.map(\.id)).count, Preset.all.count)

        for preset in Preset.all {
            let added = preset.rulesToAdd(to: [])
            XCTAssertEqual(added.count, preset.makeRules().count, preset.id)
            XCTAssertFalse(added.isEmpty, preset.id)
            XCTAssertTrue(preset.rulesToAdd(to: added).isEmpty, preset.id)
            XCTAssertTrue(preset.isFullyAdded(in: added), preset.id)
        }

        // すべてのプリセットを入れた設定が、そのまま保存・コンパイルできる。
        var configuration = RuleConfiguration.empty
        for preset in Preset.all { configuration.rules += preset.rulesToAdd(to: configuration.rules) }
        XCTAssertNoThrow(try RuleCompiler.validateStructure(RuleCompiler.compile(RuleValidator.normalized(configuration))))
    }
}

/// 最初の再読み込みの最中に、別の処理が設定を書き換える状況を再現する。
private final class RacingReloader: ContentBlockerReloading, @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    var onFirstReload: (() -> Void)?

    func reloadContentBlocker() async throws {
        let shouldFire: Bool = lock.withLock {
            defer { fired = true }
            return !fired
        }
        if shouldFire { onFirstReload?() }
    }
}
