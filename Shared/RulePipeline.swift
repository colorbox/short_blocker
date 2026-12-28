import Foundation

/// Safari に Content Blocker のルール再読み込みを依頼する窓口。テストでは差し替える。
protocol ContentBlockerReloading: Sendable {
    func reloadContentBlocker() async throws
}

/// configuration.json の読み込み結果。
enum ConfigurationLoad: Equatable {
    case loaded(RuleConfiguration)
    /// まだ一度も保存されていない。
    case missing
    /// 読めない・解釈できない。Safari には直近の正常なルールが残る。
    case corrupted(String)
    /// このバージョンのアプリより新しい形式。
    case unsupportedSchema(Int)
}

enum PipelineError: LocalizedError, Equatable {
    case configurationUnreadable(String)

    var errorDescription: String? {
        switch self {
        case .configurationUnreadable(let reason):
            return "保存済みの設定を読み込めないため変更できません（\(reason)）。"
        }
    }
}

/// 設定の保存 → コンパイル → 共有領域への書き出し → Safari への再読み込み、という適用フロー（仕様書 6.2）。
/// アプリ本体と Web Extension の Native Handler の両方から使う。
struct RulePipeline: Sendable {
    /// `commit` の結果。`apply` に渡して Safari に反映する。
    struct Committed: Sendable {
        let configuration: RuleConfiguration
        let compiledRules: Data
    }

    let storage: SharedStorage
    let reloader: any ContentBlockerReloading
    var now: @Sendable () -> Date = { Date() }

    // MARK: 読み込み

    func loadConfiguration() -> ConfigurationLoad {
        let data: Data
        do {
            guard let read = try storage.read(storage.configurationURL) else { return .missing }
            data = read
        } catch {
            return .corrupted(error.localizedDescription)
        }

        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? SharedStorage.decoder.decode(SchemaProbe.self, from: data) else {
            return .corrupted("JSON として解釈できません")
        }
        guard probe.schemaVersion <= RuleConfiguration.currentSchemaVersion else {
            return .unsupportedSchema(probe.schemaVersion)
        }
        do {
            return .loaded(try migrate(data, from: probe.schemaVersion))
        } catch {
            return .corrupted("設定の内容が不正です")
        }
    }

    /// 旧スキーマからの移行。現在はバージョン 1 のみ。
    private func migrate(_ data: Data, from schemaVersion: Int) throws -> RuleConfiguration {
        var configuration = try SharedStorage.decoder.decode(RuleConfiguration.self, from: data)
        configuration.schemaVersion = RuleConfiguration.currentSchemaVersion
        return configuration
    }

    func loadAppliedState() -> AppliedState? {
        storage.readJSON(AppliedState.self, from: storage.appliedStateURL)
    }

    // MARK: 保存

    /// 設定を変更して保存し、候補ルールを書き出す。
    /// 検証やコンパイルに失敗した場合は何も書き換えず、以前の正常な設定を維持する。
    func commit(_ mutate: (inout RuleConfiguration) throws -> Void) throws -> Committed {
        try storage.withLock {
            var configuration: RuleConfiguration
            switch loadConfiguration() {
            case .loaded(let loaded): configuration = loaded
            case .missing: configuration = .empty
            case .corrupted(let reason): throw PipelineError.configurationUnreadable(reason)
            case .unsupportedSchema(let version):
                throw PipelineError.configurationUnreadable("新しいバージョンの形式 v\(version)")
            }
            let previousRevision = configuration.revision
            try mutate(&configuration)
            return try save(configuration, revision: previousRevision + 1)
        }
    }

    /// 破損した設定を退避し、空の設定で作り直す。
    func resetConfiguration() throws -> Committed {
        try storage.withLock {
            if let broken = try? storage.read(storage.configurationURL) {
                try? storage.write(broken, to: storage.corruptedConfigurationURL)
            }
            let lastRevision = loadAppliedState()?.attemptedRevision ?? 0
            return try save(.empty, revision: lastRevision + 1)
        }
    }

    /// 保存済みの設定から候補ルールを作り直す（適用の再試行用）。
    func recompile() throws -> Committed {
        try storage.withLock {
            guard case .loaded(let configuration) = loadConfiguration() else {
                throw PipelineError.configurationUnreadable("設定がありません")
            }
            let compiled = try RuleCompiler.compile(configuration)
            try storage.write(compiled, to: storage.activeRulesURL)
            return Committed(configuration: configuration, compiledRules: compiled)
        }
    }

    private func save(_ candidate: RuleConfiguration, revision: Int) throws -> Committed {
        var configuration = try RuleValidator.normalized(candidate)
        configuration.schemaVersion = RuleConfiguration.currentSchemaVersion
        configuration.revision = revision
        let compiled = try RuleCompiler.compile(configuration)
        // 保存形式（秒単位の日時など）を通した値を返し、メモリ上の設定とファイルの内容を一致させる。
        let encoded = try SharedStorage.encoder.encode(configuration)
        configuration = try SharedStorage.decoder.decode(RuleConfiguration.self, from: encoded)
        try storage.write(encoded, to: storage.configurationURL)
        try storage.write(compiled, to: storage.activeRulesURL)
        return Committed(configuration: configuration, compiledRules: compiled)
    }

    // MARK: 適用

    /// 候補ルールを Safari に読み込ませ、結果を applied-state.json に記録する。
    /// 失敗時は直近の正常なルールへ戻して再読み込みし、それも失敗したら「不明」とする。
    @discardableResult
    func apply(_ committed: Committed) async -> AppliedState {
        let revision = committed.configuration.revision
        do {
            try await reloader.reloadContentBlocker()
            return record(revision: revision) { _ in
                try? storage.write(committed.compiledRules, to: storage.lastKnownGoodURL)
                return AppliedState(status: .applied, appliedRevision: revision, attemptedRevision: revision, message: nil, updatedAt: now())
            }
        } catch {
            let reason = error.localizedDescription
            let restored: Bool = (try? storage.withLock {
                // より新しい候補が書かれていれば、それを巻き戻さない。
                guard isLatest(revision) else { return false }
                let fallback = (try? storage.read(storage.lastKnownGoodURL)) ?? RuleCompiler.placeholderData
                try storage.write(fallback, to: storage.activeRulesURL)
                return true
            }) ?? false

            var recovered = false
            if restored {
                recovered = (try? await reloader.reloadContentBlocker()) != nil
            }
            return record(revision: revision) { previous in
                AppliedState(
                    status: recovered ? .failed : .unknown,
                    appliedRevision: recovered ? previous?.appliedRevision : nil,
                    attemptedRevision: revision,
                    message: reason,
                    updatedAt: now()
                )
            }
        }
    }

    private func isLatest(_ revision: Int) -> Bool {
        if case .loaded(let current) = loadConfiguration() { return current.revision == revision }
        return true
    }

    /// より新しいリビジョンの結果がすでに記録されている場合は上書きしない。
    private func record(revision: Int, _ make: (AppliedState?) -> AppliedState) -> AppliedState {
        let result: AppliedState? = try? storage.withLock {
            let previous = loadAppliedState()
            if let previous, previous.attemptedRevision > revision { return previous }
            let encoded = try SharedStorage.encoder.encode(make(previous))
            try storage.write(encoded, to: storage.appliedStateURL)
            return try SharedStorage.decoder.decode(AppliedState.self, from: encoded)
        }
        return result ?? AppliedState(
            status: .unknown,
            appliedRevision: nil,
            attemptedRevision: revision,
            message: "適用結果を保存できませんでした。",
            updatedAt: now()
        )
    }
}
