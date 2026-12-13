import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One surface for both the shortcut panel and the search palette.
///
/// They share the window, the title bar (App identity, one search field, actions)
/// and the footer; only the content below the bar swaps. The panel's filter uses the
/// event tap (the panel never takes focus), while the search palette focuses a real
/// text field because its window is allowed to become key.
///
/// The surface is deliberately a shell. The four areas below (`OverlayHeaderView`,
/// `OverlayPanelContentView`, `OverlaySearchContentView`, `OverlayFooterView`) each
/// subscribe to their own slice of `EngineState`, so a rebuild in one area — a
/// selection move, a countdown tick, a search result change — invalidates only the
/// views that read it, not the whole tree.
struct OverlayView: View {
    @Environment(EngineState.self) private var state
    @EnvironmentObject private var settingsStore: SettingsStore
    /// The window's effectiveAppearance, expressed for SwiftUI: `system` themes follow it.
    @Environment(\.colorScheme) private var systemColorScheme

    private var settings: AppSettingsSnapshot { settingsStore.settings }
    private var palette: PanelPalette {
        settings.panelTheme.palette(isDarkSystem: systemColorScheme == .dark)
    }
    private var isSearch: Bool { state.search.isVisible }

    /// The panel's material, kept on the shell so the content area cannot accidentally
    /// paint its own layer over the header and footer.
    ///
    /// `popover` for the light theme and `hudWindow` for the dark one are AppKit visual
    /// effect materials; SwiftUI's `Material` has no equivalents. The palette tint sits on
    /// top so the contrast ratios the text was tuned against do not move with the wallpaper.
    /// Reduce Transparency replaces the whole thing with a solid fill.
    @ViewBuilder
    private var panelSurface: some View {
        if Theme.reduceTransparency {
            palette.backgroundSolid
        } else {
            PanelSurfaceView(material: palette.isLight ? .popover : .hudWindow)
                .overlay(palette.backgroundSolid.opacity(palette.isLight ? 0.35 : 0.45))
        }
    }

    var body: some View {
        // The footer is a sibling of the content, never a layer over it: the content takes
        // the panel height minus the header, the rule and the footer, so no menu item can
        // end up underneath the hint bar. The same three numbers live in `OverlayMetrics`.
        VStack(alignment: .leading, spacing: 0) {
            OverlayHeaderView()
            Rectangle()
                .fill(palette.rule)
                .frame(height: OverlayMetrics.ruleHeight)
            if isSearch {
                OverlaySearchContentView()
            } else {
                OverlayPanelContentView()
            }
            OverlayFooterView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Material follows the theme: a light popover reads as paper, a dark HUD as glass.
        // The palette tint stays on top so the contrast ratios the text was tuned against
        // do not move when the wallpaper does. Reduce Transparency keeps the solid colour.
        .background(panelSurface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .stroke(palette.border, lineWidth: Theme.windowBorderWidth(palette))
                .decorative()
        )
        .environment(\.colorScheme, palette.isLight ? .light : .dark)
    }
}

/// The AppKit visual-effect layer behind the surface.
///
/// SwiftUI's `Material` cannot express the two materials this app uses — `.popover` for the
/// light theme and `.hudWindow` for the dark one — so the shell hosts one `NSVisualEffectView`
/// instead. It is decoration only: the palette tint on top of it keeps the text contrast.
struct PanelSurfaceView: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        // `.active`, not `.followsWindowActiveState`. The panel never becomes the key window
        // (`SurfacePanel.canBecomeKey` is false, so the app behind it keeps typing), which
        // means "follows the window" resolves to the *inactive* material every time the
        // panel is on screen — the glass came out one shade dimmer than the palette was
        // tuned against, permanently. The HUD and the permission guide already force
        // `.active` for exactly this reason; the panel is the surface that shows the
        // difference most often.
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
