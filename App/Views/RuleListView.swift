import SwiftUI

/// ホーム画面: 全体スイッチ、ブロックの状態、サイト別のルール一覧（仕様書 9.2）。
struct RuleListView: View {
    @Environment(RuleStore.self) private var store
    @Binding var showsOnboarding: Bool

    @State private var editorDraft: RuleDraft?
    @State private var showsPresets = false
    @State private var showsPreview = false
    @State private var errorMessage: String?
    @State private var pendingDelete: [BlockingRule] = []
    @State private var confirmsReset = false
    /// 最初のルールを追加した直後に、次にすることを案内する。
    @State private var showsFirstRuleHint = false

    var body: some View {
        List {
            if let warning = store.storageWarning {
                Section {
                    ProblemLabel(
                        text: String(localized: "アプリの設定に問題があり、Safari にルールを渡せません。アプリを入れ直しても直らない場合は、開発者にお問い合わせください。"),
                        detail: warning
                    )
                }
            }
            if let problem = store.loadProblem {
                loadProblemSection(problem)
            }

            StatusSection(attempt: attempt, showsOnboarding: $showsOnboarding)

            if showsFirstRuleHint {
                Section {
                    StatusLabel(
                        text: String(localized: "追加しました。Safari で youtube.com/shorts を開いて、ブロックされるか確かめてください。"),
                        symbol: "checkmark.circle.fill",
                        tint: .green
                    )
                }
            }

            if store.configuration.rules.isEmpty {
                emptySection
            } else {
                ForEach(groupedRules, id: \.host) { group in
                    Section(group.host) {
                        ForEach(group.rules) { rule in
                            RuleRow(rule: rule) { isEnabled in
                                attempt { try store.setRuleEnabled(id: rule.id, isEnabled) }
                            } onEdit: {
                                editorDraft = RuleDraft(editing: rule)
                            }
                        }
                        .onDelete { offsets in
                            // スワイプだけで消えてしまわないよう、確認を挟む。
                            pendingDelete = offsets.map { group.rules[$0] }
                        }
                    }
                }
            }
        }
        .navigationTitle("Short Blocker")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("ブロックされるか試す", systemImage: "magnifyingglass") { showsPreview = true }
                        .accessibilityIdentifier("menu.preview")
                    Button("ブロックできるサイト一覧", systemImage: "square.stack") { showsPresets = true }
                        .accessibilityIdentifier("menu.presets")
                    Button("設定ガイド", systemImage: "questionmark.circle") { showsOnboarding = true }
                        .accessibilityIdentifier("menu.guide")
                } label: {
                    Label("メニュー", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("home.menu")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("ルールを追加", systemImage: "plus") { editorDraft = RuleDraft() }
                    .accessibilityIdentifier("home.add")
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
        .confirmationDialog(deleteTitle, isPresented: deleteBinding, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                let ids = Set(pendingDelete.map(\.id))
                pendingDelete = []
                attempt { try store.deleteRules(ids: ids) }
            }
            Button("キャンセル", role: .cancel) { pendingDelete = [] }
        }
        .confirmationDialog(
            "保存したルールをすべて消して、最初からやり直します。元に戻せません。",
            isPresented: $confirmsReset,
            titleVisibility: .visible
        ) {
            Button("初期化する", role: .destructive) { attempt { try store.resetConfiguration() } }
            Button("キャンセル", role: .cancel) {}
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
                Text("YouTube ショートなどのショート動画を Safari でブロックします。サイト全体ではなく、/shorts のような特定の場所だけを止めます。")
                    .foregroundStyle(.secondary)
                Button("YouTube ショートをブロック") {
                    attempt {
                        try store.addPreset(.youtubeShorts)
                        showsFirstRuleHint = true
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("ほかのサイトを見る") { showsPresets = true }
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
            case .unreadable(let reason):
                ProblemLabel(
                    text: String(localized: "保存したルールを読み込めませんでした。Safari では前回のルールが引き続き使われます。画面を下に引いて、もう一度読み込んでください。"),
                    detail: reason
                )
            case .corrupted(let reason):
                ProblemLabel(
                    text: String(localized: "保存したルールが壊れていて読み込めません。Safari では前回のルールが引き続き使われます。直らない場合は、下のボタンで初期化してください。"),
                    detail: reason
                )
                Button("ルールを初期化してやり直す", role: .destructive) { confirmsReset = true }
            case .unsupportedSchema(let version):
                ProblemLabel(
                    text: String(localized: "このルールは新しいバージョンのアプリで作成されています。App Store でアプリを更新してください。"),
                    detail: String(localized: "形式 v\(version)")
                )
            }
        }
    }

    private var deleteTitle: String {
        pendingDelete.count == 1
            ? String(localized: "「\(pendingDelete[0].displayName)」を削除しますか？")
            : String(localized: "\(pendingDelete.count) 件のルールを削除しますか？")
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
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

/// 問題の説明と、問い合わせ時に役立つ詳細（小さく添える）。
private struct ProblemLabel: View {
    let text: String
    let detail: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}

private struct RuleRow: View {
    let rule: BlockingRule
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack {
            Button(action: onEdit) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.displayName)
                            .foregroundStyle(.primary)
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(rule.displayName)、\(rule.host) の \(rule.path)")
            .accessibilityHint("ルールを編集")

            Toggle("\(rule.displayName) を有効にする", isOn: Binding(get: { rule.isEnabled }, set: { onToggle($0) }))
                .labelsHidden()
        }
    }

    private var detail: String {
        let location = rule.host + rule.path
        var text = rule.match == .subtree
            ? String(localized: "\(location) で始まるページ")
            : String(localized: "\(location) のみ")
        if !rule.includeSubdomains { text += String(localized: "（www. などは対象外）") }
        return text
    }
}

/// 全体スイッチと、ブロックが実際に働いているかどうかの表示（仕様書 FR-05 / FR-07）。
private struct StatusSection: View {
    @Environment(RuleStore.self) private var store
    let attempt: (() throws -> Void) -> Void
    @Binding var showsOnboarding: Bool

