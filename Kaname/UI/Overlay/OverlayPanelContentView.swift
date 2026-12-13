import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Panel content

/// The shortcut list: the scanning/empty states and the row grid. Owns the row-level
/// interaction state (hover, press flash, hovered star) and reads only the panel slice
/// of state (`panel.*` groups/selection/scan flags) plus `scanState` and
/// `showsFavoritesOnly` — so typing in the search palette or a countdown elsewhere does
/// not rebuild the rows.
struct OverlayPanelContentView: View {
    @EnvironmentObject private var engine: ShortcutEngine
    @Environment(EngineState.self) private var state
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var localization: Localization
    @EnvironmentObject private var usageStore: UsageStore
    @State private var hoveredRowID: String?
    /// The row currently being clicked, held for one frame so a press is visible even when
    /// the action closes the panel straight away.
    @State private var pressedRowID: String?
    @State private var hoveredStarID: String?
    @Environment(\.colorScheme) private var systemColorScheme
    /// Every colour change in this view is decoration; when Reduce Motion is on it happens
    /// instantly instead of over 0.1–0.18 s.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var settings: AppSettingsSnapshot { settingsStore.settings }
    private var palette: PanelPalette {
        settings.panelTheme.palette(isDarkSystem: systemColorScheme == .dark)
    }

    var body: some View {
        content
            .onChange(of: state.panel.appName) { _, _ in
                // A stale hover would paint a row for the previous app, which the pointer has
                // never been over.
                hoveredRowID = nil
                hoveredStarID = nil
            }
    }

