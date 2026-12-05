import XCTest
@testable import KanameCore

/// The palette's two new enums.
///
/// `SearchPlacement` deliberately has no `fixedSize`: the palette's width is the one that
/// shows 60 characters in the query field, and a user-chosen width would have to be allowed
/// below that. The test asserts the absence, because a later "just add the fourth case"
/// would otherwise look like a harmless completion.
nonisolated final class SearchPlacementTests: XCTestCase {
    func testThereIsNoFixedSizeCase() {
        XCTAssertFalse(SearchPlacement.allCases.contains { $0.rawValue == "fixedSize" })
        XCTAssertEqual(SearchPlacement.allCases.count, 3)
        XCTAssertNil(SearchPlacement(rawValue: "fixedSize"))
    }

    /// The default is the palette's pre-split behaviour: 1000 pt wide, centred on the window.
    func testCoverWindowIsTheDefault() {
        XCTAssertEqual(AppSettingsSnapshot().searchPlacement, .coverWindow)
    }

    func testEveryCaseHasATitle() {
        for placement in SearchPlacement.allCases {
            XCTAssertFalse(placement.titleKey.rawValue.isEmpty)
        }
    }
}

nonisolated final class SearchSortOrderTests: XCTestCase {
    /// Relevance is the palette's own ranking and the default: an existing install must not
    /// find its palette reordered by the upgrade.
    func testRelevanceIsTheDefaultAndOverridesNothing() {
        XCTAssertEqual(AppSettingsSnapshot().searchOrder, .byRelevance)
        XCTAssertNil(SearchSortOrder.byRelevance.panelOrder)
    }

    /// The two overrides delegate to the panel's ordering rules rather than re-implementing
    /// them, so "by modifier" cannot mean two things.
    func testOverridesDelegateToThePanelOrdering() {
        XCTAssertEqual(SearchSortOrder.byModifier.panelOrder, .byModifier)
        XCTAssertEqual(SearchSortOrder.byMenuGroup.panelOrder, .byMenuGroup)
    }

    func testEveryCaseHasATitle() {
        for order in SearchSortOrder.allCases {
            XCTAssertFalse(order.titleKey.rawValue.isEmpty)
        }
    }
}
