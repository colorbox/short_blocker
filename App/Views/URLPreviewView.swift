import SwiftUI

/// 任意の URL が現在の設定で遮断されるかを確認する（仕様書 FR-06）。
struct URLPreviewView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""

    var body: some View {
        Form {
            Section {
                TextField("https://www.youtube.com/shorts/abc", text: $urlText)
                    .urlInputStyle()
            } header: {
                Text("判定したい URL")
            }

            Section {
                let trimmed = urlText.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Text("URL を入力すると、一致するルールと遮断の可否を表示します。")
                        .foregroundStyle(.secondary)
                } else {
                    VerdictView(result: RuleMatcher.evaluate(trimmed, configuration: store.configuration))
                }
            } header: {
                Text("結果")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !store.configuration.isEnabled {
                        Text("一括停止中のため、すべての URL が ALLOW になります。")
                    }
                    Text("これは保存済みの設定による論理判定です。Safari での実際の遮断は、コンテンツブロッカーが有効で、ルールが反映済みの場合に行われます。")
                }
            }
        }
        .navigationTitle("判定プレビュー")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
            }
        }
    }
}
