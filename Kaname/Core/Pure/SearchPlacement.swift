import Foundation

/// Where the search palette is placed.
///
/// Deliberately narrower than `PanelPlacement`: there is no `fixedSize`. The palette's width
/// is decided by its results — `SearchPaletteWidth` takes the 90th percentile of the row
/// widths and clamps it between `HeaderLayout.searchMinimumWidth` (a twenty-character query
/// field) and `searchMaximumWidth` (sixty) — and a user-chosen width would override that
/// decision rather than refine it. The option is not offered rather than offered and clamped.
///
/// `coverWindow` is the default and the behaviour every earlier build had: the palette keeps
/// the width its results asked for, is centred on the front window and is at least as tall as
/// it. An existing settings file adopts it without a migration step.
nonisolated enum SearchPlacement: String, Codable, CaseIterable, Hashable, Sendable {
    /// The width the results asked for, centred on the front window and at least as tall as it.
    case coverWindow
    /// The whole visible screen. The one case where the results do not decide the width.
    case fillScreen
    /// Next to the front window.
    case besideWindow

    var titleKey: L10nKey {
        switch self {
        case .coverWindow: return .placementCoverWindow
        case .fillScreen: return .placementFillScreen
        case .besideWindow: return .placementBesideWindow
        }
    }

    /// An unknown value must not fail the whole settings file. A file written by a newer
    /// build that added a case would otherwise throw here, and `SettingsStore` falls back to
    /// factory defaults when the payload does not decode — every other setting in the file
    /// would be lost. The same tolerance `PanelTheme` and `pagingPairs` already have.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SearchPlacement(rawValue: raw) ?? .coverWindow
    }
}
