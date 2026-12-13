import Foundation

/// Every key this build persists in `settings.json`, in one place.
///
/// This type *is* `AppSettingsSnapshot.CodingKeys`: a key cannot be added to the key list and
/// forgotten in the encoder, because there is only one list. The remaining drift — a stored
/// property with no key, or a key with no `decode`/`encode` line — is what
/// `SettingsPersistenceContractTests` fails on, so the old "change a setting in six places"
/// checklist is now backed by the compiler and one round-trip.
///
/// Legacy keys (`triggerMode`, `ignoredCommandTitles`) are deliberately absent: they are read
/// once by `SettingsMigrator` and must never be written back.
///
/// Adding a case is a schema change: bump `currentSchemaVersion`, add the property and both
/// coding lines, then run the contract tests.
nonisolated enum SettingsKey: String, CodingKey, CaseIterable, Sendable {
    case modifierTriggerEnabled
    case hotkeyTriggerEnabled
    case triggerGesture
    case triggerKey
    case holdDelay
    case panelHotkey
    case searchHotkey
    case switchHotkey
    case showExecutedHUD
    case autoAuditUnreachableShortcuts
    case keyStyle
    case columnCount
    case maxItemsPerPage
    case maxDescriptionLength
    case showDisabledItems
    case includeBuiltInCatalog
    case usageSortField
    case language
    case showAppleMenu
    case panelPlacement
    case fixedPanelWidth
    case fixedPanelHeight
    case searchPlacement
    case searchKeyStyle
    case searchKeyPosition
    case searchOrder
    case excludedBundleIDs
    case launchAtLogin
    case ignoredCommands
    case panelTheme
    case keyPosition
    case panelOrder
    case pinFavoritesToTop
    case favoritesCanBeFiltered
    case runRowKey
    case copyRowKey
    case pagingPairs
    case scanConfigFiles
    case showConfigToolsInPanel
    case karabinerPanelSignalEnabled
    case diagnosticsEnabled
    case verboseDiagnostics
    case showDockIcon
}
