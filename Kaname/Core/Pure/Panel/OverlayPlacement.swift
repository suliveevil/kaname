import CoreGraphics

/// Frames both surfaces resolve against the front window and the visible screen area.
///
/// Pure on purpose: "does the panel still cover the window when the content shrinks" is
/// invisible in a screenshot (the screenshot is taken at the size it produced) and obvious
/// in an assertion.
nonisolated enum OverlayPlacement {
    /// Breathing room kept beyond the window on each side, so the panel's edge never lands
    /// exactly on the window's edge.
    static let coverMargin: CGFloat = 24
    /// The narrowest palette: the query field still shows twenty characters.
    static let searchMinimumWidth: CGFloat = CGFloat(HeaderLayout.searchMinimumWidth)
    /// The widest palette: the query field shows its sixty characters.
    static let searchMaximumWidth: CGFloat = CGFloat(HeaderLayout.searchMaximumWidth)
    /// The palette with nothing to show. Used as the size before a screen is known, and as
    /// the floor when the results are empty — the height itself comes from the rows.
    static let searchEmptyHeight: CGFloat = CGFloat(SearchPaletteHeight.emptyResults)

    /// The size that covers `windowFrame` when centred on `visible`'s centre.
    ///
    /// Each dimension is measured from the centre to the farther window edge, so being
    /// centred already guarantees containment even when the window sits off to one side.
    static func coverWindowSize(windowFrame: CGRect, visible: CGRect, natural: CGSize) -> CGSize {
        let halfWidth = max(abs(visible.midX - windowFrame.minX), abs(windowFrame.maxX - visible.midX))
            + coverMargin
        let halfHeight = max(abs(visible.midY - windowFrame.minY), abs(windowFrame.maxY - visible.midY))
            + coverMargin
        return CGSize(
            width: min(max(halfWidth * 2, natural.width), visible.width),
            height: min(max(halfHeight * 2, natural.height), visible.height)
        )
    }

    /// The cover size for the front window, or the whole visible frame while its frame has
    /// not arrived yet. The fallback is intentionally not a guess: a shrunken panel left the
    /// new window partly uncovered until the background read returned.
    static func coverSize(windowFrame: CGRect?, visible: CGRect, natural: CGSize) -> CGSize {
        guard let windowFrame else { return visible.size }
        return coverWindowSize(windowFrame: windowFrame, visible: visible, natural: natural)
    }

    /// The cover height wins over the content height: widening the panel can need fewer
    /// rows, but a panel shorter than the window stops covering it.
    static func coveredHeight(contentHeight: CGFloat, coverHeight: CGFloat, limit: CGFloat) -> CGFloat {
        min(max(coverHeight, contentHeight), limit)
    }

    /// Breathing room between a panel and the screen edge.
    static let screenMargin: CGFloat = 8

    /// Moves a frame inside `visible` instead of letting it hang off the edge.
    ///
    /// A panel anchored near the bottom of the screen can have its last rows cut by the
    /// display, which is the one place the user cannot scroll to. The frame is shifted as
    /// a whole — never stretched or clipped — so the footer and the rows below it stay
    /// where they were relative to each other.
    ///
    /// The size is clamped first: a frame exactly as large as the screen has no room left
    /// for the margin, and adding one on both sides used to push it off the display.
    /// A direction only gets `screenMargin` when both margins still fit.
    static func containedFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var result = frame
        result.size.width = min(result.width, visible.width)
        result.size.height = min(result.height, visible.height)
        let horizontalMargin = visible.width - result.width >= screenMargin * 2 ? screenMargin : 0
        let verticalMargin = visible.height - result.height >= screenMargin * 2 ? screenMargin : 0
        result.origin.x = min(
            max(result.origin.x, visible.minX + horizontalMargin),
            max(visible.minX + horizontalMargin, visible.maxX - result.width - horizontalMargin)
        )
        result.origin.y = min(
            max(result.origin.y, visible.minY + verticalMargin),
            max(visible.minY + verticalMargin, visible.maxY - result.height - verticalMargin)
        )
        return result
    }

    /// The top margin that keeps a panel clear of the menu bar, and of the notch when the
    /// display has one. A display without a notch still gets the regular breathing room.
    static func topInset(safeAreaTop: CGFloat) -> CGFloat {
        max(safeAreaTop, screenMargin)
    }

    /// The panel covers the visible frame but stops below the safe area: the top is trimmed
    /// and the origin is left alone, so the footer keeps its position.
    static func fillScreenFrame(visible: CGRect, safeAreaTop: CGFloat) -> CGRect {
        let inset = topInset(safeAreaTop: safeAreaTop)
        return CGRect(
            x: visible.minX,
            y: visible.minY,
            width: visible.width,
            height: max(0, visible.height - inset)
        )
    }

    /// Moves a frame down as a whole when its top edge would land inside the safe area.
    /// The size never changes, and the bottom stays at or above `visible.minY`.
    static func clampedTop(_ frame: CGRect, in visible: CGRect, safeAreaTop: CGFloat) -> CGRect {
        let inset = topInset(safeAreaTop: safeAreaTop)
        var result = frame
        if result.maxY > visible.maxY - inset {
            result.origin.y = max(visible.minY, visible.maxY - inset - result.height)
        }
        return result
    }

    /// The palette's size: the results decide it in both directions.
    ///
    /// The width comes from the rows (`SearchPaletteWidth`); the height comes from the same
    /// rows plus the chrome around them (`SearchPaletteHeight`), clamped to the screen. The
    /// front window no longer decides the height — a two-result palette used to be as tall as
    /// the window it was opened over, which is glass with nothing in it.
    ///
    /// `contentWidth` and `contentHeight` are already measured; `visible` gets the last word,
    /// because a screen narrower or shorter than the palette's own minimum cannot hold it.
    ///
    /// `fillScreen` takes the visible frame and is the one case allowed to be bigger than the
    /// results asked for.
    static func searchSize(
        visible: CGRect,
        contentWidth: CGFloat,
        contentHeight: CGFloat,
        placement: SearchPlacement = .coverWindow
    ) -> CGSize {
        switch placement {
        case .fillScreen:
            let inset = topInset(safeAreaTop: 0)
            return CGSize(width: visible.width, height: max(0, visible.height - inset))
        case .coverWindow, .besideWindow:
            return CGSize(
                width: min(contentWidth, visible.width),
                height: CGFloat(
                    SearchPaletteHeight.clamped(Double(contentHeight), room: Double(visible.height))
                )
            )
        }
    }

    /// The height the palette would have taken before its content decided: `460` or the front
    /// window, whichever was taller. Only the top edge still uses it — that is where the
    /// palette's top sat, and the query field must not move when the result count changes.
    private static func searchAnchorHeight(windowFrame: CGRect?, visible: CGRect) -> CGFloat {
        let floorHeight = CGFloat(SearchPaletteHeight.emptyResults)
        guard let windowFrame else { return min(floorHeight, visible.height) }
        return min(max(floorHeight, windowFrame.height), visible.height)
    }

    /// The palette's frame: placed by its **top** edge, so the field stays where the user last
    /// saw it and only the bottom follows the results.
    ///
    /// `coverWindow` keeps the top the window-sized palette had, centred on the front window;
    /// `besideWindow` keeps the top at the window's top edge, the same rule the hint panel
    /// uses. `containedFrame` has the last word, so a palette anchored low on a short screen
    /// still lands fully on it.
    static func searchFrame(
        windowFrame: CGRect?,
        visible: CGRect,
        size: CGSize,
        placement: SearchPlacement = .coverWindow
    ) -> CGRect {
        switch placement {
        case .fillScreen:
            return fillScreenFrame(visible: visible, safeAreaTop: 0)
        case .coverWindow:
            let center = windowFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
                ?? CGPoint(x: visible.midX, y: visible.midY)
            let top = min(
                center.y + searchAnchorHeight(windowFrame: windowFrame, visible: visible) / 2,
                visible.maxY
            )
            let x = min(max(center.x - size.width / 2, visible.minX), max(visible.minX, visible.maxX - size.width))
            return containedFrame(
                CGRect(x: x, y: top - size.height, width: size.width, height: size.height),
                in: visible
            )
        case .besideWindow:
            return besideWindowFrame(windowFrame: windowFrame, visible: visible, size: size)
        }
    }

    /// The panel's `besideWindow` rule, as pure arithmetic so the palette can use it too.
    ///
    /// Right of the window; left of it when there is no room on the right; below it when
    /// neither side fits. Clamped into `visible` at the end, so a window flush against the
    /// screen edge still gets a palette on screen rather than half off it.
    static func besideWindowFrame(windowFrame: CGRect?, visible: CGRect, size: CGSize) -> CGRect {
        guard let windowFrame else {
            return containedFrame(
                CGRect(
                    x: visible.maxX - size.width - 16,
                    y: visible.maxY - size.height - 16,
                    width: size.width,
                    height: size.height
                ),
                in: visible
            )
        }
        var candidate = CGRect(
            x: windowFrame.maxX + 12,
            y: windowFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        if candidate.maxX > visible.maxX - screenMargin {
            candidate.origin.x = windowFrame.minX - size.width - 12
        }
        if candidate.minX < visible.minX + screenMargin {
            candidate.origin.x = windowFrame.minX + 16
            candidate.origin.y = windowFrame.minY - size.height - 12
        }
        return containedFrame(candidate, in: visible)
    }
}
