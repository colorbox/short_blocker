import SwiftUI

/// ホーム画面: 全体スイッチ、適用状態、ホスト別のルール一覧（仕様書 9.2）。
struct RuleListView: View {
    @Environment(RuleStore.self) private var store
    @Binding var showsOnboarding: Bool

    @State private var editorDraft: RuleDraft?
    @State private var showsPresets = false
    @State private var showsPreview = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let warning = store.storageWarning {
                Section {
                    Label(warning + " このままでは Safari にルールが反映されません。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
            if let problem = store.loadProblem {
                loadProblemSection(problem)
            }

            StatusSection(attempt: attempt)

            if store.configuration.rules.isEmpty {
                emptySection
            } else {
                ForEach(groupedRules, id: \.host) { group in
                    Section(group.host) {
                        ForEach(group.rules) { rule in
                            RuleRow(rule: rule, globallyEnabled: store.configuration.isEnabled) { isEnabled in
                                attempt { try store.setRuleEnabled(id: rule.id, isEnabled) }
                            } onEdit: {
                                editorDraft = RuleDraft(editing: rule)
                            }
                        }
                        .onDelete { offsets in
                            let ids = Set(offsets.map { group.rules[$0].id })
                            attempt { try store.deleteRules(ids: ids) }
                        }
                    }
                }
            }
        }
        .navigationTitle("ShortBlock")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("判定プレビュー", systemImage: "magnifyingglass") { showsPreview = true }
                    Button("プリセット", systemImage: "square.stack") { showsPresets = true }
                    Button("設定ガイド", systemImage: "questionmark.circle") { showsOnboarding = true }
                } label: {
                    Label("メニュー", systemImage: "ellipsis.circle")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("ルールを追加", systemImage: "plus") { editorDraft = RuleDraft() }
                    .disabled(store.loadProblem != nil)
            }
        }
        .sheet(item: $editorDraft) { draft in
            NavigationStack { RuleEditorView(draft: draft) }
        }
        .sheet(isPresented: $showsPresets) {
            NavigationStack { PresetListView() }
        }
        .sheet(isPresented: $showsPreview) {
            NavigationStack { URLPreviewView() }
        }
        .alert("変更できませんでした", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .refreshable { await store.refresh() }
    }

