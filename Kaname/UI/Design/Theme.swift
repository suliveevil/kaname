import AppKit
import SwiftUI

/// Text sizes, one step per macOS system text style. Views must use these tokens instead
/// of raw point sizes: the panel is dense enough that a single stray 9.5 or 11.5 turns
/// into a visible rhythm break, and macOS never renders text below 10 pt.
enum TypeScale {
    /// The system's text size, as a ratio to the 13 pt body style.
    ///
    /// macOS carries "Text size" (System Settings → Accessibility → Display, and the
    /// per-app larger-text control) through the preferred font rather than through a
    /// scale factor a view can read: at the default setting
    /// `NSFont.preferredFont(forTextStyle: .body)` is 13 pt, and it grows with the setting.
    /// Every step below is that ratio applied to the step's designed size, so text follows
    /// the setting without a single layout constant moving — a row is still 30 pt, the chord
    /// column still 116, and the 13 pt body has 17 pt of slack in a 30 pt row at the default
    /// size. The clamp is what protects that slack: past 1.25 the tight rows would clip
    /// before the panel grew, and the window's height is arithmetic the pure layer asserts.
    private static var textScale: CGFloat {
        let preferred = NSFont.preferredFont(forTextStyle: .body).pointSize
        return min(max(preferred / 13, 0.9), 1.25)
    }

    private static func scaled(_ base: CGFloat) -> CGFloat {
        // Whole points: SF at 13.7 pt rasterises no better than at 14 and the row's baseline
        // sits on a half-point grid either way.
        (base * textScale).rounded()
    }

    /// `.title3` — empty-state headlines.
    static var display: CGFloat { scaled(15) }
    /// `.body` — menu titles, row labels, search field.
    static var body: CGFloat { scaled(13) }
    /// `.callout` — group headers and card titles.
    static var callout: CGFloat { scaled(12) }
    /// `.subheadline` — hints, keycaps, status badges.
    static var caption: CGFloat { scaled(11) }
    /// `.footnote` — the floor: counts, layer tags, compact chrome.
    static var micro: CGFloat { scaled(10) }
}

/// SF Symbol sizes. Symbols are sized by the glyph they draw, not by the text scale,
/// so they stay in their own small table.
enum IconScale {
    /// Empty-state and permission-card symbols.
    static let large: CGFloat = 20
    /// The panel's own empty-state illustration.
    static let hero: CGFloat = 22
}

enum Theme {
    /// Corner radii, four steps and no more: the panel window, the cards inside it,
    /// the compact controls in a row, and the badges that sit inside those controls.
    /// Before this there were nine: 3, 4, 5, 6, 7, 8, 10, 12, plus the 1.5 indicator
    /// sliver, which is a hairline rather than a container and stays off the ladder.
    static let radiusWindow: CGFloat = 12
    static let radiusCard: CGFloat = 8
    static let radiusControl: CGFloat = 6
    static let radiusTag: CGFloat = 4
    /// The panel window's radius. Kept as the old name so call sites read as a window.
    static let cornerRadius: CGFloat = radiusWindow
    // The numbers the panel window is sized with live in `OverlayMetrics` (pure, testable);
    // the view reads the same ones, so a resize rule can be asserted rather than eyeballed.
    static let rowHeight: CGFloat = OverlayMetrics.rowHeight
    /// Row padding and the row's trailing slot come from `RowLayout` so the pure layout and
    /// the view cannot write two different numbers for the same thing.
    static let rowHorizontalPadding: CGFloat = RowLayout.horizontalPadding
    static let rowGutterWidth: CGFloat = RowLayout.gutterWidth
    static let rowColumnGap: CGFloat = RowLayout.columnGap
    static let groupHeaderHeight: CGFloat = OverlayMetrics.groupHeaderHeight
    static let padding: CGFloat = OverlayMetrics.padding

    /// Used by the screenshot helper: materials cannot be captured with `cacheDisplay`,
    /// so preview builds draw a solid backdrop instead.
    static let isPreview: Bool = ProcessInfo.processInfo.environment["KANAME_PREVIEW"] != nil

