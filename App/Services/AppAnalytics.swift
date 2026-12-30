import Foundation

/// 利用状況の計測の窓口。
///
/// 送るのは「どの操作をしたか」だけで、ルールの内容（サイト名やパス）や URL は送らない。
/// 実際の送信先（Firebase）は `App/Analytics` 側で `sink` に差し込む。テストやスクリーンショット撮影では
/// 差し込まないので、何も送られない。
@MainActor
enum AppAnalytics {
    enum Event: String {
        case onboardingCompleted = "onboarding_completed"
        case presetAdded = "preset_added"
        case customRuleAdded = "custom_rule_added"
        case blockingToggled = "blocking_toggled"
    }

    static var sink: ((_ name: String, _ parameters: [String: String]) -> Void)?

    static func log(_ event: Event, _ parameters: [String: String] = [:]) {
        sink?(event.rawValue, parameters)
    }
}
