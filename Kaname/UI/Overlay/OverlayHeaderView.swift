import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Title bar

/// The shared title bar: App identity, the search field (when the palette is up), the
/// modifier chips and favorites toggle (when the panel is up), the scan/conflict
/// indicators and the count, plus the close button. Reads only the header's slice of
/// state (`search.*`, `appName`/`appIcon`, `panel.isScanning`/`hasConflicts`/
/// `appName`/`prefixLabels`, `pending.effective` and `panel.latchedModifiers` for the
/// chips, `showsFavoritesOnly`, `runningApps`), so a row-selection or results change
/// elsewhere does not redraw it.
struct OverlayHeaderView: View {
    @EnvironmentObject private var engine: ShortcutEngine
    @Environment(EngineState.self) private var state
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var localization: Localization
    @Environment(\.colorScheme) private var systemColorScheme
    @FocusState private var searchFocused: Bool

    private var settings: AppSettingsSnapshot { settingsStore.settings }
    private var palette: PanelPalette {
        settings.panelTheme.palette(isDarkSystem: systemColorScheme == .dark)
    }
    private var isSearch: Bool { state.search.isVisible }

    /// Observation has no projected value, so the text field gets an explicit binding to
    /// the one field it writes.
    private var searchQuery: Binding<String> {
        Binding(
            get: { state.search.query },
            set: { state.search.query = $0 }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            headerContent(layout: HeaderLayout(width: proxy.size.width), width: proxy.size.width)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: OverlayMetrics.headerHeight)
        .onAppear {
            if isSearch {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
        .onChange(of: state.searchFocusToken) { _, _ in
            if isSearch { searchFocused = true }
        }
        .onChange(of: state.search.isVisible) { _, visible in
            if visible {
                DispatchQueue.main.async { searchFocused = true }
            } else {
                searchFocused = false
            }
        }
    }

    private func headerContent(layout: HeaderLayout, width: Double) -> some View {
        HStack(spacing: 12) {
            headerIdentity(layout: layout)
            Spacer(minLength: 6)
            if isSearch {
                searchField(width: width)
            }
            Spacer(minLength: 6)
            headerActions(layout: layout)
        }
        .padding(.horizontal, 16)
    }

    /// What the list belongs to — plus the way back when the palette is the visible surface.
    private func headerIdentity(layout: HeaderLayout) -> some View {
        HStack(spacing: 12) {
            // The palette is a second view of the same window, so it gets a way back. `/`
            // does the same thing, but only while the search field is not taking text — and
            // it usually is.
            if isSearch {
                Button(action: engine.returnToPanelFromSearch) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: TypeScale.callout, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 28, cornerRadius: Theme.radiusControl))
                .help(localization.text(.searchBackToPanel))
                .accessibilityLabel(localization.text(.searchBackToPanel))
            }
            appIdentity(layout: layout)
        }
    }

    /// The quiet glyphs at the trailing edge: what is being looked at, then how to narrow it,
    /// then the two controls that leave this list.
    ///
    /// The search box itself is not here: the panel has no text field of its own any more —
    /// `/` opens the palette, which is where typing belongs. A second, quieter search box in
    /// the panel only asked the user to guess which one to use.
    private func headerActions(layout: HeaderLayout) -> some View {
        HStack(spacing: 12) {
            // Looking at another app and exporting what you see belong in the palette: it is
            // where the question is actually asked.
            if isSearch, layout != .minimal {
                searchScopeMenu
                Button { exportSearchMarkdown() } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: TypeScale.callout, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 28))
                .help(localization.text(.exportMarkdown))
                .accessibilityLabel(localization.text(.exportMarkdown))
            }

            if !isSearch, layout.showsModifierFilter {
                modifierChips
            }

            if !isSearch, layout.showsFavoritesToggle {
                Button(action: engine.toggleFavoritesFilter) {
                    Image(systemName: state.showsFavoritesOnly ? "star.fill" : "star")
                        .font(.system(size: TypeScale.body, weight: .semibold))
                        .foregroundStyle(state.showsFavoritesOnly ? Theme.favoriteStar : palette.secondaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 28))
                .help(localization.text(.panelFavoritesFilter))
                .accessibilityLabel(localization.text(.panelFavoritesFilter))
                // The filter's state is a filled, yellow star against an outline — colour
                // and a glyph shape, neither of which is spoken. The chip row above uses
                // the same trait for the same reason.
                .accessibilityAddTraits(state.showsFavoritesOnly ? .isSelected : [])
            }