    var body: some View {
        Section("ブロックの状態") {
            Toggle("ブロックする", isOn: Binding(
                get: { store.configuration.isEnabled },
                set: { value in attempt { try store.setGlobalEnabled(value) } }
            ))
            .disabled(store.loadProblem != nil)

            if store.configuration.isEnabled {
                contentBlockerRow
                applyRow
                siteGuardRow
                if needsSetup {
                    Button("設定ガイドを開く", systemImage: "questionmark.circle") { showsOnboarding = true }
                }
            } else {
                // 停止中に「オン」「反映済み」の緑の表示が並ぶと、ブロックされていると誤解する。
                StatusRow(
                    title: String(localized: "ブロックを停止中です"),
                    detail: String(localized: "ルールは残っていますが、どのページもブロックされません。"),
                    symbol: "pause.circle.fill",
                    tint: .orange
                )
            }
        }
    }

    private var needsSetup: Bool {
        store.contentBlockerEnabled == false || !store.siteGuardStatus().unconfirmed.isEmpty
    }

    @ViewBuilder private var contentBlockerRow: some View {
        switch store.contentBlockerEnabled {
        case true?:
            StatusRow(title: String(localized: "ブロックの機能拡張"), detail: String(localized: "Safari の機能拡張「Short Blocker」はオンになっています。"), symbol: "checkmark.circle.fill", tint: .green)
        case false?:
            StatusRow(
                title: String(localized: "ブロックの機能拡張"),
                detail: String(localized: "Safari の機能拡張「Short Blocker」がオフです。このままではブロックされません。"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case nil:
            StatusRow(title: String(localized: "ブロックの機能拡張"), detail: String(localized: "機能拡張「Short Blocker」の状態を確認できません。画面を下に引いて更新してください。"), symbol: "questionmark.circle.fill", tint: .secondary)
        }
    }

    @ViewBuilder private var applyRow: some View {
        switch store.applyStatus {
        case .notSaved:
            EmptyView()
        case .applying:
            StatusRow(title: String(localized: "ルールの反映"), detail: String(localized: "Safari に反映しています…"), symbol: "arrow.triangle.2.circlepath", tint: .secondary)
        case .applied:
            if store.contentBlockerEnabled == false {
                StatusRow(
                    title: String(localized: "ルールの反映"),
                    detail: String(localized: "ルールは保存されていますが、機能拡張「Short Blocker」がオフのためブロックされません。"),
                    symbol: "exclamationmark.triangle.fill",
                    tint: .orange
                )
            } else {
                StatusRow(title: String(localized: "ルールの反映"), detail: String(localized: "ルールは Safari に反映済みです。"), symbol: "checkmark.circle.fill", tint: .green, identifier: "status.applied")
            }
        case .pending:
            StatusRow(title: String(localized: "ルールの反映"), detail: String(localized: "まだ Safari に反映されていません。"), symbol: "clock.fill", tint: .orange)
            retryButton
        case .failed(let message):
            StatusRow(
                title: String(localized: "ルールの反映"),
                detail: String(localized: "反映に失敗しました。Safari では、前回反映できたルールが使われています。") + (message.map { "\n\($0)" } ?? ""),
                symbol: "xmark.octagon.fill",
                tint: .red
            )
            retryButton
        case .unknown(let message):
            StatusRow(
                title: String(localized: "ルールの反映"),
                detail: String(localized: "Safari に反映できたか確認できません。「もう一度反映する」を押してください。") + (message.map { "\n\($0)" } ?? ""),
                symbol: "questionmark.circle.fill",
                tint: .red
            )
            retryButton
        }
        if let error = store.lastApplyError {
            StatusRow(title: String(localized: "反映をやり直せませんでした"), detail: error, symbol: "xmark.octagon.fill", tint: .red)
        }
    }

    private var retryButton: some View {
        Button("もう一度反映する") { store.retryApply() }
    }

    /// サイト内リンクのブロック（Web Extension）が、ルールのある対応サイトで動いているか。
    /// 「サイトを開いたときに機能拡張から通信があったか」でしか確かめられない。
    @ViewBuilder private var siteGuardRow: some View {
        let status = store.siteGuardStatus()
        if !status.unconfirmed.isEmpty {
            StatusRow(
                title: String(localized: "サイト内リンクのブロック"),
                detail: String(localized: "未確認: \(ListSeparator.join(status.unconfirmed))\nこのままでは、YouTube のトップページからショートを開くような、サイト内のリンクからの移動はブロックされません。Safari の機能拡張で「Short Blocker サイト内ガード」をオンにし、このサイトを「許可」にしてから、Safari で一度開いてください。「許可」は、Short Blocker がそのサイトで働けるようにする設定です。"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
        } else if !status.confirmed.isEmpty {
            StatusRow(
                title: String(localized: "サイト内リンクのブロック"),
                detail: String(localized: "動作を確認済み: \(ListSeparator.join(status.confirmed))"),
                symbol: "checkmark.circle.fill",
                tint: .green,
                identifier: "status.siteGuard.confirmed"
            )
        }
    }
}

private struct StatusRow: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    /// UI テストが言語に関係なく探すための識別子。
    var identifier: String?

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
        .accessibilityIdentifier(identifier ?? "")
    }
}
