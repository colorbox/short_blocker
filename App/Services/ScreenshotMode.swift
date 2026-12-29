#if DEBUG
import Foundation
import UIKit

/// App Store 用スクリーンショットの撮影時だけ使う構成（`-SBScreenshots` 付きで起動したとき）。
/// 実際の共有領域や Safari には触れず、見本のルールと「すべて有効」の状態を表示する。
enum ScreenshotMode {
    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-SBScreenshots")
    }

    @MainActor
    static func makeStore() -> RuleStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortBlockScreenshots-\(UUID().uuidString)", isDirectory: true)
        let storage = SharedStorage(baseURL: directory)
        let safari = AlwaysEnabledSafari()
        let pipeline = RulePipeline(storage: storage, reloader: safari)
        _ = try? pipeline.commit { configuration in
            // 画面の広い iPad では、余白が目立たないよう多めに並べる。
            let presets: [Preset] = UIDevice.current.userInterfaceIdiom == .pad
                ? [.youtubeShorts, .instagramReels, .xExplore]
                : [.youtubeShorts, .instagramReels]
            for preset in presets {
                configuration.rules.append(contentsOf: preset.rulesToAdd(to: configuration.rules))
            }
            configuration.enabledAdapters = ["youtube"]
        }
        try? storage.writeJSON(
            ExtensionContact(sites: Dictionary(uniqueKeysWithValues: SupportedSites.hosts.map { ($0, Date().addingTimeInterval(-180)) })),
            to: storage.extensionContactURL
        )
        return RuleStore(pipeline: pipeline, stateChecker: safari)
    }

    private struct AlwaysEnabledSafari: ContentBlockerReloading, ContentBlockerStateChecking {
        func reloadContentBlocker() async throws {}
        func contentBlockerIsEnabled() async -> Bool? { true }
    }
}
#endif
