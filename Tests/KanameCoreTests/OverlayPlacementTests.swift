import CoreGraphics
import XCTest
@testable import KanameCore

/// The panel must still cover the front window after the content shrinks, and the palette
/// must sit on that window rather than on the screen. Both are frame arithmetic, so they
/// are asserted here instead of in a screenshot that would be taken at the size it produced.
nonisolated final class OverlayPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let screenCentre = CGPoint(x: 720, y: 450)

    private func centred(_ size: CGSize, in rect: CGRect) -> CGRect {
        CGRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - Hint panel

    func testCoverSizeCoversAnOffCentreWindowInBothDimensions() {
        let window = CGRect(x: 120, y: 80, width: 900, height: 700)
        let natural = CGSize(width: 680, height: 300)
        let size = OverlayPlacement.coverWindowSize(windowFrame: window, visible: visible, natural: natural)
        let frame = centred(size, in: visible)

        XCTAssertTrue(frame.contains(window), "panel \(frame) does not cover window \(window)")
        XCTAssertEqual(frame.midX, screenCentre.x)
        XCTAssertEqual(frame.midY, screenCentre.y)
        XCTAssertGreaterThan(size.height, natural.height, "the cover height must beat the content height")
    }

    func testCoverSizeNeverShrinksBelowNaturalSize() {
        let window = CGRect(x: 700, y: 440, width: 40, height: 20)
        let natural = CGSize(width: 680, height: 520)
        let size = OverlayPlacement.coverWindowSize(windowFrame: window, visible: visible, natural: natural)

        XCTAssertGreaterThanOrEqual(size.width, natural.width)
        XCTAssertGreaterThanOrEqual(size.height, natural.height)
    }

    func testCoverSizeIsCappedToTheVisibleFrame() {
        let window = CGRect(x: -200, y: -100, width: 2000, height: 1200)
        let size = OverlayPlacement.coverWindowSize(windowFrame: window, visible: visible, natural: CGSize(width: 680, height: 300))

        XCTAssertEqual(size.width, visible.width)
        XCTAssertEqual(size.height, visible.height)
    }

    func testCoveredHeightKeepsTheTallerOfContentAndCover() {
        XCTAssertEqual(
            OverlayPlacement.coveredHeight(contentHeight: 300, coverHeight: 788, limit: 900),
            788,
            "a wider, shorter list must not shrink the window below the cover height"
        )
        XCTAssertEqual(
            OverlayPlacement.coveredHeight(contentHeight: 700, coverHeight: 400, limit: 900),
            700
        )
        XCTAssertEqual(
            OverlayPlacement.coveredHeight(contentHeight: 300, coverHeight: 400, limit: 320),
            320,
            "the result still has to fit the visible frame"
        )
    }

    func testFullscreenWindowFillsTheVisibleFrame() {
        // In native fullscreen the visible frame is the whole screen, so the 24 pt margin
        // has nowhere to go: the panel ends up exactly the size of the screen and still covers.
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = OverlayPlacement.coverWindowSize(
            windowFrame: screen,
            visible: screen,
            natural: CGSize(width: 680, height: 300)
        )
        let frame = centred(size, in: screen)

        XCTAssertEqual(size, screen.size)
        XCTAssertEqual(frame, screen)
        XCTAssertTrue(frame.contains(screen))
    }

    // MARK: - Search palette

    /// Both dimensions come from the results: the rows decide the width, the rows plus the
    /// chrome decide the height. The window the palette is opened over decides neither.
    func testSearchSizeTakesTheSizeItsResultsAskedFor() {
        let size = OverlayPlacement.searchSize(visible: visible, contentWidth: 820, contentHeight: 300)

        XCTAssertEqual(size.width, 820)
        XCTAssertEqual(size.height, 300)
    }

    /// A list longer than the screen stops at the screen instead of hanging off it.
    func testSearchSizeStopsAtTheScreen() {
        let size = OverlayPlacement.searchSize(
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: 2000
        )

        XCTAssertEqual(size.height, visible.height)
    }

    /// Nothing to show is still a size: the empty-state body, not a collapsed panel.
    func testSearchSizeNeverGoesBelowOneRow() {
        let size = OverlayPlacement.searchSize(visible: visible, contentWidth: 820, contentHeight: 10)

        XCTAssertEqual(size.height, CGFloat(SearchPaletteHeight.minimum))
    }

    /// A screen too narrow for the palette wins: the window cannot be wider than the display.
    func testSearchSizeNeverExceedsTheVisibleWidth() {
        let narrow = CGRect(x: 0, y: 0, width: 640, height: 900)
        let size = OverlayPlacement.searchSize(
            visible: narrow,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: 300
        )

        XCTAssertEqual(size.width, narrow.width)
    }

    /// The point of anchoring the top: the field does not move when the result count does.
    func testSearchFrameHoldsItsTopWhenTheResultCountChanges() {
        let window = CGRect(x: 250, y: 100, width: 700, height: 600)
        let short = OverlayPlacement.searchSize(visible: visible, contentWidth: 820, contentHeight: 300)
        let tall = OverlayPlacement.searchSize(visible: visible, contentWidth: 820, contentHeight: 560)

        let shortFrame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: short)
        let tallFrame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: tall)

        XCTAssertEqual(shortFrame.maxY, tallFrame.maxY, "the top edge moved with the height")
        XCTAssertLessThan(shortFrame.minY, shortFrame.maxY)
        XCTAssertLessThan(tallFrame.minY, shortFrame.minY, "the bottom is the edge that follows")
    }

    /// The anchor is the top the window-sized palette had: for a window taller than the floor,
    /// that is the window's own top edge, so the palette hangs from it instead of floating in
    /// the middle of the window.
    func testSearchFramePutsTheTopWhereTheWindowSizedPaletteHadItsTop() {
        let window = CGRect(x: 250, y: 100, width: 700, height: 600)
        let size = OverlayPlacement.searchSize(
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: CGFloat(SearchPaletteHeight.emptyResults)
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: size)

        XCTAssertEqual(frame.midX, window.midX)
        XCTAssertEqual(frame.maxY, window.maxY)
    }

    func testSearchFrameStaysInsideTheVisibleFrameWhenTheWindowHugsAnEdge() {
        let window = CGRect(x: 0, y: 0, width: 700, height: 300)
        let size = OverlayPlacement.searchSize(
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: 900
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: size)

        XCTAssertTrue(visible.contains(frame))
        // 居中于这个窗口会让调色板左边出屏，所以横向被钳进可见帧——它保持自己要的宽度，
        // 宁可贴着屏幕边，也不缩窄查询框。
        XCTAssertEqual(frame.minX, visible.minX + OverlayPlacement.screenMargin)
        XCTAssertEqual(frame.width, OverlayPlacement.searchMaximumWidth)
        // 高度已经等于屏幕高度，纵向没有余量留给边距：底边贴在可见帧底边上。
        XCTAssertEqual(frame.minY, visible.minY, "a palette taller than its anchor drops its bottom")
    }

    /// Without a window the palette is centred on the screen — and stays centred while it is
    /// the height of the empty state, which is the size it opens at.
    func testSearchFrameCentresOnTheScreenWithoutAWindow() {
        let size = OverlayPlacement.searchSize(
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: CGFloat(SearchPaletteHeight.emptyResults)
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: nil, visible: visible, size: size)

        XCTAssertEqual(frame.midX, screenCentre.x)
        XCTAssertEqual(frame.midY, screenCentre.y)
    }

    /// A palette as tall as a full-screen window covers it from the top down.
    func testSearchPaletteFillsTheHeightOfAFullscreenWindow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = OverlayPlacement.searchSize(
            visible: screen,
            contentWidth: OverlayPlacement.searchMaximumWidth,
            contentHeight: screen.height
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: screen, visible: screen, size: size)

        XCTAssertEqual(size.width, OverlayPlacement.searchMaximumWidth)
        XCTAssertEqual(size.height, screen.height)
        XCTAssertEqual(frame.minY, screen.minY)
    }
}
