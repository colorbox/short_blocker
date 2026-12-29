import Network
import WebKit
import XCTest

/// コンパイルしたルールを実際の WebKit（WKWebView）に読み込ませ、共通フィクスチャどおりに
/// トップレベルの遷移が遮断されるかを確かめる（仕様書 T19 の WebKit 側）。
///
/// 通信は到達不能なローカルプロキシに向けるため、外部には一切接続しない。
/// 遮断された遷移は「コンテンツブロッカーによる遮断」のエラーになり、遮断されなかった遷移は
/// プロキシへの接続失敗になるので、その違いで判定する。
/// Safari 本体・実機での確認の代わりにはならない。
@MainActor
final class WebKitBlockingTests: XCTestCase {
    func testWebKitBlocksExactlyTheFixtureURLs() async throws {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        dataStore.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 9)),
        ]
        let ruleStore = try XCTUnwrap(WKContentRuleListStore.default())
        var checked = 0
        var expected = 0

        for (index, group) in try MatchingFixtures.load().groups.enumerated() {
            var configuration = RuleConfiguration.empty
            configuration.rules = [group.blockingRule]
            let json = try XCTUnwrap(String(data: RuleCompiler.compile(configuration), encoding: .utf8))
            let identifier = "ShortBlockBlockingTests-\(index)-\(UUID().uuidString)"
            let compiled = try await ruleStore.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
            let ruleList = try XCTUnwrap(compiled)

            let webConfiguration = WKWebViewConfiguration()
            webConfiguration.websiteDataStore = dataStore
            webConfiguration.userContentController.add(ruleList)
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: webConfiguration)
            let probe = NavigationProbe()
            webView.navigationDelegate = probe

            // http(s) 以外はルールの対象外であり、ページ遷移としても試さない。
            let cases = group.cases.filter { $0.url.lowercased().hasPrefix("http") }
            expected += cases.count
            for testCase in cases {
                let outcome = await probe.navigate(to: testCase.url, in: webView)
                switch outcome {
                case .blocked:
                    XCTAssertTrue(testCase.expectsBlock, "WebKit が遮断した: \(group.name): \(testCase.url)")
                case .notBlocked:
                    XCTAssertFalse(testCase.expectsBlock, "WebKit が遮断しなかった: \(group.name): \(testCase.url)")
                case .timedOut:
                    // 1 件でも判定できなければ環境の問題なので、残りを待たずに終える。
                    return XCTFail("判定できなかった: \(testCase.url)")
                }
                checked += 1
            }
            try await ruleStore.removeContentRuleList(forIdentifier: identifier)
        }
        XCTAssertEqual(checked, expected, "http(s) のケースをすべて WebKit で確認できていること")
        XCTAssertGreaterThan(checked, 60)
    }
}

@MainActor
private final class NavigationProbe: NSObject, WKNavigationDelegate {
    enum Outcome {
        case blocked
        case notBlocked
        case timedOut
    }

    /// WebKitErrorFrameLoadBlockedByContentBlocker
    private static let blockedByContentBlocker = 104

    private var continuation: CheckedContinuation<Outcome, Never>?
    /// 待ち合わせごとの番号。前の待ち合わせのタイマーが、後の待ち合わせを打ち切らないようにする。
    private var generation = 0

    /// 空のページを開いたうえで、ページ内のスクリプトから生の URL 文字列へ遷移させる。
    /// URL の解釈と正規化を Foundation ではなく WebKit 自身に行わせるため。
    func navigate(to rawURL: String, in webView: WKWebView) async -> Outcome {
        _ = await wait { webView.loadHTMLString("<!DOCTYPE html><title>blank</title>", baseURL: nil) }
        guard let literal = try? String(data: JSONEncoder().encode(rawURL), encoding: .utf8) else { return .timedOut }
        return await wait { webView.evaluateJavaScript("window.location.href = \(literal); null") }
    }

    private func wait(for start: () -> Void) async -> Outcome {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            generation += 1
            let current = generation
            start()
            Task {
                try? await Task.sleep(for: .seconds(15))
                if self.generation == current, self.continuation != nil { self.finish(.timedOut) }
            }
        }
    }

    private func finish(_ outcome: Outcome) {
        continuation?.resume(returning: outcome)
        continuation = nil
    }

    private func finish(with error: Error) {
        let error = error as NSError
        let blocked = error.domain == "WebKitErrorDomain" && error.code == Self.blockedByContentBlocker
        finish(blocked ? .blocked : .notBlocked)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.notBlocked)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: error)
    }
}
