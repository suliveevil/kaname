import XCTest
@testable import KanameCore

/// The v13 split: the hint panel and the search palette stop sharing one set of layout
/// settings.
///
/// The migration step is the part worth guarding. The palette used to read the hint panel's
/// `keyStyle` and `keyPosition`, so a v12 file that stored `words` must come back with a
/// `words` palette — a file that silently reverted to the default would look like the
/// setting had never worked. The two new fields that need no step are asserted too, because
/// "the default is what the palette already did" is a claim that has to stay true.
nonisolated final class SurfaceLayoutSplitTests: XCTestCase {
    /// A v12 file carries the hint panel's values and no `search*` keys.
    private func legacyPayload(keyStyle: KeyFormatter.Style, keyPosition: KeyPosition) -> SettingsPayload {
        var settings = AppSettingsSnapshot()
        settings.keyStyle = keyStyle
        settings.keyPosition = keyPosition
        return SettingsPayload(schemaVersion: 12, settings: settings)
    }

    func testPaletteInheritsTheStoredKeyStyleAndPosition() {
        let migrated = SettingsMigrator.migrate(legacyPayload(keyStyle: .words, keyPosition: .left))
        XCTAssertEqual(migrated.searchKeyStyle, .words)
        XCTAssertEqual(migrated.searchKeyPosition, .left)
        // The hint panel keeps what it had: the split copies, it does not move.
        XCTAssertEqual(migrated.keyStyle, .words)
        XCTAssertEqual(migrated.keyPosition, .left)
    }

    /// The default pair must survive the copy too, or every existing install would see its
    /// palette change on upgrade.
    func testPaletteInheritsTheDefaultsUnchanged() {
        let migrated = SettingsMigrator.migrate(legacyPayload(keyStyle: .symbols, keyPosition: .right))
        XCTAssertEqual(migrated.searchKeyStyle, .symbols)
        XCTAssertEqual(migrated.searchKeyPosition, .right)
    }

    /// The two fields with no step: their defaults are the palette's pre-split behaviour.
    func testPlacementAndOrderKeepThePalettesExistingBehaviour() {
        let migrated = SettingsMigrator.migrate(legacyPayload(keyStyle: .symbols, keyPosition: .right))
        XCTAssertEqual(migrated.searchPlacement, .coverWindow)
        XCTAssertEqual(migrated.searchOrder, .byRelevance)
    }

    /// A file already at v13 is the user's own choice and must not be overwritten by the
    /// copy — `migrate` runs on every launch, not only on an upgrade.
    func testCurrentSchemaKeepsItsOwnPaletteSettings() {
        var settings = AppSettingsSnapshot()
        settings.keyStyle = .symbols
        settings.keyPosition = .right
        settings.searchKeyStyle = .words
        settings.searchKeyPosition = .left
        let migrated = SettingsMigrator.migrate(
            SettingsPayload(schemaVersion: AppSettingsSnapshot.currentSchemaVersion, settings: settings)
        )
        XCTAssertEqual(migrated.searchKeyStyle, .words)
        XCTAssertEqual(migrated.searchKeyPosition, .left)
    }

    /// The four new fields round-trip through JSON, so a save followed by a load keeps them.
    func testNewFieldsRoundTrip() throws {
        var settings = AppSettingsSnapshot()
        settings.searchPlacement = .fillScreen
        settings.searchKeyStyle = .words
        settings.searchKeyPosition = .left
        settings.searchOrder = .byMenuGroup
        let data = try JSONEncoder().encode(
            SettingsPayload(schemaVersion: AppSettingsSnapshot.currentSchemaVersion, settings: settings)
        )
        let decoded = try JSONDecoder().decode(SettingsPayload.self, from: data)
        XCTAssertEqual(decoded.settings.searchPlacement, .fillScreen)
        XCTAssertEqual(decoded.settings.searchKeyStyle, .words)
        XCTAssertEqual(decoded.settings.searchKeyPosition, .left)
        XCTAssertEqual(decoded.settings.searchOrder, .byMenuGroup)
    }

    /// An unknown value in one of the two *new* enums must not fail the whole settings file:
    /// `SettingsStore` falls back to factory defaults when the payload does not decode, so a
    /// throwing decoder would silently drop every other setting too.
    func testUnknownPlacementAndOrderFallBackToDefaults() throws {
        let json = #"""
        {"schemaVersion":13,"settings":{"searchPlacement":"floating","searchOrder":"alphabetical"}}
        """#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SettingsPayload.self, from: json)
        XCTAssertEqual(decoded.settings.searchPlacement, .coverWindow)
        XCTAssertEqual(decoded.settings.searchOrder, .byRelevance)
    }

    /// The two *shared* enums are deliberately left as they were. `KeyFormatter.Style` and
    /// `KeyPosition` decode strictly, so an unknown `keyStyle` still fails the whole file —
    /// that is pre-existing behaviour on the hint panel's own fields, and changing it is a
    /// separate decision about fields this change does not own. Asserted so the difference
    /// between the two decoders is visible rather than accidental.
    func testSharedEnumsStillDecodeStrictly() {
        let json = #"{"schemaVersion":13,"settings":{"searchKeyStyle":"glyphs"}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder().decode(SettingsPayload.self, from: json))
    }

    /// `columnCount` belongs to the hint panel alone. It is asserted here because the split
    /// is what makes that true: nothing in the palette reads it.
    func testColumnCountHasNoPaletteCounterpart() {
        let fields = AppSettingsSnapshot.describedFields
        XCTAssertTrue(fields.contains("columnCount"))
        XCTAssertFalse(fields.contains("searchColumnCount"))
    }
}
