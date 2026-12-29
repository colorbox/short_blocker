import XCTest

/// App Store 用スクリーンショットを撮る。`fastlane screenshots` から実行する。
/// アプリは `-SBScreenshots` で見本データを表示する（App/Services/ScreenshotMode.swift）。
@MainActor
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        setupSnapshot(app)
    }

    private func launch(onboardingCompleted: Bool = true) {
        app.launchArguments += ["-SBScreenshots", "-hasCompletedOnboarding", onboardingCompleted ? "YES" : "NO"]
        app.launch()
    }

    func testCaptureScreens() {
        launch()

        XCTAssertTrue(app.staticTexts["/reels"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["基本ブロック"].waitForExistence(timeout: 10))
        snapshot("01-Home")

        app.buttons["ルールを追加"].tap()
        let urlField = app.textFields["https://www.youtube.com/shorts/…"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 5))
        urlField.tap()
        urlField.typeText("https://x.com/explore")
        app.buttons["ホストとパスを取り出す"].tap()
        // 取り出しに使った URL は、判定プレビューの欄にも自動で入る。
        dismissKeyboard()
        snapshot("03-AddRule")
        app.buttons["キャンセル"].tap()

        openMenuItem("判定プレビュー")
        let previewField = app.textFields["https://www.youtube.com/shorts/abc"]
        XCTAssertTrue(previewField.waitForExistence(timeout: 5))
        previewField.tap()
        previewField.typeText("https://m.youtube.com/shorts/abc123")
        dismissKeyboard()
        snapshot("04-Preview")
        app.buttons["閉じる"].tap()

        openMenuItem("プリセット")
        XCTAssertTrue(app.navigationBars["プリセット"].waitForExistence(timeout: 5))
        snapshot("02-Presets")
    }

    func testCaptureOnboarding() {
        launch(onboardingCompleted: false)
        XCTAssertTrue(app.buttons["完了"].waitForExistence(timeout: 10))
        snapshot("05-Setup")
    }

    private func openMenuItem(_ title: String) {
        let menu = app.buttons["メニュー"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let item = app.buttons[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
    }

    private func dismissKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        app.typeText("\n")
    }
}
