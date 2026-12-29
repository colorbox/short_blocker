import SwiftUI

/// 初期設定の案内（仕様書 9.1）。基本ブロックと追加ブロックを分けて説明する。
struct OnboardingView: View {
    @Environment(RuleStore.self) private var store
    let onFinish: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("ShortBlock は、YouTube ショートなどのショート動画を Safari でブロックします。サイト全体ではなく特定のパス（例: youtube.com の /shorts）だけを止めるので、通常の動画はそのまま見られます。利用には Safari の機能拡張を有効にする必要があります。")
                }

                Section {
                    Step(number: 1, text: "「設定」アプリを開く")
                    Step(number: 2, text: "「アプリ」>「Safari」>「機能拡張」を開く")
                    Step(number: 3, text: "「ShortBlock」をオンにする")
                    switch store.contentBlockerEnabled {
                    case true?:
                        Label("有効になっています", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case false?:
                        Label("まだ有効になっていません", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case nil:
                        EmptyView()
                    }
                } header: {
                    Text("基本ブロックを有効にする（必須）")
                } footer: {
                    Text("アドレスバーへの入力やリンクからの通常のページ移動を遮断します。設定画面の構成は iOS のバージョンによって異なる場合があります。")
                }

                Section {
                    Step(number: 1, text: "同じ「機能拡張」の画面で「ShortBlock SPA ガード」を開き、「機能拡張を許可」をオンにする")
                    Step(number: 2, text: "その下に並ぶ youtube.com などの対応サイトを、「確認」から「許可」に変える（ShortBlock がそのサイトで動作することへの許可）")
                } header: {
                    Text("サイト内のリンクからの移動もブロックする（YouTube などでは必要）")
                } footer: {
                    Text("YouTube のようなサイトは、ページを読み込み直さずに画面を切り替えます。この設定をしないと、YouTube のトップページからショートを開いた場合などはブロックされません。ここでの「許可」は、サイトの閲覧を許可する意味ではなく、ShortBlock がそのサイトで動作することへの許可です。「確認」や「拒否」のままではブロックできません。対応サイトは YouTube、Instagram、Facebook、X、Reddit です。")
                }

                Section("知っておいてほしいこと") {
                    Label("対象は Safari だけです。YouTube などの公式アプリや他のブラウザには作用しません。", systemImage: "safari")
                    Label("ページ内遷移への対応はベストエフォートです。ブロック対象の画面が一瞬表示されることがあります。", systemImage: "bolt.horizontal")
                    Label("自己管理のためのアプリです。機能拡張をオフにすればブロックは解除されます。", systemImage: "person")
                    Label("設定は端末内だけに保存され、閲覧した URL を記録・送信することはありません。", systemImage: "lock")
                }
            }
            .navigationTitle("はじめに")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了", action: onFinish)
                }
            }
            .task { await store.refresh() }
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(.tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("手順 \(number)、\(text)")
    }
}
