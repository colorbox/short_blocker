import SwiftUI

@main
struct ShortBlockApp: App {
    @State private var store = RuleStore.live()

    init() {
        FirebaseAnalyticsSink.startIfAvailable()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}

struct RootView: View {
    @Environment(RuleStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var showsOnboarding = false

    var body: some View {
        NavigationStack {
            RuleListView(showsOnboarding: $showsOnboarding)
        }
        .sheet(isPresented: $showsOnboarding) {
            OnboardingView {
                if !hasCompletedOnboarding { AppAnalytics.log(.onboardingCompleted) }
                hasCompletedOnboarding = true
                showsOnboarding = false
            }
        }
        .task {
            if !hasCompletedOnboarding { showsOnboarding = true }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // 前面に戻るたびに、拡張機能の状態と未反映の設定を確認し直す。
            if phase == .active {
                Task { await store.refresh() }
            }
        }
        // `shortblock://` は Web Extension のポップアップからアプリを開くためだけに使う。
        // リンクの内容でルールを作ることはしない（Web ページから呼び出せるため）。
        .onOpenURL { _ in }
    }
}
