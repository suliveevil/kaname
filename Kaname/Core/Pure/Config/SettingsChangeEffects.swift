import Foundation

/// What a settings change obliges the engine to redo.
///
/// The engine used to decide this inline, one `if previous.x != newValue.x` at a time, in a
/// method that also performed every one of the consequences. That made the mapping impossible
/// to test: the only way to check that turning the scanners off forgets what they found was to
/// run the app, change the setting and read a conflict list. Here the mapping is a value, and
/// the engine keeps only the part that needs live state — whether a surface happens to be up.
///
/// Every flag is a cache or a side effect that would otherwise go stale, so a flag that is
/// never set is a setting that can change without anything noticing.
nonisolated struct SettingsChangeEffects: Equatable, Sendable {

    /// The Karabiner variable follows its switch immediately: turning it off while the panel
    /// is up has to clear the variable, or the user's rule stays suppressed by a setting they
    /// just turned off.
    var resignalKarabiner = false
    /// A different trigger means the double-tap detector is watching the wrong gesture, and
    /// its accumulated state belongs to the old one.
    var resetModifierDoubleTap = false
    /// The system hotkey names are localised, so a language change makes the cached table
    /// describe the wrong language.
    var reloadSystemHotkeys = false
    /// The palette's corpus carries rendered key labels and command names.
    var invalidateSearchCorpus = false
    /// The tap's swallow list is derived from the enabled paging pairs and the two row keys;
    /// without this the old pair would keep being eaten and the new one would reach the app
    /// behind the panel.
    var updateKeyCapture = false
    /// These three change the shape or the labels of the scan, so the in-memory snapshot and
    /// the disk entry (whose fingerprint covers them) are stale. One reload covers whichever
    /// combination changed instead of scanning twice when the language and the Apple menu
    /// move together.
    var reloadCatalog = false
    /// The exclusion list decides which apps are scanned at all.
    var evaluateExclusion = false
    /// The panel's ordered hit list is derived from these three.
    var invalidateOrderedHits = false
    /// Turning the scanners off has to forget what they found, or the conflict list would
    /// keep blaming tools the user just asked us to stop reading.
    var rescanConfigFiles = false
    /// The display switch for the tool section changes two corpora — the panel's filter index
    /// and the palette's unscoped list — and the panel's page budget.
    var invalidateConfigToolCorpora = false
    /// The panel carries no permanent mode label, so a change of order is announced once.
    /// Only while the panel is up: editing the setting in the settings window would otherwise
    /// flash a HUD behind it.
    var announcePanelOrder = false

    /// The consequences of moving from one snapshot to another.
    static func between(
        previous: AppSettingsSnapshot,
        new: AppSettingsSnapshot
    ) -> SettingsChangeEffects {
        var effects = SettingsChangeEffects()

        effects.resignalKarabiner = previous.karabinerPanelSignalEnabled != new.karabinerPanelSignalEnabled

        effects.resetModifierDoubleTap = previous.modifierTriggerEnabled != new.modifierTriggerEnabled
            || previous.hotkeyTriggerEnabled != new.hotkeyTriggerEnabled
            || previous.triggerGesture != new.triggerGesture
            || previous.triggerKey != new.triggerKey

        let languageChanged = previous.language != new.language
        effects.reloadSystemHotkeys = languageChanged
        effects.invalidateSearchCorpus = languageChanged || previous.keyStyle != new.keyStyle

        effects.updateKeyCapture = previous.pagingPairs != new.pagingPairs
            || previous.runRowKey != new.runRowKey
            || previous.copyRowKey != new.copyRowKey

        effects.reloadCatalog = languageChanged
            || previous.includeBuiltInCatalog != new.includeBuiltInCatalog
            || previous.showAppleMenu != new.showAppleMenu

        effects.evaluateExclusion = previous.excludedBundleIDs != new.excludedBundleIDs

        effects.invalidateOrderedHits = previous.showDisabledItems != new.showDisabledItems
            || previous.panelOrder != new.panelOrder
            || previous.ignoredCommands != new.ignoredCommands

        effects.rescanConfigFiles = previous.scanConfigFiles != new.scanConfigFiles

        effects.invalidateConfigToolCorpora = previous.showConfigToolsInPanel != new.showConfigToolsInPanel

        effects.announcePanelOrder = previous.panelOrder != new.panelOrder

        return effects
    }
}
