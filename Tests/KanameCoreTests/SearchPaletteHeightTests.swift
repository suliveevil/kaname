import XCTest
@testable import KanameCore

/// The palette's height, and the grouping the cards are built from.
///
/// Both are arithmetic on numbers the views draw with, so "the last row is clipped" and "the
/// palette has forty points of glass under two rows" are asserted instead of eyeballed.
nonisolated final class SearchPaletteHeightTests: XCTestCase {
    // MARK: - Height

    /// One card, two rows: chrome + the card's own header, padding and rows.
    func testASingleCardAddsUp() {
        let height = SearchPaletteHeight.contentHeight(sectionRowHeights: [[36, 36]])
        XCTAssertEqual(
            height,
            SearchPaletteHeight.chrome
                + SearchPaletteHeight.sectionHeader
                + SearchPaletteHeight.cardPadding
                + 36 + SearchPaletteHeight.rowGap + 36
        )
    }

    /// A second card costs its header, its padding and the gap between the cards.
    func testEachExtraCardCostsAHeaderAndAGap() {
        let one = SearchPaletteHeight.contentHeight(sectionRowHeights: [[36]])
        let two = SearchPaletteHeight.contentHeight(sectionRowHeights: [[36], [36]])
        XCTAssertEqual(
            two - one,
            SearchPaletteHeight.sectionGap
                + SearchPaletteHeight.sectionHeader
                + SearchPaletteHeight.cardPadding
                + 36
        )
    }

    /// An empty list is the state the palette spends most of its life in: it has a height.
    func testAnEmptyListAsksForTheEmptyState() {
        XCTAssertEqual(
            SearchPaletteHeight.contentHeight(sectionRowHeights: []),
            SearchPaletteHeight.emptyResults
        )
        XCTAssertEqual(
            SearchPaletteHeight.emptyResults,
            SearchPaletteHeight.chrome + SearchPaletteHeight.emptyBody
        )
    }

    /// A list never gets a window shorter than one row, however little it has to show.
    func testTheFloorIsOneRow() {
        XCTAssertEqual(SearchPaletteHeight.clamped(10, room: 900), SearchPaletteHeight.minimum)
        XCTAssertEqual(
            SearchPaletteHeight.minimum,
            SearchPaletteHeight.chrome + SearchPaletteHeight.sectionHeader
                + SearchPaletteHeight.cardPadding + SearchPaletteHeight.rowMinimum
        )
    }

    /// The screen is the ceiling, and a screen shorter than one row still wins.
    func testTheCeilingIsTheRoom() {
        XCTAssertEqual(SearchPaletteHeight.clamped(5000, room: 900), 900)
        XCTAssertEqual(SearchPaletteHeight.clamped(5000, room: 100), SearchPaletteHeight.minimum)
    }

    /// The empty state is the tallest fixed body, so an empty palette is never shorter than
    /// one with a single row — which is what makes the open animation start at one size.
    func testTheEmptyStateIsTallerThanOneRow() {
        XCTAssertGreaterThan(SearchPaletteHeight.emptyResults, SearchPaletteHeight.minimum)
    }

    // MARK: - Grouping

    /// Results keep their order and their sections keep first-seen order: the cards are drawn
    /// from this, and the height is counted from the same runs.
    func testGroupsKeepResultOrderAndFirstSeenSectionOrder() {
        let items = [
            makeItem(id: "a", group: ["File"], menu: "Open"),
            makeItem(id: "b", group: ["Edit"], menu: "Copy"),
            makeItem(id: "c", group: ["File"], menu: "Save"),
            makeItem(id: "d", group: [], menu: "Quit")
        ]
        let groups = SearchSectionPlan.groups(of: items)

        XCTAssertEqual(groups.map(\.title), ["File", "Edit", ""])
        XCTAssertEqual(groups.map(\.indices), [[0, 2], [1], [3]])
    }

    private func makeItem(id: String, group: [String], menu: String) -> BindingItem {
        BindingItem(
            chord: KeyChord([]),
            title: menu,
            group: group,
            isEnabled: true,
            source: .menu,
            appBundleID: "com.example.app",
            axPath: id
        )
    }
}