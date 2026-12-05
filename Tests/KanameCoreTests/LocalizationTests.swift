import XCTest
@testable import KanameCore

nonisolated final class LocalizationTests: XCTestCase {
    func testEveryKeyHasBothLanguages() {
        for key in L10nKey.allCases {
            let en = L10n.string(key, language: .english)
            let zh = L10n.string(key, language: .chinese)
            XCTAssertFalse(en.isEmpty, "\(key) has no English translation")
            XCTAssertFalse(zh.isEmpty, "\(key) has no Chinese translation")
            XCTAssertNotEqual(en, key.rawValue, "\(key) fell back to its raw name")
        }
    }

    func testFormatPlaceholdersMatch() {
        for key in L10nKey.allCases {
            let en = L10n.string(key, language: .english)
            let zh = L10n.string(key, language: .chinese)
            XCTAssertEqual(placeholderCount(en), placeholderCount(zh), "\(key) placeholder mismatch")
        }
    }

    /// The catalog holds the translations and `L10nKey` holds the keys, so the two have to
    /// agree in both directions: a key added to the enum without a catalog entry would show
    /// its own name on screen, and a catalog entry no code uses hides the next missing key.
    func testCatalogHoldsExactlyTheEnumKeys() throws {
        let enumKeys = Set(L10nKey.allCases.map(\.rawValue))
        XCTAssertFalse(enumKeys.isEmpty)
        for language in [AppLanguage.english, .chinese] {
            let bundle = L10n.bundle(for: language)
            let url = try XCTUnwrap(
                bundle.url(forResource: "Localizable", withExtension: "strings"),
                "\(language) has no compiled Localizable.strings"
            )
            let catalog = try XCTUnwrap(
                NSDictionary(contentsOf: url) as? [String: String],
                "\(language) catalog is not a string dictionary"
            )
            let missing = enumKeys.subtracting(catalog.keys).sorted()
            let orphans = Set(catalog.keys).subtracting(enumKeys).sorted()
            XCTAssertTrue(missing.isEmpty, "\(language) catalog is missing \(missing)")
            XCTAssertTrue(orphans.isEmpty, "\(language) catalog has keys no code uses: \(orphans)")
            for (key, value) in catalog {
                XCTAssertFalse(value.isEmpty, "\(language) \(key) is empty")
            }
        }
    }

    func testSystemLanguageResolution() {
        XCTAssertEqual(L10n.resolvedLanguage(.system, preferred: ["zh-Hans-CN", "en"]), .chinese)
        XCTAssertEqual(L10n.resolvedLanguage(.system, preferred: ["en-US"]), .english)
        XCTAssertEqual(L10n.resolvedLanguage(.english, preferred: ["zh-Hans"]), .english)
    }

    private func placeholderCount(_ text: String) -> Int {
        let regex = try! NSRegularExpression(pattern: "%[@d%]")
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}
