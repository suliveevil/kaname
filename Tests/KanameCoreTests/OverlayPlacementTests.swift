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

    /// The width the results asked for is what the window gets.
    func testSearchSizeTakesTheWidthItsResultsAskedFor() {
        let window = CGRect(x: 200, y: 50, width: 800, height: 760)
        let size = OverlayPlacement.searchSize(windowFrame: window, visible: visible, contentWidth: 820)

        XCTAssertEqual(size.width, 820)
        XCTAssertEqual(size.height, 760, "the palette spans the window instead of a fixed 460")
    }

    /// The widest palette is the field's sixty characters; it is a ceiling, not the width.
    func testSearchSizeFollowsTheWindowHeightAndKeepsItsWidth() {
        let window = CGRect(x: 200, y: 50, width: 800, height: 760)
        let size = OverlayPlacement.searchSize(
            windowFrame: window,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )

        XCTAssertEqual(size.width, OverlayPlacement.searchMaximumWidth)
        XCTAssertEqual(size.height, 760, "the palette spans the window instead of a fixed 460")
    }

    func testSearchSizeFallsBackToTheMinimumWithoutAWindow() {
        let size = OverlayPlacement.searchSize(
            windowFrame: nil,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )

        XCTAssertEqual(size.width, OverlayPlacement.searchMaximumWidth)
        XCTAssertEqual(size.height, OverlayPlacement.searchMinHeight)
    }

    func testSearchSizeIsCappedToTheVisibleFrame() {
        let window = CGRect(x: 0, y: 0, width: 1440, height: 1400)
        let size = OverlayPlacement.searchSize(
            windowFrame: window,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )

        XCTAssertEqual(size.height, visible.height)
    }

    /// A screen too narrow for the palette wins: the window cannot be wider than the display.
    func testSearchSizeNeverExceedsTheVisibleWidth() {
        let narrow = CGRect(x: 0, y: 0, width: 640, height: 900)
        let size = OverlayPlacement.searchSize(
            windowFrame: nil,
            visible: narrow,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )

        XCTAssertEqual(size.width, narrow.width)
    }

    func testSearchFrameIsCentredOnTheWindowNotTheScreen() {
        // 窗口中心落在 600：调色板有 1000 宽，居中于它仍然整个留在 1440 的可见帧里。
        let window = CGRect(x: 250, y: 100, width: 700, height: 600)
        let size = OverlayPlacement.searchSize(
            windowFrame: window,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: size)

        XCTAssertEqual(frame.midX, window.midX)
        XCTAssertEqual(frame.midY, window.midY)
        XCTAssertNotEqual(frame.midX, screenCentre.x)
        XCTAssertNotEqual(frame.midY, screenCentre.y)
    }

    func testSearchFrameStaysInsideTheVisibleFrameWhenTheWindowHugsAnEdge() {
        let window = CGRect(x: 0, y: 0, width: 700, height: 300)
        let size = OverlayPlacement.searchSize(
            windowFrame: window,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: window, visible: visible, size: size)

        XCTAssertTrue(visible.contains(frame))
        // 居中于这个窗口会让调色板左边出屏，所以横向被钳进可见帧——它保持自己要的宽度，
        // 宁可贴着屏幕边，也不缩窄查询框。
        XCTAssertEqual(frame.minX, visible.minX)
        XCTAssertEqual(frame.width, OverlayPlacement.searchMaximumWidth)
        XCTAssertEqual(frame.minY, visible.minY, "the bottom edge is the part that gets clamped")
    }

    func testSearchFrameCentresOnTheScreenWithoutAWindow() {
        let size = OverlayPlacement.searchSize(
            windowFrame: nil,
            visible: visible,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: nil, visible: visible, size: size)

        XCTAssertEqual(frame.midX, screenCentre.x)
        XCTAssertEqual(frame.midY, screenCentre.y)
    }

    func testSearchPaletteFillsTheHeightOfAFullscreenWindow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = OverlayPlacement.searchSize(
            windowFrame: screen,
            visible: screen,
            contentWidth: OverlayPlacement.searchMaximumWidth
        )
        let frame = OverlayPlacement.searchFrame(windowFrame: screen, visible: screen, size: size)

        XCTAssertEqual(size.width, OverlayPlacement.searchMaximumWidth)
        XCTAssertEqual(size.height, screen.height)
        XCTAssertEqual(frame.minY, screen.minY)
        XCTAssertEqual(frame.midY, screen.midY)
    }
}
