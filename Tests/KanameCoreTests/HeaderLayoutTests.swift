import XCTest
@testable import KanameCore

/// 搜索面板的查询框能显示 20 到 60 个字符，面板宽度由结果内容决定。
///
/// 一条查询是按短语读的——"screenshot full screen"、"move to end of document"——只显示一半的
/// 输入框等于让用户盲打后半句。这条原则落在两个数上：查询框的宽度，以及为它留出这份宽度的
/// 面板宽度。60 个字符是**上限**而不是下限：面板宽度由结果决定，查询框吃掉标题栏剩下的空间。
/// 把面板钉死在 60 字符，就是让三个字的标题住进 1000 pt 的窗口。
nonisolated final class HeaderLayoutTests: XCTestCase {
    /// 上限本身：60 个字符，一字不多。
    func testTheCeilingIsSixtyCharacters() {
        XCTAssertEqual(HeaderLayout.searchCharacters, 60)
    }

    /// 下限本身：20 个字符，够打一个短语而不是一个词。
    func testTheFloorIsTwentyCharacters() {
        XCTAssertEqual(HeaderLayout.searchMinimumCharacters, 20)
    }

    /// 查询框里除文字以外的东西被扣掉之后，剩下的宽度正好是 60 个字符的步进。
    func testTheFieldIsWideEnoughForSixtyCharactersOfText() {
        let textArea = HeaderLayout.searchFieldWidth - HeaderLayout.searchFieldChrome
        XCTAssertEqual(textArea, 60 * HeaderLayout.searchCharacterAdvance, accuracy: 0.5)
        XCTAssertGreaterThan(textArea, 0)
    }

    /// 最窄的面板与最宽的面板，都是查询框的字数加上标题栏里其余的东西，所以两者不会各算各的。
    func testThePaletteBoundsAreTheFieldPlusTheRestOfTheTitleBar() {
        XCTAssertEqual(
            OverlayPlacement.searchMinimumWidth,
            CGFloat(HeaderLayout.searchFieldMinimumWidth + HeaderLayout.searchHeaderChrome),
            accuracy: 0.5
        )
        XCTAssertEqual(
            OverlayPlacement.searchMaximumWidth,
            CGFloat(HeaderLayout.searchFieldWidth + HeaderLayout.searchHeaderChrome),
            accuracy: 0.5
        )
        XCTAssertLessThan(OverlayPlacement.searchMinimumWidth, OverlayPlacement.searchMaximumWidth)
    }

    /// 在最宽的面板上，查询框正好拿到 60 个字符；最窄的面板上正好 20 个。
    func testTheFieldFillsTheTitleBarAtBothEnds() {
        XCTAssertEqual(
            HeaderLayout.searchFieldWidth(forPaletteWidth: HeaderLayout.searchMaximumWidth),
            HeaderLayout.searchFieldWidth,
            accuracy: 0.5
        )
        XCTAssertEqual(
            HeaderLayout.searchFieldWidth(forPaletteWidth: HeaderLayout.searchMinimumWidth),
            HeaderLayout.searchFieldMinimumWidth,
            accuracy: 0.5
        )
    }

    /// 面板宽度变了，查询框跟着变——它不是常量，窗口多宽它就多宽。
    func testTheFieldFollowsThePaletteWidth() {
        let middle = HeaderLayout.searchFieldWidth(forPaletteWidth: 860)
        XCTAssertGreaterThan(middle, HeaderLayout.searchFieldMinimumWidth)
        XCTAssertLessThan(middle, HeaderLayout.searchFieldWidth)
        XCTAssertEqual(middle, 860 - HeaderLayout.searchHeaderChrome, accuracy: 0.5)
    }

    /// 屏幕窄到放不下 20 个字符时，查询框缩到还能打字为止，而不是把动作按钮挤出窗口。
    func testNarrowScreensKeepAUsableField() {
        XCTAssertEqual(HeaderLayout.searchFieldWidth(forPaletteWidth: 500), HeaderLayout.searchFieldFloor)
        XCTAssertEqual(HeaderLayout.searchFieldWidth(forPaletteWidth: 300), HeaderLayout.searchFieldFloor)
        XCTAssertGreaterThan(HeaderLayout.searchFieldFloor, 0)
    }

    /// 最窄的面板也走最宽的标题栏布局：结果计数、收藏开关、修饰键筛选都还在。
    func testTheNarrowestPaletteStillGetsTheFullTitleBar() {
        XCTAssertEqual(HeaderLayout(width: HeaderLayout.searchMinimumWidth), .full)
        XCTAssertEqual(HeaderLayout(width: HeaderLayout.searchMaximumWidth), .full)
    }
}
