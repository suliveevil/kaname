import XCTest
@testable import KanameCore

/// 搜索面板的宽度由结果决定，夹在查询框的 20 与 60 个字符之间。
///
/// 面板曾经恒为 1000 pt：三个字的标题住在一间够写一段话的屋子里，快捷键被推到最右边，中间
/// 什么都没有。这里断言三件事——一行到底要多少宽、这么多行该定多宽、以及多大的变化才值得
/// 动窗口。行宽的**测量**在 AppKit 里（`SearchRowMetrics`），拿到数字之后的**决定**在这里。
nonisolated final class SearchPaletteWidthTests: XCTestCase {
    // MARK: - 一行要多少宽

    /// 标题与副标题是上下叠着的，所以块宽取两者里宽的那个。
    func testARowIsAsWideAsItsWiderTextLine() {
        let wideTitle = SearchPaletteWidth.rowWidth(title: 200, subgroup: 80)
        let wideSubgroup = SearchPaletteWidth.rowWidth(title: 80, subgroup: 200)

        XCTAssertEqual(wideTitle, wideSubgroup)
    }

    /// 没有标题就没有行：空结果集的宽度由 `width(forRowWidths:)` 决定，不是这里的 0。
    func testAnEmptyRowIsJustTheChrome() {
        let chrome = SearchPaletteWidth.rowWidth(title: 0)

        XCTAssertEqual(
            chrome,
            (SearchPaletteWidth.listInset + SearchPaletteWidth.rowInset) * 2
                + SearchPaletteWidth.titleGap * 2
                + SearchPaletteWidth.spacerMinimum
                + SearchPaletteWidth.keyColumn
        )
    }

    /// 受限行多一段"为什么按了没用"的文字，和它两侧的间距。
    func testARestrictedRowPaysForItsReason() {
        let plain = SearchPaletteWidth.rowWidth(title: 120)
        let restricted = SearchPaletteWidth.rowWidth(title: 120, restricted: 90)

        XCTAssertEqual(restricted - plain, 90 + SearchPaletteWidth.titleGap * 2)
    }

    // MARK: - 这么多行该定多宽

    /// 全是短标题时面板收到最窄，查询框仍留 20 个字符。
    func testShortResultsGetTheNarrowestPalette() {
        let widths = Array(repeating: 300.0, count: 20)

        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: widths), SearchPaletteWidth.minimum)
    }

    /// 全是长标题时面板放到最宽，查询框拿到 60 个字符——再长也不超过。
    func testLongResultsGetTheWidestPaletteAndNoMore() {
        let widths = Array(repeating: 4000.0, count: 20)

        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: widths), SearchPaletteWidth.maximum)
    }

    /// 一条超长标题不能把一列短标题的面板撑满：第 90 百分位把它交给 `MarqueeText`。
    func testOneLongRowDoesNotPinThePalette() {
        let widths = Array(repeating: 300.0, count: 19) + [4000]

        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: widths), SearchPaletteWidth.minimum)
    }

    /// 百分位是真的按排序取的：最宽的那一成被排除在外。
    func testThePercentileSkipsTheWidestTenth() {
        // 10 行里 9 行要 800，第 10 行要 1000：第 90 百分位落在 800。
        let widths = Array(repeating: 800.0, count: 9) + [1000]

        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: widths), 800)
    }

    /// 没有结果时没有东西要适配：给最宽的面板，那也是下一批结果最可能需要的宽度。
    func testAnEmptyResultSetGetsTheWidestPalette() {
        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: []), SearchPaletteWidth.maximum)
    }

    /// 中间的宽度原样通过：面板不是只有两个档。
    func testAnInBetweenWidthPassesThrough() {
        let widths = Array(repeating: 860.0, count: 12)

        XCTAssertEqual(SearchPaletteWidth.width(forRowWidths: widths), 860)
    }

    // MARK: - 多大的变化才值得动窗口

    /// 差一点点的变化不动窗口：用户正在读结果，窗口自己挪一下比宽几像素更糟。
    func testATinyChangeLeavesTheWindowAlone() {
        XCTAssertEqual(SearchPaletteWidth.settled(860, current: 852), 852)
        XCTAssertEqual(SearchPaletteWidth.settled(852, current: 860), 860)
    }

    /// 够大的变化照做——两个方向都照做，否则面板收窄一次就再也回不去。
    func testARealChangeIsAppliedInBothDirections() {
        XCTAssertEqual(SearchPaletteWidth.settled(1000, current: 720), 1000)
        XCTAssertEqual(SearchPaletteWidth.settled(720, current: 1000), 720)
    }

    // MARK: - 两端与查询框对得上

    /// 宽度区间与查询框的字数是同一件事的两半：改一边必须改另一边。
    func testTheBoundsAreTheFieldsCharacterCounts() {
        XCTAssertEqual(SearchPaletteWidth.minimum, HeaderLayout.searchMinimumWidth)
        XCTAssertEqual(SearchPaletteWidth.maximum, HeaderLayout.searchMaximumWidth)
        XCTAssertEqual(
            HeaderLayout.searchFieldWidth(forPaletteWidth: SearchPaletteWidth.minimum),
            HeaderLayout.searchFieldMinimumWidth
        )
        XCTAssertEqual(
            HeaderLayout.searchFieldWidth(forPaletteWidth: SearchPaletteWidth.maximum),
            HeaderLayout.searchFieldWidth
        )
    }
}
