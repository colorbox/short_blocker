import Foundation

/// Web Extension（Background Script）からの Native Messaging を処理する（仕様書 7.4）。
/// 受け取ったメッセージは型とサイズを検証し、設定データをコードとして扱わない。
struct ExtensionMessageRouter: Sendable {
    static let maxStringLength = 2048

    let pipeline: RulePipeline
    var now: @Sendable () -> Date = { Date() }

    func handle(_ message: Any?) async -> [String: Any] {
        guard let body = message as? [String: Any], let type = body["type"] as? String else {
            return failure("invalid-message", "メッセージの形式が不正です。")
        }
        recordContact()

        switch type {
        case "getConfiguration":
            return configurationResponse()
        case "addRule":
            return await addRule(body)
        default:
            return failure("unknown-type", "未対応のメッセージです。")
        }
    }

    /// Content Script が判定に使う最小限の情報だけを返す。
    private func configurationResponse() -> [String: Any] {
        let configuration: RuleConfiguration
        switch pipeline.loadConfiguration() {
        case .loaded(let loaded): configuration = loaded
        case .missing: configuration = .empty
        case .corrupted: return failure("corrupted", "設定を読み込めません。アプリを開いて確認してください。")
        case .unsupportedSchema: return failure("unsupported-schema", "アプリを更新してください。")
        }

        var response: [String: Any] = [
            "ok": true,
            "configuration": [
                "revision": configuration.revision,
                "isEnabled": configuration.isEnabled,
                "rules": configuration.activeRules.map { rule in
                    [
                        "id": rule.id.uuidString,
                        "host": rule.host,
                        "includeSubdomains": rule.includeSubdomains,
                        "path": rule.path,
                        "match": rule.match.rawValue,
                    ] as [String: Any]
                },
                "enabledAdapters": configuration.activeAdapters,
            ] as [String: Any],
        ]
        if let state = pipeline.loadAppliedState() {
            var applied: [String: Any] = ["status": state.status.rawValue, "attemptedRevision": state.attemptedRevision]
            if let revision = state.appliedRevision { applied["appliedRevision"] = revision }
            response["applied"] = applied
        }
        return response
    }

    /// ポップアップからのルール追加。アプリと同じ検証・適用フローを通す。
    private func addRule(_ body: [String: Any]) async -> [String: Any] {
        guard let host = body["host"] as? String, let path = body["path"] as? String,
              host.utf8.count <= Self.maxStringLength, path.utf8.count <= Self.maxStringLength
        else { return failure("invalid-message", "ホストまたはパスが不正です。") }

        let match = (body["match"] as? String).flatMap(PathMatch.init(rawValue:)) ?? .subtree
        let includeSubdomains = body["includeSubdomains"] as? Bool ?? true
        let timestamp = now()
        let rule = BlockingRule(
            host: host,
            includeSubdomains: includeSubdomains,
            path: path,
            match: match,
            createdAt: timestamp,
            updatedAt: timestamp
        )

        let committed: RulePipeline.Committed
        do {
            committed = try pipeline.commit { $0.rules.append(rule) }
        } catch {
            return failure("rejected", error.localizedDescription)
        }
        // 再読み込みに失敗しても設定は保存済み。次にアプリを開いたときに再適用される。
        let state = await pipeline.apply(committed)
        return [
            "ok": true,
            "revision": committed.configuration.revision,
            "applied": state.status == .applied,
        ]
    }

    private func recordContact() {
        try? pipeline.storage.writeJSON(ExtensionContact(lastContactAt: now()), to: pipeline.storage.extensionContactURL)
    }

    private func failure(_ code: String, _ message: String) -> [String: Any] {
        ["ok": false, "error": code, "message": message]
    }
}
