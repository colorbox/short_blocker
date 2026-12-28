import SwiftUI

/// ルールの追加・編集（仕様書 9.3）。
struct RuleEditorView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State var draft: RuleDraft
    @State private var urlInput = ""
    @State private var urlError: String?
    @State private var testURL = ""
    @State private var saveError: String?

    var body: some View {
        Form {
            Section {
                TextField("https://www.youtube.com/shorts/…", text: $urlInput)
                    .urlInputStyle()
                    .onSubmit(extractFromURL)
                Button("ホストとパスを取り出す", action: extractFromURL)
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
                if let urlError { ErrorText(urlError) }
            } header: {
                Text("URL から入力")
            } footer: {
                Text("ブロックしたいページの URL を貼り付けると、下の項目に反映されます。")
            }

            Section("ブロックする場所") {
                LabeledContent("ホスト") {
                    TextField("youtube.com", text: $draft.host)
                        .urlInputStyle()
                        .multilineTextAlignment(.trailing)
                }
                if let message = draft.message(for: .host) { ErrorText(message) }
                Toggle("サブドメインを含める", isOn: $draft.includeSubdomains)

                LabeledContent("パス") {
                    TextField("/shorts", text: $draft.path)
                        .urlInputStyle()
                        .multilineTextAlignment(.trailing)
                }
                if let message = draft.message(for: .path) { ErrorText(message) }
                Picker("一致方式", selection: $draft.match) {
                    Text("このパス以下").tag(PathMatch.subtree)
                    Text("完全一致").tag(PathMatch.exact)
                }
            }

            Section {
                TextField("名前（任意）", text: $draft.name)
                Toggle("このルールを有効にする", isOn: $draft.isEnabled)
            }

            Section {
                TextField("判定したい URL", text: $testURL)
                    .urlInputStyle()
                previewResult
            } header: {
                Text("判定プレビュー")
            } footer: {
                Text("入力中のルールによる論理判定です。Safari での実際の遮断状態とは異なる場合があります。")
            }

            if let saveError {
                Section { ErrorText(saveError) }
            }
        }
        .navigationTitle(draft.isEditing ? "ルールを編集" : "ルールを追加")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { dismiss() }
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

    @ViewBuilder private var previewResult: some View {
        let trimmed = testURL.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            EmptyView()
        } else if var rule = builtRule {
            let _ = rule.isEnabled = true
            VerdictView(result: RuleMatcher.evaluate(trimmed, rules: [rule]), showsRules: false)
        } else {
            Text("ホストとパスを正しく入力すると判定できます。")
                .foregroundStyle(.secondary)
        }
    }

    private func extractFromURL() {
        switch RuleValidator.extract(fromURL: urlInput) {
        case .success(let extracted):
            draft.host = extracted.host
            draft.path = extracted.path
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

/// 判定結果（BLOCK / ALLOW / 判定不能）の表示。色だけに頼らず、記号と文言でも示す。
struct VerdictView: View {
    let result: Result<RuleMatcher.Evaluation, ParsedURL.ParseError>
    var showsRules = true

    var body: some View {
        switch result {
        case .failure(.unsupportedScheme):
            Label("http / https 以外の URL は対象外です。", systemImage: "minus.circle")
                .foregroundStyle(.secondary)
        case .failure:
            Label("URL として解釈できません。", systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
        case .success(let evaluation):
            VStack(alignment: .leading, spacing: 6) {
                switch evaluation.verdict {
                case .block:
                    Label("BLOCK — この URL は遮断の対象です", systemImage: "hand.raised.fill")
                        .foregroundStyle(.red)
                case .allow:
                    Label("ALLOW — この URL は遮断されません", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Text("判定に使った値: \(evaluation.url.host)\(evaluation.url.path)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                if evaluation.url.port != nil {
                    Text("標準以外のポートを指定した URL はルールの対象外です。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if showsRules {
                    ForEach(evaluation.matchedRules) { rule in
                        Text("一致したルール: \(rule.displayName)")
                            .font(.footnote)
                    }
                }
            }
        }
    }
}

extension View {
    /// URL・ホスト・パスの入力欄に共通の設定。
    func urlInputStyle() -> some View {
        self
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
