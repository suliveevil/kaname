import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Search content

/// The palette body: the combo answer banner and the results (or the empty state). Reads
/// only the search slice of state (`search.comboAnswer/results/selection/query`), so a
/// panel rebuild or a scan-progress change does not re-render the results.
struct OverlaySearchContentView: View {
    @EnvironmentObject private var engine: ShortcutEngine
    @Environment(EngineState.self) private var state
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var localization: Localization
    @Environment(\.colorScheme) private var systemColorScheme

    private var settings: AppSettingsSnapshot { settingsStore.settings }
    private var palette: PanelPalette {
        settings.panelTheme.palette(isDarkSystem: systemColorScheme == .dark)
    }

    var body: some View {
        VStack(spacing: 0) {
            // A query that spells out a combo gets its own answer above the list. Without
            // it, a combo only one thing owns comes back as an empty list, which reads as
            // "not scanned" rather than "nobody else wants this".
            if let answer = state.search.comboAnswer {
                ComboLookupBanner(answer: answer, palette: palette)
            }
            if state.search.usedBuiltInCatalog {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                    Text(localization.text(.searchBuiltInNotice))
                }
                .font(.system(size: TypeScale.caption))
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceField)
            }
            Group {
                if state.search.results.isEmpty {
                    searchEmptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SearchResultList(
                        sections: searchSections,
                        selection: state.search.selection,
                        scrollRequest: state.search.scrollRequest,
                        query: state.search.query,
                        // The palette's own two settings, not the hint panel's: since the
                        // split a `words` palette is independent of a `symbols` panel.
                        style: settings.searchKeyStyle,
                        keyPosition: settings.searchKeyPosition,
                        palette: palette,
                        titleFor: { item in
                            SearchResultLimits.title(
                                for: item,
                                namedBy: { engine.displayName(of: $0, style: settings.searchKeyStyle) },
                                maxDescriptionLength: settings.maxDescriptionLength
                            )
                        },
                        onTap: { engine.activateSearchResult($0) },
                        onHoverEnter: { engine.hoverSearchResult(index: $0, at: NSEvent.mouseLocation) },
                        onHoverEnd: { engine.endHoverSearchResult(index: $0) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var searchEmptyState: some View {
        if state.search.loadState == .loading {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(localization.text(.searchScopeLoading))
                    .font(.system(size: TypeScale.callout))
                    .foregroundStyle(palette.secondaryText)
            }
        } else if state.search.loadState == .permissionDenied {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: IconScale.hero))
                    .foregroundStyle(palette.secondaryText)
                Text(localization.text(.scanPermissionDenied))
                    .font(.system(size: TypeScale.callout))
                    .foregroundStyle(palette.secondaryText)
                Button(localization.text(.permissionWizard)) {
                    engine.showPermissionsWindow()
                }
                .controlSize(.small)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: IconScale.hero))
                    .foregroundStyle(palette.tertiaryText)
                // Name the scope: with the palette scoped to one app, "No matches" reads
                // as "Kaname does not know this shortcut" when the answer is "not in this
                // app".
                Text(state.search.scopeName.isEmpty
                     ? localization.text(.searchNoResults)
                     : localization.format(.searchNoResultsScopedFormat, state.search.scopeName))
                    .font(.system(size: TypeScale.callout))
                    .foregroundStyle(palette.secondaryText)
                Text(localization.text(.searchNoResultsHint))
                    .font(.system(size: TypeScale.caption))
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
        }
    }

    private var searchSections: [SearchSection] {
        var order: [String] = []
        var rows: [String: [(Int, BindingItem)]] = [:]
        for (index, item) in state.search.results.enumerated() {
            let key = item.displayGroup
            if rows[key] == nil { order.append(key) }
            rows[key, default: []].append((index, item))
        }
        return order.map { SearchSection(id: $0, title: $0, rows: rows[$0] ?? []) }
    }
}

private struct SearchSection: Identifiable {
    let id: String
    let title: String
    let rows: [(Int, BindingItem)]
}

