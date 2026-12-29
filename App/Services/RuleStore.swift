import Foundation
import Observation

/// 画面が参照する設定と適用状態。変更は RulePipeline を通して保存・適用する。
@MainActor
@Observable
final class RuleStore {
    enum LoadProblem: Equatable {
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
    private(set) var extensionLastContact: Date?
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
            let fallback = URL.applicationSupportDirectory.appendingPathComponent("ShortBlock", isDirectory: true)
            return RuleStore(
                pipeline: RulePipeline(storage: SharedStorage(baseURL: fallback), reloader: service),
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
        case .corrupted(let reason):
            loadProblem = .corrupted(reason)
        case .unsupportedSchema(let version):
            loadProblem = .unsupportedSchema(version)
        }
        appliedState = pipeline.loadAppliedState()
        extensionLastContact = pipeline.storage
            .readJSON(ExtensionContact.self, from: pipeline.storage.extensionContactURL)?
            .lastContactAt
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
    }

    func updateRule(_ rule: BlockingRule) throws {
        try mutate { configuration in
            guard let index = configuration.rules.firstIndex(where: { $0.id == rule.id }) else { return }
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
            guard let index = configuration.rules.firstIndex(where: { $0.id == id }) else { return }
            configuration.rules[index].isEnabled = isEnabled
            configuration.rules[index].updatedAt = Date()
        }
    }

    /// 一括停止。ルール自体は保持する。
    func setGlobalEnabled(_ isEnabled: Bool) throws {
        try mutate { $0.isEnabled = isEnabled }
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
        return added
    }

    func setAdapterEnabled(_ adapterID: String, _ isEnabled: Bool) throws {
        try mutate { configuration in
            configuration.enabledAdapters.removeAll { $0 == adapterID }
            if isEnabled { configuration.enabledAdapters.append(adapterID) }
        }
    }

    /// 保存済みの設定をもう一度 Safari に反映する。
    func retryApply() {
        do {
            enqueueApply(try pipeline.recompile())
        } catch {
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
        let committed = try pipeline.commit(change)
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
                appliedState = pipeline.loadAppliedState() ?? state
            }
            pendingApplies -= 1
            isApplying = pendingApplies > 0
        }
    }
}
