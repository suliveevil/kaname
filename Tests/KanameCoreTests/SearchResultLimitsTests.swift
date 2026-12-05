import XCTest
@testable import KanameCore

/// The palette's two shared list limits.
///
/// `maxItemsPerPage` and `maxDescriptionLength` belong to both surfaces, so the palette has
/// to apply them — it did not before the split. Both are pure and asserted here because
/// "which rows survive a per-group cap" is exactly the kind of thing a screenshot cannot
/// show: the screenshot is taken of whatever the cap produced.
nonisolated final class SearchResultLimitsTests: XCTestCase {
    private func item(_ title: String, group: String) -> BindingItem {
        BindingItem(
            chord: .empty,
            title: title,
            group: group.isEmpty ? [] : [group],
            source: .menu,
            appBundleID: "com.example.app",
            axPath: nil
        )
    }

    func testEachGroupKeepsItsOwnFirstRows() {
        let rows = [
            item("a1", group: "File"),
            item("a2", group: "File"),
            item("a3", group: "File"),
            item("b1", group: "Edit"),
            item("b2", group: "Edit")
        ]
        let capped = SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 2)
        XCTAssertEqual(capped.map(\.title), ["a1", "a2", "b1", "b2"])
    }

    /// Capping one group must not shrink another: the cap is per group, not a page size.
    func testAFullGroupDoesNotConsumeAnotherGroupsBudget() {
        let rows = (1...5).map { item("f\($0)", group: "File") } + [item("e1", group: "Edit")]
        let capped = SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 3)
        XCTAssertEqual(capped.map(\.title), ["f1", "f2", "f3", "e1"])
    }

    /// Ranking already happened, so the cap keeps the head of each group — the best matches.
    func testOrderIsPreservedWithinAndAcrossGroups() {
        let rows = [item("z", group: "B"), item("y", group: "A"), item("x", group: "B")]
        let capped = SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 1)
        XCTAssertEqual(capped.map(\.title), ["z", "y"])
    }

    /// Rows macOS reported without a menu path share one empty group. They must not escape
    /// the cap by having no key.
    func testRowsWithoutAMenuPathShareOneGroup() {
        let rows = (1...4).map { item("n\($0)", group: "") }
        let capped = SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 2)
        XCTAssertEqual(capped.map(\.title), ["n1", "n2"])
    }

    /// A non-positive setting must not empty the palette. `normalized()` clamps to 6...60, so
    /// this is only reachable from a hand-edited file that skipped normalization — and a
    /// palette that shows nothing is worse than one that shows a page.
    func testANonPositiveLimitStillKeepsRows() {
        let rows = [item("a", group: "File"), item("b", group: "File")]
        XCTAssertEqual(SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 0).count, 1)
        XCTAssertEqual(SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: -5).count, 1)
    }

    func testALimitAboveTheRowCountChangesNothing() {
        let rows = [item("a", group: "File"), item("b", group: "Edit")]
        XCTAssertEqual(SearchResultLimits.cappedPerGroup(rows, maxItemsPerPage: 60).map(\.title), ["a", "b"])
    }

    // MARK: - Titles

    func testTitleIsTruncatedToTheSharedLimit() {
        let long = String(repeating: "x", count: 40)
        let titled = SearchResultLimits.title(
            for: item(long, group: "File"),
            namedBy: { _ in "" },
            maxDescriptionLength: 10
        )
        XCTAssertEqual(titled.count, 10)
        XCTAssertTrue(titled.hasSuffix("…"))
    }

    func testShortTitleIsLeftAlone() {
        let titled = SearchResultLimits.title(
            for: item("Save", group: "File"),
            namedBy: { _ in "" },
            maxDescriptionLength: 30
        )
        XCTAssertEqual(titled, "Save")
    }

    /// A nameless system hotkey is named by its chord, and a chord is never long enough to
    /// need cutting — truncating it would produce something that is neither.
    func testPlaceholderTitleBecomesTheChordAndIsNotTruncated() {
        let unnamed = item(DescriptionCleaner.placeholder, group: "System")
        let titled = SearchResultLimits.title(
            for: unnamed,
            namedBy: { _ in "ctrl opt shift cmd K" },
            maxDescriptionLength: 8
        )
        XCTAssertEqual(titled, "ctrl opt shift cmd K")
    }

    /// No chord to name it with: the placeholder itself is the honest answer.
    func testPlaceholderWithoutAChordKeepsThePlaceholder() {
        let unnamed = item(DescriptionCleaner.placeholder, group: "System")
        XCTAssertEqual(
            SearchResultLimits.title(for: unnamed, namedBy: { _ in "" }, maxDescriptionLength: 8),
            DescriptionCleaner.placeholder
        )
    }
}
