import Foundation

/// Safari の設定で Content Blocker が有効かどうかを調べる窓口。テストでは差し替える。
protocol ContentBlockerStateChecking: Sendable {
    /// 有効なら true、無効なら false、確認できなければ nil。
    func contentBlockerIsEnabled() async -> Bool?
}

/// アプリから見た Content Blocker への操作（再読み込みと状態確認）。
typealias ContentBlockerService = ContentBlockerReloading & ContentBlockerStateChecking

extension SafariContentBlockerReloader: ContentBlockerStateChecking {
    func contentBlockerIsEnabled() async -> Bool? {
        try? await isEnabled()
    }
}
