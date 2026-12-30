import SwiftUI

/// 任意の URL が現在のルールでブロックされるかを確認する（仕様書 FR-06）。
struct URLPreviewView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""

    var body: some View {
        Form {
            Section {
                TextField("https://www.youtube.com/shorts/abc", text: $urlText)
                    .accessibilityIdentifier("preview.url")
                    .urlInputStyle()
            } header: {
                Text("試したい URL")
            }

            Section {
                let trimmed = urlText.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Text("URL を入力すると、ブロックされるかどうかと、当てはまるルールを表示します。")
                        .foregroundStyle(.secondary)
                } else {
                    VerdictView(result: RuleMatcher.evaluate(trimmed, configuration: store.configuration))
                }
            } header: {
                Text("結果")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !store.configuration.isEnabled {
                        Text("ブロックを停止中のため、すべて「ブロックされません」になります。")
                    }
                    Text("保存済みのルールに当てはまるかどうかの判定です。実際に Safari でブロックするには、機能拡張の設定が済んでいる必要があります。")
                }
            }
        }
        .navigationTitle("ブロックされるか試す")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
                    .accessibilityIdentifier("preview.close")
            }
        }
    }
}
