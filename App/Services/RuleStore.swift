import Foundation
import Observation

/// 画面が参照する設定と適用状態。変更は RulePipeline を通して保存・適用する。
@MainActor
@Observable
final class RuleStore {
    enum LoadProblem: Equatable {
        /// ファイルを読めなかった（一時的な可能性がある）。初期化は勧めない。
        case unreadable(String)
        case corrupted(String)
        case unsupportedSchema(Int)
    }

    /// 設定が Safari に反映されているかどうかの表示用の状態。
    enum ApplyStatus: Equatable {
        /// まだ何も保存していない。
        case notSaved
        case applying
        case applied(revision: Int)
        /// 保存済みだが、反映を確認できていない。
        case pending
        /// 反映に失敗し、直近の正常なルールで動作している。
        case failed(String?)
        /// Safari が何を保持しているか分からない。
        case unknown(String?)
    }

    private(set) var configuration: RuleConfiguration = .empty
    private(set) var appliedState: AppliedState?
    private(set) var loadProblem: LoadProblem?
    private(set) var contentBlockerEnabled: Bool?
    /// Web Extension が動作を確認できたサイトと時刻。
    private(set) var extensionContact = ExtensionContact()
    /// 「もう一度反映する」などで起きた直近のエラー。
    private(set) var lastApplyError: String?
    private(set) var isApplying = false
    /// App Group を使えず、アプリ内だけに保存している場合の警告。
    let storageWarning: String?

    private let pipeline: RulePipeline
    private let stateChecker: any ContentBlockerStateChecking
    private var applyTail: Task<Void, Never>?
    private var pendingApplies = 0

    init(pipeline: RulePipeline, stateChecker: any ContentBlockerStateChecking, storageWarning: String? = nil) {
        self.pipeline = pipeline
        self.stateChecker = stateChecker
        self.storageWarning = storageWarning
        reload()
    }

    /// 実際の App Group と Safari を使う構成。
    static func live() -> RuleStore {
        #if DEBUG
        if ScreenshotMode.isActive { return ScreenshotMode.makeStore() }
        #endif
        let service = SafariContentBlockerReloader()
        do {
            let storage = try SharedStorage.appGroup()
            return RuleStore(pipeline: RulePipeline(storage: storage, reloader: service), stateChecker: service)
        } catch {
            // 署名設定の不備などで共有領域がない場合も、画面の確認はできるようにする。
            // Content Blocker はこの退避先を読めないので、Safari への反映は必ず失敗として扱う。
            // 再読み込みが成功しても、Safari が読むのは別の（空か古い）ルールだからである。
            let fallback = URL.applicationSupportDirectory.appendingPathComponent("ShortBlock", isDirectory: true)
            return RuleStore(
                pipeline: RulePipeline(storage: SharedStorage(baseURL: fallback), reloader: UnavailableReloader(reason: error.localizedDescription)),
                stateChecker: service,
                storageWarning: error.localizedDescription
            )
        }
    }

    // MARK: 状態

    var applyStatus: ApplyStatus {
        if isApplying { return .applying }
        guard let state = appliedState else {
            return configuration.revision == 0 ? .notSaved : .pending
        }
        switch state.status {
        case .applied:
            return state.appliedRevision == configuration.revision ? .applied(revision: configuration.revision) : .pending
        case .failed:
            return .failed(state.message)
        case .unknown:
            return .unknown(state.message)
        }
    }

    /// 有効なルールがある対応サイトについて、Web Extension の動作を確認できたかどうか。
    /// 対応サイトのルールがなければ両方とも空。
    func siteGuardStatus(now: Date = Date()) -> (confirmed: [String], unconfirmed: [String]) {
        var sites: [String] = []
        for rule in configuration.rules where rule.isEnabled {
            if let site = SupportedSites.site(forHost: rule.host), !sites.contains(site) { sites.append(site) }
        }
        return (
            sites.filter { extensionContact.isConfirmed(site: $0, now: now) },
            sites.filter { !extensionContact.isConfirmed(site: $0, now: now) }
        )
    }

    private var needsApply: Bool {
        guard loadProblem == nil, configuration.revision > 0, !isApplying else { return false }
        if case .applied = applyStatus { return false }
        return true
    }

    // MARK: 読み込み

    /// 共有領域から読み直す。Web Extension 経由の変更もここで取り込む。
    func reload() {
        switch pipeline.loadConfiguration() {
        case .loaded(let loaded):
            configuration = loaded
            loadProblem = nil
        case .missing:
            configuration = .empty
            loadProblem = nil
        case .unreadable(let reason):
            loadProblem = .unreadable(reason)
        case .corrupted(let reason):
            loadProblem = .corrupted(reason)
        case .unsupportedSchema(let version):
            loadProblem = .unsupportedSchema(version)
        }
        appliedState = pipeline.loadAppliedState()
        extensionContact = pipeline.storage
            .readJSON(ExtensionContact.self, from: pipeline.storage.extensionContactURL) ?? ExtensionContact()
    }

