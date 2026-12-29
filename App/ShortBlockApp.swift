import SwiftUI

@main
struct ShortBlockApp: App {
    @State private var store = RuleStore.live()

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
    @State private var incomingDraft: RuleDraft?

    var body: some View {
        NavigationStack {
            RuleListView(showsOnboarding: $showsOnboarding)
        }
        .sheet(isPresented: $showsOnboarding) {
            OnboardingView {
                hasCompletedOnboarding = true
                showsOnboarding = false
            }
        }
        .sheet(item: $incomingDraft) { draft in
            NavigationStack {
                RuleEditorView(draft: draft)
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
        .onOpenURL(perform: handle)
    }

    /// `shortblock://add?url=...` で、URL を入力済みの追加画面を開く。
    private func handle(_ url: URL) {
        guard url.scheme == "shortblock", url.host() == "add",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let target = components.queryItems?.first(where: { $0.name == "url" })?.value,
              case .success(let extracted) = RuleValidator.extract(fromURL: target)
        else { return }
        var draft = RuleDraft()
        draft.host = extracted.host
        draft.path = extracted.path
        incomingDraft = draft
    }
}
