import XCTest
@testable import KanameCore

nonisolated final class OverlayMetricsContractTests: XCTestCase {
    func testNaturalWidthFitsTheRequestedColumnCount() {
        var settings = AppSettingsSnapshot()
        for columns in 1...4 {
            settings.columnCount = columns
            let size = OverlayMetrics.size(for: PanelState(), settings: settings)
            XCTAssertEqual(
                OverlayMetrics.columns(forWidth: size.width),
                columns,
                "natural width for \(columns) columns must not collapse to fewer columns"
            )
        }
    }

    /// The window is sized with one column gap and the rows are laid out with another.
    ///
    /// The two numbers used to be separate literals (18 in `OverlayMetrics`, 28 in
    /// `RowLayout`) with a comment asking them to stay in sync, so the natural width for N
    /// columns was 10·(N−1) pt too narrow for the rows that went into it. This is the
    /// assertion that replaces the comment.
    func testNaturalWidthGivesTheRowsTheirOwnColumnWidth() {
        var settings = AppSettingsSnapshot()
        // One column is the exception: the window keeps a 300 pt floor there, so its single
        // column is wider than the 248 pt grid rather than narrower.
        for columns in 2...4 {
            settings.columnCount = columns
            let width = OverlayMetrics.size(for: PanelState(), settings: settings).width
            XCTAssertEqual(
                RowLayout.rowWidth(contentWidth: width - OverlayMetrics.padding * 2, columns: columns),
                OverlayMetrics.columnWidth,
                accuracy: 0.001,
                "\(columns) columns must lay their rows out at the configured column width"
            )
        }
        XCTAssertEqual(OverlayMetrics.columnSpacing, CGFloat(RowLayout.columnSpacing))
    }

    /// The fill-screen page grows with the screen, but the configured limit is still an
    /// upper bound: a page never asks for more rows than the window can show.
    func testFillScreenPageSizeIsBoundedByTheScreenAndTheSetting() {
        // 16-inch MacBook Pro, visible frame: 1728 × 1050. The screen could hold far more
        // than 24, so the setting wins.
        XCTAssertEqual(
            OverlayMetrics.fillScreenPageSize(
                visibleFrame: CGSize(width: 1728, height: 1050),
                maxItemsPerPage: 24
            ),
            24
        )
        // A screen too small for even a full header and footer still shows one row.
        XCTAssertEqual(
            OverlayMetrics.fillScreenPageSize(
                visibleFrame: CGSize(width: 400, height: 100),
                maxItemsPerPage: 24
            ),
            1
        )
    }
}
