import XCTest
@testable import KanameCore

/// The hint panel's four placements.
///
/// Unlike `SearchPlacement` there is a `fixedSize`: the hint panel's width comes from the
/// user's setting rather than from its content, so a user-chosen column count has something
/// to apply to.
nonisolated final class PanelPlacementTests: XCTestCase {
    /// The settings picker iterates `allCases`, so the count is what a person sees: a fifth
    /// case has to be a deliberate addition rather than an accident of the enum.
    func testThereAreExactlyFourPlacements() {
        XCTAssertEqual(PanelPlacement.allCases.count, 4)
        XCTAssertEqual(
            Set(PanelPlacement.allCases),
            [.coverWindow, .fixedSize, .fillScreen, .besideWindow]
        )
    }

    /// Two placements sharing a title would show the same sentence in the picker, and the
    /// only way to tell them apart would be to try each one.
    func testEveryPlacementHasItsOwnTitle() {
        let keys = PanelPlacement.allCases.map(\.titleKey)

        XCTAssertEqual(Set(keys.map(\.rawValue)).count, keys.count)
    }

    /// The raw value is the spelling in `settings.json`. Renaming a case would silently
    /// reset the stored placement for everyone who had chosen it.
    func testTheStoredSpellingOfEachPlacementIsStable() {
        XCTAssertEqual(
            PanelPlacement.allCases.map(\.rawValue),
            ["coverWindow", "fixedSize", "fillScreen", "besideWindow"]
        )
    }

    func testEachPlacementSurvivesTheSettingsFile() throws {
        for placement in PanelPlacement.allCases {
            let data = try JSONEncoder().encode(placement)
            XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"\(placement.rawValue)\"")
            XCTAssertEqual(try JSONDecoder().decode(PanelPlacement.self, from: data), placement)
        }
    }
}
