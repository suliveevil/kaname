import Foundation

/// The palette's two shared list limits, applied to its results.
///
/// `maxItemsPerPage` and `maxDescriptionLength` are settings both surfaces read: a page of
/// the hint panel and a card of the palette are the same kind of list, and a person who wants
/// shorter rows wants them everywhere. The panel applies them while it builds rows; the
/// palette builds one flat result array and slices it into cards in the view, so the cap has
/// to be applied here — after ranking, before the selection index means anything.
///
/// Pure, and therefore testable: "does the palette still show the best match when a group is
/// capped" is invisible in a screenshot and obvious in an assertion.
nonisolated enum SearchResultLimits {
    /// At most `maxItemsPerPage` rows per menu group, in the order the rows arrived.
    ///
    /// Ranking already happened, so keeping the first N of each group keeps that group's best
    /// matches. The palette's cards are one per `displayGroup`; a group that overflows is cut
    /// at the card, not hidden, so the other groups keep their rows.
    ///
    /// An empty `displayGroup` is a group like any other: rows macOS reported without a menu
    /// path all share it, and they must not escape the cap by having no key.
    static func cappedPerGroup(_ results: [BindingItem], maxItemsPerPage: Int) -> [BindingItem] {
        let limit = max(1, maxItemsPerPage)
        var seen: [String: Int] = [:]
        var capped: [BindingItem] = []
        capped.reserveCapacity(min(results.count, limit))
        for item in results {
            let group = item.displayGroup
            let count = seen[group, default: 0]
            guard count < limit else { continue }
            seen[group] = count + 1
            capped.append(item)
        }
        return capped
    }

    /// The row title the palette draws, cut to the shared description limit.
    ///
    /// A nameless system hotkey is named by its chord, and a chord is never long enough to
    /// need cutting — so it passes through untouched rather than being truncated into
    /// something that is neither a name nor a chord.
    static func title(
        for item: BindingItem,
        namedBy renderedChord: (BindingItem) -> String,
        maxDescriptionLength: Int
    ) -> String {
        if item.title == DescriptionCleaner.placeholder {
            let chord = renderedChord(item)
            return chord.isEmpty ? item.title : chord
        }
        return DescriptionCleaner.truncate(item.title, maxLength: maxDescriptionLength)
    }
}
