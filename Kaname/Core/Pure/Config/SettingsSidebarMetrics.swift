import Foundation

/// The settings sidebar's fixed width, as arithmetic.
///
/// The sidebar must not be collapsible and must not be resizable: it is the only navigation
/// in the window, so a collapsed one leaves an empty window with no way back. A fixed-width
/// column in an `HStack` cannot be collapsed or dragged at all, which is stronger than
/// removing the toggle button — that removed only the toolbar control, and the View menu,
/// ⌃⌘S and dragging the divider to zero all still collapsed it.
///
/// The width is measured, not guessed: English labels ("Permissions", "Statistics") and
/// Chinese ones (two characters each) need very different columns, and a constant sized for
/// one of them either truncates the other or wastes 60 pt of the window on it. The caller
/// measures the longest label in the current language; this type owns the chrome around it.
///
/// Pure, and therefore testable — the measurement itself needs AppKit and lives in
/// `UI/Settings/SettingsSidebar.swift`.
nonisolated enum SettingsSidebarMetrics {
    /// The sidebar symbol's width at `.body`. SF Symbols in a `Label` are laid out in a
    /// fixed square, not by their glyph's advance.
    static let symbolWidth: Double = 22
    /// `Label`'s own spacing between symbol and text.
    static let symbolGap: Double = 8
    /// The list's leading and trailing inset, which a `.sidebar` list applies around every row.
    static let rowInset: Double = 12
    /// Slack for the selection highlight's rounded ends and for a wider system font: a label
    /// that exactly fits its column is one point away from truncating with an ellipsis.
    static let slack: Double = 18
    /// Below this the column would read as a list of icons. The longest English label is
    /// about 80 pt, so this only matters for a language whose labels are all very short.
    static let minimumWidth: Double = 150

    /// The column width for a measured longest-label width.
    static func width(longestLabelWidth: Double) -> Double {
        max(minimumWidth, symbolWidth + symbolGap + longestLabelWidth + rowInset * 2 + slack)
    }
}
