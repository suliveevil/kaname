import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Footer

/// The footer: search count, panel paging, and the action hint. Reads `search.*`, the
/// panel's page fields, `shiftHintActive` and the remappable run/copy keys, so unrelated
/// state changes do not redraw it.
struct OverlayFooterView: View {
    @EnvironmentObject private var engine: ShortcutEngine
    @Environment(EngineState.self) private var state
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var localization: Localization
    @Environment(\.colorScheme) private var systemColorScheme

    private var settings: AppSettingsSnapshot { settingsStore.settings }
    private var palette: PanelPalette {
        settings.panelTheme.palette(isDarkSystem: systemColorScheme == .dark)
    }
    private var isSearch: Bool { state.search.isVisible }

    var body: some View {
        GeometryReader { proxy in
            footerContent(layout: HeaderLayout(width: proxy.size.width))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: OverlayMetrics.footerHeight)
    }

    private func footerContent(layout: HeaderLayout) -> some View {
        HStack(spacing: 8) {
            if isSearch {
                Text(state.search.results.count == 1
                     ? localization.text(.searchResultCountOne)
                     : localization.format(.searchResultCount, state.search.results.count))
                    .font(.system(size: TypeScale.caption, design: .rounded))
                    .foregroundStyle(palette.secondaryText)
            } else if state.panel.pageCount > 1 {
                Button(action: engine.previousPage) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: TypeScale.caption, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.hover, size: 22, cornerRadius: Theme.radiusControl))
                .accessibilityLabel(localization.text(.panelPreviousPage))
                .help(localization.text(.panelPreviousPage))

                Text(localization.format(.overlayPageFormat, state.panel.pageIndex + 1, state.panel.pageCount))
                    .font(.system(size: TypeScale.caption, weight: .medium, design: .rounded))
                    .foregroundStyle(palette.secondaryText)

                Button(action: engine.nextPage) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: TypeScale.caption, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.hover, size: 22, cornerRadius: Theme.radiusControl))
                .accessibilityLabel(localization.text(.panelNextPage))
                .help(localization.text(.panelNextPage))
            }

            Spacer()
            Text(footerHint(layout: layout))
                .font(.system(size: TypeScale.caption))
                // This line is the only place the panel teaches its own keys; at 32 % white
                // it measured 2.5:1, the faintest text on the surface. While the hint layer
                // is up it borrows the same accent the row labels use, so the footer and the
                // labelled rows read as one mode.
                .foregroundStyle(state.panel.shiftHintActive ? palette.keyHighlight : palette.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 16)
    }

    /// The hint spells out what the two keys actually do right now, so remapping Return in
    /// Settings cannot leave the footer lying.
    /// What the footer says, in the fullest form the width allows.
    ///
    /// Three bands rather than one string: the full hint wraps onto a second line at 460 pt
    /// and is cut off at 300 pt, and a hint that is cut off is a hint that is wrong.
    private func footerHint(layout: HeaderLayout) -> String {
        if isSearch {
            // The palette is run-only: Return replays the shortcut and there is no copy key.
            return localization.text(.searchHintRun)
        }
        // The hint layer is a sticky mode with two exits and no other visible clue. Name
        // the way in before it is up and both ways out while it is; the row labels are the
        // primary information then, so the run/copy keys step aside.
        if state.panel.shiftHintActive {
            switch layout {
            case .full, .tight: return localization.text(.panelHintActive)
            case .minimal: return localization.text(.panelHintActiveCompact)
            }
        }
        let enter = localization.text(.panelHintEnter)
        guard state.panel.isPinned else {
            return enter + " · " + localization.text(.overlayHint)
        }
        // A deleted row key is `nil`; the hint drops only the action it no longer has.
        let run = settings.runRowKey.map { KeyFormatter.render($0.chord, style: settings.keyStyle) }
        let copy = settings.copyRowKey.map { KeyFormatter.render($0.chord, style: settings.keyStyle) }
        let base: String
        switch layout {
        case .full:
            if let run, let copy { base = localization.format(.panelActionHintSearch, run, copy) }
            else { base = rowHint(run: run, copy: copy) }
        case .tight:
            if let run, let copy { base = localization.format(.panelActionHint, run, copy) }
            else { base = rowHint(run: run, copy: copy) }
        case .minimal:
            base = rowHint(run: run, copy: copy)
        }
        return enter + " · " + base
    }

    /// The narrow forms, for a footer that has one action key or none.
    private func rowHint(run: String?, copy: String?) -> String {
        if let run { return localization.format(.panelActionHintCompact, run) }
        if let copy { return localization.format(.panelCopyHintCompact, copy) }
        return localization.text(.panelEscCloseHint)
    }
}
