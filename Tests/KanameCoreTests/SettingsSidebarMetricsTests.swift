import XCTest
@testable import KanameCore

/// The settings sidebar's column width.
///
/// The sidebar cannot be collapsed or dragged, so its width is decided once from the longest
/// label in the current language. English and Chinese labels need very different columns, and
/// a constant sized for one either truncates the other or wastes the window.
nonisolated final class SettingsSidebarMetricsTests: XCTestCase {
    /// Everything the column needs around the label: the symbol's fixed square, `Label`'s own
    /// gap, the list's inset on both sides, and the slack that keeps an exactly-fitting label
    /// one point away from an ellipsis.
    private var chrome: Double {
        SettingsSidebarMetrics.symbolWidth
            + SettingsSidebarMetrics.symbolGap
            + SettingsSidebarMetrics.rowInset * 2
            + SettingsSidebarMetrics.slack
    }

    /// Above the minimum the measurement decides, and it decides by the constants the type
    /// exposes — a formula that reached for a literal of its own would drift away from what
    /// the window actually draws.
    func testAWideLabelGetsTheLabelPlusTheChrome() {
        let width = SettingsSidebarMetrics.width(longestLabelWidth: 200)

        XCTAssertEqual(width, 200 + chrome)
        XCTAssertEqual(width, 272)
        XCTAssertGreaterThan(width, SettingsSidebarMetrics.minimumWidth)
    }

    /// The clamp point is where the sum meets the minimum, so the boundary is exact rather
    /// than approximate: a label one point narrower is clamped, one point wider is not.
    func testTheClampPointIsWhereTheSumMeetsTheMinimum() {
        let clampPoint = SettingsSidebarMetrics.minimumWidth - chrome

        XCTAssertEqual(SettingsSidebarMetrics.width(longestLabelWidth: clampPoint), SettingsSidebarMetrics.minimumWidth)
        XCTAssertEqual(SettingsSidebarMetrics.width(longestLabelWidth: clampPoint - 1), SettingsSidebarMetrics.minimumWidth)
        XCTAssertEqual(
            SettingsSidebarMetrics.width(longestLabelWidth: clampPoint + 1),
            SettingsSidebarMetrics.minimumWidth + 1
        )
    }

    /// The longest English label is about 80 pt, so the minimum only matters for a language
    /// whose labels are all very short — where a narrower column would read as a list of icons.
    func testVeryShortLabelsStillGetAReadableColumn() {
        XCTAssertEqual(SettingsSidebarMetrics.width(longestLabelWidth: 28), SettingsSidebarMetrics.minimumWidth)
        XCTAssertEqual(SettingsSidebarMetrics.width(longestLabelWidth: 0), SettingsSidebarMetrics.minimumWidth)
        XCTAssertEqual(SettingsSidebarMetrics.minimumWidth, 150)
    }
}
