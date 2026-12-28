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

    /// active.json → last-known-good.json → 同梱の空ルール、の順で最初に使えるものを選ぶ。
    private func rulesURL() -> URL {
        let bundled = Bundle.main.url(forResource: "blockerList", withExtension: "json")!
        guard let storage = try? SharedStorage.appGroup() else { return bundled }

        for candidate in [storage.activeRulesURL, storage.lastKnownGoodURL] {
            if let data = try? storage.read(candidate), (try? RuleCompiler.validateStructure(data)) != nil {
                return candidate
            }
        }
        return bundled
    }
}
