import Foundation
import SafariServices

/// SFContentBlockerManager を使った実際の再読み込み。
struct SafariContentBlockerReloader: ContentBlockerReloading {
    let identifier: String

    init(identifier: String = SharedStorage.contentBlockerIdentifier) {
        self.identifier = identifier
    }

    func reloadContentBlocker() async throws {
        try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: identifier)
    }

    /// Safari の設定で Content Blocker が有効になっているか。
    /// ルールが個別に正しく機能しているかまでは保証しない。
    func isEnabled() async throws -> Bool {
        try await SFContentBlockerManager.stateOfContentBlocker(withIdentifier: identifier).isEnabled
    }
}