/// The palette's results, one card per menu category.
///
/// Three kinds of content, three places, never mixed: the **category** is the card's header
/// (and nothing inside repeats it), the **shortcut** has a column of its own on the left, and
/// the **menu item** — its name plus where it lives — fills the rest of the row. A flat list
/// with headings interleaved made the three read as one stream; a card per category puts a
/// border between them and keeps each group's rows aligned with the next one's.
private struct SearchResultList: View {
    let sections: [SearchSection]
    let selection: Int
    /// Changes only when the palette itself wants the selection on screen — never for the
    /// pointer moving over a row.
    let scrollRequest: Int
    let query: String
    let style: KeyFormatter.Style
    let keyPosition: KeyPosition
    let palette: PanelPalette
    /// The engine decides what a row is called (a nameless system hotkey is named by its
    /// chord), so the list does not re-derive a title of its own.
    let titleFor: (BindingItem) -> String
    let onTap: (Int) -> Void
    let onHoverEnter: (Int) -> Void
    let onHoverEnd: (Int) -> Void
    /// Scrolling a row into view is motion too; Reduce Motion turns it into a jump.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(sections) { section in
                        sectionCard(section)
                    }
                }
                .padding(.horizontal, CGFloat(SearchPaletteWidth.listInset))
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .onChange(of: scrollRequest) { _, _ in
                scroll(to: selection, proxy: proxy)
            }
        }
    }

    private func sectionCard(_ section: SearchSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(section.title.isEmpty ? "—" : section.title)
                    .font(.system(size: TypeScale.callout, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                Text("\(section.rows.count)")
                    .font(.system(size: TypeScale.caption, weight: .medium, design: .rounded))
                    .foregroundStyle(palette.tertiaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            // Two tones: the header band is a step darker than the body, so the category
            // reads as a title strip rather than as a first row that happens to be bold.
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.selection)
            // The rule is the boundary between the category and its items: one card holds
            // exactly one category, so nothing below this line can be mistaken for another.
            Rectangle()
                .fill(palette.rule)
                .frame(height: 1)
                .decorative()

            VStack(spacing: 1) {
                ForEach(section.rows, id: \.1.id) { index, item in
                    SearchResultRow(
                        item: item,
                        title: titleFor(item),
                        isUnnamed: item.title == DescriptionCleaner.placeholder,
                        isEnabled: item.isEnabled,
                        query: query,
                        style: style,
                        keyPosition: keyPosition,
                        isSelected: index == selection,
                        palette: palette,
                        onActivate: { if item.isEnabled { onTap(index) } },
                        onPointer: { inside in
                            if inside { onHoverEnter(index) } else { onHoverEnd(index) }
                        }
                    )
                    .id(item.id)
                    // The row tracks the pointer itself (its own `onHover` feeds the tint
                    // and the marquee). The list no longer forwards hover into a selection
                    // change: in the palette that meant the pointer picked the row that
                    // Return would run, and the arrow keys started from wherever the cursor
                    // was left.
                    .onTapGesture { if item.isEnabled { onTap(index) } }
                }
            }
            .padding(.vertical, 4)
        }
        // One step louder than the palette background, and an edge that survives it: the
        // card has to read as a card at a glance, or the grouping is only a heading again.
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .fill(palette.surfaceCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .stroke(palette.border, lineWidth: Theme.cardBorderWidth(palette))
                .decorative()
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
    }

    private func scroll(to index: Int, proxy: ScrollViewProxy) {
        for section in sections {
            if let match = section.rows.first(where: { $0.0 == index }) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                    proxy.scrollTo(match.1.id, anchor: .center)
                }
                return
            }
        }
    }
}

