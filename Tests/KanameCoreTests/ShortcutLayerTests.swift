import XCTest
@testable import KanameCore

/// Where in the keyboard stack a shortcut is hooked, and what the conflict list and the
/// live-test verdict read off that answer.
///
/// The layer is a ranking, not a label: the lowest one wins, the conflict list sorts by it,
/// and the live test looks for tools on the event tap layer. Getting the order or the
/// classification wrong silently moves the fix to the wrong place, so every case is pinned.
nonisolated final class ShortcutLayerTests: XCTestCase {

    private var cmdShift3: KeyChord { .combo([.command, .shift], KeyToken("3")) }

    private func item(_ source: BindingSource, tool: ConfigTool? = nil) -> BindingItem {
        BindingItem(
            chord: cmdShift3,
            title: "Screenshot",
            group: ["File"],
            source: source,
            configTool: tool
        )
    }

    // MARK: - Order

    /// The winner hint reads the lowest layer as the one that got the key first, so the raw
    /// values have to follow the stack rather than the order the cases happen to be declared in.
    func testLayersAreOrderedByHowEarlyTheyHookTheKeyboard() {
        XCTAssertEqual(ShortcutLayer.allCases.map(\.rawValue), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(
            ShortcutLayer.allCases.sorted(),
            [.driver, .eventTap, .system, .globalHotKey, .otherGlobal, .menuItem]
        )
        // A driver remap rewrites the event before macOS ever sees it, so it beats the menu
        // item that would otherwise have received it.
        XCTAssertLessThan(ShortcutLayer.driver, ShortcutLayer.menuItem)
        XCTAssertGreaterThan(ShortcutLayer.globalHotKey, ShortcutLayer.system)
    }

    // MARK: - Classification

    /// Six very different tools share the `.configFile` source, so only the tool knows whether
    /// its binding sits below the OS or merely above the menu bar.
    func testTheToolDecidesTheLayerOfItsOwnBinding() {
        for tool in ConfigTool.allCases {
            XCTAssertEqual(ShortcutLayer.classify(item(.configFile, tool: tool)), tool.layer)
        }
        // Config files are the only way a binding reaches below the system's own hotkeys.
        XCTAssertEqual(Set(ConfigTool.allCases.map(\.layer)), [.driver, .eventTap, .globalHotKey])
    }

    func testWithoutAToolTheSourceDecidesTheLayer() {
        XCTAssertEqual(ShortcutLayer.classify(item(.system)), .system)
        XCTAssertEqual(ShortcutLayer.classify(item(.menu)), .menuItem)
        // The bundled fallback rows and user entries are menu items too: they stand in for a
        // menu Kaname could not read, not for a global hook.
        XCTAssertEqual(ShortcutLayer.classify(item(.builtIn)), .menuItem)
        XCTAssertEqual(ShortcutLayer.classify(item(.user)), .menuItem)
        // A config-file row whose scanner could not name the tool is still always on; the
        // layer says only that its hook point is unknown.
        XCTAssertEqual(ShortcutLayer.classify(item(.configFile)), .otherGlobal)
    }

    // MARK: - Flags

    /// Anything that keeps listening while another app is frontmost can shadow a menu item,
    /// which is why the conflict categories split on this.
    func testOnlyMenuItemsStopListeningWhenTheirAppLeaves() {
        XCTAssertEqual(
            ShortcutLayer.allCases.filter(\.isAlwaysOn),
            [.driver, .eventTap, .system, .globalHotKey, .otherGlobal]
        )
        XCTAssertFalse(ShortcutLayer.menuItem.isAlwaysOn)
    }

    /// The conflict list sends the user to System Settings for this one layer and to a tool's
    /// own config for every other, so a stray `true` would point at the wrong fix.
    func testOnlyTheSystemLayerBelongsToTheOperatingSystem() {
        XCTAssertEqual(ShortcutLayer.allCases.filter(\.isSystemLayer), [.system])
    }

    // MARK: - Display

    /// Two layers sharing a badge would show the same tag for two different causes, and the
    /// explanation is what tells the reader why the winner won.
    func testEveryLayerHasItsOwnBadgeAndExplanation() {
        let badges = ShortcutLayer.allCases.map(\.badgeKey)
        XCTAssertEqual(Set(badges).count, ShortcutLayer.allCases.count)
        let explanations = ShortcutLayer.allCases.map(\.explanationKey)
        XCTAssertEqual(Set(explanations).count, ShortcutLayer.allCases.count)
    }

    // MARK: - Persistence

    func testALayerSurvivesAJSONRoundTrip() throws {
        let data = try JSONEncoder().encode(ShortcutLayer.allCases)
        let decoded = try JSONDecoder().decode([ShortcutLayer].self, from: data)
        XCTAssertEqual(decoded, ShortcutLayer.allCases)
        XCTAssertEqual(decoded.map(\.rawValue), ShortcutLayer.allCases.map(\.rawValue))
    }
}
