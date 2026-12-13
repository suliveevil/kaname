import CoreGraphics

/// How tall the search palette should be, given what it is showing.
///
/// The palette used to be as tall as the front window — or 460 pt, whichever was larger — so
/// two results sat in a window-sized sheet of glass and the list had nothing to do with the
/// space it was given. The height is now a function of the rows, with two fixed points:
///
/// - **the top stays put.** The query field is where the user's eyes already are; if the
///   height changed around a centre, typing another character would move the field up and
///   down. `OverlayPlacement.searchFrame` anchors the top and lets the bottom follow.
/// - **the bottom is the content's.** Rows, section headers and the list's own padding are
///   added up, so an empty palette is one screen of "no matches" and a four-row palette is
///   four rows plus its chrome.
///
/// The numbers here are the ones the SwiftUI views draw with (`SearchResultList`,
/// `sectionCard`, `SearchResultRow`). They live in one place because the window is sized
/// without laying anything out: a second copy in the view would drift, and the drift would
/// show up as a clipped last row.
nonisolated enum SearchPaletteHeight {
    /// `SearchResultList`'s scroll content: 12 above the first card, 12 below the last.
    static let listPadding: Double = 12
    /// The `LazyVStack` spacing between two cards.
    static let sectionGap: Double = 12
    /// A card's title strip (28) and the rule under it (1).
    static let sectionHeader: Double = 29
    /// `VStack(spacing: 1).padding(.vertical, 4)` around a card's rows.
    static let cardPadding: Double = 8
    /// The 1 pt between two rows inside a card.
    static let rowGap: Double = 1
    /// `SearchResultRow`'s `minHeight`: the floor for a row with a title alone.
    static let rowMinimum: Double = 36
    /// The empty, loading and permission-denied bodies share one frame: an icon, two lines
    /// and room around them. Measured from `searchEmptyState` at the default text size.
    static let emptyBody: Double = 150

    /// Header, rule, footer and the list's padding — everything that is not rows.
    static var chrome: Double {
        Double(OverlayMetrics.headerHeight + OverlayMetrics.ruleHeight + OverlayMetrics.footerHeight)
            + listPadding * 2
    }

    /// The smallest palette that still shows one row of one section.
    static var minimum: Double { chrome + sectionHeader + cardPadding + rowMinimum }

    /// The palette with nothing to show: one body of "no matches", "loading" or "permission".
    static var emptyResults: Double { chrome + emptyBody }

    /// The height for these cards, where each inner array holds one card's row heights.
    ///
    /// An empty list asks for the empty-state body: the palette is open, has a query, and has
    /// nothing to put under it — that is a state with a size, not a zero.
    static func contentHeight(sectionRowHeights: [[Double]]) -> Double {
        guard !sectionRowHeights.isEmpty else { return emptyResults }
        var body: Double = 0
        for (index, rows) in sectionRowHeights.enumerated() {
            if index > 0 { body += sectionGap }
            body += sectionHeader + cardPadding
            body += rows.reduce(0, +)
            body += rowGap * Double(max(0, rows.count - 1))
        }
        return chrome + body
    }

    /// The height to apply, given the room the placement allows. Never shorter than one row,
    /// never taller than the screen.
    static func clamped(_ content: Double, room: Double) -> Double {
        min(max(content, minimum), max(room, minimum))
    }
}