import XCTest
@testable import KanameCore

/// The persistence contract of `settings.json`, proven instead of described.
///
/// "Change a setting in six places" used to be prose the reader had to remember.
/// `SettingsKey` removed the second copy of the key list; these tests remove the rest: each
/// one fails on the drift it names, and adding a field does not require editing them.
nonisolated final class SettingsPersistenceContractTests: XCTestCase {

    /// Keys read once by the migration and never written: inputs, not schema.
    private let legacyKeys: Set<String> = ["triggerMode", "ignoredCommandTitles"]

    /// A stored property with no key is silently never saved — the failure a hand-written
    /// checklist cannot catch. Reflection makes the property list comparable to the schema.
    func testEveryStoredPropertyHasASchemaKey() {
        let stored = Set(Mirror(reflecting: AppSettingsSnapshot()).children.compactMap(\.label))
        let schema = Set(SettingsKey.allCases.map(\.stringValue))
        XCTAssertEqual(stored.subtracting(legacyKeys), schema)
    }

    /// The encoder writes exactly the schema: a key with no `encode` line is a missing
    /// member here, and a legacy key that leaked back into the file is an extra one.
    func testEncoderWritesExactlyTheSchemaKeys() throws {
        let encoded = try JSONEncoder().encode(AppSettingsSnapshot())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(SettingsKey.allCases.map(\.stringValue)))
        XCTAssertNil(object["triggerMode"], "the legacy trigger mapping must never be written back")
    }

    /// One payload with every key moved off its default, read and written through the real
    /// decoder and encoder. A missing `decode` line leaves its property at the default, so
    /// the re-encoded value differs from the input and the assertion names that key.
    func testEverySchemaKeySurvivesADecodeEncodeRoundTrip() throws {
        let payload = Data(Self.nonDefaultPayload.utf8)
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(Set(input.keys), Set(SettingsKey.allCases.map(\.stringValue)))

        let decoded = try JSONDecoder().decode(AppSettingsSnapshot.self, from: payload)
        let reencoded = try JSONEncoder().encode(decoded)
        let output = try XCTUnwrap(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])

        for key in SettingsKey.allCases.map(\.stringValue) {
            XCTAssertTrue(same(output[key], input[key]), "\(key) did not survive the round trip")
        }
        XCTAssertNil(decoded.triggerMode)
    }

    /// Foundation's own comparison, so numbers, nulls and arrays compare by value rather
    /// than by bridged type.
    private func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs = lhs as? NSObject, let rhs = rhs as? NSObject else { return false }
        return lhs.isEqual(rhs)
    }

    /// Every key present, every value away from its default. The order of `pagingPairs`
    /// matches `allCases`, because the encoder writes a fixed order on purpose.
    private static let nonDefaultPayload = """
    {
      "modifierTriggerEnabled": false,
      "hotkeyTriggerEnabled": false,
      "triggerGesture": "doubleTap",
      "triggerKey": "leftOption",
      "holdDelay": 0.7,
      "panelHotkey": null,
      "searchHotkey": null,
      "switchHotkey": null,
      "showExecutedHUD": false,
      "autoAuditUnreachableShortcuts": false,
      "keyStyle": "words",
      "columnCount": 3,
      "maxItemsPerPage": 10,
      "maxDescriptionLength": 50,
      "showDisabledItems": false,
      "includeBuiltInCatalog": false,
      "usageSortField": "app",
      "language": "chinese",
      "showAppleMenu": true,
      "panelPlacement": "fixedSize",
      "fixedPanelWidth": 800,
      "fixedPanelHeight": 700,
      "searchPlacement": "fillScreen",
      "searchKeyStyle": "words",
      "searchKeyPosition": "left",
      "searchOrder": "byMenuGroup",
      "excludedBundleIDs": ["com.example.one"],
      "launchAtLogin": true,
      "ignoredCommands": [{"title": "Reload Page", "appBundleID": "com.apple.Safari"}],
      "panelTheme": "dark",
      "keyPosition": "left",
      "panelOrder": "byMenuGroup",
      "pinFavoritesToTop": false,
      "favoritesCanBeFiltered": true,
      "runRowKey": null,
      "copyRowKey": null,
      "pagingPairs": ["brackets", "minusEqual"],
      "scanConfigFiles": false,
      "showConfigToolsInPanel": true,
      "karabinerPanelSignalEnabled": false,
      "diagnosticsEnabled": false,
      "verboseDiagnostics": true,
      "showDockIcon": true
    }
    """
}
