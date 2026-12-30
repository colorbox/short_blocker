import SwiftUI

/// ルールの追加・編集（仕様書 9.3）。
struct RuleEditorView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State var draft: RuleDraft
    @State private var urlInput = ""
    @State private var urlError: String?
    /// URL から取り出したパスの、ブロック範囲の候補。
    @State private var pathCandidates: [String] = []
    @State private var testURL = ""
    @State private var saveError: String?
    @State private var confirmsDelete = false

    var body: some View {
        Form {
            Section {
                TextField("https://www.youtube.com/shorts/…", text: $urlInput)
                    .accessibilityIdentifier("editor.url")
                    .urlInputStyle()
                    .onSubmit(extractFromURL)
                Button("この URL から入力する", action: extractFromURL)
                    .accessibilityIdentifier("editor.extract")
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
                if let urlError { ErrorText(urlError) }
            } header: {
                Text("URL から入力")
            } footer: {
                Text("ブロックしたいページの URL を貼り付けると、下の項目に反映されます。")
            }

            if pathCandidates.count > 1 {
                Section {
                    Picker("どこまでブロックしますか？", selection: $draft.path) {
                        ForEach(Array(pathCandidates.enumerated()), id: \.element) { index, candidate in
                            Text(index == 0 ? String(localized: "\(candidate) で始まるすべてのページ（おすすめ）") : String(localized: "\(candidate) とその先だけ"))
                                .tag(candidate)
                        }
                    }
                    .pickerStyle(.inline)
                } footer: {
                    Text("個別のページだけを選ぶと、ほかのページはブロックされません。")
                }
            }

            Section {
                LabeledContent("サイト") {
                    TextField("youtube.com", text: $draft.host)
                        .urlInputStyle()
                        .multilineTextAlignment(.trailing)
                }
                if let message = draft.message(for: .host) { ErrorText(message) }
                // verbatim: 「www.」がリンクとして青く表示されないようにする。
                Toggle(isOn: $draft.includeSubdomains) {
                    Text(verbatim: String(localized: "www. や m. が付いたアドレスも対象にする"))
                }

                LabeledContent("ページの場所") {
                    TextField("/shorts", text: $draft.path)
                        .urlInputStyle()
                        .multilineTextAlignment(.trailing)
                }
                if let message = draft.message(for: .path) { ErrorText(message) }
                Picker("対象範囲", selection: $draft.match) {
                    Text("この場所から先すべて").tag(PathMatch.subtree)
                    Text("このページだけ").tag(PathMatch.exact)
                }
                Toggle("大文字と小文字を区別しない", isOn: $draft.caseInsensitivePath)
            } header: {
                Text("ブロックする場所")
            } footer: {
                if let note = unsupportedSiteNote { Text(note) }
            }

            Section {
                TextField("名前（任意）", text: $draft.name)
                Toggle("このルールを有効にする", isOn: $draft.isEnabled)
            }

            Section {
                TextField("試したい URL", text: $testURL)
                    .accessibilityIdentifier("editor.testURL")
                    .urlInputStyle()
                previewResult
            } header: {
                Text("ブロックされるか試す")
            } footer: {
                Text("入力中のルールでの判定です。実際に Safari でブロックするには、機能拡張の設定が済んでいる必要があります。")
            }

            if builtRule == nil {
                Section {
                    Text("サイトとページの場所を入力すると保存できます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let saveError {
                Section { ErrorText(saveError) }
            }

            if let original = draft.original {
                Section {
                    Button("このルールを削除", role: .destructive) { confirmsDelete = true }
                }
                .confirmationDialog(
                    "「\(original.displayName)」を削除しますか？",
                    isPresented: $confirmsDelete,
                    titleVisibility: .visible
                ) {
                    Button("削除", role: .destructive) { delete(original) }
                    Button("キャンセル", role: .cancel) {}
                }
            }
        }
        .navigationTitle(draft.isEditing ? String(localized: "ルールを編集") : String(localized: "ルールを追加"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { dismiss() }
                    .accessibilityIdentifier("editor.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
                    .disabled(builtRule == nil)
            }
        }
    }

    private var builtRule: BlockingRule? {
        try? draft.build().get()
    }

    /// サイト内リンクのブロック（Web Extension）が働かないサイトであることの注意。
    private var unsupportedSiteNote: String? {
        guard let rule = builtRule, SupportedSites.site(forHost: rule.host) == nil else { return nil }
        return String(localized: "このサイトでは、アドレスを直接開いた場合はブロックされますが、サイト内のリンクから開いた場合はブロックできないことがあります。")
    }

    @ViewBuilder private var previewResult: some View {
        let trimmed = testURL.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            EmptyView()
        } else if var rule = builtRule {
            let _ = rule.isEnabled = true
            VerdictView(result: RuleMatcher.evaluate(trimmed, rules: [rule]), showsRules: false)
        } else {
            Text("サイトとページの場所を正しく入力すると試せます。")
                .foregroundStyle(.secondary)
        }
    }

    private func extractFromURL() {
        switch RuleValidator.extract(fromURL: urlInput) {
        case .success(let extracted):
            draft.host = extracted.host
            // 個別のページ（/shorts/abc123）ではなく、最も広い範囲（/shorts）を既定にする。
            pathCandidates = RuleDraft.pathCandidates(for: extracted.path)
            draft.path = pathCandidates.first ?? extracted.path
            urlError = nil
            if testURL.isEmpty { testURL = urlInput.trimmingCharacters(in: .whitespaces) }
        case .failure(let issue):
            urlError = issue.message
        }
    }

    private func save() {
        guard let rule = builtRule else { return }
        do {
            if draft.isEditing {
                try store.updateRule(rule)
            } else {
                try store.addRule(rule)
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func delete(_ rule: BlockingRule) {
        do {
            try store.deleteRules(ids: [rule.id])
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

struct ErrorText: View {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(.red)
    }
}

/// 判定結果の表示。色だけに頼らず、記号と文言でも示す。
struct VerdictView: View {
    let result: Result<RuleMatcher.Evaluation, ParsedURL.ParseError>
    var showsRules = true

    var body: some View {
        switch result {
        case .failure(.unsupportedScheme):
            Label("http / https 以外の URL は対象外です。", systemImage: "minus.circle")
                .foregroundStyle(.secondary)
        case .failure:
            Label("URL として読み取れません。https://… の形で入力してください。", systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
        case .success(let evaluation):
            VStack(alignment: .leading, spacing: 6) {
                switch evaluation.verdict {
                case .block:
                    StatusLabel(text: String(localized: "ブロックされます"), symbol: "hand.raised.fill", tint: .red)
                case .allow:
                    StatusLabel(text: String(localized: "ブロックされません"), symbol: "checkmark.circle.fill", tint: .green)
                }
                Text("判定に使った値: \(evaluation.url.host)\(evaluation.url.path)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                if evaluation.url.port != nil {
                    Text("「:8080」のような番号付きのアドレスはルールの対象外です。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if showsRules {
                    ForEach(evaluation.matchedRules) { rule in
                        Text("当てはまったルール: \(rule.displayName)")
                            .font(.footnote)
                    }
                }
            }
        }
    }
}

extension View {
    /// URL・サイト名・場所の入力欄に共通の設定。
    func urlInputStyle() -> some View {
        self
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
