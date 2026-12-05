import XCTest
@testable import KanameCore

/// Which settings change obliges the engine to redo what.
///
/// The mapping used to live inline in `ShortcutEngine.apply(settings:)`, one
/// `if previous.x != newValue.x` at a time, in the same method that then performed every
/// consequence. That made it untestable: the only way to check that turning the scanners off
/// forgets what they found was to run the app, change the setting and read a conflict list.
/// `SettingsChangeEffects` turns the mapping into a value; these tests pin it field by field.
///
/// The mutations come from `AppSettingsDeltaTests` and the expectations are keyed by field
/// name, so a new setting fails here until someone decides whether it invalidates anything —
/// the same tripwire the diagnostics delta already uses. An empty set is a real answer: it
/// says the setting is read live on the next rebuild or the next render.
nonisolated final class SettingsChangeEffectsTests: XCTestCase {

    /// The flags that are up, by property name. Reading them off a `Mirror` keeps a new flag
    /// from being invisible to these tests: an expectation that does not name it will fail.
    private static func raised(_ effects: SettingsChangeEffects) -> Set<String> {
        Set(Mirror(reflecting: effects).children.compactMap { child in
            guard let label = child.label, let flag = child.value as? Bool, flag else { return nil }
            return label
        })
    }

    /// Field name → the effects a change to that field alone must raise.
    private static let expectations: [String: Set<String>] = [
        // The Karabiner variable is written from the switch, so it has to be rewritten the
        // moment the switch moves.
        "karabinerPanelSignalEnabled": ["resignalKarabiner"],
        // Any of the four changes which gesture the double-tap detector is watching, and its
        // accumulated state belongs to the old one.
        "modifierTriggerEnabled": ["resetModifierDoubleTap"],
        "hotkeyTriggerEnabled": ["resetModifierDoubleTap"],
        "triggerGesture": ["resetModifierDoubleTap"],
        "triggerKey": ["resetModifierDoubleTap"],
        // The system hotkey names and the corpus's rendered labels are localised, and the
        // catalog's own scan labels are too.
        "language": ["reloadSystemHotkeys", "invalidateSearchCorpus", "reloadCatalog"],
        "keyStyle": ["invalidateSearchCorpus"],
        // The tap's swallow list is derived from the enabled pairs and the two row keys.
        "pagingPairs": ["updateKeyCapture"],
        "runRowKey": ["updateKeyCapture"],
        "copyRowKey": ["updateKeyCapture"],
        // Both change the shape or the labels of the scan, so the in-memory snapshot and the
        // disk entry (whose fingerprint covers them) are stale.
        "includeBuiltInCatalog": ["reloadCatalog"],
        "showAppleMenu": ["reloadCatalog"],
        // The exclusion list decides which apps are scanned at all.
        "excludedBundleIDs": ["evaluateExclusion"],
        // The panel's ordered hit list is derived from these three.
        "showDisabledItems": ["invalidateOrderedHits"],
        "ignoredCommands": ["invalidateOrderedHits"],
        // Order also gets announced once, because the panel carries no mode label.
        "panelOrder": ["invalidateOrderedHits", "announcePanelOrder"],
        // Turning the scanners off has to forget what they found.
        "scanConfigFiles": ["rescanConfigFiles"],
        // The display switch changes the palette's unscoped list, the panel's filter index
        // and the panel's page budget.
        "showConfigToolsInPanel": ["invalidateConfigToolCorpora"],

        // Read live: the next rebuild or the next render picks the new value up, and nothing
        // cached behind it goes stale.
        "triggerMode": [],
        "holdDelay": [],
        "panelHotkey": [],
        "searchHotkey": [],
        "switchHotkey": [],
        "panelPlacement": [],
        "fixedPanelWidth": [],
        "fixedPanelHeight": [],
        "keyPosition": [],
        "columnCount": [],
        "searchPlacement": [],
        "searchKeyStyle": [],
        "searchKeyPosition": [],
        "searchOrder": [],
        "showExecutedHUD": [],
        "autoAuditUnreachableShortcuts": [],
        "maxItemsPerPage": [],
        "maxDescriptionLength": [],
        "usageSortField": [],
        "launchAtLogin": [],
        "panelTheme": [],
        "pinFavoritesToTop": [],
        "favoritesCanBeFiltered": [],
        "diagnosticsEnabled": [],
        "verboseDiagnostics": [],
        "showDockIcon": [],
    ]

    /// The tripwire: every stored property has a decided answer, and each mutation raises
    /// exactly that answer and nothing else.
    func testEverySettingHasADecidedEffect() {
        XCTAssertEqual(
            Set(Self.expectations.keys),
            AppSettingsSnapshot.describedFields,
            "有字段没有登记预期效果：新增设置要决定它是否让某份缓存失效"
        )
        for mutation in AppSettingsDeltaTests.mutations {
            var changed = AppSettingsSnapshot()
            mutation.apply(&changed)
            let effects = SettingsChangeEffects.between(previous: AppSettingsSnapshot(), new: changed)
            XCTAssertEqual(
                Self.raised(effects),
                Self.expectations[mutation.name] ?? [],
                "\(mutation.name) 触发的效果与登记不符"
            )
        }
    }

    func testNothingChangedRaisesNothing() {
        let effects = SettingsChangeEffects.between(
            previous: AppSettingsSnapshot(),
            new: AppSettingsSnapshot()
        )
        XCTAssertEqual(Self.raised(effects), [])
    }

    /// Every flag answers "did this differ", so turning a setting off and on again asks for
    /// the same redo in both directions. A one-way flag would be a setting whose cache is
    /// dropped on the way out but kept on the way back.
    func testTheMappingIsSymmetric() {
        for mutation in AppSettingsDeltaTests.mutations {
            var changed = AppSettingsSnapshot()
            mutation.apply(&changed)
            XCTAssertEqual(
                SettingsChangeEffects.between(previous: AppSettingsSnapshot(), new: changed),
                SettingsChangeEffects.between(previous: changed, new: AppSettingsSnapshot()),
                "\(mutation.name) 的效果不是双向的"
            )
        }
    }

    /// Two edits in one save have to raise both sets — the point of collecting the flags is
    /// that a language change and a tool-switch change arriving together are handled in one
    /// pass instead of one of them being missed.
    func testCombinedChangesRaiseTheUnion() {
        var changed = AppSettingsSnapshot()
        changed.language = .chinese
        changed.scanConfigFiles = false
        changed.panelOrder = .byMenuGroup

        let effects = SettingsChangeEffects.between(previous: AppSettingsSnapshot(), new: changed)
        XCTAssertEqual(
            Self.raised(effects),
            ["reloadSystemHotkeys", "invalidateSearchCorpus", "reloadCatalog",
             "rescanConfigFiles", "invalidateOrderedHits", "announcePanelOrder"]
        )
    }

    /// One reload covers a language change and an Apple-menu change arriving together: the
    /// catalog flag is a single bit, not a count, so nothing can scan twice.
    func testOneCatalogReloadCoversEveryCatalogInput() {
        var changed = AppSettingsSnapshot()
        changed.language = .chinese
        changed.showAppleMenu = true
        changed.includeBuiltInCatalog = false

        let effects = SettingsChangeEffects.between(previous: AppSettingsSnapshot(), new: changed)
        XCTAssertTrue(effects.reloadCatalog)
        XCTAssertEqual(Self.raised(effects).filter { $0 == "reloadCatalog" }.count, 1)
    }

    /// A settings change that does not touch the engine's caches must leave every flag down,
    /// or a cosmetic preference would drop the palette's corpus and the panel's hit list.
    func testACosmeticChangeTouchesNoCache() {
        var changed = AppSettingsSnapshot()
        changed.panelTheme = .dark
        changed.columnCount = 3
        changed.maxItemsPerPage = 30
        changed.showDockIcon = true

        let effects = SettingsChangeEffects.between(previous: AppSettingsSnapshot(), new: changed)
        XCTAssertEqual(Self.raised(effects), [])
    }
}