    /// アプリが前面に来たときに呼ぶ。未反映の設定があれば再適用する。
    func refresh() async {
        reload()
        contentBlockerEnabled = await stateChecker.contentBlockerIsEnabled()
        if needsApply { retryApply() }
        await waitUntilIdle()
    }

    // MARK: 変更

    func addRule(_ rule: BlockingRule) throws {
        try mutate { $0.rules.append(rule) }
        AppAnalytics.log(.customRuleAdded)
    }

    func updateRule(_ rule: BlockingRule) throws {
        try mutate { configuration in
            guard let index = configuration.rules.firstIndex(where: { $0.id == rule.id }) else { throw PipelineError.ruleNotFound }
            var updated = rule
            updated.createdAt = configuration.rules[index].createdAt
            updated.updatedAt = Date()
            configuration.rules[index] = updated
        }
    }

    func deleteRules(ids: Set<UUID>) throws {
        try mutate { $0.rules.removeAll { ids.contains($0.id) } }
    }

    func setRuleEnabled(id: UUID, _ isEnabled: Bool) throws {
        try mutate { configuration in
            guard let index = configuration.rules.firstIndex(where: { $0.id == id }) else { throw PipelineError.ruleNotFound }
            configuration.rules[index].isEnabled = isEnabled
            configuration.rules[index].updatedAt = Date()
        }
    }

    /// 一括停止。ルール自体は保持する。
    func setGlobalEnabled(_ isEnabled: Bool) throws {
        try mutate { $0.isEnabled = isEnabled }
        AppAnalytics.log(.blockingToggled, ["enabled": isEnabled ? "true" : "false"])
    }

    /// プリセットのうち未登録のルールだけを追加し、追加した件数を返す。
    @discardableResult
    func addPreset(_ preset: Preset) throws -> Int {
        var added = 0
        try mutate { configuration in
            let rules = preset.rulesToAdd(to: configuration.rules)
            added = rules.count
            configuration.rules.append(contentsOf: rules)
        }
        if added > 0 { AppAnalytics.log(.presetAdded, ["preset_id": preset.id]) }
        return added
    }

    func setAdapterEnabled(_ adapterID: String, _ isEnabled: Bool) throws {
        try mutate { configuration in
            configuration.enabledAdapters.removeAll { $0 == adapterID }
            if isEnabled { configuration.enabledAdapters.append(adapterID) }
        }
    }

    /// 保存済みの設定をもう一度 Safari に反映する。
    /// 失敗した場合は `lastApplyError` に理由を残し、画面に表示する。
    func retryApply() {
        do {
            enqueueApply(try pipeline.recompile())
            lastApplyError = nil
        } catch {
            lastApplyError = error.localizedDescription
            reload()
        }
    }

    /// 破損した設定を退避して、空の設定からやり直す。
    func resetConfiguration() throws {
        let committed = try pipeline.resetConfiguration()
        configuration = committed.configuration
        loadProblem = nil
        enqueueApply(committed)
    }

    func waitUntilIdle() async {
        while let tail = applyTail {
            await tail.value
            if pendingApplies == 0 { break }
        }
    }

    private func mutate(_ change: (inout RuleConfiguration) throws -> Void) throws {
        let committed: RulePipeline.Committed
        do {
            committed = try pipeline.commit(change)
        } catch {
            // 保存に失敗したときは、ファイルの実際の内容を画面に反映し直す。
            reload()
            throw error
        }
        lastApplyError = nil
        configuration = committed.configuration
        loadProblem = nil
        enqueueApply(committed)
    }

    /// 適用は 1 件ずつ順番に行う。連続編集で古くなった候補は読み込みを省く。
    private func enqueueApply(_ committed: RulePipeline.Committed) {
        let previous = applyTail
        pendingApplies += 1
        isApplying = true
        applyTail = Task { [pipeline] in
            await previous?.value
            if committed.configuration.revision == configuration.revision {
                let state = await pipeline.apply(committed)
                // 保存できなかった結果（メモリ上にしかない「不明」）を、古いファイルの内容で隠さない。
                if let saved = pipeline.loadAppliedState(), saved.attemptedRevision > state.attemptedRevision {
                    appliedState = saved
                } else {
                    appliedState = state
                }
                // 適用中に Web Extension 側で設定が増えていれば、最新の内容で適用し直す。
                if case .loaded(let latest) = pipeline.loadConfiguration(), latest.revision > configuration.revision {
                    configuration = latest
                    if let newer = try? pipeline.recompile() { enqueueApply(newer) }
                }
            }
            pendingApplies -= 1
            isApplying = pendingApplies > 0
        }
    }
}

/// App Group を使えないときの代役。Safari への反映は常に失敗として報告する。
private struct UnavailableReloader: ContentBlockerReloading {
    struct Unavailable: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    let reason: String

    func reloadContentBlocker() async throws {
        throw Unavailable(reason: reason)
    }
}
