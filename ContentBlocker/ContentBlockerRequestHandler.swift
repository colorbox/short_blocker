import Foundation

/// Safari からの要求に対し、共有領域の候補ルールを返す（仕様書 6.2 の手順 4）。
final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = NSExtensionItem()
        if let provider = NSItemProvider(contentsOf: rulesURL()) {
            item.attachments = [provider]
        }
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }

    /// 共有領域のルール、なければ同梱の既定ルール（何も遮断しない）を返す。
    private func rulesURL() -> URL {
        // blockerList.json はこの拡張機能に必ず同梱している（project.yml のリソース）。
        let bundled = Bundle.main.url(forResource: "blockerList", withExtension: "json")!
        guard let storage = try? SharedStorage.appGroup() else { return bundled }
        return storage.firstValidRulesURL(fallback: bundled)
    }
}
