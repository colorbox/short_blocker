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

        // 要素は識別子で探す（表示言語に左右されないようにするため）。
        XCTAssertTrue(element(identifier: "status.applied").waitForExistence(timeout: 10))
        XCTAssertTrue(element(identifier: "status.siteGuard.confirmed").waitForExistence(timeout: 10))
        snapshot("01-Home")

        app.buttons["home.add"].tap()
        let urlField = app.textFields["editor.url"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 5))
        urlField.tap()
        urlField.typeText("https://www.instagram.com/explore/tags/cats")
        app.buttons["editor.extract"].tap()
        // どこまでブロックするかの候補が並ぶ。
        XCTAssertTrue(element(containing: "/explore/tags").waitForExistence(timeout: 5))
        dismissKeyboard()
        snapshot("03-AddRule")
        app.buttons["editor.cancel"].tap()

        openMenuItem("menu.preview")
        let previewField = app.textFields["preview.url"]
        XCTAssertTrue(previewField.waitForExistence(timeout: 5))
        previewField.tap()
        previewField.typeText("https://m.youtube.com/shorts/abc123")
        dismissKeyboard()
        snapshot("04-Preview")
        app.buttons["preview.close"].tap()

        openMenuItem("menu.presets")
        XCTAssertTrue(app.buttons["presets.close"].waitForExistence(timeout: 5))
        snapshot("02-Presets")
    }

    func testCaptureOnboarding() {
        launch(onboardingCompleted: false)
        XCTAssertTrue(app.buttons["onboarding.finish"].waitForExistence(timeout: 10))
        snapshot("05-Setup")
    }

    private func element(identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openMenuItem(_ identifier: String) {
        let menu = app.buttons["home.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
    }

    private func dismissKeyboard() {
        guard app.keyboards.firstMatch.exists else { return }
        app.typeText("\n")
    }
}
