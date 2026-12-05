import Foundation

/// How wide the search palette should be, given what it is showing.
///
/// The palette used to be a constant 1000 pt, derived from the query field alone. A list of
/// three-character titles then sat in a window wide enough for a paragraph, with the
/// shortcut column pushed to the far edge and nothing in between. The width is now a
/// function of the rows: wide enough for most of them, and no wider.
///
/// Two decisions live here, both arithmetic:
///
/// - **which row widths count** — the ninetieth percentile, so one very long menu item
///   does not pin the palette at its maximum for a list of short ones. The long row is
///   still readable: `MarqueeText` scrolls it when the pointer is on it.
/// - **where the window stops** — between `HeaderLayout.searchMinimumWidth` (the field's
///   twenty characters) and `HeaderLayout.searchMaximumWidth` (its sixty).
///
/// The row widths themselves are measured with AppKit and arrive as plain numbers: text
/// measurement is not pure, the choice made with it is.
nonisolated enum SearchPaletteWidth {
    /// `SearchResultList`'s horizontal padding, on each side.
    static let listInset: Double = 12
    /// `SearchResultRow`'s horizontal padding, on each side.
    static let rowInset: Double = 12
    /// The `HStack` spacing between the row's parts.
    static let titleGap: Double = 12
    /// The row's spring, which never gives up less than this.
    static let spacerMinimum: Double = 8
    /// The fixed shortcut column: five 20 pt keycaps with four 3 pt gaps. It does not
    /// change with the content, which is what lets the eye run down one column.
    static let keyColumn: Double = 116
    /// Which row decides the width. 0.9 leaves the longest tenth to the marquee.
    static let percentile: Double = 0.9
    /// A change smaller than this is not worth moving the window for.
    static let settleTolerance: Double = 12

    /// The narrowest palette: the field keeps twenty characters.
    static var minimum: Double { HeaderLayout.searchMinimumWidth }
    /// The widest palette: the field gets its sixty characters.
    static var maximum: Double { HeaderLayout.searchMaximumWidth }

    /// The width one result row needs to show all of itself.
    ///
    /// `title` and `subgroup` are stacked, so the taller of the two widths is what the block
    /// costs. `restricted` is the trailing "why this will not run" line; zero means the row
    /// has none.
    static func rowWidth(title: Double, subgroup: Double = 0, restricted: Double = 0) -> Double {
        let text = max(title, subgroup)
        // title → spring → shortcut, plus the optional restricted line and its two gaps.
        let restrictedTail = restricted > 0 ? titleGap + restricted + titleGap : 0
        return (listInset + rowInset) * 2
            + text
            + titleGap + spacerMinimum + titleGap
            + restrictedTail
            + keyColumn
    }

    /// The palette width that fits `rowWidths`, clamped to the field's twenty-to-sixty
    /// characters.
    ///
    /// An empty list has nothing to fit, so it gets the widest palette: that is the width
    /// the next results are most likely to need, and an empty list is usually a query still
    /// being typed.
    static func width(forRowWidths rowWidths: [Double]) -> Double {
        guard !rowWidths.isEmpty else { return maximum }
        let sorted = rowWidths.sorted()
        let index = Int((Double(sorted.count - 1) * percentile).rounded())
        return min(max(sorted[index], minimum), maximum)
    }

    /// The width to apply, given the one already on screen.
    ///
    /// Resizing a window the user is reading is itself a disturbance, so a candidate that
    /// barely differs from the current width is dropped. Without this, a list whose
    /// ninetieth percentile wobbles by a point or two would move the window on every
    /// keystroke.
    static func settled(_ candidate: Double, current: Double) -> Double {
        abs(candidate - current) < settleTolerance ? current : candidate
    }
}