private struct SearchResultRow: View {
    let item: BindingItem
    let title: String
    /// The title here *is* the chord, so the shortcut column would print it twice.
    let isUnnamed: Bool
    /// A menu item the app currently greys out. Its text uses `palette.disabledText` and
    /// the row carries an explicit marker instead of dimming everything.
    let isEnabled: Bool
    let query: String
    let style: KeyFormatter.Style
    let keyPosition: KeyPosition
    let isSelected: Bool
    let palette: PanelPalette
    let onActivate: () -> Void
    /// Reports the pointer entering and leaving the row. The palette arms a selection from
    /// it, but only after `HoverSelectionGate` accepts the travel and the dwell.
    let onPointer: (Bool) -> Void
    @EnvironmentObject private var localization: Localization
    /// Local to the row, and now the only thing the pointer decides: the fill it draws and
    /// whether the marquee runs. It used to also move the palette selection, which made
    /// hovering a row the same act as choosing it.
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Selection is louder than hover, and neither is drawn until one of them applies.
    private var rowFill: Color {
        if isSelected { return Color.accentColor.opacity(Theme.selectedGutterEmphasis) }
        if hovering { return palette.rowHover }
        return .clear
    }

    /// The shortcut column never moves, whichever app the palette is looking at: that is
    /// what lets the eye run down one column and ignore the text beside it. 116 pt holds
    /// five 20 pt keycaps with four 3 pt gaps.
    ///
    /// Every number in this row comes from `SearchPaletteWidth`, because that is what sizes
    /// the window the row is drawn into. Two sets of constants would drift, and the drift
    /// would show up as a row that is measured narrower than it is drawn.
    private var keyColumn: CGFloat { CGFloat(SearchPaletteWidth.keyColumn) }

    private var restriction: Restriction {
        RestrictedActionPolicy.restriction(for: item)
    }