    /// The four "nothing here" answers.
    ///
    /// Scanning keeps its spinner and stays one line. The other three borrow the palette's
    /// own empty state structure — symbol, conclusion, next step, centred — because a single
    /// 12 pt sentence at the top-left read as a rendering fault rather than an answer.
    @ViewBuilder
    private func emptyState(_ kind: PanelEmptyKind) -> some View {
        Group {
            if kind == .scanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(palette.secondaryText)
                    Text(localization.text(kind.messageKey))
                        .font(.system(size: TypeScale.callout))
                        .foregroundStyle(palette.secondaryText)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: emptyStateSymbol(kind))
                        .font(.system(size: IconScale.hero))
                        .foregroundStyle(palette.tertiaryText)
                        .accessibilityHidden(true)
                    Text(localization.text(kind.messageKey))
                        .font(.system(size: TypeScale.callout))
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    // The favourites message already ends with how to pin something, so
                    // only the filter/hold case needs a separate hint line.
                    if kind == .noMatches {
                        Text(localization.text(.overlayNoCandidatesHint))
                            .font(.system(size: TypeScale.caption))
                            .foregroundStyle(palette.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if kind == .permissionRequired {
                        Button(localization.text(.permissionsTitle)) {
                            engine.showPermissionsWindow()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.horizontal, 24)
    }

    private func emptyStateSymbol(_ kind: PanelEmptyKind) -> String {
        switch kind {
        case .permissionRequired: return "lock.fill"
        case .scanning: return "hourglass"
        case .noFavorites: return "star"
        case .noMatches: return "magnifyingglass"
        }
    }

    @ViewBuilder
    private var content: some View {
        if state.panel.isEmpty {
            // One priority order lives in `PanelEmptyKind`: permission > scanning >
            // favourites > no match. The view only picks a shape for the answer.
            emptyState(PanelEmptyKind.kind(
                isScanning: state.panel.isScanning,
                permissionDenied: state.scanState == .permissionDenied,
                showsFavoritesOnly: state.panel.showsFavoritesOnly,
                favoritesEmpty: usageStore.favorites.isEmpty
            ))
        } else {
            GeometryReader { proxy in
                let columns = max(1, min(settings.columnCount, OverlayMetrics.columns(forWidth: proxy.size.width)))
                // The cards flow across the panel's columns instead of each taking a
                // full-width band of its own: a card that needs two columns takes two, and
                // the next card starts in the third. `PanelPageFlow` owns that arithmetic
                // (and the window's height), so the two can never disagree.
                //
                // `groups` is read once here and handed to `bandView` alongside the flow it
                // was solved from. A `ForEach` child closure runs later than the pass that
                // built it, so reading `state.panel.groups` inside one pairs a stale
                // `cardIndex` with the array as it is by then — a rebuild that shrank the
                // list in between took the index out of range.
                let groups = state.panel.groups
                let cards = groups.map {
                    PanelPageFlow.Card(rowCount: $0.rows.count, hasTitle: !$0.title.isEmpty)
                }
                let flow = PanelPageFlow.solve(
                    cards: cards,
                    columns: columns,
                    availableHeight: proxy.size.height
                )
                // One column's width, measured once: every card's rows are a whole number of
                // these, so a card that takes two columns lines its rows up with the panel's
                // grid instead of inventing a width of its own.
                let columnWidth = RowLayout.rowWidth(
                    contentWidth: proxy.size.width - Theme.padding * 2,
                    columns: columns
                )
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: OverlayMetrics.cardGap) {
                        ForEach(0..<flow.bandCount, id: \.self) { band in
                            bandView(band, groups: groups, flow: flow, columnWidth: columnWidth)
                        }
                    }
                    .padding(.horizontal, Theme.padding)
                    .padding(.top, OverlayMetrics.contentTopPadding)
                    .padding(.bottom, OverlayMetrics.contentBottomPadding)
                    // A short page used to end mid-window with 300 pt of empty glass under
                    // it; centring keeps the shape deliberate without shrinking the cover.
                    .frame(minHeight: proxy.size.height, alignment: .center)
                }
                // No fade over the last row: the page size is now capped by the geometry,
                // so the list ends where the content area ends. A gradient here tinted the
                // bottom of a real row and read as the footer covering it.
            }
        }
    }

    /// One band — a horizontal run of cards — with the columns it leaves free split evenly
    /// on both sides.
    ///
    /// A last page holding a handful of rows used to sit against the left edge with two
    /// thirds of the panel empty; centred, it reads as a deliberate block rather than as a
    /// list that ran out. The offset is a whole number of columns when the free columns are
    /// even and half a column when they are odd — a band that uses two of three columns is
    /// centred too, not pushed against the left edge by the rounding. A band that uses every
    /// column is unaffected, so a page whose app card takes two columns and whose system
    /// card takes the third still starts at the left edge.
    private func bandView(
        _ band: Int,
        groups: [PanelGroup],
        flow: PanelPageFlow.Layout,
        columnWidth: Double
    ) -> some View {
        let placements = flow.placements(in: band)
        let lead = Double(flow.freeColumns(in: band)) / 2
        return HStack(alignment: .top, spacing: CGFloat(RowLayout.columnSpacing)) {
            ForEach(placements, id: \.cardIndex) { placement in
                groupSection(
                    groups[placement.cardIndex],
                    placement: placement,
                    columnWidth: columnWidth,
                    capacity: flow.rowsPerBand
                )
            }
        }
        .padding(.leading, CGFloat(lead) * CGFloat(columnWidth + RowLayout.columnSpacing))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One section of the panel, drawn as a card — the same treatment the search palette gives
    /// its categories: a title strip, a hairline under it, and a border around the whole block.
    ///
    /// The panel has three sources (the app's commands, the system's hotkeys and each config
    /// tool's file), and they used to be told apart by a heading in the middle of the list. A
    /// card makes the boundary a shape instead of a line of text: it survives scrolling, it
    /// survives the narrow layout, and it matches what the palette already looks like.
    /// A tool's card is collapsible: its title strip is the click target and carries a chevron.
    ///
    /// The card is exactly as wide as the columns it was given, so two cards in one band sit
    /// on the panel's grid rather than each stretching to the window.
    private func groupSection(
        _ group: PanelGroup,
        placement: PanelPageFlow.Placement,
        columnWidth: Double,
        capacity: Int
    ) -> some View {
        let span = placement.columnSpan
        let cardWidth = Double(span) * columnWidth + Double(span - 1) * RowLayout.columnSpacing
        // One measurement per card, not per row: every row in every column of this card is
        // the same width, so the three columns line up down the whole card.
        let layout = RowLayout.metrics(
            rowWidth: RowLayout.rowWidth(
                contentWidth: cardWidth - OverlayMetrics.cardHorizontalInset * 2,
                columns: span
            ),
            keyPosition: settings.keyPosition,
            keyStyle: settings.keyStyle
        )
        return VStack(alignment: .leading, spacing: 0) {
            if !group.title.isEmpty {
                groupHeader(group)
                Rectangle()
                    .fill(palette.rule)
                    .frame(height: 1)
                    .decorative()
            }
            // Filled down each column, not across: the page is ordered by the shortcut
            // itself, so ⌘A…⌘K belong in one run down the first column. A LazyVGrid fills
            // across (A B C on one line), which zig-zags that order and makes ↓ walk sideways.
            //
            // The same split the flow measured, so the card's columns are the ones the
            // window was sized for.
            let columnRows = PanelColumnFill.split(group.rows, into: span, capacity: capacity)
            HStack(alignment: .top, spacing: CGFloat(RowLayout.columnSpacing)) {
                ForEach(Array(columnRows.enumerated()), id: \.offset) { _, rows in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            rowView(row, layout: layout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(alignment: .leading) {
                columnRules(columns: span, filled: filledColumns(columnRows))
            }
            .padding(.horizontal, OverlayMetrics.cardHorizontalInset)
            .padding(.vertical, OverlayMetrics.cardVerticalInset)
        }
        .frame(width: cardWidth, alignment: .leading)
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

    /// The card's title strip. A collapsible tool card reads as one button whose value is the
    /// fold state, so VoiceOver can open it and hears whether it is open; a plain source
    /// heading reads as a heading. The chevron is decorative — the value already says which
    /// way the card opens, and a glyph spoken as "chevron down" only adds noise.
    @ViewBuilder
    private func groupHeader(_ group: PanelGroup) -> some View {
        let strip = HStack(spacing: 8) {
            if group.isCollapsible {
                Image(systemName: group.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: TypeScale.micro, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(group.title)
                .font(.system(size: TypeScale.callout, weight: .semibold))
                // A touch of tracking: at 12 pt semibold the strip reads as a label rather
                // than as a row that happens to be heavier.
                .tracking(0.3)
                .lineLimit(1)
                .foregroundStyle(palette.secondaryText)
            // The count is a property of the heading, not a second heading: at the same
            // colour and weight the two ran together as "Safari 57 menu items", and the
            // number read as part of the app's name. One step quieter separates them
            // without adding a glyph or a gap.
            Text(localization.format(.overlayCountFormat, group.totalCount ?? group.rows.count))
                .font(.system(size: TypeScale.caption, weight: .medium, design: .rounded))
                .foregroundStyle(palette.tertiaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: Theme.groupHeaderHeight, alignment: .center)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.selection)
        // The tool card's header is the toggle: the rows are hidden, the count and the
        // source stay visible so the user can see what there is to open.
        .contentShape(Rectangle())
        .onTapGesture {
            if let tool = group.tool {
                engine.toggleToolSection(tool)
            }
        }
        if group.isCollapsible {
            strip
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(Text(localization.text(group.isExpanded ? .overlaySectionExpanded : .overlaySectionCollapsed)))
                .accessibilityAction {
                    if let tool = group.tool {
                        engine.toggleToolSection(tool)
                    }
                }
        } else {
            strip
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// One hairline per internal column boundary.
    ///
    /// The columns are far apart by construction, so the chord at the end of one row sits
    /// closer to the command at the start of the next (36 pt) than to its own menu path
    /// (291 pt) — the nearest thing to a chord was somebody else's command. The rule is the
    /// border the gap could not draw.
    ///
    /// `filled` is how many columns this card actually put rows in. The greedy fill gives a
    /// short card a single populated column, and a rule at the boundary of the empty one
    /// divided nothing from nothing — it read as a stray line rather than as a column edge.
    @ViewBuilder
    private func columnRules(columns: Int, filled: Int) -> some View {
        if columns > 1, filled > 1 {
            GeometryReader { proxy in
                let spacing = CGFloat(RowLayout.columnSpacing)
                let usable = proxy.size.width - spacing * CGFloat(columns - 1)
                let columnWidth = max(0, usable / CGFloat(columns))
                ForEach(1..<filled, id: \.self) { index in
                    Rectangle()
                        .fill(palette.rule)
                        .frame(width: 1)
                        .offset(x: CGFloat(index) * (columnWidth + spacing) - spacing / 2)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// How many of the split's columns hold at least one row.
    ///
    /// The fill is greedy and contiguous, so the populated columns are always a prefix and
    /// counting the non-empty ones is the same as finding where the run stops.
    private func filledColumns(_ columnRows: [[PanelRow]]) -> Int {
        columnRows.prefix(while: { !$0.isEmpty }).count
    }

    /// Three columns of fixed width, so the same field starts at the same x on every row:
    /// the command name, the menu path, and the chord with its trailing slot.
    private func rowView(_ row: PanelRow, layout: RowLayout.Metrics) -> some View {
        // A dimmed row carries index -1, exactly like the "nothing selected" marker, so
        // comparing the two lit up every dimmed row. Only a real position can be selected.
        let isSelected = row.index >= 0 && state.panelSelectionIndex == row.index
        return rowColumns(row, layout: layout, isSelected: isSelected)
            .padding(.horizontal, Theme.rowHorizontalPadding)
            .frame(height: Theme.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                    .fill(rowFill(row, isSelected: isSelected))
            )
            // The selection marker sits in the row's own gutter: appearing and disappearing
            // must never reflow the title or the keycap.
            .overlay(alignment: .leading) { selectionMarker(isSelected) }
            .contentShape(Rectangle())
            // The row is a container, not one opaque blob: the star and the conflict badge
            // keep their own labels, while the purely decorative bits hide themselves. The
            // row itself still reads "name, shortcut, state" in that order.
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(rowAccessibilityLabel(row)))
            .accessibilityValue(Text(rowAccessibilityValue(row)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction { engine.performPanelRow(rowID: row.id, action: .execute) }
            .onHover { inside in
                // Hover tints the row at once and arms the selection: the engine waits out
                // `HoverSelectionGate.dwell` before the row becomes what Return acts on. The
                // gate also refuses a hover the pointer did not travel to (a panel opening
                // under a resting cursor, a list scrolling under one) and drops whatever was
                // pending as soon as a key moves the selection.
                if inside {
                    hoveredRowID = row.id
                    engine.hoverPanelRow(rowID: row.id, at: NSEvent.mouseLocation)
                } else {
                    if hoveredRowID == row.id { hoveredRowID = nil }
                    engine.endHoverPanelRow(rowID: row.id)
                }
            }
            .onTapGesture {
                press(row.id)
                // A click copies a restricted or config-tool row and runs everything else;
                // the plan decides, so the view does not have to special-case either.
                engine.clickPanelRow(rowID: row.id)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: isSelected)
            .contextMenu { rowMenu(row) }
    }

    /// The columns in the order the settings ask for: the chord is either the first thing on
    /// the row or the last, and the menu path travels with it.
    private func rowColumns(_ row: PanelRow, layout: RowLayout.Metrics, isSelected: Bool) -> some View {
        HStack(spacing: Theme.rowColumnGap) {
            if settings.keyPosition == .left {
                keyLabel(row, width: layout.keyWidth, alignment: .leading)
            }
            titleColumn(row, width: layout.titleWidth, selected: isSelected)
            if settings.keyPosition == .left {
                // Key · command · path — the path and the trailing slot travel together, so
                // the row still has three columns and the chord keeps the opposite end.
                HStack(spacing: Theme.rowColumnGap) {
                    if layout.showsNote {
                        noteColumn(row, width: layout.noteWidth, hugsChord: layout.noteHugsChord)
                    }
                    gutter(row)
                }
            } else {
                if layout.showsNote {
                    noteColumn(row, width: layout.noteWidth, hugsChord: layout.noteHugsChord)
                }
                HStack(spacing: Theme.rowColumnGap) {
                    gutter(row)
                    keyLabel(row, width: layout.keyWidth, alignment: .trailing)
                }
            }
        }
    }

    /// What just happened beats where the pointer is: a completed row stays lit, a press
    /// flashes, and only then do selection and hover get a colour.
    private func rowFill(_ row: PanelRow, isSelected: Bool) -> Color {
        if row.isCompleted { return Color.accentColor.opacity(Theme.completedRowEmphasis) }
        if pressedRowID == row.id { return Color.accentColor.opacity(Theme.pressedRowEmphasis) }
        if isSelected { return palette.selection }
        if hoveredRowID == row.id { return palette.rowHover }
        return .clear
    }

    private func selectionMarker(_ isSelected: Bool) -> some View {
        // 3 pt, not a hairline: the fill alone was easy to miss on the light palette at a
        // glance, and the bar is the second signal that survives a colour-blind reading.
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Color.accentColor)
            .frame(width: 3, height: 14)
            .padding(.leading, 2)
            .scaleEffect(x: 1, y: isSelected ? 1 : 0.2, anchor: .center)
            .opacity(isSelected ? 1 : 0)
            .decorative()
    }

    /// The right-click menu. The draft's four items are pass through, pin, copy the shortcut
    /// and locate it; locating needs a shortcut page this app cannot open yet, so the first
    /// three are here, in that order, and settings stays below them as the fifth door.
    ///
    /// Rows Kaname refuses to run get a shorter menu instead: copying stays, running does
    /// not, and the reason is written where the action would have been.
    @ViewBuilder
    private func rowMenu(_ row: PanelRow) -> some View {
        if row.isRestricted {
            if row.hasChord {
                Button(localization.text(.panelCopyShortcut)) {
                    engine.copyShortcut(rowID: row.id)
                }
            }
            Button(localization.text(.panelCopyMenuItem)) {
                engine.copyMenuPath(rowID: row.id)
            }
            Divider()
            Text(localization.text(.panelRestrictedReason))
        } else if row.source == .configFile {
            if !row.isEnabled {
                Text(localization.text(.panelDisabledReason))
                Divider()
            }
            if row.hasChord {
                Button(localization.text(.panelCopyShortcut)) {
                    engine.copyShortcut(rowID: row.id)
                }
            }
            Button(localization.text(.panelCopyMenuItem)) {
                engine.copyMenuPath(rowID: row.id)
            }
            Button(row.isFavorite ? localization.text(.panelUnpin) : localization.text(.panelPin)) {
                engine.toggleFavorite(rowID: row.id)
            }
            Divider()
            Text(localization.text(.panelUnsupportedSource))
            Divider()
            Button(localization.text(.panelSettings)) {
                engine.showSettings()
            }
        } else {
            if !row.isEnabled {
                // The menu states the reason instead of offering an action that cannot run.
                Text(localization.text(.panelDisabledReason))
                Divider()
            }
            Button(localization.text(.panelPassThrough)) {
                engine.activate(rowID: row.id)
            }
            Button(row.isFavorite ? localization.text(.panelUnpin) : localization.text(.panelPin)) {
                engine.toggleFavorite(rowID: row.id)
            }
            Button(localization.text(.panelCopyShortcut)) {
                engine.copyShortcut(rowID: row.id)
            }
            Divider()
            Button(localization.text(.panelSettings)) {
                engine.showSettings()
            }
        }
    }

    /// The pin star used to be a `Button` nested inside a row that also had a tap gesture.
    /// That is a nested-button gamble: pinning a row could also activate it, close the panel
    /// and fire the shortcut into the front app. A child tap gesture is unambiguous — the
    /// innermost recogniser wins — and the hit area is bounded to the (always reserved) star.
    private func favoriteButton(_ row: PanelRow) -> some View {
        let selected = row.index >= 0 && state.panelSelectionIndex == row.index
        let visible = hoveredRowID == row.id || selected || row.isFavorite
        let lit = hoveredStarID == row.id
        return Image(systemName: row.isFavorite ? "star.fill" : "star")
            .font(.system(size: TypeScale.micro))
            .foregroundStyle(row.isFavorite ? Theme.favoriteStar : palette.tertiaryText)
            .scaleEffect(lit ? 1.2 : 1)
            .frame(width: 14, height: 14)
            // A 14 pt glyph is a smaller target than the 24 pt floor; the padded shape adds
            // 3 pt a side, inside the reserved 44 pt gutter.
            .padding(3)
            .contentShape(Rectangle())
            .padding(-3)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .onHover { inside in
                hoveredStarID = inside ? row.id : (hoveredStarID == row.id ? nil : hoveredStarID)
            }
            .highPriorityGesture(TapGesture().onEnded {
                engine.toggleFavorite(rowID: row.id)
            })
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: lit)
            .help(localization.text(row.isFavorite ? .panelUnpin : .panelPin))
            .accessibilityHidden(!visible)
            .accessibilityLabel(Text(localization.text(row.isFavorite ? .panelUnpin : .panelPin)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { engine.toggleFavorite(rowID: row.id) }
    }

    /// One-frame press highlight. Row actions usually dismiss the panel, so the flash is
    /// mostly seen on group rows that descend instead of closing, and on the star.
    private func press(_ id: String) {
        pressedRowID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                if pressedRowID == id { pressedRowID = nil }
            }
        }
    }

    private func rowAccessibilityLabel(_ row: PanelRow) -> String {
        let key = row.keySegments.map(\.text).joined()
        return [row.title, key, row.note]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// The command name: whatever width is left once every other column is reserved.
    ///
    /// A fixed width, not a natural one — the menu path has to start at the same x on every
    /// row, and that is only true if this column does not grow and shrink with its text.
    private func titleColumn(_ row: PanelRow, width: Double, selected: Bool) -> some View {
        HStack(spacing: 4) {
            // The execution status leads the command name, whichever side the chord is on.
            // It sits inside this fixed-width column rather than in a new one, so the note,
            // gutter and chord keep their x positions on every row.
            executionStatusDot(row)
            if state.panel.runningRowID == row.id {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
            }
            // The fixed column clips a long name. While the pointer rests on the row the
            // text scrolls just far enough to reveal the hidden tail, then slides back.
            MarqueeText(
                content: Text(row.title)
                    // A hint glyph sits at the far end of the row, a long way from the name it
                    // addresses. Underlining the addressable names in the same accent colour as
                    // the badge gives the eye an anchor on this side too, so a glance is less
                    // likely to land on the row above or below and run the wrong command.
                    // `hintLabel` is non-nil only while the hint layer is up.
                    .underline(row.hintLabel != nil, color: Color.accentColor.opacity(0.65))
                    // 500, not 400: the title is 2 pt larger than the row below it and
                    // weight is the only thing left to separate a heading from a list when
                    // the sizes are this close. Completed rows keep the heavier 600.
                    .font(.system(size: TypeScale.body, weight: row.isCompleted ? .semibold : .medium))
                    .foregroundStyle(rowTitleColor(row)),
                isActive: hoveredRowID == row.id
            )
            // A selected row's name steps up in brightness: the tint is a surface cue
            // and can wash out on the light palette.
            .brightness(selected ? 0.06 : 0)
            // The unavailable marker deliberately does not live here. The design review
            // asked for a non-colour marker on disabled rows, but putting it inside this
            // fixed-width column clips the command name it is supposed to describe. It now
            // sits in the row's reserved trailing gutter, next to the shortcut.
        }
        .frame(width: width, alignment: .leading)
    }

    /// Running is a state of the row, not a decoration: VoiceOver has to read it, otherwise a
    /// row that is being resolved is indistinguishable from an idle one.
    private func rowAccessibilityValue(_ row: PanelRow) -> String {
        if state.panel.runningRowID == row.id {
            return localization.text(.overlayRunning)
        }
        var values: [String] = []
        if !row.isEnabled { values.append(localization.text(.overlayUnavailableBadge)) }
        if row.isRestricted { values.append(localization.text(.panelRestrictedReason)) }
        // The dot is a colour, which VoiceOver cannot read. Its verdict goes here so the
        // leading marker and the trailing conflict badge stay independent aurally too.
        if let verdict = row.executionVerdict {
            values.append(localization.text(executionStatusKey(verdict.status)))
        }
        return values.joined(separator: ", ")
    }

    /// The menu path, with the "has a sub-level" chevron in a slot of its own at the left.
    ///
    /// Truncated in the middle: the head of a path ("File") and its last step are the parts
    /// that tell the user where the command lives, so those are what survive.
    private func noteColumn(_ row: PanelRow, width: Double, hugsChord: Bool) -> some View {
        Text(row.note)
            .font(.system(size: TypeScale.caption))
            .lineLimit(1)
            .truncationMode(.middle)
            // The menu path is the only answer to "where does this command live"; at 32 %
            // white it measured 2.8:1 on the card, under every legibility floor for 10.5 pt.
            .foregroundStyle(palette.secondaryText)
            // The path belongs to the chord, not to the middle of the row: with the chord on
            // the right its slot is aligned to that edge, so "System ⌘A" reads as one cluster.
            .frame(width: width, alignment: hugsChord ? .trailing : .leading)
    }

    /// The leading dot answers "can this row be executed at all", which is a different
    /// question from the trailing conflict badge. Both execution paths are named on hover,
    /// so a yellow dot says *why* the chord is blocked without claiming the row is dead.
    /// The pure layer only produces enum cases; the words live here.
    private func executionStatusHelp(_ verdict: PanelTriggerAudit.Verdict) -> String {
        var parts = [localization.text(executionStatusKey(verdict.status))]
        if let blocker = verdict.shortcutBlocker {
            parts.append(localization.text(shortcutBlockerKey(blocker)))
        }
        if let blocker = verdict.activationBlocker {
            parts.append(localization.text(activationBlockerKey(blocker)))
        }
        return parts.joined(separator: " · ")
    }

    private func executionStatusKey(_ status: PanelTriggerAudit.Status) -> L10nKey {
        switch status {
        case .executable: return .auditStatusExecutable
        case .shortcutBlocked: return .auditStatusShortcutBlocked
        case .unreachable: return .auditStatusUnreachable
        }
    }

    private func shortcutBlockerKey(_ blocker: PanelTriggerAudit.ShortcutBlocker) -> L10nKey {
        switch blocker {
        case .noChord: return .auditReasonNoChord
        case .claimedByFilter: return .auditReasonClaimedByFilter
        case .capturedByPanelKey: return .auditReasonCapturedByPanelKey
        case .unresolvedByRouter: return .auditReasonUnresolvedByRouter
        case .unmappableKey: return .auditReasonUnmappableKey
        }
    }

    private func activationBlockerKey(_ blocker: PanelTriggerAudit.ActivationBlocker) -> L10nKey {
        switch blocker {
        case .disabledItem: return .auditReasonDisabledItem
        case .refusedByPolicy: return .auditReasonRefusedByPolicy
        case .noExecutionTarget: return .auditReasonNoExecutionTarget
        }
    }

    private func executionStatusColor(_ status: PanelTriggerAudit.Status) -> Color {
        switch status {
        case .executable: return Theme.statusReady
        case .shortcutBlocked: return Theme.statusDegraded
        case .unreachable: return Theme.statusBlocked
        }
    }

    /// A small dot before the command name. Its slot is reserved on every row — even when
    /// the self-check is switched off — so the title never shifts when a verdict appears.
    @ViewBuilder
    private func executionStatusDot(_ row: PanelRow) -> some View {
        Group {
            if let verdict = row.executionVerdict {
                // Shape, not just colour: a 6 pt red dot and a 6 pt amber dot are the same
                // dot to a red-green colour-blind eye, and this one means "the shortcut
                // exists but Kaname will not run it". Unreachable rows get a ring.
                Group {
                    if verdict.status == .unreachable {
                        Circle().strokeBorder(executionStatusColor(verdict.status), lineWidth: 1.5)
                    } else {
                        Circle().fill(executionStatusColor(verdict.status))
                    }
                }
                .help(executionStatusHelp(verdict))
                .accessibilityLabel(Text(executionStatusHelp(verdict)))
            } else {
                Circle().fill(Color.clear)
            }
        }
        .frame(width: Theme.statusDotSize, height: Theme.statusDotSize)
        .accessibilityHidden(row.executionVerdict == nil)
    }

    /// The row's trailing slot: conflict badge, sub-level chevron and favourite star, always
    /// the same width.
    ///
    /// The badge used to be added only when there was a conflict, which moved the chord
    /// about 17pt to the left on exactly the rows where the user was being warned about
    /// something. Both markers are now always there and simply go transparent.
    ///
    /// Execution status deliberately does not live here: it has its own leading dot, so a
    /// healthy row with a shortcut collision still shows the ⚠︎, and a row whose chord is
    /// blocked shows yellow without borrowing the conflict's warning colour.
    ///
    /// The chevron lives here rather than beside the menu path so that it survives the narrow
    /// panel, where the menu path column is dropped: a row with a level below it must stay
    /// recognisable whichever columns are showing.
    ///
    /// The `lock.slash` for a menu item the app reports as disabled also lives here. It used
    /// to trail the command name inside the fixed-width title column, where it clipped the
    /// very name it describes. The conflict slot is always reserved and normally transparent,
    /// so the lock can share it without moving the chord or adding a column; a real conflict
    /// wins because it is the rarer and more actionable warning.
    private func gutter(_ row: PanelRow) -> some View {
        HStack(spacing: RowLayout.gutterSpacing) {
            ZStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: TypeScale.micro))
                    .foregroundStyle(Theme.warning.opacity(0.85))
                    .opacity(row.hasConflict ? 1 : 0)
                    .accessibilityHidden(!row.hasConflict)
                Image(systemName: "lock.slash")
                    .font(.system(size: TypeScale.micro))
                    .foregroundStyle(palette.tertiaryText)
                    .opacity(!row.hasConflict && !row.isEnabled ? 1 : 0)
                    .accessibilityLabel(localization.text(.overlayUnavailableBadge))
                    .accessibilityHint(localization.text(.panelDisabledReason))
                    .accessibilityHidden(row.hasConflict || row.isEnabled)
            }
            .frame(width: 12)
            Image(systemName: "chevron.right")
                .font(.system(size: TypeScale.micro, weight: .bold))
                .foregroundStyle(palette.tertiaryText)
                .frame(width: RowLayout.chevronWidth)
                .opacity(row.isGroup ? 1 : 0)
                .accessibilityHidden(!row.isGroup)
            favoriteButton(row)
        }
        .frame(width: Theme.rowGutterWidth, alignment: .trailing)
    }

    /// The shortcut column, one `Text` per glyph.
    ///
    /// A held (or ticked) modifier is coloured and bolded instead of being dropped from the
    /// chord: `⌘C` still reads `⌘C` while ⌘ is down, with the ⌘ lit. Per-glyph views are what
    /// makes that possible without re-parsing the formatted string.
    ///
    /// The width is a cap, not a natural size: a `words`-style chord ("control option A")
    /// used to overflow a two-column panel and, with the chord on the left, push the command
    /// name off the row entirely.
    private func keyLabel(_ row: PanelRow, width: Double, alignment: Alignment) -> some View {
        Group {
            if let hint = row.hintLabel {
                // Hint layer up: the glyph stands in for the chord, so the row answers
                // "which key runs me" without the user reading the shortcut first.
                Text(hint)
                    .font(.system(size: TypeScale.caption, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.text)
                    .frame(width: 17, height: 17)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.radiusTag, style: .continuous)
                            .fill(Color.accentColor.opacity(palette.isLight ? Theme.hintBadgeFillLight : Theme.hintBadgeFillDark))
                    )
            } else if !row.hasChord {
                // The palette prints an em dash for a command that has no keyboard shortcut;
                // the panel left the column blank, so the same row read as "none" in one
                // surface and as "not filled in yet" in the other. The slot is reserved on
                // every row either way, so nothing shifts. An unnamed system hotkey is not
                // this case — it has a chord, and the chord is its title.
                Text("—")
                    .font(.system(size: TypeScale.body, weight: .regular))
                    .foregroundStyle(palette.tertiaryText)
            } else {
                // Each segment is one key of the chord, so each gets its own rounded
                // square. Five 20 pt keys plus four 3 pt gaps need 112 pt; the symbols
                // column was widened to 116 pt to hold them. Words-style chords keep
                // plain text — they already fill their 132 pt slot.
                HStack(spacing: settings.keyStyle == .symbols ? 3 : 0) {
                    ForEach(Array(row.keySegments.enumerated()), id: \.offset) { _, segment in
                        Text(segment.text)
                            // A word standing in for a chord ("No shortcut") is a note, not a key: at
                            // chord size it no longer fits the slot the chord column was narrowed to.
                            .font(.system(
                                size: isLabel(segment) ? TypeScale.micro : TypeScale.body,
                                weight: isLabel(segment) ? .regular : .bold,
                                design: isLabel(segment) ? .default : .monospaced
                            ))
                            .foregroundStyle(keySegmentColor(row, segment))
                            .frame(
                                minWidth: isKeycapSegment(segment) ? 20 : 0,
                                minHeight: isKeycapSegment(segment) ? 20 : 0
                            )
                            // Separators are spacing, labels are notes: neither is a key.
                            .keycap(
                                fill: palette.surfaceField,
                                border: palette.border,
                                cornerRadius: Theme.radiusTag,
                                horizontalSpread: 0,
                                verticalSpread: 0,
                                enabled: isKeycapSegment(segment)
                            )
                    }
                }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .frame(width: width, alignment: alignment)
        // A chord carrying a long key name can outgrow its slot. Never let the keycaps
        // paint over the command name beside them.
        .clipped()
    }

    /// Modifiers whose glyph is lit: exactly the set the panel is narrowed by, from both
    /// sources (physically down and ticked in the title bar). The header's chips read the
    /// same `pending.effective`, so a lit row and a lit chip cannot drift apart.
    ///
    /// A lone held ⇧ is the hint layer, not a filter, so `effective` drops it; a ⇧ clicked
    /// in the title bar is explicit and stays.
    private var emphasizedModifiers: ModifierSet {
        state.pending.effective
    }

    private func isLabel(_ segment: KeyFormatter.Segment) -> Bool {
        if case .label = segment.kind { return true }
        return false
    }

    /// A separator is the gap inside a words-style chord or between two strokes. It is
    /// spacing, not a key, so it never wears a cap of its own.
    private func isSeparator(_ segment: KeyFormatter.Segment) -> Bool {
        if case .separator = segment.kind { return true }
        return false
    }

    /// Only a symbols-style glyph is drawn as a keycap. A separator is spacing, a label
    /// is a note, and a words-style chord is prose that already fills its 132 pt column.
    private func isKeycapSegment(_ segment: KeyFormatter.Segment) -> Bool {
        settings.keyStyle == .symbols && !isLabel(segment) && !isSeparator(segment)
    }

    private func isEmphasized(_ segment: KeyFormatter.Segment) -> Bool {
        guard case .modifier(let modifier) = segment.kind else { return false }
        return emphasizedModifiers.contains(modifier)
    }

    private func rowTitleColor(_ row: PanelRow) -> Color {
        // Red is a statement about safety, not decoration: these rows are shown precisely so
        // the user can see that the shortcut exists, and that Kaname will not run it.
        if row.isRestricted { return palette.restrictedText }
        if row.isCompleted { return palette.text }
        if !row.isEnabled { return palette.disabledText }
        return row.isHighlighted ? palette.text : palette.text.opacity(0.88)
    }

    private func keySegmentColor(_ row: PanelRow, _ segment: KeyFormatter.Segment) -> Color {
        if case .label = segment.kind { return palette.secondaryText }
        if !row.isEnabled { return palette.disabledText }
        if isEmphasized(segment) { return palette.keyHighlight }
        if row.isCompleted { return palette.text }
        return palette.key
    }
}
