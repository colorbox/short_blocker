import XCTest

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
        XCTAssertTrue(store.extensionContact.sites.isEmpty, "ページのホスト名を伴わない通信は、動作確認として数えない")
    }

    /// サイト内リンクのブロックは、そのサイトのページから通信があった場合にだけ「確認済み」にする。
    func testSiteGuardStatusIsPerSite() async throws {
        let (store, reloader, storage) = makeStore()
        try store.addPreset(.youtubeShorts)
        try store.addPreset(.instagramReels)
        try store.addRule(BlockingRule(host: "example.com", path: "/feed"))
        await store.waitUntilIdle()
        XCTAssertEqual(store.siteGuardStatus().unconfirmed, ["youtube.com", "instagram.com"])
        XCTAssertEqual(store.siteGuardStatus().confirmed, [])

        let router = ExtensionMessageRouter(pipeline: RulePipeline(storage: storage, reloader: reloader))
        _ = await router.handle(["type": "getConfiguration", "host": "m.youtube.com"])
        await store.refresh()
        XCTAssertEqual(store.siteGuardStatus().confirmed, ["youtube.com"])
        XCTAssertEqual(store.siteGuardStatus().unconfirmed, ["instagram.com"])

        // 古い記録は「未確認」に戻す。
        let later = Date().addingTimeInterval(ExtensionContact.validity + 60)
        XCTAssertEqual(store.siteGuardStatus(now: later).confirmed, [])
    }

    /// 連続して編集しても、最後の内容が 1 つずつ順に適用され、最新のリビジョンが反映済みになる。
    func testRapidEditsEndWithLatestRevisionApplied() async throws {
        let (store, reloader, storage) = makeStore()
        for index in 0..<5 {
            try store.addRule(BlockingRule(host: "site\(index).example", path: "/p"))
        }
        await store.waitUntilIdle()

        XCTAssertEqual(store.applyStatus, .applied(revision: 5))
        XCTAssertGreaterThanOrEqual(reloader.callCount, 1)
        XCTAssertLessThanOrEqual(reloader.callCount, 5, "編集 1 回につき再読み込みは多くても 1 回")
        let active = try XCTUnwrap(try storage.read(storage.activeRulesURL))
        XCTAssertEqual(try storage.read(storage.lastKnownGoodURL), active)
    }

    func testEditingMissingRuleIsReported() async throws {
        let (store, _, _) = makeStore()
        try store.addRule(youtubeShortsRule)
        await store.waitUntilIdle()

        let ghost = BlockingRule(host: "x.com", path: "/explore")
        XCTAssertThrowsError(try store.updateRule(ghost))
        XCTAssertThrowsError(try store.setRuleEnabled(id: ghost.id, false))
        XCTAssertEqual(store.configuration.revision, 1, "失敗した編集でリビジョンを進めない")
    }

    /// 共有領域を使えないときの代役は、Safari に反映できたとは決して表示しない。
    func testFailingReloaderNeverShowsApplied() async throws {
        let storage = makeTemporaryStorage()
        let reloader = MockReloader()
        reloader.failNext(.max)
        let store = RuleStore(pipeline: RulePipeline(storage: storage, reloader: reloader), stateChecker: reloader)
        try store.addRule(youtubeShortsRule)
        await store.waitUntilIdle()
        if case .applied = store.applyStatus { XCTFail("反映済みと表示されている") }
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