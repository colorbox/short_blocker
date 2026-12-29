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

        XCTAssertTrue(element(containing: "反映済み").waitForExistence(timeout: 10))
        XCTAssertTrue(element(containing: "動作を確認済み").waitForExistence(timeout: 10))
        snapshot("01-Home")

        app.buttons["ルールを追加"].tap()
        let urlField = app.textFields["https://www.youtube.com/shorts/…"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 5))
        urlField.tap()
        urlField.typeText("https://www.instagram.com/explore/tags/cats")
        app.buttons["この URL から入力する"].tap()
        // どこまでブロックするかの候補が並ぶ。
        XCTAssertTrue(element(containing: "/explore で始まるすべてのページ").waitForExistence(timeout: 5))
        dismissKeyboard()
        snapshot("03-AddRule")
        app.buttons["キャンセル"].tap()

        openMenuItem("ブロックされるか試す")
        let previewField = app.textFields["https://www.youtube.com/shorts/abc"]
        XCTAssertTrue(previewField.waitForExistence(timeout: 5))
        previewField.tap()
        previewField.typeText("https://m.youtube.com/shorts/abc123")
        dismissKeyboard()
        snapshot("04-Preview")
        app.buttons["閉じる"].tap()

        openMenuItem("ブロックできるサイト一覧")
        XCTAssertTrue(app.navigationBars["ブロックできるサイト"].waitForExistence(timeout: 5))
        snapshot("02-Presets")
    }

    func testCaptureOnboarding() {
        launch(onboardingCompleted: false)
        XCTAssertTrue(app.buttons["完了"].waitForExistence(timeout: 10))
        snapshot("05-Setup")
    }

    private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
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
