import CoreGraphics
import XCTest
@testable import KanameCore

/// The palette's three placements.
///
/// `coverWindow` is the pre-split behaviour and is asserted to be identical to the default
/// argument, so the default cannot drift. The other two are new, and the property that
/// matters for both is the same one the panel's placements have: the frame stays on screen,
/// and the results keep deciding the width except when the palette fills the screen.
nonisolated final class SearchPlacementGeometryTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let window = CGRect(x: 250, y: 100, width: 700, height: 600)
    /// What `SearchPaletteWidth` hands the geometry: the results decide it, between the
    /// palette's own minimum and maximum. A fixed number here keeps these tests about
    /// placement rather than about row measurement.
    private let contentWidth: CGFloat = 860

    private func size(
        _ placement: SearchPlacement = .coverWindow,
        windowFrame: CGRect? = nil,
        visible: CGRect? = nil
    ) -> CGSize {
        OverlayPlacement.searchSize(
            windowFrame: windowFrame ?? window,
            visible: visible ?? self.visible,
            contentWidth: contentWidth,
            placement: placement
        )
    }

    private func frame(
        _ placement: SearchPlacement = .coverWindow,
        windowFrame: CGRect? = nil,
        visible: CGRect? = nil
    ) -> CGRect {
        let rect = visible ?? self.visible
        return OverlayPlacement.searchFrame(
            windowFrame: windowFrame ?? window,
            visible: rect,
            size: size(placement, windowFrame: windowFrame, visible: rect),
            placement: placement
        )
    }

    // MARK: - coverWindow is the pre-split behaviour

    func testCoverWindowMatchesTheDefaultArgument() {
        let explicit = size(.coverWindow)
        let implicit = OverlayPlacement.searchSize(
            windowFrame: window,
            visible: visible,
            contentWidth: contentWidth
        )
        XCTAssertEqual(explicit, implicit)

        let explicitFrame = frame(.coverWindow)
        let implicitFrame = OverlayPlacement.searchFrame(
            windowFrame: window,
            visible: visible,
            size: implicit
        )
        XCTAssertEqual(explicitFrame, implicitFrame)
    }

    func testCoverWindowCentresOnTheWindowAndKeepsTheContentWidth() {
        XCTAssertEqual(size(.coverWindow).width, contentWidth)
        let rect = frame(.coverWindow)
        XCTAssertEqual(rect.midX, window.midX)
        XCTAssertEqual(rect.midY, window.midY)
    }

    // MARK: - fillScreen

    func testFillScreenTakesTheWholeVisibleFrame() {
        let rect = frame(.fillScreen)
        XCTAssertEqual(rect.minX, visible.minX)
        XCTAssertEqual(rect.width, visible.width)
        XCTAssertEqual(rect.minY, visible.minY)
        XCTAssertTrue(visible.contains(rect))
    }

    /// Filling the screen follows neither the window nor the results — that is the point of
    /// the option, and it is the one case where the results do not decide the width.
    func testFillScreenFollowsNeitherTheWindowNorTheResults() {
        let elsewhere = CGRect(x: 900, y: 500, width: 300, height: 200)
        let rect = frame(.fillScreen, windowFrame: elsewhere)
        XCTAssertEqual(rect.minX, visible.minX)
        XCTAssertEqual(rect.width, visible.width)
    }

    // MARK: - besideWindow

    func testBesideWindowKeepsTheContentWidthAndTheWindowHeight() {
        let measured = size(.besideWindow)
        XCTAssertEqual(measured.width, contentWidth)
        XCTAssertEqual(measured.height, window.height)
    }

    func testBesideWindowSitsToTheRightOfTheWindowWhenThereIsRoom() {
        let wide = CGRect(x: 100, y: 100, width: 300, height: 600)
        let rect = frame(.besideWindow, windowFrame: wide)
        XCTAssertGreaterThanOrEqual(rect.minX, wide.maxX)
        XCTAssertTrue(visible.contains(rect))
    }

    /// No room on the right: the palette goes to the left, the same rule the panel uses.
    func testBesideWindowFallsToTheLeftWhenTheRightIsFull() {
        let rightHugging = CGRect(x: 1100, y: 100, width: 300, height: 600)
        let rect = frame(.besideWindow, windowFrame: rightHugging)
        XCTAssertLessThanOrEqual(rect.maxX, rightHugging.minX)
        XCTAssertTrue(visible.contains(rect))
    }

    /// Neither side fits — a window wider than the palette leaves no room. The palette must
    /// still be on screen rather than half off it.
    func testBesideWindowStaysOnScreenWhenNeitherSideFits() {
        let huge = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = frame(.besideWindow, windowFrame: huge)
        XCTAssertTrue(visible.contains(rect), "frame \(rect) escaped \(visible)")
    }

    func testBesideWindowWithoutAWindowStillLandsOnScreen() {
        let rect = frame(.besideWindow, windowFrame: nil)
        XCTAssertTrue(visible.contains(rect))
    }

    // MARK: - The width guarantee

    /// `SearchPlacement` has no `fixedSize`, and the reason is that the results decide the
    /// width. Asserted across all three cases: only filling the screen may override it.
    func testOnlyFillScreenOverridesTheContentWidth() {
        for placement in SearchPlacement.allCases {
            let measured = size(placement)
            if placement == .fillScreen {
                XCTAssertEqual(measured.width, visible.width)
            } else {
                XCTAssertEqual(measured.width, contentWidth, "\(placement) lost the content width")
            }
        }
    }

    /// A screen narrower than the results asked for still wins: the palette is clamped, not
    /// allowed to hang off the display.
    func testANarrowScreenClampsEveryPlacement() {
        let narrow = CGRect(x: 0, y: 0, width: 600, height: 800)
        for placement in SearchPlacement.allCases {
            let rect = frame(placement, visible: narrow)
            XCTAssertTrue(narrow.contains(rect), "\(placement) escaped a 600 pt screen: \(rect)")
        }
    }
}