    static var reduceTransparency: Bool {
        isPreview || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var increaseContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    /// Reduce Motion, as the AppKit controllers read it. SwiftUI views read the
    /// `accessibilityReduceMotion` environment value instead, because it is per-view and
    /// already correct there; this is for animation groups the controllers run themselves.
    static var reduceMotion: Bool {
        isPreview || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// A duration for an `NSAnimationContext` group, or zero when Reduce Motion is on.
    /// Callers with an `Animation?` API pass `nil` instead; this is the AppKit counterpart.
    static func motionSeconds(_ duration: Double) -> Double {
        reduceMotion ? 0 : duration
    }

    /// Semantic accents drawn on top of a palette. Each use site keeps its own opacity,
    /// tuned to its context. (Previously these were bare `.yellow`/`.orange` literals
    /// scattered across views, which a palette change could never reach.)
    ///
    /// The stock light variants wash out on paper — system yellow measures ~1.5:1 and
    /// system orange ~2.4:1 on white — so light mode gets a darker variant while dark mode
    /// keeps the system color. The star is a glyph, so its light variant only needs the 3:1
    /// non-text minimum (~3.4:1 on paper); warning marks text and badge fills, so its light
    /// variant clears 4.5:1 both on white (~6:1) and on its own 0.18 tint (~4.6:1).
    static let favoriteStar = adaptiveColor(
        light: NSColor(srgbRed: 0.69, green: 0.50, blue: 0.0, alpha: 1),
        dark: .systemYellow
    )
    static let warning = adaptiveColor(
        light: NSColor(srgbRed: 0.61, green: 0.31, blue: 0.0, alpha: 1),
        dark: .systemOrange
    )

    private static func adaptiveColor(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    /// The leading execution-status dot. Three semantic colours, deliberately kept apart
    /// from the trailing conflict badge: the dot answers "can this row run at all", the
    /// badge answers "do two shortcuts collide". A healthy row can still have a conflict.
    /// System colours so both palettes keep the same contrast; orange stands in for the
    /// amber step because pure yellow washes out on the paper palette.
    static let statusReady = Color(nsColor: .systemGreen)
    static let statusDegraded = Color(nsColor: .systemOrange)
    static let statusBlocked = Color(nsColor: .systemRed)
    /// Diameter of the leading status dot. Its slot is always reserved, even when the
    /// self-check is off, so switching the setting never reflows the command name.
    static let statusDotSize: CGFloat = 6

    /// Accent-emphasis ladder for state the accent color already carries: the completed
    /// flash is strongest, a pressed row sits under it, the selection gutter is quietest.
    static let completedRowEmphasis: Double = 0.38
    static let pressedRowEmphasis: Double = 0.28
    static let selectedGutterEmphasis: Double = 0.18
    static let tickedChipStroke: Double = 0.55
    static let tickedChipFillLight: Double = 0.16
    static let tickedChipFillDark: Double = 0.26
    /// Shift-hint glyphs: a quiet badge, so 36 labels do not turn the chord column into a
    /// wall of accent colour.
    static let hintBadgeFillLight: Double = 0.14
    static let hintBadgeFillDark: Double = 0.24
    /// A badge that quotes a status colour: the fill behind the label and the stroke that
    /// outlines it. Both numbers used to sit in `ConflictRowView` next to bare `Color.red`
    /// and `Color.orange`, so "the badge is the warning" was tuned in two places at once.
    static let badgeFill: Double = 0.16
    static let badgeStroke: Double = 0.45

    /// Materials do not survive `cacheDisplay`, so screenshot previews use a flat colour.
    ///
    /// Reduce Transparency gets the same treatment as a preview: the setting means "stop
    /// showing me the wallpaper through my windows", and the settings window used to ignore
    /// it — the panel had already fallen back, the window beside it had not.
    @ViewBuilder
    static var surface: some View {
        if isPreview {
            Color(white: 0.12)
        } else if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    /// The panel window's own hairline. On the paper palette the material, the shadow and
    /// the palette tint already separate the window from what is behind it; the extra 0.8 pt
    /// outline made a fifth line on a card that already had four (window, card border, title
    /// strip, column rule). Increase Contrast puts it back — that is the setting that asks
    /// for more edges.
    static func windowBorderWidth(_ palette: PanelPalette) -> CGFloat {
        if increaseContrast { return 1.5 }
        return palette.isLight ? 0 : 0.8
    }

    /// A card's border. Same rule one level down: on paper the card's own fill separates it
    /// from the material, so the outline is redundant until Increase Contrast asks for it.
    static func cardBorderWidth(_ palette: PanelPalette) -> CGFloat {
        if increaseContrast { return 1.5 }
        return palette.isLight ? 0 : 1
    }
}

/// Colours for one panel theme.
struct PanelPalette {
    let isLight: Bool
    let backgroundSolid: Color
    let text: Color
    /// Red used for titles of actions Kaname will never run. The dark theme needs a
    /// brighter red than `systemRed` to stay legible on graphite.
    let restrictedText: Color
    let secondaryText: Color
    let tertiaryText: Color
    /// A disabled row's text. Kept above 4.5:1 and paired with an explicit unavailable
    /// marker in the row: dimming the whole row to 48 % opacity dropped it to ~2:1 and
    /// left colour as the only signal.
    let disabledText: Color
    let rule: Color
    let selection: Color
    /// The quietest tint: pointer feedback on a flat icon button that sits on the material.
    /// It is deliberately *below* `surfaceCard`, so it can never stand in for a surface.
    let hover: Color
    /// A card: one step above the material, and the bottom of the surface ladder. The card
    /// used to share `hover` with the rows inside it, which made a hovered row invisible on
    /// its own card — the fill and the surface it sat on were the same colour.
    let surfaceCard: Color
    /// A control surface: the search field, a keycap face, an idle chip. One step above
    /// `surfaceCard`, because every one of them is drawn *on* a card or on the title bar.
    let surfaceField: Color
    /// Row hover. One step above the card fill, because a row drawn on a card cannot tint
    /// itself the same colour as the card and still be seen. Selection (0.12/0.14) still
    /// wins over this, so the two states never swap jobs.
    let rowHover: Color
    /// Hover fill for a control, one step louder than the card hover: at 6 % the pointer
    /// feedback on the panel's icon buttons was invisible on a dark panel.
    let controlHover: Color
    let key: Color
    let keyHighlight: Color
    let border: Color
}

extension PanelTheme {
    /// The palette after the setting meets the window's appearance: an explicit choice wins,
    /// `system` follows what the window reports.
    func palette(isDarkSystem: Bool) -> PanelPalette {
        switch self {
        case .light: return Self.lightPalette
        case .dark: return Self.darkPalette
        case .system: return isDarkSystem ? Self.darkPalette : Self.lightPalette
        }
    }

    /// Graphite, kept as the dark palette.
    private static var darkPalette: PanelPalette {
        PanelPalette(
            isLight: false,
            backgroundSolid: Color(white: 0.10),
            text: .white.opacity(0.92),
            restrictedText: Color(.sRGB, red: 1.0, green: 0.45, blue: 0.45, opacity: 1.0),
            secondaryText: .white.opacity(0.62),
            // 0.32 measured ~2.9:1 on the 10 % grey surface, below the 3:1 minimum for
            // auxiliary text. 0.45 measures ~4.5:1 and still reads as clearly quieter than
            // secondaryText at 0.62.
            tertiaryText: .white.opacity(0.45),
            disabledText: .white.opacity(0.55),
            rule: .white.opacity(0.10),
            selection: .white.opacity(0.12),
            hover: .white.opacity(0.06),
            surfaceCard: .white.opacity(0.08),
            surfaceField: .white.opacity(0.10),
            rowHover: .white.opacity(0.10),
            controlHover: .white.opacity(0.13),
            key: .white.opacity(0.72),
            keyHighlight: Color.accentColor,
            border: .white.opacity(0.16)
        )
    }

    /// Paper, kept as the light palette.
    private static var lightPalette: PanelPalette {
        PanelPalette(
            isLight: true,
            backgroundSolid: Color(white: 0.98),
            text: Color.black.opacity(0.88),
            restrictedText: Color(nsColor: .systemRed),
            secondaryText: Color.black.opacity(0.58),
            // 0.34 measured below 3:1 on the 98 % paper surface. 0.55 measures ~4.7:1 and
            // keeps the same relationship to secondaryText at 0.58.
            tertiaryText: Color.black.opacity(0.55),
            disabledText: Color.black.opacity(0.60),
            rule: Color.black.opacity(0.12),
            selection: Color.accentColor.opacity(0.14),
            hover: Color.black.opacity(0.05),
            surfaceCard: Color.black.opacity(0.04),
            surfaceField: Color.black.opacity(0.06),
            rowHover: Color.black.opacity(0.09),
            controlHover: Color.black.opacity(0.08),
            key: Color.black.opacity(0.66),
            keyHighlight: Color.accentColor,
            border: Color.black.opacity(0.12)
        )
    }
}

/// A chord in the main window, drawn as one keycap per key — the hotkey recorder and the
/// conflicts list use it. Kept as a thin wrapper so those call sites still pass a rendered
/// string, while the per-key splitting lives in `KeycapSequence`.
struct KeycapView: View {
    let text: String
    var compact = false
    var foreground: Color = .primary
    var background: Color = Color.primary.opacity(0.10)
    var border: Color = Color.primary.opacity(0.18)

    var body: some View {
        KeycapSequence(
            text: text,
            font: .system(size: TypeScale.body, weight: .bold, design: .rounded),
            foreground: foreground,
            fill: background,
            border: border,
            gap: compact ? 2 : 3
        )
        .padding(.vertical, compact ? 2 : 4)
        .fixedSize()
    }
}
