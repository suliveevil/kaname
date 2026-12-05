import XCTest
@testable import KanameCore

/// 面板一页的卡片要**流进同一套列网格**，而不是每张卡片各占一整行。
///
/// 旧做法里每张卡片都是满宽的：三列面板里 15 行系统热键会画出一个横跨三列的边框，
/// 行全塞在第一列，下一张卡片从那条空玻璃下面开始。流式布局让每张卡片只占它需要的列数，
/// 下一张卡片接着后面的列排——App 快捷键占前两列、系统热键占第三列，就是这个形状。
///
/// 窗口高度由同一套算术给出（`OverlayMetrics.size`），所以两者不会各算各的。
nonisolated final class PanelPageFlowTests: XCTestCase {
    private let titled = PanelPageFlow.Card(rowCount: 30, hasTitle: true)
    private let system = PanelPageFlow.Card(rowCount: 15, hasTitle: true)

    /// App 卡片 30 行、系统热键 15 行，三列、每列 19 行：前两张卡片并排成一带。
    func testShortCardsShareOneBand() {
        let layout = PanelPageFlow.layout(cards: [titled, system], columns: 3, rowsPerBand: 19)
        XCTAssertEqual(layout.bandCount, 1)
        XCTAssertEqual(layout.placements.map(\.columnSpan), [2, 1])
        XCTAssertEqual(layout.placements.map(\.columnStart), [0, 2])
        XCTAssertEqual(layout.placements.map(\.band), [0, 0])
        XCTAssertEqual(layout.placements[0].columnRowCounts, [19, 11])
        XCTAssertEqual(layout.placements[1].columnRowCounts, [15])
        // 三列正好用完，没有空列可居中。
        XCTAssertEqual(layout.freeColumns(in: 0), 0)
    }

    /// 后面那张卡片装不下当前带剩下的列时换带，而不是被挤进更少的列——挤进去会把行顶出带外。
    func testCardThatDoesNotFitStartsTheNextBand() {
        let big = PanelPageFlow.Card(rowCount: 57, hasTitle: true)
        let layout = PanelPageFlow.layout(cards: [big, system], columns: 3, rowsPerBand: 10)
        XCTAssertEqual(layout.bandCount, 2)
        XCTAssertEqual(layout.placements.map(\.band), [0, 1])
        XCTAssertEqual(layout.placements.map(\.columnStart), [0, 0])
        // 57 行分三列、每列只能装 10 行：装不下，退回均摊，不丢行。
        XCTAssertEqual(layout.placements[0].columnRowCounts, [19, 19, 19])
        XCTAssertEqual(layout.placements[1].columnRowCounts, [10, 5])
    }

    /// 行数必须守恒：每张卡片各列之和等于它的行数。
    func testNoRowIsDroppedOrDuplicated() {
        let cards = (0..<7).map { PanelPageFlow.Card(rowCount: $0 * 13, hasTitle: $0.isMultiple(of: 2)) }
        for capacity in [1, 2, 7, 19, 40] {
            let layout = PanelPageFlow.layout(cards: cards, columns: 3, rowsPerBand: capacity)
            for placement in layout.placements {
                XCTAssertEqual(
                    placement.columnRowCounts.reduce(0, +),
                    cards[placement.cardIndex].rowCount,
                    "capacity \(capacity) card \(placement.cardIndex)"
                )
            }
        }
    }

    /// 折叠的工具卡片没有行，但仍要占一列：它画的是标题和计数。
    func testFoldedCardStillTakesOneColumn() {
        let folded = PanelPageFlow.Card(rowCount: 0, hasTitle: true)
        let layout = PanelPageFlow.layout(cards: [folded], columns: 3, rowsPerBand: 12)
        XCTAssertEqual(layout.placements[0].columnSpan, 1)
        XCTAssertEqual(layout.placements[0].columnRowCounts, [0])
    }

    /// 一带的高度取最高的那张卡片，再加上列表自己的上下内边距。
    func testBandIsAsTallAsItsTallestCard() {
        let layout = PanelPageFlow.layout(cards: [titled, system], columns: 3, rowsPerBand: 19)
        // 卡片自身上下内边距 4+4，标题条 24，标题下的细线 1。
        let chrome = OverlayMetrics.cardVerticalInset * 2 + OverlayMetrics.groupHeaderHeight + OverlayMetrics.cardRuleHeight
        let tallest = chrome + 19 * OverlayMetrics.rowHeight
        XCTAssertEqual(
            PanelPageFlow.contentHeight(layout, cards: [titled, system]),
            OverlayMetrics.contentTopPadding + OverlayMetrics.contentBottomPadding + tallest
        )
    }

    /// `solve` 取能装进高度的最大每列行数——也就是把行尽量收在少数几列里。
    func testSolveUsesTheTallestColumnThatFits() {
        let height = PanelPageFlow.contentHeight(
            PanelPageFlow.layout(cards: [titled, system], columns: 3, rowsPerBand: 19),
            cards: [titled, system]
        )
        let solved = PanelPageFlow.solve(cards: [titled, system], columns: 3, availableHeight: height)
        XCTAssertEqual(solved.rowsPerBand, 19)
        XCTAssertEqual(solved.bandCount, 1)
    }

    /// 窗口高度与视图实际画出来的布局一致：在这个高度上再解一次，内容高度就是它自己。
    ///
    /// 这条是「面板底部不留一条空玻璃」的保证——窗口既不会比内容高，也不会比内容矮。
    func testFittedHeightIsTheHeightTheViewFills() {
        let cards = [titled, system]
        let height = PanelPageFlow.fittedHeight(cards: cards, columns: 3)
        XCTAssertLessThanOrEqual(height, PanelPageFlow.stackedHeight(cards: cards, columns: 3))
        let drawn = PanelPageFlow.solve(cards: cards, columns: 3, availableHeight: height)
        XCTAssertEqual(PanelPageFlow.contentHeight(drawn, cards: cards), height, accuracy: 0.5)
        // 而且这正是用户要的形状：App 两列、系统热键第三列，同一带。
        XCTAssertEqual(drawn.bandCount, 1)
        XCTAssertEqual(drawn.placements.map(\.columnSpan), [2, 1])
    }

    /// 窗口永远不会因为流式布局而变高：它从「每张卡片各占一行」的高度出发，只往下收。
    func testFittedHeightNeverGrowsThePanel() {
        let shapes: [[PanelPageFlow.Card]] = [
            [titled, system],
            [PanelPageFlow.Card(rowCount: 57, hasTitle: true), system],
            [PanelPageFlow.Card(rowCount: 5, hasTitle: false)],
            [PanelPageFlow.Card(rowCount: 24, hasTitle: false)],
            (0..<6).map { PanelPageFlow.Card(rowCount: $0 * 9 + 1, hasTitle: true) }
        ]
        for cards in shapes {
            for columns in 1...4 {
                XCTAssertLessThanOrEqual(
                    PanelPageFlow.fittedHeight(cards: cards, columns: columns),
                    PanelPageFlow.stackedHeight(cards: cards, columns: columns),
                    "columns \(columns)"
                )
            }
        }
    }

    /// 只用了一列的一带留下两个空列——视图把它们对半分到两侧，行就落在中间那一列。
    func testShortPageLeavesTheColumnsItDoesNotUse() {
        let short = PanelPageFlow.Card(rowCount: 5, hasTitle: false)
        let layout = PanelPageFlow.layout(cards: [short], columns: 3, rowsPerBand: 7)
        XCTAssertEqual(layout.placements[0].columnSpan, 1)
        XCTAssertEqual(layout.freeColumns(in: 0), 2)
    }

    /// 两列面板里 App 卡片就要占满两列，系统热键换到下一带——侧排只发生在放得下的时候。
    func testTwoColumnPanelCannotPutBothCardsSideBySide() {
        let layout = PanelPageFlow.layout(cards: [titled, system], columns: 2, rowsPerBand: 15)
        XCTAssertEqual(layout.placements[0].columnSpan, 2)
        XCTAssertEqual(layout.placements[1].band, 1)
    }
}
