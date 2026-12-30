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
    /// ファイルを読めなかった（一時的な入出力エラーなど）。内容が壊れているとは限らない。
    case unreadable(String)
    /// 読めたが解釈できない。Safari には直近の正常なルールが残る。
    case corrupted(String)
    /// このバージョンのアプリより新しい形式。
    case unsupportedSchema(Int)
}

enum PipelineError: LocalizedError, Equatable {
    case configurationUnreadable(String)
    case resetNotNeeded
    case ruleNotFound

    var errorDescription: String? {
        switch self {
        case .configurationUnreadable(let reason):
            return String(localized: "保存したルールを読み込めないため変更できません（\(reason)）。")
        case .resetNotNeeded:
            return String(localized: "保存したルールは正常に読み込めました。初期化は行っていません。")
        case .ruleNotFound:
            return String(localized: "このルールは見つかりませんでした。すでに削除されている可能性があります。")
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
            return .unreadable(error.localizedDescription)
        }

        struct SchemaProbe: Decodable { let schemaVersion: Int }
        guard let probe = try? SharedStorage.decoder.decode(SchemaProbe.self, from: data) else {
            return .corrupted(String(localized: "JSON として解釈できません"))
        }
        guard probe.schemaVersion <= RuleConfiguration.currentSchemaVersion else {
            return .unsupportedSchema(probe.schemaVersion)
        }
        do {
            return .loaded(try migrate(data, from: probe.schemaVersion))
        } catch {
            return .corrupted(String(localized: "設定の内容が不正です"))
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
            case .unreadable(let reason), .corrupted(let reason): throw PipelineError.configurationUnreadable(reason)
            case .unsupportedSchema(let version):
                throw PipelineError.configurationUnreadable(String(localized: "新しいバージョンの形式 v\(version)"))
            }
            let previousRevision = configuration.revision
            try mutate(&configuration)
            return try save(configuration, revision: previousRevision + 1)
        }
    }

    /// 壊れた設定を退避し、空の設定で作り直す。
    /// 退避できない場合や、読み直したら正常だった場合は何も消さずに中止する。
    func resetConfiguration() throws -> Committed {
        try storage.withLock {
            switch loadConfiguration() {
            case .loaded:
                throw PipelineError.resetNotNeeded
            case .unreadable(let reason):
                throw PipelineError.configurationUnreadable(reason)
            case .missing, .corrupted, .unsupportedSchema:
                break
            }

            var salvagedRevision = 0
            if let broken = try storage.read(storage.configurationURL) {
                try storage.write(broken, to: storage.corruptedConfigurationURL(at: now()))
                // 壊れていてもリビジョンだけは読めることがある。番号が後戻りしないようにする。
                if let object = try? JSONSerialization.jsonObject(with: broken) as? [String: Any],
                   let revision = object["revision"] as? Int {
                    salvagedRevision = revision
                }
            }
            let lastRevision = max(loadAppliedState()?.attemptedRevision ?? 0, salvagedRevision)
            return try save(.empty, revision: lastRevision + 1)
        }
    }

    /// 保存済みの設定から候補ルールを作り直す（適用の再試行用）。
    func recompile() throws -> Committed {
        try storage.withLock {
            guard case .loaded(let configuration) = loadConfiguration() else {
                throw PipelineError.configurationUnreadable(String(localized: "設定がありません"))
            }
            let compiled = try RuleCompiler.compile(configuration)
            try storage.write(compiled, to: storage.activeRulesURL)
            return Committed(configuration: configuration, compiledRules: compiled)
        }
    }

    /// 候補ルールを先に書き、設定ファイルの書き込みを確定点にする。
    /// 設定の書き込みに失敗したら候補ルールを元に戻し、2 つのファイルが食い違ったままにしない。
    private func save(_ candidate: RuleConfiguration, revision: Int) throws -> Committed {
        var configuration = try RuleValidator.normalized(candidate)
        configuration.schemaVersion = RuleConfiguration.currentSchemaVersion
        configuration.revision = revision
        let compiled = try RuleCompiler.compile(configuration)
        // 保存形式（秒単位の日時など）を通した値を返し、メモリ上の設定とファイルの内容を一致させる。
        let encoded = try SharedStorage.encoder.encode(configuration)
        configuration = try SharedStorage.decoder.decode(RuleConfiguration.self, from: encoded)

        let previousRules = try? storage.read(storage.activeRulesURL)
        try storage.write(compiled, to: storage.activeRulesURL)
        do {
            try storage.write(encoded, to: storage.configurationURL)
        } catch {
            if let previousRules {
                try? storage.write(previousRules, to: storage.activeRulesURL)
            } else {
                try? FileManager.default.removeItem(at: storage.activeRulesURL)
            }
            throw error
        }
        return Committed(configuration: configuration, compiledRules: compiled)
    }

    // MARK: 適用

    /// 候補ルールを Safari に読み込ませ、結果を applied-state.json に記録する。
    /// 失敗時は直近の正常なルールへ戻して再読み込みし、それも失敗したら「不明」とする。
    ///
    /// 再読み込みの間はロックを持たないため、別のプロセスが候補ルールを書き換えることがある。
    /// Safari が実際に読んだのは再読み込み時点の候補ルールなので、成功後にその内容を確かめ、
    /// 渡したはずのルールと違っていれば「適用済み」とは記録しない。
    @discardableResult
    func apply(_ committed: Committed) async -> AppliedState {
        let revision = committed.configuration.revision
        var lastError: String?

        // 同じリビジョンの候補ルールを他のプロセスが巻き戻していた場合に備え、1 回だけやり直す。
        for _ in 0..<2 {
            do {
                try await reloader.reloadContentBlocker()
            } catch {
                lastError = error.localizedDescription
                break
            }

            enum Check { case recorded(AppliedState), superseded, rewritten, failed(String) }
            let check: Check = (try? storage.withLock { () -> Check in
                let active = try storage.read(storage.activeRulesURL)
                if active == committed.compiledRules {
                    do {
                        try storage.write(committed.compiledRules, to: storage.lastKnownGoodURL)
                    } catch {
                        return .failed(String(localized: "適用したルールの控えを保存できませんでした。"))
                    }
                    return .recorded(recordLocked(revision: revision) { _ in
                        AppliedState(status: .applied, appliedRevision: revision, attemptedRevision: revision, message: nil, updatedAt: now())
                    })
                }
                // より新しい設定が保存されていれば、その適用に任せる。
                guard isLatest(revision) else { return .superseded }
                try storage.write(committed.compiledRules, to: storage.activeRulesURL)
                return .rewritten
            }) ?? .failed(String(localized: "適用結果を確認できませんでした。"))

            switch check {
            case .recorded(let state):
                return state
            case .superseded:
                return loadAppliedState() ?? AppliedState(
                    status: .unknown, appliedRevision: nil, attemptedRevision: revision,
                    message: String(localized: "より新しい設定が保存されています。"), updatedAt: now()
                )
            case .rewritten:
                lastError = String(localized: "反映の途中でルールが書き換えられました。")
                continue
            case .failed(let message):
                return record(revision: revision) { _ in
                    AppliedState(status: .unknown, appliedRevision: nil, attemptedRevision: revision, message: message, updatedAt: now())
                }
            }
        }

        let reason = lastError ?? String(localized: "Safari に反映できませんでした。")
        enum Restore { case restored, skipped, unreadable }
        let restore: Restore = (try? storage.withLock { () -> Restore in
            // 候補ルールがこの適用のものでなければ（より新しい候補など）、巻き戻さない。
            guard try storage.read(storage.activeRulesURL) == committed.compiledRules else { return .skipped }
            let fallback: Data
            do {
                fallback = try storage.read(storage.lastKnownGoodURL) ?? RuleCompiler.placeholderData
            } catch {
                // 控えを読めないときに「何も遮断しない」ルールで置き換えない。
                return .unreadable
            }
            try storage.write(fallback, to: storage.activeRulesURL)
            return .restored
        }) ?? .unreadable

        var recovered = false
        if restore == .restored {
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

    private func isLatest(_ revision: Int) -> Bool {
        if case .loaded(let current) = loadConfiguration() { return current.revision == revision }
        return true
    }

    /// より新しいリビジョンの結果がすでに記録されている場合は上書きしない。
    private func record(revision: Int, _ make: (AppliedState?) -> AppliedState) -> AppliedState {
        let result: AppliedState? = try? storage.withLock { recordLocked(revision: revision, make) }
        return result ?? unsavedState(revision: revision)
    }

    /// ロックを取得済みの状態で呼ぶ。
    private func recordLocked(revision: Int, _ make: (AppliedState?) -> AppliedState) -> AppliedState {
        let previous = loadAppliedState()
        if let previous, previous.attemptedRevision > revision { return previous }
        guard let encoded = try? SharedStorage.encoder.encode(make(previous)),
              (try? storage.write(encoded, to: storage.appliedStateURL)) != nil,
              let saved = try? SharedStorage.decoder.decode(AppliedState.self, from: encoded)
        else { return unsavedState(revision: revision) }
        return saved
    }

    private func unsavedState(revision: Int) -> AppliedState {
        AppliedState(
            status: .unknown,
            appliedRevision: nil,
            attemptedRevision: revision,
            message: String(localized: "適用結果を保存できませんでした。"),
            updatedAt: now()
        )
    }
}