            Button(action: engine.showSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: TypeScale.body, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
            }
            .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 28))
            .help(localization.text(.panelSettings))
            .accessibilityLabel(localization.text(.panelSettings))

            statusIndicators(layout: layout)

            Button(action: dismissCurrentSurface) {
                Image(systemName: "xmark")
                    .font(.system(size: TypeScale.caption, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
            }
            .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 28, cornerRadius: Theme.radiusControl))
            .help(localization.text(.panelClose))
            .accessibilityLabel(localization.text(.panelClose))
        }
    }

    /// The scan spinner, the conflict badge and the row count.
    ///
    /// The conflict badge is the one exception: it is a button that opens the Conflicts page,
    /// so a warning the user cannot act on does not become noise in a row of quiet glyphs.
    @ViewBuilder
    private func statusIndicators(layout: HeaderLayout) -> some View {
        if state.panel.isScanning {
            ProgressView().controlSize(.small).tint(palette.secondaryText)
        }
        if state.panel.hasConflicts {
            Button(action: engine.showConflicts) {
                // The one glyph in this row that carries a warning, and it was drawn at the
                // smallest size on the scale and then dimmed to 75 % — quieter than the
                // neutral gear beside it, which is the opposite of the ranking. It keeps the
                // warning colour (that is what makes it a warning) at the size its neighbours
                // use, so the row's emphasis order matches what it is telling the user.
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: TypeScale.caption, weight: .medium))
                    .foregroundStyle(Theme.warning)
            }
            .buttonStyle(IconButtonStyle(hoverFill: palette.controlHover, size: 22, cornerRadius: Theme.radiusControl))
            .help(localization.text(.overlayConflictOpen))
            .accessibilityLabel(localization.text(.overlayConflictOpen))
            .accessibilityHint(localization.text(.overlayConflictHint))
        }
        if layout.showsCount {
            // A bare "136" next to a warning triangle read as "136 conflicts"; the panel's
            // own total and the conflicts list then disagreed.
            Text(isSearch
                 ? "\(state.search.results.count)"
                 : localization.format(.overlayCountFormat, state.panel.totalCount))
                .font(.system(size: TypeScale.callout, weight: .medium, design: .rounded))
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
        }
    }

    /// Checkable ⌃ ⌥ ⇧ ⌘ chips: a sticky way to narrow by modifier.
    ///
    /// Holding a modifier still narrows too (which-key style), but a held key returns to the
    /// full list the moment it is released. A tick does not: it survives, it is visible, and
    /// a tick plus a key composes a stroke. Several ticks mean "carries all of these".
    /// Either way the chip lights up while that modifier is narrowing the list, in step with
    /// the same glyph inside every row's chord.
    ///
    /// The tooltip sits on each chip instead of on this row, because ⇧ is the one key whose
    /// click and whose key press do different things: a tap of ⇧ on the keyboard flips the
    /// hint layer and never touches the filter (`ShortcutEngine` keeps it out of the filter
    /// tokens), while clicking this chip ticks ⇧ into the filter. One tooltip on the row
    /// could only describe the three keys where both paths agree, so ⇧ carries its own.
    private var modifierChips: some View {
        // Four 20 pt caps with a real gap between them, not a strip of touching badges.
        HStack(spacing: 3) {
            ForEach(ModifierSet.canonicalOrder, id: \.rawValue) { modifier in
                modifierChip(modifier)
            }
        }
    }

    @ViewBuilder
    private func modifierChip(_ modifier: ModifierSet) -> some View {
        if modifier == .shift {
            // The same sentence is the tooltip and the accessibility hint: VoiceOver never
            // hovers, so it has to work read aloud as well as seen. The other three chips
            // get no hint — an empty string would be the same as none, only wordier.
            chipButton(modifier)
                .help(localization.text(.panelShiftChipHint))
                .accessibilityHint(localization.text(.panelShiftChipHint))
        } else {
            chipButton(modifier)
                .help(localization.text(.panelModifierFilterHint))
        }
    }

    private func chipButton(_ modifier: ModifierSet) -> some View {
        // The title bar lights up the same modifiers the rows do, from the same place:
        // `pending.effective` is what narrows the list, whether it got there by a held key
        // or by a clicked tick. Reading held/latched separately here used to leave a held
        // filter with lit glyphs in the rows but a merely "less grey" chip up top.
        // `ticked` still adds the outline that says this one is sticky, not just down.
        let active = state.pending.effective.contains(modifier)
        let ticked = state.panel.latchedModifiers.contains(modifier)
        return Button {
            engine.toggleModifier(modifier)
        } label: {
            Text(KeyFormatter.symbol(for: modifier))
                .font(.system(size: TypeScale.body, weight: .bold, design: .rounded))
                .foregroundStyle(active ? palette.keyHighlight : palette.secondaryText)
                .frame(width: 20, height: 20)
                // The idle chip is a keycap too, so the four caps read as one keyboard even
                // before a filter is active. Spread stays at zero: HeaderLayout budgets
                // exactly 84 pt for this row of four 20 pt caps.
                .keycap(
                    fill: chipFill(ticked: ticked, active: active),
                    border: ticked ? Color.accentColor.opacity(Theme.tickedChipStroke) : palette.border,
                    cornerRadius: Theme.radiusTag,
                    horizontalSpread: 0,
                    verticalSpread: 0,
                    lineWidth: 1
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusTag, style: .continuous))
        }
        // The four chips sit 3 pt apart, so their targets stay at their own size: a
        // 24 pt target here would make two neighbours claim the same click.
        .buttonStyle(IconButtonStyle(hoverFill: palette.hover, size: 20, cornerRadius: Theme.radiusTag, hitTarget: 20))
        .accessibilityLabel(KeyFormatter.word(for: modifier))
        // "Selected" means the sticky tick, not a key that happens to be down: VoiceOver
        // would otherwise announce a transient hold as a checked option.
        .accessibilityAddTraits(ticked ? [.isSelected] : [])
    }

    /// An active chip uses the row's highlight colour; a tick keeps its stronger fill and
    /// outline so "sticky" still reads differently from "down right now". Both are lit.
    /// An idle chip still carries the quiet keycap face rather than nothing at all.
    private func chipFill(ticked: Bool, active: Bool) -> Color {
        guard active else { return palette.surfaceField }
        return Color.accentColor.opacity(
            ticked
                ? (palette.isLight ? Theme.tickedChipFillLight : Theme.tickedChipFillDark)
                : (palette.isLight ? Theme.hintBadgeFillLight : Theme.hintBadgeFillDark)
        )
    }

    /// The app identity used to be a button that closed the surface, which made a mis-click
    /// on the icon silently dismiss the panel. It now only identifies; closing has its own
    /// button and still works by clicking outside or pressing Esc.
    private func appIdentity(layout: HeaderLayout) -> some View {
        HStack(spacing: 12) {
            if let icon = isSearch ? state.searchPaletteIcon : state.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
            }
            if layout.showsAppName || layout.showsSubtitle {
                VStack(alignment: .leading, spacing: 2) {
                    if layout.showsAppName {
                        Text(isSearch ? state.searchPaletteTitle : appTitle)
                            .font(.system(size: TypeScale.display, weight: .semibold))
                            .lineLimit(1)
                            .foregroundStyle(palette.text)
                    }
                    if layout.showsSubtitle {
                        subtitle
                    }
                }
            }
        }
    }

    private var appTitle: String {
        state.panel.appName.isEmpty ? localization.text(.appName) : state.panel.appName
    }

    @ViewBuilder
    private var subtitle: some View {
        if isSearch {
            Text(localization.text(state.search.scopeAppID == nil ? .searchSubtitle : .searchSubtitleScoped))
                .font(.system(size: TypeScale.caption))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
        } else if state.panel.prefixLabels.isEmpty {
            Text(localization.text(.panelIdleHint))
                .font(.system(size: TypeScale.caption))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
        } else {
            HStack(spacing: 4) {
                ForEach(Array(state.panel.prefixLabels.enumerated()), id: \.offset) { _, label in
                    // Breadcrumb labels are rendered chords ("⌘K"), so each key in
                    // them gets its own cap rather than one badge around the pair.
                    KeycapSequence(
                        text: label,
                        font: .system(size: TypeScale.body, weight: .bold, design: .rounded),
                        foreground: palette.secondaryText,
                        fill: palette.selection,
                        border: palette.border,
                        cornerRadius: Theme.radiusTag,
                        edge: 18
                    )
                }
                if state.panel.usedBuiltInCatalog {
                    // The rows are not this app's menus. Say so — and when the scan was
                    // blocked outright, say that too, instead of leaving the user to
                    // wonder why the app's own commands are missing.
                    Text(localization.text(state.scanState == .permissionDenied ? .scanFallbackHint : .overlayBuiltInBadge))
                        .font(.system(size: TypeScale.caption))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                } else if state.scanState == .menuBarUnavailable {
                    // These rows are the app's own, but from the last scan of a menu bar
                    // the system is not showing right now: they are accurate only as far
                    // as the menu has not changed since. Say so rather than let a stand-in
                    // pass for a fresh read.
                    Text(localization.text(.overlayStandInBadge))
                        .font(.system(size: TypeScale.caption))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    /// Which app the palette searches. Nil is the frontmost app, which is the default.
    private var searchScopeMenu: some View {
        Menu {
            Button {
                engine.selectSearchScope(nil)
            } label: {
                Label(localization.text(.frontmostApp), systemImage: "desktopcomputer")
            }
            let apps = state.runningApps.filter { $0.bundleID != Bundle.main.bundleIdentifier }
            if !apps.isEmpty { Divider() }
            ForEach(apps) { app in
                Button(app.name) { engine.selectSearchScope(app.id) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: TypeScale.caption))
                Text(state.search.scopeName.isEmpty
                     ? localization.text(.frontmostApp)
                     : state.search.scopeName)
                    .font(.system(size: TypeScale.caption, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.secondaryText)
            .frame(maxWidth: 130, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help(localization.text(.frontmostApp))
    }

    private func exportSearchMarkdown() {
        let title = state.search.scopeName.isEmpty ? state.appName : state.search.scopeName
        guard let url = ExportPanel.run(defaultName: "\(title).md", pathExtension: "md") else { return }
        do {
            try engine.makeSearchMarkdown().write(to: url, atomically: true, encoding: .utf8)
            engine.showHUD(chord: "", title: localization.text(.exportMarkdown))
        } catch {
            engine.showHUD(chord: "!", title: error.localizedDescription, kind: .failure)
        }
    }

    /// The palette's query field.
    ///
    /// Its width is the window's, not a constant: the palette is sized by its results, and
    /// the field takes whatever the title bar has left — twenty characters at the narrowest
    /// palette, sixty at the widest. A field pinned to sixty characters is what forced the
    /// window to 1000 pt whatever the results were.
    private func searchField(width: Double) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: TypeScale.callout, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            TextField(localization.text(.searchPlaceholder), text: searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: TypeScale.body))
                .focused($searchFocused)
                .onSubmit {
                    engine.confirmSearchSelection()
                }
            if !state.search.query.isEmpty {
                Button {
                    state.search.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: TypeScale.callout))
                        .foregroundStyle(palette.tertiaryText)
                }
                .buttonStyle(IconButtonStyle(hoverFill: palette.selection, size: 18, cornerRadius: Theme.radiusTag))
                // The clear control is one glyph and nothing else. `.help` is a mouse
                // tooltip; VoiceOver would only say "xmark circle fill".
                .accessibilityLabel(localization.text(.searchClearHint))
                .help(localization.text(.searchClearHint))
            }
        }
        .padding(.horizontal, 8)
        .frame(width: CGFloat(HeaderLayout.searchFieldWidth(forPaletteWidth: width)), height: 28)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .fill(palette.surfaceField)
        )
        // The palette's only focusable control had no focus state: its outline was the same
        // hairline whether or not it held the keyboard, so "am I typing into this" was
        // answered by the caret alone. Focus now paints the accent ring the system uses.
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .stroke(
                    searchFocused ? Color.accentColor.opacity(0.55) : palette.rule,
                    lineWidth: searchFocused ? 1.5 : 1
                )
                .decorative()
        )
    }

    private func dismissCurrentSurface() {
        if isSearch { engine.hideSearch() } else { engine.dismissPanel() }
    }
}
