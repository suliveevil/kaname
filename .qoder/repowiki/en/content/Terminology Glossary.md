# Terminology Glossary

<cite>
**Referenced Files in This Document**
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [RecordingPolicy.swift](file://Kaname/Core/Pure/RecordingPolicy.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure](#project-structure)
3. [Core Components](#core-components)
4. [Architecture Overview](#architecture-overview)
5. [Detailed Component Analysis](#detailed-component-analysis)
6. [Dependency Analysis](#dependency-analysis)
7. [Performance Considerations](#performance-considerations)
8. [Troubleshooting Guide](#troubleshooting-guide)
9. [Conclusion](#conclusion)

## Introduction
This glossary defines every term a user or author will encounter in Kaname's interface and configuration: trigger, modifier, token, bare letter, filter queue, chord, stroke, breadcrumb, panel, row, section (app / system hotkeys / tools), command, shortcut, menu grouping, capture, swallow, verdict (winner/tied/menuOrder), conflict type, layer, combo lookup, palette, card, scope, recording, LRU cap, and automation action. Each entry states the meaning, the internal model it maps to, and a short example taken from real UI text in `L10n.swift`. It also calls out frequent misconceptions explicitly.

Wherever possible, cross-links point at the canonical documents rather than duplicating their content: Trigger Gestures, Persistent Panel, Conflicts, Search Palette and Automation.

## Project Structure
The terms live at the boundary between three layers:

- **Models**: pure value types such as `PanelFilter`, `KeyChord`, `BindingItem`, `ConflictCategory` and `AutomationAction`.
- **Services**: engine logic that turns keystrokes into panel rows, chords and verdicts (`ShortcutEngine`, `PanelSession`, `RowRunner`, `ConflictCenter`).
- **Localization**: `L10n.swift` supplies every string shown to the user, keyed by an `L10nKey` enum.

```mermaid
graph TB
    subgraph "Pure models"
        PF["PanelFilter<br/>filter queue"]
        KC["KeyChord"]
        KS["KeyStep"]
        CC["ConflictCategory"]
        AA["AutomationAction"]
        PS["PanelSectionID"]
    end
    subgraph "Engines"
        SE["ShortcutEngine"]
        PC["PanelSession"]
        CR["RowRunner"]
        CIC["ConflictCenter"]
    end
    subgraph "Localisation"
        LK["L10nKey"]
    end
    SE --> PF
    SE --> KC
    CR --> PS
    CIC --> CC
    PC --> PF
    LK -->|names| PF
    LK -->|labels| CC
    LK -->|verbs| AA
```

**Diagram sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [ConflictDetector.swift:60-120](file://Kaname/Core/Pure/ConflictDetector.swift#L60-L120)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [L10n.swift:1-200](file://Kaname/Core/Pure/L10n.swift#L1-L200)

## Core Components
Several concepts recur across the whole application and must be understood before reading any individual term.

| Concept | Internal model | Meaning | Example |
|---|---|---|---|
| Filter queue | `PanelFilter.tokens` | Ordered queue of `PanelFilter.Token` values, each either a modifier set or a single letter. | ⌃ F filters on "⌃ F" |
| Chord | `KeyChord` + `PrefixHit` | A multi-stroke sequence with depth; one stroke can descend into another. | ⌘K then ⌘C |
| Stroke | `KeyStep` / `KeyChord` | One physical press or one title-bar tick contributing modifiers. | ⌥⌘C |
| Section | `PanelSectionID` | Which source produced a row: app, system hotkeys or a tool. | App → System → Config tool |
| Conflict category | `ConflictCategory` | Pairing label that decides where the fix lives. | `toolVsTool` |
| Verdict | `LiveTestVerdict` / `LayerVerdict` | What a real keypress or a scan proved about ownership. | `swallowedByTap` |
| Automation action | `AutomationAction` | Presentation-only verbs reachable from URLs and AppleScript. | `showPanel` |

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [ConflictDetector.swift:60-120](file://Kaname/Core/Pure/ConflictDetector.swift#L60-L120)
- [LiveTestVerdict.swift:1-200](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L200)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)

## Architecture Overview
The keyboard path runs through four stages: intake, composition, execution, and feedback. A parallel analysis path scans bindings and reports conflicts.

```mermaid
flowchart TD
    Start(["Keystroke arrives"]) --> Intake["ModifierFlags<br/>plus KeyToken"]
    Intake --> Queue["PanelFilter.toggleModifier<br/>or appendLetter"]
    Queue --> Compose["ChordComposition.resolve"]
    Compose --> Decide{"Outcome?"}
    Decide -->|"complete"| Exec["RowRunner.run"]
    Decide -->|"descend"| Desc["Enter deeper level"]
    Decide -->|"noMatch"| Pass["Pass through or swallow"]
    Exec --> Feedback["Overlay update"]
    Desc --> Feedback
    Pass --> Feedback
    Scan(["Scan bindings"]) --> Classify["ConflictCategory.classify"]
    Classify --> Report["Conflict list"]
```

[No sources needed since this diagram shows conceptual workflow, not actual code structure]

## Detailed Component Analysis

### trigger
- **Meaning.** The gesture that opens the panel. Kaname supports three families: a global hotkey (a normal shortcut), a modifier gesture (hold and release) and a tap gesture (double-tap).
- **Internal model.** `triggerTitle`, `triggerGlobalHotkey`, `triggerGesture`, `triggerModifierGesture`, `triggerGestureHold`, `triggerGestureDoubleTap`, `triggerKey*`, `triggerHoldDelay`, `triggerPanelHotkey`, `triggerSearchHotkey`, `triggerSwitchHotkey`, `triggerKarabinerSignal*`. Hotkey storage is `HotkeyTarget` plus `HotkeySpec`; gesture timing lives in `DoubleTapTiming` and `HyperEscape`; Karabiner signal names live in `SystemHotkeyNames` / `KarabinerPanelSignal`.
- **Example from UI.** `triggerTitle`, `triggerGlobalHotkey`, `triggerModifierGesture`, `triggerGestureHold`, `triggerGestureDoubleTap`, `triggerHoldDelay`, `triggerRecordingHint`.
- **Cross-link.** See [Trigger Gestures](docs/en/TRIGGER_GESTURES.md) for the full policy and timing table.

### modifier
- **Meaning.** One of Control, Option, Shift, Command (or Globe/Fn, which never appears as a narrow-by-hand chip). Modifiers are unioned to build the narrowing filter and to resolve strokes.
- **Internal model.** `ModifierSet`, with `control`, `option`, `shift`, `command`, `function`, `canonicalOrder`, `displayOrder`, `ordered`, `isSuperset(of:)`, `subtracting(_:)`.
- **Example from UI.** `panelModifierFilterHint`, `appearancePanelOrderByModifier`, `panelShiftChipHint`.
- **Common pitfall.** `Function` exists only so Globe/Fn glyphs render like macOS shortcuts; it is not a filter chip the user toggles.

### token
- **Meaning.** One unit in the filter queue. Either `.modifier(ModifierSet)` or `.letter(Character)`.
- **Internal model.** `PanelFilter.Token`. Letters are lowercased; modifiers are unioned by `modifiers`.
- **Example from UI.** Rows show the complete combination (for example `⌘C`) rather than the letter that triggered them.
- **Clarification.** A trigger press is *not* a filter token. When the user triggers on `⌘C`, the queue still holds whatever came first; the displayed row shows the whole combination. Only keys typed *after* the panel is open become letters.

### bare letter
- **Meaning.** A single printable character typed while the panel has focus. It is appended to the filter queue and used as search input.
- **Internal model.** `appendLetter(_:)` on `PanelFilter`; `RecordingPolicy.accepted` rejects a bare character when recording a global hotkey because it would break chord entry.
- **Example from UI.** `panelModifierFilterHint`, `searchPlaceholder`, `searchHintRun`.
- **Clarification.** On most keyboards the return key produces a bare character during chord entry; Kaname treats Return and Space specially as navigation.

### filter queue
- **Meaning.** `PanelFilter.tokens`: an ordered queue of modifiers and letters that narrows the catalogue. Deletion pops the last token, restoring order exactly.
- **Internal model.** `PanelFilter`, with `toggleModifier(_:)`, `appendLetter(_:)`, `popLastToken()`, `clear()`, `query`.
- **Example from UI.** `panelModifierFilterHint` — the hint that appears alongside the chips.
- **Why ordering matters.** A set cannot express "the modifier was pressed after the letter", so `⌃` then `F` filters on "⌃ F" instead of building a new queue around `⌃`.

### chord
- **Meaning.** A multi-stroke sequence with descent depth. One stroke may open a deeper level, and the next stroke builds on it.
- **Internal model.** `KeyChord` plus `PrefixHit`, resolved by `PrefixResolver.probe(after:...)` and `chord.cacheKey`. `ChordComposition.Outcome.complete/descend/noMatch` describes the result.
- **Example from UI.** `overlayPageFormat` and `searchSubtitleScoped` refer to chord-based lists.
- **Clarification.** A chord is *not* repeated modifiers. Pressing `⌃⌃⌃` does not produce a chord of length three; the latched-modifier machinery collapses simultaneous modifiers into one `KeyStep`.

### stroke
- **Meaning.** One step contributing to a chord. A stroke can be assembled from the physical event *and* the panel's latched modifiers, which changes whether the event must be swallowed.
- **Internal model.** `KeyStep` (`modifiers`, `key`, `alternates`, `matches(_:)`) and `ChordComposition.Resolution` (`probe`, `outcome`, `composed`, `shouldSwallow`).
- **Example from UI.** Overlay hints explain when a key was rewritten or swallowed.
- **Clarification.** A composed stroke (where the panel supplied part of the modifier set) is swallowed so the physical key does not double-execute in the app.

### breadcrumb
- **Meaning.** The prefix visible while descending a chord tree, showing which level you are in.
- **Internal model.** `ChordComposition.Resolution.displayChord` — always the assembled probe, never the bare key, precisely so the user can confirm the panel contributed its modifiers.
- **Example from UI.** The active-level description in the overlay ("Active" hint).
- **Clarification.** If the breadcrumb showed only the bare key, there would be no way to check whether a title-bar tick took effect.

### panel
- **Meaning.** The primary surface: a filtered, paged, modally owned list of `BindingItem` rows drawn above the frontmost app.
- **Internal models.** `PanelState`, `PanelBudget`, `PanelColumnFill`, `PanelTheme`, `PanelAnchorCache`, `PanelPlacement`, `PanelOrdering`, `PanelSelection`, `PanelRowBuilder`, `PanelHighlighter`, `PanelEmptyKind`, `PanelKeyIntake`, `PanelFilterPlan`.
- **Example from UI.** `menuPanel`, `panelClose`, `panelPreviousPage`, `panelNextPage`, `panelSettings`, `panelRestrictedReason`, `panelRestrictedNotice`, `panelUnsupportedSource`.
- **Clarification.** Third-party scanner display toggles do **not** gate scanning or conflict detection. `PanelSections.configToolRows(_:showing:)` returns an empty array for presentation only; the scan reads `configBindings` regardless.

### row
- **Meaning.** One rendered line representing a `BindingItem`.
- **Internal model.** `PanelEntry(hit:section:)` plus `RowKeys`, `RowLayout`, `PrefixHit` and `BindingItem`.
- **Example from UI.** `rowActionSection`, `rowActionExecute`, `rowActionCopy`, `rowActionHint`, `panelActionHint`, `panelActionHintSearch`, `panelActionHintCompact`.
- **Note.** A row that exists in two sources stays two rows; de-duplication happens per source, not across sources.

### section (app / system hotkeys / tools)
- **Meaning.** The source block a row belongs to. Fixed order: app, then system, then one block per config tool.
- **Internal model.** `PanelSectionID.app`, `.system`, `.tool(ConfigTool)` and `PanelSections.combine(...)`, `sectionOrder(tool:)`, `counts(in:)`.
- **Example from UI.** `overlaySectionExpanded`, `overlaySectionCollapsed`, and the app/system/tool headings in the panel header.
- **Clarification.** A folded tool's rows leave the sequence but its card keeps its title and count, so counts come from the unfiltered list.

### command
- **Meaning.** An item that executes when run — typically a menu-item binding. The verb `run` is what makes a shortcut actually execute something.
- **Internal model.** `BindingItem`, `InjectionPlan`, `RestrictedActionPolicy`.
- **Example from UI.** `generalIgnoredCommands`, `generalIgnoredCommandsHint`, `ignoredAddCommand`, `ignoredCommandTitle`, `ignoredCommandPlaceholder`, `unknownCommand`.
- **Clarification.** A command may be bound by more than one mechanism (menu, config tool, built-in catalog); what matters for conflict classification is the *layer*, not how it was discovered.

### shortcut
- **Meaning.** The public-facing notion that the user declares — a modifier set plus a completion key. Internally it is a `KeyChord` or `KeyStep`.
- **Internal model.** `KeyChord`, `KeyStep.combo(_:_:alternates:)`, `KeyMapper`, `MenuShortcutModifiers`.
- **Example from UI.** `menuCut`, `menuCopy`, `menuPaste`, `menuSelectAll`, `menuSearchShortcuts`, `column copyShortcut`.
- **Clarification.** The word "shortcut" in menus refers to macOS-style declarations. The same underlying thing expressed as a panel chord is represented by `KeyChord` rather than a plain binding.

### menu grouping
- **Meaning.** The grouping that macOS assigns to commands inside an application menu; it drives the default sort of the app's own rows.
- **Internal model.** `MenuContentPolicy`, `MenuCachePolicy`, `MenuPathWeight` and the `groupSystem` / `groupFinder` / `groupTextEditing` / `groupScreenshot` / `groupBrowser` / `groupSystemHotkeys` localized group names.
- **Example from UI.** `appearancePanelOrderByModifier` vs `appearancePanelOrderByMenuGroup`, `panelPin`, `panelUnpin`, `panelFavoritesFilter`.
- **Clarification.** Menu ordering is distinct from panel ordering. Menu ordering only affects the app's own rows; panel order also honours favourites and the chosen sort mode.

### capture
- **Meaning.** The decision that an incoming event belongs to Kaname's recorder or session. During recording, every arriving event is swallowed until the policy resolves it.
- **Internal model.** `RecordingDecision.consume / cancel / assign(HotkeySpec)` and `KeyEventRouter` / `InputMailbox` gates.
- **Example from UI.** `triggerRecording`, `triggerStopRecording`, `testListeningFormat`, `testHint`.
- **Clarification.** Capture is the input stage; swallowing is the subsequent output-stage choice. They are adjacent but separate decisions.

### swallow
- **Meaning.** Whether Kaname consumes the raw event so the operating system and the front app do not see it again.
- **Internal model.** `KeySwallowRules`, `ComposedSwallow`, `ChordComposition.shouldSwallow`.
- **Example from UI.** `testVerdictSwallowedByTap`, `testSummarySwallowedNone/One/Many`, `auditStatusShortcutBlocked`.
- **Clarification.** Only a *composed* stroke whose outcome is not `noMatch` is swallowed; otherwise the physical event is passed through so apps can perform their native behaviour.

### verdict (winner / tied / menuOrder)
- **Meaning.** What a real keypress proved about who owns a chord, expressed as a `LiveTestVerdict` with a `Tone` and presentation keys. The older "winner / tied / menuOrder" wording maps onto the concrete cases below.
- **Internal model.** `LiveTestVerdict.swallowedByTap`, `.reachedApp`, `.unregisteredApp`, `.survivedUnclaimed`, `.rewritten`, `.nothingSeen`; tone `.confirmed / .informative / .inconclusive`.
- **Example from UI.** `testTitle`, `testStart`, `testCancel`, `testListeningFormat`, `testHint`, `testVerdict*`, `testSummary*`.
- **Clarification 1 — winner.** There is no single `.winner` case. Ownership is reported as `reachedApp(...)` (an item claimed it) or `unregisteredApp(name:)` (the app reacted without a record). These are the modern equivalents of the old "winner".
- **Clarification 2 — tied.** `tied` means registration order decides between equal-scoring candidates; it does **not** mean ambiguity or an unresolved state. In Kaname the analogous situation surfaces as `survivedUnclaimed(ruledOut:)` or as multiple `reachedApp` candidates in a multi-source list — the first match wins by stable ordering.
- **Clarification 3 — menuOrder.** `.menuOrder` is a `ConflictCategory`, not a `LiveTestVerdict`. It means two bindings of one app overlap, macOS walks the menu in order and nothing is broken.

### conflict type
- **Meaning.** The pairing label returned by `ConflictCategory.classify(_:)`, derived from the layers of every binding sharing one combo.
- **Internal model.** `ConflictCategory.menuOrder`, `.systemShadow`, `.toolShadow`, `.toolSelfOverlap`, `.systemVsSystem`, `.systemVsTool`, `.toolVsTool` plus `labelKey`, `explanationKey`.
- **Example from UI.** `conflictTitle`, `conflictListTitle`, `conflictNone`, `conflictFoundFormat`, `conflictType`, `conflictOwner`, `conflictRescan`, `conflictScanning`, `conflictNeverScanned`, `conflictScannedAtFormat`.
- **Clarification.** Severity is derived from the kind (`menuOrder < one always-on side < both sides`), so sorting stayed clean while names improved. Fix direction differs: menu blocked by macOS goes to System Settings → Keyboard → Shortcuts; blocked by a tool goes to that tool's config.

### layer
- **Meaning.** The OS-visible point at which a binding hooks. Classification determines severity and who needs to change what.
- **Internal model.** `ShortcutLayer` (as consumed by `ConflictCategory.classify`), with classes `.eventTap`, `.system`, `.global`, `.menuItem` implied by `isAlwaysOn`, `isSystemLayer`, plus the six localized labels `layerDriver`, `layerEventTap`, `layerSystem`, `layerGlobalHotkey`, `layerGlobal`, `layerMenuItem` and their explanations.
- **Example from UI.** `layerDriverExplanation`, `layerEventTapExplanation`, `layerSystemExplanation`, `layerGlobalHotkeyExplanation`, `layerGlobalExplanation`, `layerMenuItemExplanation`.
- **Clarification.** `driver` and `eventTap` are related but not identical categories; an event-tap hook is one flavour of driver. Always-on drivers sit below the OS shortcut layer and are therefore higher-risk.

### combo lookup
- **Meaning.** The question "who owns this chord?" answered against the current scan results, independent of whether that third-party tool's card is currently shown.
- **Internal model.** `ComboLookup` plus the combined rows exposed by `PanelSections.configToolRows(_:showing:)`, whose comment states explicitly that "the scan, the conflict list and the combo answer keep reading `configBindings` whichever way the switch is set".
- **Example from UI.** `comboLookupTitle`, `comboLookupFree`, `comboLookupOwnerFormat`, `comboLookupOwnersFormat`, `overlayUnavailableBadge`.
- **Clarification.** Hiding a tool card must not make a conflicting tool disappear from the combo answer. Display gating applies only to the panel card, not to analysis.

### palette
- **Meaning.** The search-surface variant: a scoped catalogue query backed by a snapshot describing scope name, app ID, load state and the cached items.
- **Internal model.** `SearchSnapshot`, `SearchLoadState`, `SearchScopePlan.switched(_:appID:name:isRunning:)`, `SearchScopePlan.loadState(for:)`, `SearchKeyRouter`, `SearchResultLimits`, `SearchIndex`.
- **Example from UI.** `searchPlaceholder`, `searchNoResults`, `searchClearHint`, `searchSubtitleScoped`, `frontmostApp`, `searchBuiltInNotice`.
- **Clarification.** Switching scope publishes a snapshot whose `loadState` becomes `.loading` when the target app is running, and `.idle` when it is not. A denied permission becomes `.permissionDenied`, everything else `.ready`.

### card
- **Meaning.** The visual block that groups one source's rows and carries a heading and a count. The app card always renders; the system card and each tool card render when they contain rows.
- **Internal model.** `PanelSections.cardAndHeadingBudget(systemCount:toolCounts:appHeading:)`, `nonEmptySectionCount(appCount:systemCount:toolCount:)`, `counts(in:)` and `visible(_:expandedTools:narrowing:)`.
- **Example from UI.** `overlaySectionExpanded`, `overlaySectionCollapsed`.
- **Clarification.** Tools are counted one by one, up to six, because each draws its own card. Treating them as one block is what let a page reserve three cards while drawing eight.

### scope
- **Meaning.** Which app's commands the palette searches. Nil means the frontmost app.
- **Internal model.** `SearchSnapshot.scopeAppID`, `scopeName`, `scopeItems`, `usedBuiltInCatalog` plus `SearchScopePlan.switched(_:appID:name:isRunning:)`.
- **Example from UI.** `searchSubtitleScoped`, `frontmostApp`.
- **Clarification.** Choosing a scope that points at a non-running app leaves the palette idle rather than loading — the guard in `SearchScopePlan` preserves the original behaviour.

### recording
- **Meaning.** The mode in which Kaname listens to keystrokes and writes a binding for the active field.
- **Internal model.** `RecordingPolicy.decision(for:event:target:)`, `HotkeyTarget.panel/search/switcher/runRow/copyRow`, `RecordingDecision.consume / cancel / assign(HotkeySpec)`.
- **Example from UI.** `triggerRecording`, `triggerRecordingHint`, `triggerStopRecording`.
- **Clarification.** While recording, every arriving event is swallowed until the policy resolves it. Esc cancels without writing; arrows and Escape are reserved panel keys even for row-key targets. A global hotkey requires a modifier; a row key may be a bare Return, Space or function key but never another bare character.

### LRU cap
- **Meaning.** The upper bound on how many recent actions or entries are retained in the persistent store.
- **Internal model.** `RingBuffer` plus the capacity policies on usage and history buffers (`UsageStatistics`, `UsageBreakdown`, `ArtifactRetentionPolicy`).
- **Example from UI.** No direct label, surfaced through usage data retention and diagnostics rotation settings.
- **Clarification.** LRU evicts the oldest entries once the cap is reached; it is a memory-and-disk hygiene limit rather than a visibility setting.

### automation action
- **Meaning.** A presentation-only verb reachable from outside the process, via `kaname://` URLs and the AppleScript dictionary. Every case is parameterless, idempotent and safe.
- **Internal model.** `AutomationAction.showPanel/togglePanel/showSearch/toggleSurface/closeSurfaces/showSettings/showConflicts/showPermissions/showAbout`, `scriptCommandName`, `AutomationURL.parse(...)`.
- **Example from UI.** `menuSettings`, `menuQuit`, `aboutTitle`, `aboutRepository`, `aboutDiagnostics`.
- **Clarification.** The URL scheme has no authentication and no reply channel, so anything that executes a menu item, writes a setting, exports a file or resets data must not become a case here. Query strings are never interpreted: `kaname://panel?from=browser` is identical to `kaname://panel`.

## Dependency Analysis
The following shows how the localized labels flow into the consuming components.

```mermaid
classDiagram
    class L10nKey {
        <<enum>>
        +appName
        +menuPanel
        +triggerTitle
        +conflictTitle
        +comboLookupTitle
        +searchPlaceholder
        +testTitle
        +statusReady
    }
    class PanelFilter {
        +tokens
        +toggleModifier(modifier)
        +appendLetter(character)
        +query : String
    }
    class ConflictCategory {
        <<enum>>
        +menuOrder
        +systemShadow
        +toolShadow
        +toolSelfOverlap
        +systemVsSystem
        +systemVsTool
        +toolVsTool
        +labelKey : L10nKey
    }
    class LiveTestVerdict {
        <<enum>>
        +swallowedByTap(candidates)
        +reachedApp(itemID, ownerName, cameToFront)
        +unregisteredApp(name)
        +survivedUnclaimed(ruledOut)
        +rewritten(expected, observed)
        +nothingSeen
        +headlineKey : L10nKey
        +summaryKey : L10nKey
    }
    class AutomationAction {
        <<enum>>
        +showPanel
        +togglePanel
        +showSearch
        +showSettings
        +showConflicts
        +scriptCommandName : String
    }
    L10nKey ..> PanelFilter : "localizes"
    L10nKey ..> ConflictCategory : "labels"
    L10nKey ..> LiveTestVerdict : "headlines and summaries"
    L10nKey ..> AutomationAction : "UI chrome"
```

**Diagram sources**
- [L10n.swift:1-200](file://Kaname/Core/Pure/L10n.swift#L1-L200)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [ConflictDetector.swift:60-120](file://Kaname/Core/Pure/ConflictDetector.swift#L60-L120)
- [LiveTestVerdict.swift:1-200](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L200)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)

## Performance Considerations
- The filter queue is a small, append-heavy array; `toggleModifier(_:)` removes by index but never rebuilds the queue around the new position, keeping costs proportional to queue depth rather than total catalogue size.
- `PanelSections.combine` performs concatenation without sorting or de-duplication; callers are responsible for fixed ordering, which avoids an O(n log n) pass inside the hot path.
- `ConflictCategory.classify` collects layers and counts `alwaysOn` once, then branches on small integers; there is no search of the item list beyond `first(where:)` for matching an activated bundle ID.
- `AutomationURL.parse` bounds untrusted work with `maxLength = 256` and rejects userinfo, password and port before reaching the switch statement.

## Troubleshooting Guide
| Symptom | Likely cause | Where to look |
|---|---|---|
| Chord feels stuck on one level | `ChordComposition.Outcome.descend` not reached; `PrefixResolver.descendantCount` returned zero | `ChordComposition.resolve` |
| Shortcut fires twice | Physical event was passed through a composed stroke | `ChordComposition.shouldSwallow` |
| Combo lookup misses a tool | Tool card is hidden | `PanelSections.configToolRows(_:showing:)` and its guarding comment |
| Conflict says `menuOrder` | Two bindings of one app overlap; macOS walks the menu in order | `ConflictCategory.classify` returning `.menuOrder` |
| Test says `tied` is ambiguous | `tied` means registration-order wins, not that the answer is unknown | `LiveTestVerdict.evaluate` and `survivedUnclaimed(ruledOut:)` |
| Global hotkey recording rejected | Bare character rejected by `RecordingPolicy.accepted` for hotkey targets | `RecordingPolicy` |

**Section sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [ConflictDetector.swift:60-120](file://Kaname/Core/Pure/ConflictDetector.swift#L60-L120)
- [LiveTestVerdict.swift:1-200](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L200)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)

## Conclusion
Kaname's vocabulary is deliberately small and layered: a `PanelFilter` queue of `modifier` and `letter` tokens composes `ChordComposition` strokes into `KeyChord` chords, whose outcomes decide whether to execute, descend, or pass through. That same input stream feeds the test loop that reports a `LiveTestVerdict`, while a parallel scan classifies ownership as a `ConflictCategory` and powers the combo lookup, conflict list, search palette and automation verbs. Keeping these boundaries in place is what allows the UI to remain consistent when third-party scanners are shown or hidden, and why a few terms — trigger, chord, stroke, verdict — carry precise technical meanings beyond their everyday sense.