    var body: some View {
        HStack(spacing: CGFloat(SearchPaletteWidth.titleGap)) {
            if keyPosition == .left { shortcut }
            titleBlock
            Spacer(minLength: CGFloat(SearchPaletteWidth.spacerMinimum))
            if restriction.isRestricted {
                // The row is still searchable and selectable — that is the point of showing it
                // — but the trailing text says why pressing it will not run.
                Text(localization.text(.panelRestrictedReason))
                    .font(.system(size: TypeScale.caption))
                    .foregroundStyle(palette.restrictedText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if keyPosition == .right { shortcut }
        }
        .padding(.horizontal, CGFloat(SearchPaletteWidth.rowInset))
        .padding(.vertical, 4)
        .frame(minHeight: CGFloat(SearchPaletteHeight.rowMinimum))
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .fill(rowFill)
        )
        // Same gutter marker as the panel rows: the title must not slide when the selection
        // follows the pointer or the arrow keys.
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.accentColor)
                .frame(width: 2.5, height: 13)
                .padding(.leading, 2)
                .scaleEffect(x: 1, y: isSelected ? 1 : 0.2, anchor: .center)
                .opacity(isSelected ? 1 : 0)
                .decorative()
        }
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            onPointer(inside)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(searchRowAccessibilityLabel))
        .accessibilityValue(Text(item.isEnabled ? "" : localization.text(.overlayUnavailableBadge)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onActivate() }
    }

    private var searchRowAccessibilityLabel: String {
        [title,
         item.subgroup ?? "",
         isUnnamed || item.chord.isEmpty ? "" : KeyFormatter.render(item.chord, style: style)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// The menu item, and under it where the item lives — the description that turns
    /// "Copy Style" into a location when three apps have a command by that name.
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                // Same remedy as the panel rows: the shortcut column is fixed, so a long
                // title scrolls while the pointer is on this result.
                MarqueeText(
                    content: highlightedTitle.foregroundStyle(titleColor),
                    isActive: hovering
                )
                if !isEnabled {
                    // A disabled item is still listed on purpose, so it needs a visible
                    // reason rather than a dimmed row nobody can read.
                    Image(systemName: "minus.circle")
                        .font(.system(size: TypeScale.micro))
                        .foregroundStyle(palette.disabledText)
                        .help(localization.text(.overlayUnavailableBadge))
                        .accessibilityHidden(true)
                }
            }
            if let subgroup = item.subgroup {
                Text(subgroup)
                    .font(.system(size: TypeScale.caption))
                    .foregroundStyle(isEnabled ? palette.tertiaryText : palette.disabledText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var titleColor: Color {
        if restriction.isRestricted { return palette.restrictedText }
        return isEnabled ? palette.text : palette.disabledText
    }

    @ViewBuilder
    private var shortcut: some View {
        if isUnnamed {
            // The title already is the chord; printing it twice reads as two different keys.
            Color.clear.frame(width: keyColumn, height: 1)
        } else {
            // A command with no shortcut keeps the column: the dash says "none" without
            // letting the titles beside it shift left.
            // One cap per key. The dash is the column's word for "no shortcut", not a key;
            // words-style chords are prose that already overflows this 78 pt column, so
            // both stay plain text instead of gaining caps they cannot fit.
            KeycapSequence(
                text: item.chord.isEmpty ? "—" : KeyFormatter.render(item.chord, style: style),
                font: .system(size: TypeScale.body, weight: .bold, design: .rounded),
                foreground: shortcutColor,
                fill: palette.surfaceField,
                border: palette.border,
                cornerRadius: Theme.radiusTag,
                enabled: style == .symbols && !item.chord.isEmpty
            )
            .frame(width: keyColumn, alignment: keyPosition == .left ? .leading : .trailing)
        }
    }

    private var shortcutColor: Color {
        if !isEnabled { return palette.disabledText }
        if item.chord.isEmpty { return palette.tertiaryText }
        return isSelected ? palette.text : palette.key
    }

    /// The row title with the query's characters emphasised.
    ///
    /// Built from runs, not from one `AttributedString` per character: the old version made a
    /// few thousand allocations for a full page of results and rebuilt them on every arrow
    /// key. Contiguous matched and unmatched characters share one run, so the same styling is
    /// produced with a handful of pieces.
    ///
    /// A matched run is accent-coloured on an unselected row, where the surface behind it is
    /// the card. The selected row is filled with that same accent at 18 %, so accent-on-accent
    /// put the emphasis on the one row the user is looking at and left the match barely
    /// distinguishable from its own background — worst on the light palette, where the tint
    /// lands near the text's own luminance. On the selected row the match keeps the weight and
    /// borrows the row's own text colour instead, so the emphasis survives the fill.
    private var highlightedTitle: Text {
        let text = title
        let tokens = query
            .split(whereSeparator: { $0 == " " || $0 == "+" || $0 == "," })
            .map(String.init)
            .filter { !$0.isEmpty }
        let matched = matchedCharacterOffsets(in: text, tokens: tokens)
        let matchColor = isSelected ? palette.text : Color.accentColor

        var attributed = AttributedString()
        var run = ""
        var runIsMatched = false
        var offset = 0

        func flushRun() {
            guard !run.isEmpty else { return }
            var piece = AttributedString(run)
            piece.font = .system(size: TypeScale.body, weight: runIsMatched ? .semibold : .medium)
            if runIsMatched { piece.foregroundColor = matchColor }
            attributed.append(piece)
            run = ""
        }

        for character in text {
            let isMatched = matched.contains(offset)
            if isMatched != runIsMatched {
                flushRun()
                runIsMatched = isMatched
            }
            run.append(character)
            offset += 1
        }
        flushRun()
        return Text(attributed)
    }

    /// Every character offset the query covers. One pass per token over a one-line title, so
    /// this stays cheap even though it runs for every visible row.
    private func matchedCharacterOffsets(in text: String, tokens: [String]) -> Set<Int> {
        var matched = Set<Int>()
        for token in tokens {
            var start = text.startIndex
            while start < text.endIndex,
                  let range = text.range(
                      of: token,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: start..<text.endIndex
                  ) {
                let offset = text.distance(from: text.startIndex, to: range.lowerBound)
                let length = text.distance(from: range.lowerBound, to: range.upperBound)
                matched.formUnion(offset..<(offset + length))
                start = range.upperBound
            }
        }
        return matched
    }
}
