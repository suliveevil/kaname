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
            footerHintView(
                footerHint(layout: layout),
                color: state.panel.shiftHintActive ? palette.keyHighlight : palette.secondaryText
            )
            // This line is the only place the panel teaches its own keys; at 32 % white it
            // measured 2.5:1, the faintest text on the surface. While the hint layer is up it
            // borrows the same accent the row labels use, so the footer and the labelled rows
            // read as one mode.
            .layoutPriority(1)
        }
        .padding(.horizontal, 16)
    }

    /// The hint line, with its keys drawn as keycaps.
    ///
    /// The line used to be one `Text`: `⇧ hints · ↑↓ select · ⏎ run` at 11 pt, while the rows
    /// it describes drew every key as a 20 pt cap — the same information in two faces, in the
    /// one place the app explains itself. Each `·`-separated phrase is now split into the key
    /// run at its head and the words after it; the run gets an 18 pt cap, the words stay text.
    /// The string itself still comes from the localisation table, so a translated hint renders
    /// with the same rule and no per-language markup.
    private func footerHintView(_ text: String, color: Color) -> some View {
        let phrases = text.components(separatedBy: " · ")
        return HStack(spacing: 6) {
            ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in
                if index > 0 {
                    Text("·")
                        .font(.system(size: TypeScale.micro))
                        .foregroundStyle(palette.tertiaryText)
                }
                let parts = Self.splitKeyPrefix(phrase)
                if parts.key.isEmpty {
                    Text(phrase)
                        .font(.system(size: TypeScale.caption))
                        .lineLimit(1)
                } else {
                    KeycapSequence(
                        text: parts.key,
                        font: .system(size: TypeScale.micro, weight: .bold, design: .rounded),
                        foreground: color,
                        fill: palette.surfaceField,
                        border: palette.border,
                        cornerRadius: Theme.radiusTag,
                        edge: 18
                    )
                    if !parts.rest.isEmpty {
                        Text(parts.rest)
                            .font(.system(size: TypeScale.caption))
                            .lineLimit(1)
                    }
                }
            }
        }
        .foregroundStyle(color)
    }

    /// Splits one phrase into the keys at its head and the words that follow.
    ///
    /// A key is a modifier or special glyph (`⇧`, `⏎`, `↑`), optionally followed by one
    /// alphanumeric key name (`⌘A`, `⇧⌘4`). Anything else is prose — a words-style chord
    /// (`cmd K`), a sentence, a translated label — and is left as text.
    private static func splitKeyPrefix(_ phrase: String) -> (key: String, rest: String) {
        var key = ""
        var rest = Substring(phrase)
        for character in phrase {
            if keyGlyphs.contains(character) {
                key.append(character)
                rest = rest.dropFirst()
            } else if !key.isEmpty, character.isASCII, character.isLetter || character.isNumber {
                key.append(character)
                rest = rest.dropFirst()
            } else {
                break
            }
        }
        return (key, rest.trimmingCharacters(in: .whitespaces))
    }

    /// The glyphs a hint line may start a phrase with. Deliberately not every symbol: a
    /// phrase that starts with a letter is prose.
    private static let keyGlyphs: Set<Character> = [
        "⌘", "⌥", "⌃", "⇧", "⇪", "⏎", "↩", "⎋", "⌫", "⌦", "⇥", "↑", "↓", "←", "→", "␣"
    ]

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
