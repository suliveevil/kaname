import AppKit

/// Measures the settings sidebar's labels.
///
/// The width arithmetic is `SettingsSidebarMetrics` in `Core/Pure`, where it can be tested.
/// What is left here is the one step that needs AppKit: measuring text with the font the rows
/// actually use. `SettingsSidebarMetrics` says what to add to the measurement; this says what
/// to measure.
@MainActor
enum SettingsSidebar {
    /// The sidebar's width in the localization's current language.
    ///
    /// `.body` is the font a `Label` in a sidebar list renders at, so the number is the one
    /// the layout will need rather than an estimate from character counts.
    static func width(for localization: Localization) -> Double {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let longest = SettingsTab.allCases
            .map { (localization.text($0.titleKey) as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        return SettingsSidebarMetrics.width(longestLabelWidth: Double(longest))
    }
}
