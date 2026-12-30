import XCTest

/// 文言の翻訳（Shared/Localizable.xcstrings）が、対応する全言語でそろっているかを確かめる。
/// 訳の質までは確かめられない。抜けと、差し込み記号（%@ など）の食い違いだけを検出する。
final class LocalizationTests: XCTestCase {
    private static let languages = ["de", "en", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    private func table(_ language: String) throws -> [String: String] {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language),
            "\(language) の文言がテストバンドルにありません"
        )
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    /// 差し込み記号を、位置指定（%1$@）を外した種類の並びとして取り出す。
    private func placeholders(in text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(lld|@|d)"#)
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range)
            .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
            .sorted()
    }

    func testEveryLanguageHasEveryKeyWithMatchingPlaceholders() throws {
        let japanese = try table("ja")
        XCTAssertGreaterThan(japanese.count, 150)
        for language in Self.languages {
            let strings = try table(language)
            XCTAssertEqual(Set(strings.keys), Set(japanese.keys), "\(language): キーが日本語と一致しません")
            for (key, value) in strings {
                XCTAssertFalse(value.isEmpty, "\(language): 空の訳があります: \(key)")
                XCTAssertEqual(placeholders(in: value), placeholders(in: key), "\(language): 差し込み記号が合いません: \(key)")
            }
        }
    }

    /// 日本語以外で、日本語の文字（かな）が残っていないこと。訳し忘れを見つけるため。
    func testNoJapaneseTextIsLeftInOtherLanguages() throws {
        for language in Self.languages where language != "ja" {
            for (key, value) in try table(language) {
                let hasKana = value.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) && $0.value != 0x30FB }
                XCTAssertFalse(hasKana, "\(language): 日本語が残っています: \(key) → \(value)")
            }
        }
    }
}
