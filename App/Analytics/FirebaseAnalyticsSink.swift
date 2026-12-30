import FirebaseAnalytics
import FirebaseCore
import Foundation

/// Firebase Analytics への接続。アプリ本体だけが使う（機能拡張には入れない）。
@MainActor
enum FirebaseAnalyticsSink {
    /// 設定ファイル（GoogleService-Info.plist、Git 管理外）があるときだけ計測を始める。
    /// テストとスクリーンショット撮影では始めない。
    static func startIfAvailable() {
        #if DEBUG
        if ScreenshotMode.isActive { return }
        #endif
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
        else { return }
        FirebaseApp.configure()
        AppAnalytics.sink = { name, parameters in
            Analytics.logEvent(name, parameters: parameters.isEmpty ? nil : parameters)
        }
    }
}