    private var groupedRules: [(host: String, rules: [BlockingRule])] {
        Dictionary(grouping: store.configuration.rules, by: \.host)
            .map { (host: $0.key, rules: $0.value) }
            .sorted { $0.host < $1.host }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text("ルールはまだありません")
                    .font(.headline)
                Text("YouTube ショートなどのショート動画を Safari でブロックします。サイト全体ではなく、/shorts のような特定のパスだけを止めます。")
                    .foregroundStyle(.secondary)
                Button("YouTube ショートをブロック") {
                    attempt { try store.addPreset(.youtubeShorts) }
                }
                .buttonStyle(.borderedProminent)
                Button("ほかのプリセットを見る") { showsPresets = true }
                    .buttonStyle(.bordered)
                Button("URL からルールを追加") { editorDraft = RuleDraft() }
                    .buttonStyle(.bordered)
            }
            .padding(.vertical, 8)
            .disabled(store.loadProblem != nil)
        }
    }

    private func loadProblemSection(_ problem: RuleStore.LoadProblem) -> some View {
        Section {
            switch problem {
            case .corrupted(let reason):
                Label("保存済みの設定を読み込めません（\(reason)）。Safari では、最後に反映できたルールが引き続き使われます。", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("設定を初期化してやり直す", role: .destructive) {
                    attempt { try store.resetConfiguration() }
                }
            case .unsupportedSchema(let version):
                Label("この設定は新しいバージョンのアプリで作成されています（形式 v\(version)）。アプリを更新してください。", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RuleRow: View {
    let rule: BlockingRule
    let globallyEnabled: Bool
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.path)
                        .font(.body.monospaced())
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("ルールを編集")

            Toggle(rule.displayName, isOn: Binding(get: { rule.isEnabled }, set: onToggle))
                .labelsHidden()
        }
        .opacity(globallyEnabled ? 1 : 0.5)
    }

    private var detail: String {
        var parts: [String] = []
        if !rule.name.isEmpty { parts.append(rule.name) }
        parts.append(rule.match == .subtree ? "このパス以下" : "完全一致")
        parts.append(rule.includeSubdomains ? "サブドメインを含む" : "このホストのみ")
        return parts.joined(separator: " ・ ")
    }
}

/// 全体スイッチと、基本ブロック・追加ブロック・適用状態の表示（仕様書 FR-05 / FR-07）。
private struct StatusSection: View {
    @Environment(RuleStore.self) private var store
    let attempt: (() throws -> Void) -> Void

    var body: some View {
        Section {
            Toggle("ブロックを有効にする", isOn: Binding(
                get: { store.configuration.isEnabled },
                set: { value in attempt { try store.setGlobalEnabled(value) } }
            ))
            .disabled(store.loadProblem != nil)

            contentBlockerRow
            applyRow
            webExtensionRow
        } header: {
            Text("状態")
        } footer: {
            if !store.configuration.isEnabled {
                Text("一括停止中です。ルールは保持されますが、どの URL もブロックされません。")
            }
        }
    }

    @ViewBuilder private var contentBlockerRow: some View {
        switch store.contentBlockerEnabled {
        case true?:
            StatusRow(title: "基本ブロック", detail: "コンテンツブロッカーは有効です。", symbol: "checkmark.circle.fill", tint: .green)
        case false?:
            StatusRow(
                title: "基本ブロック",
                detail: "コンテンツブロッカーが無効です。「設定」>「アプリ」>「Safari」>「機能拡張」で「ShortBlock」をオンにしてください。",
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case nil:
            StatusRow(title: "基本ブロック", detail: "コンテンツブロッカーの状態を確認できません。", symbol: "questionmark.circle.fill", tint: .secondary)
        }
    }

    @ViewBuilder private var applyRow: some View {
        switch store.applyStatus {
        case .notSaved:
            EmptyView()
        case .applying:
            StatusRow(title: "ルールの反映", detail: "Safari に反映しています…", symbol: "arrow.triangle.2.circlepath", tint: .secondary)
        case .applied(let revision):
            if store.contentBlockerEnabled == false {
                StatusRow(
                    title: "ルールの反映",
                    detail: "ルールは保存されていますが、コンテンツブロッカーが無効のためブロックされません。",
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            } else {
                StatusRow(title: "ルールの反映", detail: "最新の設定を Safari に渡しました（リビジョン \(revision)）。", symbol: "checkmark.circle.fill", tint: .green)
            }
        case .pending:
            StatusRow(title: "ルールの反映", detail: "最新の設定はまだ Safari に反映されていません。", symbol: "clock.fill", tint: .orange)
            retryButton
        case .failed(let message):
            StatusRow(
                title: "ルールの反映",
                detail: "反映に失敗しました。Safari では直前に反映できたルールが使われています。" + (message.map { "\n\($0)" } ?? ""),
                symbol: "xmark.octagon.fill",
                tint: .red
            )
            retryButton
        case .unknown(let message):
            StatusRow(
                title: "ルールの反映",
                detail: "適用状態が不明です。Safari がどのルールを使っているか確認できません。" + (message.map { "\n\($0)" } ?? ""),
                symbol: "questionmark.circle.fill",
                tint: .red
            )
            retryButton
        }
    }

    private var retryButton: some View {
        Button("もう一度反映する") { store.retryApply() }
    }

    private var webExtensionRow: some View {
        Group {
            if let date = store.extensionLastContact {
                StatusRow(
                    title: "ページ内遷移への対応",
                    detail: "Web 機能拡張「ShortBlock SPA ガード」から \(date.formatted(.relative(presentation: .named))) に応答がありました。現在も有効かどうかは Safari の設定で確認してください。",
                    symbol: "checkmark.circle",
                    tint: .green
                )
            } else {
                StatusRow(
                    title: "ページ内遷移への対応",
                    detail: "未確認です。このままでは、YouTube のトップページからショートを開くような、サイト内のリンクからの移動はブロックされません。Safari の機能拡張で「ShortBlock SPA ガード」をオンにし、youtube.com などを「許可」にしてください。この「許可」は、ShortBlock がそのサイトで動作することへの許可です（メニューの「設定ガイド」参照）。",
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            }
        }
    }
}

private struct StatusRow: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }
}
