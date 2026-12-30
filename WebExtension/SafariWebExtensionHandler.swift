import Foundation
import SafariServices

/// Web Extension の Background Script と共有設定の橋渡し（仕様書 3.1 の Native Handler）。
/// アプリが起動していなくても App Group を直接参照して応答する。
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        // メッセージは JSON として受け渡す（別のタスクへ安全に渡せる値にする。JSON にできない値は不正として扱う）。
        let message = request?.userInfo?[SFExtensionMessageKey]
        let payload = message.flatMap { JSONSerialization.isValidJSONObject($0) ? try? JSONSerialization.data(withJSONObject: $0) : nil }
        let reply = Reply(context: context)

        Task {
            let response = await Self.respond(to: payload.flatMap { try? JSONSerialization.jsonObject(with: $0) })
            reply.send((try? JSONSerialization.data(withJSONObject: response)) ?? Data("{\"ok\":false}".utf8))
        }
    }

    /// 応答の送り先。NSExtensionContext は Sendable ではないが、応答を 1 回返すためだけに使う。
    private struct Reply: @unchecked Sendable {
        let context: NSExtensionContext

        func send(_ json: Data) {
            let item = NSExtensionItem()
            item.userInfo = [SFExtensionMessageKey: (try? JSONSerialization.jsonObject(with: json)) ?? ["ok": false]]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }

    private static func respond(to message: Any?) async -> [String: Any] {
        guard let storage = try? SharedStorage.appGroup() else {
            return ["ok": false, "error": "storage-unavailable", "message": String(localized: "共有領域を利用できません。")]
        }
        let pipeline = RulePipeline(storage: storage, reloader: SafariContentBlockerReloader())
        return await ExtensionMessageRouter(pipeline: pipeline).handle(message)
    }
}
