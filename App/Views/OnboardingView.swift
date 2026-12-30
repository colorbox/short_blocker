import SwiftUI
import UIKit

/// 初期設定の案内（仕様書 9.1）。アドレスを直接開いた場合のブロックと、
/// サイト内リンクのブロックを分けて説明する。
struct OnboardingView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.openURL) private var openURL
    let onFinish: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Short Blocker は、YouTube ショートなどのショート動画を Safari でブロックします。サイト全体ではなく特定の場所（例: youtube.com の /shorts）だけを止めるので、通常の動画はそのまま見られます。")
                    Text("使うには、Safari の機能拡張を 2 つオンにします。")
                }

                Section {
                    Step(number: 1, text: String(localized: "下のボタンで「設定」アプリを開く"))
                    Step(number: 2, text: String(localized: "一覧に戻り、「アプリ」>「Safari」>「機能拡張」を開く"))
                    Step(number: 3, text: String(localized: "「Short Blocker」をオンにする"))
                    settingsButton
                    switch store.contentBlockerEnabled {
                    case true?:
                        StatusLabel(text: String(localized: "オンになっています"), symbol: "checkmark.circle.fill", tint: .green)
                    case false?:
                        StatusLabel(text: String(localized: "まだオンになっていません"), symbol: "exclamationmark.triangle.fill", tint: .orange)
                    case nil:
                        EmptyView()
                    }
                } header: {
                    Text("1. ブロックを有効にする（必須）")
                } footer: {
                    Text("アドレスを直接開いた場合や、通常のリンクからの移動をブロックします。設定画面の構成は iOS のバージョンによって異なる場合があります。")
                }

                Section {
                    Step(number: 1, text: String(localized: "同じ「機能拡張」の画面で「Short Blocker サイト内ガード」を開き、「機能拡張を許可」をオンにする"))
                    Step(number: 2, text: String(localized: "その下に並ぶ youtube.com などを、「確認」から「許可」に変える"))
                    Text("「許可」は、Short Blocker がそのサイトで働けるようにする、という意味です。サイトを見られるようにする設定ではありません。「確認」や「拒否」のままではブロックできません。")
                        .font(.callout.weight(.semibold))
                    settingsButton
                    siteGuardStatus
                } header: {
                    Text("2. サイト内リンクのブロックを有効にする（YouTube などで必要）")
                } footer: {
                    Text("YouTube のようなサイトは、ページを読み込み直さずに画面を切り替えます。この設定をしないと、YouTube のトップページからショートを開いた場合などはブロックされません。対応サイトは YouTube、Instagram、Facebook、X、Reddit です。")
                }

                Section("知っておいてほしいこと") {
                    Label("対象は Safari だけです。YouTube などの公式アプリや他のブラウザには作用しません。", systemImage: "safari")
                    Label("サイト内リンクのブロックは完全ではありません。ブロック対象の画面が一瞬表示されることがあります。", systemImage: "bolt.horizontal")
                    Label("自己管理のためのアプリです。機能拡張をオフにすればブロックは解除されます。", systemImage: "person")
                    Label("ルールは端末内だけに保存され、閲覧した URL を記録・送信することはありません。", systemImage: "lock")
                }
            }
            .navigationTitle("はじめに")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // ブロックがまだ有効でないうちは、設定が済んだと誤解させない。
                    Button(store.contentBlockerEnabled == true ? String(localized: "完了") : String(localized: "あとで設定する"), action: onFinish)
                        .accessibilityIdentifier("onboarding.finish")
                }
            }
            .task { await store.refresh() }
            .onChange(of: store.contentBlockerEnabled) { _, enabled in
                if enabled == true {
                    AccessibilityNotification.Announcement(String(localized: "Short Blocker がオンになりました")).post()
                }
            }
        }
    }

    private var settingsButton: some View {
        Button("「設定」を開く", systemImage: "gear") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }

    @ViewBuilder private var siteGuardStatus: some View {
        let status = store.siteGuardStatus()
        if !status.unconfirmed.isEmpty {
            StatusLabel(
                text: String(localized: "まだ確認できていません: \(ListSeparator.join(status.unconfirmed))。手順のあと、Safari でそのサイトを一度開いてください。"),
                symbol: "exclamationmark.triangle.fill",
                tint: .orange
            )
        } else if !status.confirmed.isEmpty {
            StatusLabel(
                text: String(localized: "動作を確認しました: \(ListSeparator.join(status.confirmed))"),
                symbol: "checkmark.circle.fill",
                tint: .green
            )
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

/// 状態の表示。色は記号にだけ付け、文字は読みやすい通常の色にする。
struct StatusLabel: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

/// サイト名などを並べるときの区切り（日本語は「、」、英語は ", "）。
enum ListSeparator {
    static func join(_ items: [String]) -> String {
        items.joined(separator: String(localized: "、"))
    }
}
