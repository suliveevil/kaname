# Selection, Run/Copy Keys, Menu Grouping and Disabled Rows

<cite>
**Referenced Files in This Document**
- [PanelSelection.swift](file://Kaname/Core/Pure/PanelSelection.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)
- [RowKeys.swift](file://Kaname/Core/Pure/RowKeys.swift)
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [DisabledNoticeGate.swift](file://Kaname/Core/Pure/DisabledNoticeGate.swift)
- [RunFailureNotice.swift](file://Kaname/Core/Pure/RunFailureNotice.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [ScanRequestGate.swift](file://Kaname/Core/Pure/ScanRequestGate.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [PanelSortOrder.swift](file://Kaname/Core/Pure/PanelSortOrder.swift)
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
</cite>

## Table of Contents

1. Introduction
2. Project Structure
3. Core Components
4. Architecture Overview
5. Detailed Component Analysis
6. Dependency Analysis
7. Performance Considerations
8. Troubleshooting Guide
9. Conclusion

## Introduction

This document explains how Kaname's persistent overlay panel handles four intertwined concerns: which row is selected when rows change, how a run or copy action is executed, whether menu rows are shown grouped under their top-level menus or as a flat list, and how disabled rows are rendered and guarded. Understanding these pieces is essential for anyone modifying the selection behaviour, the keyboard shortcuts that drive execution, or the way menu content is grouped.

The panel builds an immutable snapshot per session (`PanelState`) containing groups, page indices, filter tokens, held modifiers, and a flat list of row IDs. All selection movement lives in pure values such as `PanelSelection` and `NavigationKey`, while the live surface interactions — run, copy, dismiss, and notice rendering — sit in `PanelSession` and `RowRunner`. Persistence is funneled through `SettingsStore`, which writes a single JSON file and coalesces bursts of changes with a 0.35-second debounce.

## Project Structure

```mermaid
graph TB
    subgraph "Pure state"
        PS["PanelState"]
        PSel["PanelSelection"]
        NKey["NavigationKey"]
        RKeys["RowKeys"]
        MSPolicy["MenuContentPolicy"]
        PSections["PanelSections"]
        DNGate["DisabledNoticeGate"]
        RFNotice["RunFailureNotice"]
        ASnap["AppSettingsSnapshot"]
    end

    subgraph "Engine"
        Session["PanelSession"]
        Runner["RowRunner"]
        ScanGate["ScanRequestGate"]
    end

    subgraph "Persistence"
        Store["SettingsStore"]
    end

    subgraph "Input gates"
        Popup["PopupGate"]
    end

    ASnap --> Session
    ASnap --> Store
    Store --> ASnap
    PSel --> Session
    NKey --> Session
    RKeys --> Session
    MSPolicy --> Session
    PSections --> Session
    DNGate --> Session
    RFNotice --> Runner
    ScanGate --> Session
    Popup --> Session
    Runner --> Session
```

**Diagram sources**
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [AppSettingsModel.swift:200-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L200-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

**Section sources**
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)
- [AppSettingsModel.swift:200-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L200-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

## Core Components

### PanelSelection — surviving pagination and rebuilds

`PanelSelection.resolved(previous:rowCount:)` answers the question "which row is selected now?" rather than simply clamping the old index into the new row count. Its rule set is:

- No rows at all → `-1` (nothing selected).
- Exactly one row → `0`. Narrowing was a deliberate decision by the user, so selecting it unconditionally keeps Return useful precisely when it matters most; without this, holding ⌘ down to one row and pressing Return would do nothing.
- Otherwise, keep the previous row **only if it is still in range**. If the old index fell off the new page, return `-1` instead of inventing a selection for a long list — auto-selecting the first of forty rows would let a stray Return run a shortcut the user never looked at.

The sentinel value `-1` is shared across row addressing and the panel cursor, which is why comparisons only happen for rows whose `index >= 0`. This avoids accidental equality between an unaddressable row and the "nothing selected" cursor.

### NavigationKey — arrow key mapping

`NavigationKey.direction(keyCode:modifiers:)` maps physical arrow keys plus their Emacs/macOS equivalents to `NavigationDirection.up`, `.down`, `.left`, `.right`:

| Pressed | Direction |
|---------|-----------|
| Up arrow (126) | up |
| Down arrow (125) | down |
| Left arrow (123) | left |
| Right arrow (124) | right |
| ⌃P | up |
| ⌃N | down |
| ⌃B | left |
| ⌃F | right |

When no modifiers are present the raw arrow codes resolve; otherwise only a lone Control modifier produces a direction. A bare `/` is detected separately via `isSlash(keyCode:modifiers:characters:)`, which prefers the decoded character but falls back to the ANSI slash code for events that were not fully decoded. Paging keys themselves are intentionally excluded here because they are configurable and owned by `PagingKeyPlan`.

### RowAction — the two row actions

`RowAction` has exactly two cases: `.execute` (run) and `.copy`. Both surfaces — the panel and the search palette — consume the same contract, so "run wins over copy" is encoded once in `RowKeyRouter.action(for:modifiers:run:copy:)` rather than repeated as statement order in three places.

### RowKeys — virtual key identity and aliases

`KeyCode` enumerates the virtual key codes the app reasons about. macOS compares menu shortcuts by virtual key code, so these identities must not be confused with layout-dependent characters. `KeyAliases.enterCodes(for:)` normalises the main Return key and the keypad Enter into both codes, so a binding recorded on either one matches both directions — laptop and full-size keyboards behave identically.

`RowKeyRouter.capturedIdentifiers(run:copy:)` derives every `(keyCode, modifiers)` pair that must be consumed while row keys are live, including the Enter alias, directly from the specs. This closes the hole where "handled but not swallowed" and "swallowed but not handled" could diverge.

### RowRunner — executing a row

`RowRunner` resolves the Accessibility element behind a row ID, presses the menu item, and replays the chord when the press is refused. It caches a `CachedRowRequest` (identity, pid, AX path, title, scoped flag) before leaving the main actor so the off-main-element walk does not freeze the UI. When a restored snapshot has no elements it re-walks the menu path on the catalog loader's element queue.

Two gate checks refuse execution even if a caller forgets them: config-file rows report "unsupported source", and restricted system actions show a restriction notice instead of running. After refusal the runner copies the chord (or its menu path as fallback) to the pasteboard.

`beginRunning(rowID:)` claims the run slot and returns false if another run is already in flight, preventing double-click activation of the same row; `endRunning(rowID:)` only clears it when it still belongs to that row, guarding against a stale completion after the panel switched apps.

## Architecture Overview

```mermaid
sequenceDiagram
    participant User as "User"
    participant Session as "PanelSession"
    participant Selection as "PanelSelection"
    participant Router as "RowKeyRouter"
    participant Runner as "RowRunner"
    participant Gate as "DisabledNoticeGate"

    User->>Session: "Press arrow / run key"
    Session->>Session: "Filter + reorder rows"
    Session->>Selection: "resolved(previous:rowCount:)"
    Selection-->>Session: "New selected index or -1"
    Session->>Router: "action(for keyCode, modifiers)"
    Router-->>Session: ".execute or .copy"
    alt Execute selected row
        Session->>Runner: "refuseRestricted(item, style)"
        Runner-->>Session: "refused ? (with notice)"
        opt Refused
            Session->>Gate: "shouldShow(rowID, now)"
            Gate-->>Session: "true (first time only)"
        end
        opt Allowed
            Session->>Runner: "run(item, rowID)"
            Runner-->>Session: "success or failure"
            Session->>Session: "endRunning(rowID)"
        end
    else Copy
        Session->>Runner: "refuseRestricted(item, style)"
        Runner->>Runner: "copy chord or menu path"
    end
```

**Diagram sources**
- [PanelSession.swift:490-1081](file://Kaname/Core/Engine/PanelSession.swift#L490-L1081)
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)

## Detailed Component Analysis

### Selection state — persistence across pages and rebuilds

Selection survives a page change through `PanelState.flatRowIDs`, which holds the page-ordered row IDs. The page view addresses a row by its index within this array, so `↑`/`↓` and the run key can navigate without flattening the whole list in the view. When rows are rebuilt — for example after narrowing with a modifier — `PanelSelection.resolved(previous:rowCount:)` recomputes the selected index using the previous index stored on `EngineState` and the freshly counted row count.

The panel tracks a `pageIndex` and `pageCount` derived from `panelPageSize`, which itself is computed from `maxItemsPerPage` combined with the screen geometry and the card-and-heading budget supplied by `PanelSections.cardAndHeadingBudget`. Because sizing is taken from the widest list the session can draw rather than the currently visible page, the window frame stops jumping when the list moves inside it.

```mermaid
flowchart TD
    Start(["Rebuild rows"]) --> HasRows{"rowCount > 0?"}
    HasRows -->|No| Nothing["Return -1, nothing selected"]
    HasRows -->|Yes| OneRow{"rowCount == 1?"}
    OneRow -->|Yes| SelectOne["Return 0"]
    OneRow -->|No| InRange{"previous >= 0<br/>and < rowCount?"}
    InRange -->|No| Nothing2["Return -1"]
    InRange -->|Yes| KeepPrev["Return previous"]
    Nothing --> End(["Exit"])
    SelectOne --> End
    Nothing2 --> End
    KeepPrev --> End
```

**Diagram sources**
- [PanelSelection.swift:18-31](file://Kaname/Core/Pure/PanelSelection.swift#L18-L31)
- [PanelState.swift:25-45](file://Kaname/Core/Pure/PanelState.swift#L25-L45)

**Section sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)

### Execution actions — Run, Copy, and fallback copying

Execution goes through `PanelSession.run(item:rowID:)`, which guards the run slot with `state.panel.beginRunning(rowID:)`, delegates the dangerous half to `RowRunner.refuseRestricted(_:_:)`, then invokes the accessibility press. For a restricted row the runner refuses on every surface identically: it renders the chord with the calling surface's key style, copies it (or the menu path as fallback), and shows a notice. Crucially, none of these closures close the surface, because nothing ran so there is nothing to dismiss.

```mermaid
classDiagram
    class RowAction {
        <<enum>>
        execute
        copy
    }
    class HotkeySpec {
        UInt16 keyCode
        ModifierSet modifiers
        +matches(keyCode, modifiers) bool
        +capturedIdentifiers() [(keyCode,modifiers)]
    }
    class RowKeyRouter {
        +action(for, modifiers, run, copy) RowAction?
        +capturedIdentifiers(run, copy) [(keyCode,modifiers)]
    }
    class RowRunner {
        -cachedRowRequest(rowID) CachedRowRequest?
        +resolveElement(forRowID) AXUIElement?
        +refuseRestricted(item, style) void
        -copyToPasteboard(text) bool
    }
    class PanelSession {
        -run(item, rowID) void
        -refuseRestricted(item, style) void
    }

    PanelSession --> RowRunner : "uses"
    PanelSession --> RowKeyRouter : "routes keys"
    RowKeyRouter --> HotkeySpec : "matches"
    RowRunner --> HotkeySpec : "renders chord"
```

**Diagram sources**
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [PanelSession.swift:996-1081](file://Kaname/Core/Engine/PanelSession.swift#L996-L1081)

The narrow-list variant of `RowKeyRouter.action(for:modifiers:held:run:copy:)` exists specifically for the case where the user is physically holding a modifier to narrow. In that situation every event carries the held modifier, so a bare match against the run key would never see the unmodified return press. The matching order is deliberate and load-bearing:

1. `run` against the event minus the held modifiers — while ⌘ is held, ↩ is the run key. This comes first because it fixes the reported bug where Return did nothing (or copied) exactly while the list was narrowed.
2. `copy` against the event as it arrived — a copy key whose modifiers are not the ones being held still copies.
3. `copy` against the stripped set — ⇧↩ copies while ⌘ is held.
4. `run` against the event as it arrived — the un-narrowed case, last so a copy key recorded on a held modifier is not silently turned into a run.

A known trade-off: while ⌘ narrows the list, ⌘↩ is indistinguishable from ⌘ + ↩, so it answers run. Copying then means releasing ⌘ first, or recording the copy key on a modifier not used for narrowing.

### Menu grouping versus flat list

`MenuContentPolicy` drives whether children of a menu are commands or data content. A menu bar mixes both: `Edit` holds commands, while Safari's `History` menu lists every visited page and `Bookmarks` lists every saved link — neither is flat. Measured on real Safari, this produced 2 184 rows with 1 311 at depth 3 and no keyboard shortcut at all, flooding the panel.

The strategy is a shortcut sample. A command menu has shortcuts in it; a page or link list has none. Reading eight children's shortcuts is cheap per node and separates the two cleanly. The policy exposes:

| Constant | Value | Meaning |
|----------|-------|---------|
| `maxCommandChildren` | 200 | Above this a flat menu is treated as data |
| `commandPrefix` | 48 | Commands sit at the top of a data menu |
| `sampleLimit` | 8 | Children to read shortcuts from before deciding |
| `sampleThreshold` | 12 | Below this everything is a command menu |
| `dataMenuTitles` | set of en/zh strings | Exact-known data names |

Decisions flow through three paths:

- `decideDataMenuByTitle(childCount:)` — name-matched data: `looksLikeContent = true`, visit at most the command prefix, drop shortcutless children.
- `decideOpenMenu(childCount:)` — unknown top level: above `maxCommandChildren` treat as content and cap the prefix; below, keep every child and allow shortcutless children.
- `decideSubmenu(childCount:sampledShortcut:)` — a command submenu or a bookmark/history folder: oversized caps the prefix; big enough with no sampled shortcut visits zero children; otherwise keep everything including shortcutless commands.

`MenuScanner.readMenu` wires this up during the AX walk. For a name-matched data menu it reads only the command prefix and logs at debug level (the title belongs to another application). Submenus recurse through the same decision based on sampling. The scan also truncates at `maxItems = 2_500` and depths of `maxDepth = 7`, and distinguishes "menu-bar attribute missing" (`.menuBarUnavailable`) from "no menus" (`.noMenus`).

Two ordering modes exist on top of this:

- `byModifier` — reference-card order by shortcut with ⌘ first. This is the default.
- `byMenuGroup` — menu-bar order, every top-level menu stays together in bar order, shortcut order unchanged inside. This mode also suppresses the app heading row because the title bar acts as the heading.

`PanelSortOrder.sorted(_:by:itememphasizing:)` orders any value sequence by the bound `BindingItem`, avoiding an id map so duplicates sharing an id survive.

For the flat list display, `PanelSections` provides the three-source pipeline: app menu rows, system hotkey rows, and third-party tool rows. `PanelSectionID` is `.app`, `.system`, or `.tool(ConfigTool)`. `combine(app:system:tool:)` concatenates them in fixed order — App, System, then one block per tool — without sorting or deduplication, so a row existing in two sources stays two rows. `visible(_:expandedTools:narrowing:)` removes folded tool rows while a tool card stays titled and counted. `counts(in:)` tallies rows per section, `nonEmptySectionCount` computes non-empty blocks, and `cardAndHeadingBudget` reserves cards and headings including the always-present app card.

```mermaid
flowchart TD
    Menu["Menu node"] --> NameCheck{"Name known data?<br/>(history, bookmarks...)"}
    NameCheck -->|Yes| DataTitle["decideDataMenuByTitle<br/>visit = min(count, 48)<br/>drop shortcutless"]
    NameCheck -->|No| OpenMenu["decideOpenMenu"]
    OpenMenu --> Oversized{"count > 200?"}
    Oversized -->|Yes| Content["lookLikeContent = true<br/>visit = min(count, 48)<br/>drop shortcutless"]
    Oversized -->|No| Command["lookLikeContent = false<br/>visit = count<br/>keep shortcutless"]
    DataTitle --> End(["Decision"])
    Content --> End
    Command --> End
```

**Diagram sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuScanner.swift:120-200](file://Kaname/Core/AX/MenuScanner.swift#L120-L200)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuScanner.swift:1-160](file://Kaname/Core/AX/MenuScanner.swift#L1-L160)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

### Three-section rendering

`PanelSections` models the panel as three non-interleaved lists. Rows inside a section preserve their chord order from `PanelOrdering`, and sections never interleave — each block is whole before the next starts, which is also the boundary where the panel draws a heading.

`hits(for:)` wraps hotkeys as `PrefixHit` entries with `nextKey = nil` and `remainingSteps = 0`, giving them the same shape as a finished shortcut. `combine(app:system:tool:)` merges the fixed-order sections into `[PanelEntry]`, tagging each entry with its owning `PanelSectionID`. The fixed order — App, System, then tools in supplier order — is what guarantees deterministic diffs: callers control the order and de-duplication, and `PanelSections.combine` performs neither.

Rendering budgets come from `cardAndHeadingBudget(systemCount:toolCounts:appHeading:)`, which counts one card per source (always the app, optionally system, one per non-empty tool), plus one heading per non-app section. The app heading is omitted in menu-group order because the title bar is the heading. `boundary(in:)` returns the first non-App index for callers needing the boundary without walking the list.

`PanelRow` records `source: BindingSource` so the view knows whether a right-click may offer Run (config rows never do) and `restriction: RestrictedAction?` for system actions painted red with Run dropped from the context menu.

**Section sources**
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [PanelState.swift:1-45](file://Kaname/Core/Pure/PanelState.swift#L1-L45)

### Disabled rows and notices

`PanelRow.isEnabled` marks disabled rows. `PanelState.maxItemsPerPage` bounds page height and `showDisabledItems` controls inclusion, but disabled rows are filtered out of the run path entirely — a disabled row cannot be executed through the normal route, and attempts to bypass it surface a disabled explanation.

`DisabledNoticeGate` keeps a disabled row from repeating its explanation: it stores `lastRowID` and `lastShownAt` and returns `true` only when the same row has not spoken within the static 3-second interval. Clicking the same row three times in a row therefore produces one notice; moving to another row is a fresh question deserving an answer. A disabled row looks identical whether briefly busy or permanently unavailable, so the click must explain itself once per interval.

`RunFailureNotice.key(scanState:)` selects the sentence: `.panelRunMenuBarHidden` when `scanState == .menuBarUnavailable` (a momentary property of the frontmost app — full-screen, auto-hide menu bar, Mission Control), and `.panelRunFailed` otherwise. Only the second has an actionable answer, so it gets its own sentence instead of a generic "could not run".

```mermaid
flowchart TD
    Click(["Click row"]) --> IsDisabled{"Row disabled?"}
    IsDisabled -->|No| RunPath["Normal run path"]
    IsDisabled -->|Yes| ShowOnce{"Same row<br/>shown within 3s?"}
    ShowOnce -->|Yes| Suppress["Suppress notice"]
    ShowOnce -->|No| Record["Record rowID, timestamp"]
    Record --> Notice["Show disabled notice"]
    RunPath --> Success{"Run succeeded?"}
    Success -->|No| FailureKind{"MenuBar hidden?"}
    FailureKind -->|Yes| MenuBarNotice["panelRunMenuBarHidden"]
    FailureKind -->|No| GeneralFail["panelRunFailed"]
    Success -->|Yes| Done(["Done"])
    Notice --> Done
    MenuBarNotice --> Done
    GeneralFail --> Done
    Suppress --> Done
```

**Diagram sources**
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)
- [PanelState.swift:20-45](file://Kaname/Core/Pure/PanelState.swift#L20-L45)

**Section sources**
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)

### Focus and trigger gates — outside-click dismissal and focus change

`PopupGate.menuPresent(excludingOwner:)` answers cross-process "is a popup on screen right now?" by inspecting the window server for windows at `CGWindowLevelForKey(.popUpMenuWindow)` (101). This covers Dock menus belonging to `DockHelper` and other process menus that `AXUIElementCopyElementAtPosition` cannot hit. `present(pid:ignoringOwnMenu:)` adds sheets and dialogs read from the front app's AX windows with a 0.15-second messaging timeout so a busy or wedged app does not stall the caller.

`ScanRequestGate` hands out a monotonically increasing token per scan request; `isCurrent(_:)` returns false for token 0, so an unsolicited token is never mistaken for the newest request. Every earlier token becomes non-current the moment `begin()` returns — the cancellation signal for scans already running. `ScanAdmission.decide(isCurrent:now:deadline:)` short-circuits the semaphore wait: with a half-deadline slot wait (0.5 s) the caller's budget is preserved, returning `.answerNow` (cache/built-ins) instead of a slot acquired too late.

`PanelSession` holds a `disabledNoticeGate` instance gated per session, uses `ScanRequestGate` to invalidate superseded scans, and relies on `PanelState.beginNewSession()` resetting transient state — `pageIndex`, `completedRowID`, `prefixLabels`, `filter`, `heldModifiers`, `shiftHintActive`, `expandedTools`, `isNarrowing`, `triggerNarrowPending` — before the first rebuild. Outside-click dismissal and focus-change closing are wired through the same gate layer so the panel closes correctly when the frontmost app changes and does not leave a stale selection against a newly built list.

```mermaid
stateDiagram-v2
    [*] --> Hidden
    Hidden --> Visible : "trigger or hotkey"
    Visible --> Visible : "narrow / arrow / page"
    Visible --> Dismissed : "outside click"
    Visible --> Dismissed : "focus change"
    Visible --> Dismissed : "popup present"
    Visible --> Running : "run key"
    Running --> Visible : "completion"
    Running --> Dismissed : "failure"
    Dismissed --> Hidden : "reset transient state"
    Visible --> Hidden : "session end"
```

**Diagram sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [PanelState.swift:170-203](file://Kaname/Core/Pure/PanelState.swift#L170-L203)

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [PanelState.swift:170-203](file://Kaname/Core/Pure/PanelState.swift#L170-L203)

## Setting Keys Reference

All persisted keys live in `AppSettingsSnapshot` and are written by `SettingsStore`, which debounces bursts through a 0.35-second `DispatchWorkItem` and coalesces changes so a single atomic save wins. On launch it reads the JSON payload, migrates legacy 1.x preference keys and the 2.0 UserDefaults blob through `SettingsMigrator.migrate`, and eagerly creates the file so "show data folder" is never empty.

| Key | Type | Default | Persistence location | Notes |
|-----|------|---------|----------------------|-------|
| `triggerMode` | `TriggerMode` | nil (legacy only) | Read once by migration, never written | Pre-v5 field |
| `modifierTriggerEnabled` | `Bool` | `true` | `settings.json` | Independent of `hotkeyTriggerEnabled` |
| `hotkeyTriggerEnabled` | `Bool` | `true` | `settings.json` | Both on is fine; both off pauses |
| `triggerGesture` | `TriggerGesture` | `.hold` | `settings.json` | `.hold` or `.doubleTap` |
| `triggerKey` | `TriggerKey` | `.rightCommand` | `settings.json` | `.anyModifier`, `.leftControl`, `.leftOption`, `.leftCommand`, `.rightCommand`, `.rightOption`; `.anyModifier` covers all non-Shift modifiers |
| `holdDelay` | `Double` | `0.5` | `settings.json` | Trigger hold duration |
| `panelHotkey` | `HotkeySpec?` | `⌃⌥⌘K` | `settings.json` | `HotkeySpec.panelDefault` |
| `searchHotkey` | `HotkeySpec?` | `⌃⌥⌘F` | `settings.json` | `HotkeySpec.searchDefault` |
| `switchHotkey` | `HotkeySpec?` | `⌃⌥⌘S` | `settings.json` | `HotkeySpec.switchDefault` |
| `panelPlacement` | `PanelPlacement` | `.coverWindow` | `settings.json` | Placement strategy |
| `fixedPanelWidth` | `Double` | `720` | `settings.json` | Width in pt |
| `fixedPanelHeight` | `Double` | `620` | `settings.json` | Height in pt |
| `keyStyle` | `KeyFormatter.Style` | `.symbols` | `settings.json` | Hint panel key style |
| `keyPosition` | `KeyPosition` | `.right` | `settings.json` | `.left` or `.right` |
| `panelOrder` | `PanelSortOrder` | `.byModifier` | `settings.json` | Display order; reorders open panel without rescanning |
| `columnCount` | `Int` | `2` | `settings.json` | Columns; palette ignores it (one column regardless of width) |
| `maxItemsPerPage` | `Int` | `24` | `settings.json` | Clamped to `6...60` |
| `maxDescriptionLength` | `Int` | `30` | `settings.json` | Clamped to `8...80` |
| `showDisabledItems` | `Bool` | `true` | `settings.json` | Include disabled rows in the list |
| `includeBuiltInCatalog` | `Bool` | `true` | `settings.json` | Include built-in catalog rows |
| `showAppleMenu` | `Bool` | `false` | `settings.json` | Scan Apple menu; off by default because items belong to the system |
| `usageSortField` | `UsageSortField` | `.shortcut` | `settings.json` | Sort field |
| `language` | `AppLanguage` | `.system` | `settings.json` | Language |
| `excludedBundleIDs` | `[String]` | `[]` | `settings.json` | Bundles to exclude |
| `launchAtLogin` | `Bool` | `false` | `settings.json` | Login item flag |
| `ignoredCommands` | `[IgnoredCommand]` | `[]` | `settings.json` | Migrated from legacy string array |
| `panelTheme` | `PanelTheme` | `.system` | `settings.json` | Panel theme |
| `pinFavoritesToTop` | `Bool` | `true` | `settings.json` | Pin favourites first |
| `favoritesCanBeFiltered` | `Bool` | `false` | `settings.json` | Allow filtering favourites |
| `runRowKey` | `HotkeySpec?` | Space (default) / legacy Return | `settings.json` | Runs a row |
| `copyRowKey` | `HotkeySpec?` | Return (default) / legacy Return+Cmd | `settings.json` | Copies a row |
| `pagingPairs` | `Set<PagingPair>` | `{semicolonQuote}` | `settings.json` | Checkboxes; arrows always available; unknown members dropped |
| `scanConfigFiles` | `Bool` | `true` | `settings.json` | Whether third-party config scanners run |
| `karabinerPanelSignalEnabled` | `Bool` | `true` | `settings.json` | Tells Karabiner-Elements the panel is open |
| `showConfigToolsInPanel` | `Bool` | `false` | `settings.json` | Draw third-source config-tool cards; display-only |
| `diagnosticsEnabled` | `Bool` | `true` | `settings.json` | Writes to `Application Support/Kaname/logs` |
| `verboseDiagnostics` | `Bool` | `false` | `settings.json` | Verbose/debug lines |
| `showDockIcon` | `Bool` | `false` | `settings.json` | Second door when menu bar managers swallow the item |
| `searchPlacement` | `SearchPlacement` | `.coverWindow` | `settings.json` | Search palette placement |
| `searchKeyStyle` | `KeyFormatter.Style` | `.symbols` | `settings.json` | Search palette key style |
| `searchKeyPosition` | `KeyPosition` | `.right` | `settings.json` | Search palette key position |
| `searchOrder` | `SearchSortOrder` | `.byRelevance` | `settings.json` | Palette ranking; panel has overrides |
| `autoAuditUnreachableShortcuts` | `Bool` | `true` | `settings.json` | Leading dot audit; off removes the dots and per-rebuild cost |

Schema version is `13`. The current file path is `Application Support/Kaname/settings.json`. Legacy payloads lacking a known key fall back to the default, and unknown set members are dropped rather than resetting the whole file. A future schema version switches the store to read-only so a downgrade cannot silently discard fields it does not understand.

**Section sources**
- [AppSettingsModel.swift:1-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

## Dependency Analysis

```mermaid
graph LR
    PSelect["PanelSelection"] --> PState["PanelState"]
    Navi["NavigationKey"] --> PState
    RKeys["RowKeys"] --> PState
    RRunner["RowRunner"] --> PState
    DNG["DisabledNoticeGate"] --> PState
    RNotice["RunFailureNotice"] --> RRunner
    PSec["PanelSections"] --> PState
    MPol["MenuContentPolicy"] --> PState
    MS[MenuScanner] --> MPol
    PST["PanelSortOrder"] --> PState
    ASnap["AppSettingsSnapshot"] --> PST
    ASnap --> MPol
    SS["SettingsStore"] --> ASnap
    PG["PopupGate"] --> PState
    SRG["ScanRequestGate"] --> PState
```

**Diagram sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuScanner.swift:1-160](file://Kaname/Core/AX/MenuScanner.swift#L1-L160)
- [AppSettingsModel.swift:1-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

There are no circular dependencies among these modules. Dependencies flow one-way: pure strategy enums (`MenuContentPolicy`, `PanelSortOrder`) are leaf nodes with no engine imports; the engine consumes them; persistence depends only on the model.

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

## Performance Considerations

- `MenuContentPolicy.decide*` functions operate on a child count and are `nonisolated`, so they run on the background AX-walk queue without crossing onto the main actor.
- `MenuContentPolicy.sampleLimit` is 8 shortcut reads per node; `maxCommandChildren` is 200 and `commandPrefix` is 48, which prunes deep nested data menus such as Safari's history and bookmarks and reduces a 2 184-row crawl to 144 while retaining every real command.
- The scan is depth-capped at `maxDepth = 7` and item-capped at `maxItems = 2_500`; hitting the cap warns rather than continuing to drain the menu.
- `PanelSelection.resolved` is O(1): it performs a constant number of comparisons against `rowCount` and `previous`.
- `PanelSelection.capturedIdentifiers` and `RowKeyRouter.action` derive capture sets and match results from cached specs rather than recomputing from raw strings.
- `SettingsStore.schedulePersist` coalesces a burst of slider drags and editor edits into one atomic write with a 0.35-second delay, avoiding a race where an older copy could overwrite a newer one.
- `RowRunner.resolveElement` memoises resolved elements only on the snapshot that issued the request, so a stale element cannot be filed under a new snapshot's ids after the panel switched apps mid-walk.
- `PanelState.hasSingleMatch` is derived from `flatRowIDs.count` rather than stored, eliminating a class of drift bugs where a boolean would get out of sync.
- `PanelSession.unnarrowedBudget` caches `rowBudgetCache` keyed by scanned timestamp, favorites rules, `includeDisabled`, ignored signature, system count, config counts, expanded tools, narrowing flag, and page size — so a catalog rescan, filter change, or settings change recomputes and nothing else does.

[No sources needed since this section provides general guidance derived from the referenced files above]

## Troubleshooting Guide

| Symptom | Likely cause | Where to look |
|---------|--------------|---------------|
| Holding ⌘ narrows to one row and pressing Return does nothing | Selection was `-1` and the old clamping logic did not pick the single row | `PanelSelection.resolved` picks `0` when `rowCount == 1` |
| Arrow navigation jumps unexpectedly after a rebuild | The previous index fell outside the new page | `PanelSelection.resolved` returns `-1` when `previous >= rowCount` fails |
| Copy on a row with no shortcut outputs something unexpected | Fallback copies the menu path when chord is empty | `RowRunner.refuseRestricted` tries chord first, then path |
| Running a disabled row produces a notice repeatedly | Same row speaks more than once per interval | `DisabledNoticeGate.interval` is 3 seconds |
| Run fails with "menu bar hidden" message instead of generic failure | Front app's menu bar unreadable at the moment | `RunFailureNotice.key` checks `scanState == .menuBarUnavailable` |
| A popup prevents the panel from opening | Cross-process popup on the pop-up menu window level | `PopupGate.menuPresent` and `present` |
| A queued scan stalls the UI | Obsolete request held a slot past its deadline | `ScanAdmission.slotWaitTimeout` of 0.5 s returns `.answerNow` |
| Settings disappear after an upgrade | Missing keys fall back to defaults; unknown set members dropped | `AppSettingsSnapshot.init(from decoder:)` |
| Double click activates the same row twice | Run slot not claimed | `PanelSession.beginRunning` returns false for in-flight runs |
| Menu group ordering feels wrong | `panelOrder` set to menu-group vs. modifier | `PanelSortOrder` and `panelOrder` setting key |

**Section sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [AppSettingsModel.swift:200-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L200-L443)
- [PanelSession.swift:1066-1081](file://Kaname/Core/Engine/PanelSession.swift#L1066-L1081)

## Conclusion

The panel's selection, execution, grouping, and disabled-row behaviour form a layered design where pure, testable decisions sit alongside the live engine. `PanelSelection` answers "what is selected now" explicitly rather than clamping, preserving the who-key promise that a narrowed-to-one row is immediately runnable. `RowKeyRouter` centralises the run-versus-copy precedence and the narrow-list nuance so statement order cannot become a hidden dependency. `MenuContentPolicy` makes the distinction between commands and data explicit with name, size, and shortcut-sample heuristics, keeping deeply nested data menus out of the panel. `PanelSections` composes the three non-interleaved sources deterministically, and `DisabledNoticeGate` together with `RunFailureNotice` ensures disabled rows and failures speak exactly once per interval with the correct human-readable reason. Finally, `PopupGate` and `ScanRequestGate` keep the panel closed when appropriate and prevent obsolete scans from blocking valuable work, while `SettingsStore` provides a single debounced writer for every setting key with documented defaults and edge-case handling.

[No sources needed since this section summarizes without analyzing specific files]