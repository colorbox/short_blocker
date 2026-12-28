import Foundation
import SafariServices

/// Web Extension の Background Script と共有設定の橋渡し（仕様書 3.1 の Native Handler）。
/// アプリが起動していなくても App Group を直接参照して応答する。
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        let message = request?.userInfo?[SFExtensionMessageKey]

        Task {
            let response = await Self.respond(to: message)
            let item = NSExtensionItem()
            item.userInfo = [SFExtensionMessageKey: response]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }

    private static func respond(to message: Any?) async -> [String: Any] {
        guard let storage = try? SharedStorage.appGroup() else {
            return ["ok": false, "error": "storage-unavailable", "message": "共有領域を利用できません。"]
        }
        let pipeline = RulePipeline(storage: storage, reloader: SafariContentBlockerReloader())
        return await ExtensionMessageRouter(pipeline: pipeline).handle(message)
    }
}
