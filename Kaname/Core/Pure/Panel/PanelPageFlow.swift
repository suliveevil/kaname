import CoreGraphics
import Foundation

/// How a page's cards are laid into the panel's column grid.
///
/// A card used to be a full-width block of its own: a page whose system hotkeys were 15
/// rows in a three-column panel drew a border around three columns and put every row in
/// the first one, so the next card started underneath a band of empty glass. Cards now
/// **flow**: each takes as many columns as its rows need at the height one column can show,
/// and the next card starts in the column after it. Two cards that fit side by side are
/// drawn side by side.
///
/// The grid is `columns` wide and `rowsPerBand` tall. A card that needs more columns than
/// the page has takes all of them and grows its band instead — `PanelColumnFill` splits it
/// evenly, so no row is ever dropped and no row ever overflows its card.
///
/// Pure arithmetic on `CGFloat`, like `OverlayMetrics` and `RowLayout`, so every threshold
/// here can be asserted without a window.
nonisolated enum PanelPageFlow {
    /// One card as the flow sees it: how many rows it holds, and whether it draws a title
    /// strip. An untitled card is the flat shortcut list and costs no header.
    struct Card: Equatable, Sendable {
        var rowCount: Int
        var hasTitle: Bool
    }

    struct Placement: Equatable, Sendable {
        var cardIndex: Int
        /// Which band — one horizontal run of cards — this card sits in.
        var band: Int
        /// The first panel column the card occupies.
        var columnStart: Int
        /// How many columns it occupies.
        var columnSpan: Int
        /// Rows per column, in reading order.
        var columnRowCounts: [Int]
    }

    struct Layout: Equatable, Sendable {
        var columns: Int
        var rowsPerBand: Int
        var bandCount: Int
        var placements: [Placement]

        /// The cards in one band, in the order they were placed.
        func placements(in band: Int) -> [Placement] {
            placements.filter { $0.band == band }
        }

        /// How many columns a band leaves free.
        func freeColumns(in band: Int) -> Int {
            max(0, columns - placements(in: band).reduce(0) { $0 + $1.columnSpan })
        }
    }

    /// Everything a card costs above its rows: its own vertical insets, plus the title
    /// strip and the hairline under it when it has a title.
    static func chrome(of card: Card) -> CGFloat {
        OverlayMetrics.cardVerticalInset * 2
            + (card.hasTitle ? OverlayMetrics.groupHeaderHeight + OverlayMetrics.cardRuleHeight : 0)
    }

    /// Places `cards` left to right into bands of at most `columns` columns, each column
    /// holding at most `rowsPerBand` rows.
    ///
    /// A card that does not fit in what the current band has left starts the next band; it
    /// is never squeezed into fewer columns than its rows need, because that would push
    /// rows past the bottom of the band.
    static func layout(cards: [Card], columns: Int, rowsPerBand: Int) -> Layout {
        let columnCount = max(1, columns)
        let capacity = max(1, rowsPerBand)
        var placements: [Placement] = []
        placements.reserveCapacity(cards.count)
        var band = 0
        var cursor = 0

        for (index, card) in cards.enumerated() {
            let rows = max(0, card.rowCount)
            let needed = max(1, Int((Double(rows) / Double(capacity)).rounded(.up)))
            let span = min(needed, columnCount)
            if cursor > 0, cursor + span > columnCount {
                band += 1
                cursor = 0
            }
            let counts = PanelColumnFill.counts(rows, into: span, capacity: capacity)
            placements.append(
                Placement(
                    cardIndex: index,
                    band: band,
                    columnStart: cursor,
                    columnSpan: span,
                    columnRowCounts: counts
                )
            )
            cursor += span
        }

        return Layout(
            columns: columnCount,
            rowsPerBand: capacity,
            bandCount: placements.isEmpty ? 0 : band + 1,
            placements: placements
        )
    }

    /// The height the list needs for `layout`: the list's own padding, then every band —
    /// as tall as its tallest card — and the gap between bands.
    static func contentHeight(_ layout: Layout, cards: [Card]) -> CGFloat {
        var total = OverlayMetrics.contentTopPadding + OverlayMetrics.contentBottomPadding
        guard layout.bandCount > 0 else { return total }
        total += CGFloat(layout.bandCount - 1) * OverlayMetrics.cardGap
        for band in 0..<layout.bandCount {
            var tallest: CGFloat = 0
            for placement in layout.placements where placement.band == band {
                guard placement.cardIndex < cards.count else { continue }
                let rows = CGFloat(placement.columnRowCounts.max() ?? 0)
                tallest = max(tallest, chrome(of: cards[placement.cardIndex]) + rows * OverlayMetrics.rowHeight)
            }
            total += tallest
        }
        return total
    }

    /// The layout that fills `availableHeight`: the most rows one column can hold without
    /// the page outgrowing the window.
    ///
    /// Every capacity is tried rather than stepping until one overflows, and the smallest
    /// capacity is not assumed to be the shortest layout: a taller column can need fewer
    /// bands and so be *shorter* overall. When nothing fits — a window shorter than any
    /// layout this page can take — the shortest one is returned and the list scrolls.
    static func solve(cards: [Card], columns: Int, availableHeight: CGFloat) -> Layout {
        var best = layout(cards: cards, columns: columns, rowsPerBand: 1)
        var bestHeight = contentHeight(best, cards: cards)
        var fits = bestHeight <= availableHeight

        let totalRows = max(1, cards.reduce(0) { $0 + max(0, $1.rowCount) })
        guard totalRows > 1 else { return best }
        for capacity in 2...totalRows {
            let candidate = layout(cards: cards, columns: columns, rowsPerBand: capacity)
            let height = contentHeight(candidate, cards: cards)
            if height <= availableHeight {
                best = candidate
                bestHeight = height
                fits = true
            } else if !fits, height < bestHeight {
                best = candidate
                bestHeight = height
            }
        }
        return best
    }

    /// The height the same cards needed when each one was a full-width block of its own.
    ///
    /// The flow starts here and settles downwards, so the panel keeps roughly the shape it
    /// had and never grows: a page that used to stack two cards now packs them side by
    /// side and the window gets shorter, never taller.
    static func stackedHeight(cards: [Card], columns: Int) -> CGFloat {
        let columnCount = max(1, columns)
        var total = OverlayMetrics.contentTopPadding + OverlayMetrics.contentBottomPadding
        for card in cards {
            let rows = max(1, Int((Double(max(0, card.rowCount)) / Double(columnCount)).rounded(.up)))
            total += chrome(of: card) + CGFloat(rows) * OverlayMetrics.rowHeight
        }
        if cards.count > 1 {
            total += CGFloat(cards.count - 1) * OverlayMetrics.cardGap
        }
        return total
    }

    /// The height a window should take so the flow fills it exactly.
    ///
    /// A fixed point, not the smallest height: the window is sized for the layout the view
    /// will actually draw at that height, so the page neither scrolls nor leaves a band of
    /// empty glass under it. The smallest height would be the stacked answer with every
    /// card stretched thin, which is the shape this type exists to replace.
    static func fittedHeight(cards: [Card], columns: Int) -> CGFloat {
        var height = stackedHeight(cards: cards, columns: columns)
        var best = height
        for _ in 0..<8 {
            let layout = solve(cards: cards, columns: columns, availableHeight: height)
            let needed = contentHeight(layout, cards: cards)
            best = min(best, needed)
            if abs(needed - height) < 0.5 { break }
            height = needed
        }
        return best
    }
}
