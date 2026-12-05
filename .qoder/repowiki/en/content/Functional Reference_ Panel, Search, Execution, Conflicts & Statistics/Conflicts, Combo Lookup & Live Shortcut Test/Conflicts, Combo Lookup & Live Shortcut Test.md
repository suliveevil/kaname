# Conflicts, Combo Lookup & Live Shortcut Test

<cite>
**Referenced Files in This Document**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift)
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)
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

The Settings → Conflicts tab answers one question: *when two things claim the same shortcut, what actually happens?* Three cooperating pieces provide the answer. First, **conflict detection** scans both the frontmost application's menu bar and a set of "external" bindings (macOS system hotkeys plus third-party tool config files), groups them by chord, and labels each group as a `ConflictCategory`. Second, the **combo lookup** answers "what uses ⌘⇧4?" even for chords nobody else claims, returning `.free` rather than nothing. Third, the **live shortcut test** presses a real key with two passive listeners and turns what it observes into a `LiveTestVerdict` — confirmed, informative, or inconclusive — because config files can only guess who wins while a real press cannot lie about where the event went.

## Project Structure

The three concerns live in separate layers so that none depends on the others more tightly than necessary. Detection and classification are pure value logic under `Core/Pure`; they are run off the main thread and never touch AppKit. Persistence lives under `Core/Services`. The engine coordination layer (`Core/Engine`) and input layer (`Core/Input`) bridge UI events, workspace notifications, and event taps into the pure state machine. Config scanning is a family of scanners under `Core/Pure` driven by a central dispatcher keyed by `ConfigTool`, whose entries enumerate search paths and an event-stack layer.

```mermaid
graph TB
    subgraph "Pure Value Layer"
        CD["ConflictDetector<br/>classifies combos"]
        CL["ComboLookup<br/>answers owner-or-free"]
        LTV["LiveTestVerdict<br/>evaluates observation"]
        STS["ShortcutTestSession<br/>state machine"]
        SL["ShortcutLayer<br/>event stack order"]
        CT["ConfigTool<br/>tool name + layer"]
        BFI["BindingItem<br/>one discoverable binding"]
        CFS["ConfigFileScanner<br/>parses external configs"]
    end

    subgraph "Service Layer"
        CC["ConflictCenter<br/>scan lifecycle"]
        KC["ConflictCache<br/>conflicts-cache.json"]
    end

    subgraph "Engine & Input"
        LTC["LiveTestCoordinator<br/>polling coordinator"]
        LT["ShortcutTester<br/>two listen-only taps"]
        CS["CatalogCoordinator<br/>config scan trigger"]
    end

    CD --> SL
    CD --> BFI
    CL --> BFI
    LTV --> STS
    LTC --> LT
    LTS --> STS
    CS --> CFS
    CFS --> CT
    CC --> CD
    CC --> KC
    CC --> CS
    LT --> STS
```

**Diagram sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)

**Section sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

## Core Components

A small number of value types carry all the meaning of this subsystem. Understanding their relationships is the key to reading every screen in the Conflicts tab and every line of a live-test result.

| Type | Role | Where It Lives | Notes |
|------|------|----------------|-------|
| `BindingItem` | One discoverable shortcut, from any source | `BindingItem.swift` | Carries `id`, `chord`, `title`, `group`, `source`, `appBundleID`, `configTool`, `usageKey` |
| `BindingConflict` | A chord claimed by more than one entry | `ConflictDetector.swift` | `category` and `verdict` are derived from `items`, not stored |
| `ConflictCategory` | What kind of clash it is, in display/menu order | `ConflictDetector.swift` | `menuOrder < systemShadow < toolShadow < toolSelfOverlap < systemVsSystem < systemVsTool < toolVsTool` |
| `LayerVerdict` | Who most likely receives the combo | `ConflictDetector.swift` | `winner(itemID,layer)` / `tied(itemIDs,layer)` / `menuOrder` |
| `ShortcutLayer` | Position in the macOS event stack | `ShortcutLayer.swift` | `driver < eventTap < system < globalHotKey < otherGlobal < menuItem` |
| `ConfigTool` | Named external scanner and its layer | `ConfigTool.swift` | karabiner, skhd, keyboardMaestro, betterTouchTool, hammerspoon, alfred |
| `ComboLookup.Answer` | owner-or-free result for a chord | `ComboLookup.swift` | `.free(chord)` or `.claimed(chord, owners:)` |
| `LiveTestObservation` | What one real keypress did | `LiveTestVerdict.swift` | `chord`, `reachedTail`, `activated*`, `frontmost*` |
| `LiveTestVerdict` | Plain-language verdict from one observation | `LiveTestVerdict.swift` | `swallowedByTap`, `reachedApp`, `unregisteredApp`, `survivedUnclaimed`, `rewritten`, `nothingSeen` |
| `ShortcutTestState` | State of the session machine | `ShortcutTestSession.swift` | `idle`, `unavailable(String)`, `listening(secondsRemaining:)`, `finished(LiveTestObservation?)` |
| `TapHealth` | Backoff-and-give-up policy for disabled taps | `TapHealth.swift` | one re-enable budget, then teardown |
| `TapDiagnostics` | Diagnostic payload for a disabled tap | `TapDiagnostics.swift` | `attempt`, `trusted`, `enabled`, `stoodForMilliseconds` |

**Section sources**
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [LiveTestVerdict.swift:1-120](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L120)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Architecture Overview

The data flow has four distinct stages: discovery, grouping and classification, persistence, and live verification. Each stage is independently testable because the intermediate shapes are pure values.

```mermaid
flowchart LR
    A["External scanners<br/>Karabiner / skhd /<br/>Hammerspoon / Alfred /<br/>Keyboard Maestro / BetterTouchTool"] --> B["ConfigFileScanner.scan()"]
    C["Frontmost app catalog<br/>via CatalogLoader"] --> D["ConflictDetector.conflicts()"]
    B --> D
    D --> E["Group by chord.cacheKey<br/>deduplicate identical rows"]
    E --> F["Classify: ConflictCategory.classify()"]
    F --> G["Resolve: LayerVerdict.evaluate()"]
    G --> H["ConflictCenter.publishIfDue()<br/>throttled to 1/s"]
    H --> I["ConflictCache.save()<br/>conflicts-cache.json"]
    J["User picks chord<br/>and presses it"] --> K["ShortcutTester<br/>head tap + tail tap"]
    K --> L["ShortcutTestSession<br/>keyAtHead / keyAtTail / appActivated / settle"]
    L --> M["LiveTestVerdict.evaluate()"]
    M --> N["UI: headline + summary + TapDiagnostics"]
```

**Diagram sources**
- [ConfigFileScanner.swift:70-120](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L120)
- [ConflictDetector.swift:240-321](file://Kaname/Core/Pure/ConflictDetector.swift#L240-L321)
- [ConflictCenter.swift:90-170](file://Kaname/Core/Engine/ConflictCenter.swift#L90-L170)
- [ShortcutTester.swift:60-120](file://Kaname/Core/Input/ShortcutTester.swift#L60-L120)
- [ShortcutTestSession.swift:80-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L80-L200)
- [LiveTestVerdict.swift:70-120](file://Kaname/Core/Pure/LiveTestVerdict.swift#L70-L120)

## Detailed Component Analysis

### Classification: `ConflictDetector.classify(items)`

`ConflictCategory` answers "which two things want this combo." It is deliberately described by *pairing* rather than severity, because the pairing tells the user where to go: a macOS vs. menu-item clash belongs in System Settings; a tool vs. menu-item clash belongs in that tool's config; two always-on sources belong to whichever side sits lower in the stack, or to registration order.

The classify algorithm works as follows:

1. Compute `ShortcutLayer.classify(item)` for every item.
2. Collect all layers where `isAlwaysOn` is true (everything except `menuItem`).
3. If no always-on layer is present, return `.menuOrder` — only app menus are involved, and macOS decides by walking the frontmost app's menu.
4. Split the always-on items into system-count and tool-count.
5. If exactly one always-on item is present, return `.systemShadow` when it is the system layer, otherwise `.toolShadow`.
6. Otherwise, if every always-on item comes from the same tool, return `.toolSelfOverlap` (a single tool bound the same chord twice).
7. If there are zero tools left, return `.systemVsSystem`.
8. If there are zero systems left, return `.toolVsTool`.
9. Otherwise return `.systemVsTool`.

The six categories appear in this menu order because `rawValue` is ordered, and `isRealConflict` simply excludes `.menuOrder` while `isAlwaysOnPair` covers `.toolSelfOverlap` onward.

#### Worked example for each category

| Scenario | Always-on layers | Resulting category | Why |
|----------|------------------|--------------------|-----|
| Two menu items in the same app both say ⌘N (e.g. "New" and "New Window") | none | `menuOrder` | No always-on layer; macOS walks the app's menu |
| macOS Spotlight ⌘Space blocks an app menu item | one `system` item | `systemShadow` | Exactly one always-on side, and it is the system layer |
| Karabiner swallows ⌘W while Safari offers "Close Tab" | one `otherGlobal` item | `toolShadow` | Exactly one always-on side, and it is a tool |
| Keyboard Maestro binds ⌘G twice | two items from one tool | `toolSelfOverlap` | All always-on items share the same tool |
| Two macOS shortcuts compete (Spotlight and Mission Control) | two `system` items | `systemVsSystem` | Zero tools, more than one system |
| Two installed tools compete (skhd and BetterTouchTool) | two non-system items | `toolVsTool` | Zero systems, more than one tool |
| Karabiner and Hammerspoon both want ⌘X | one driver, one globalHotKey | `systemVsTool` | Both sides present |

#### The important caveat: categories are not severities

This is the single most common misunderstanding. `ConflictCategory` names *who is involved*, not *how bad it is*. When two registered owners of different types collide, the label describes the pair. But when two **registered owners of the same type** collide — most often two rules from the same tool, or two system shortcuts — there is genuinely a **tied** situation. In that case `LayerVerdict.evaluate` returns `.tied(itemIDs: [...], layer: ...)`, and the winner is decided by registration order, which is not recorded anywhere on disk.

`LayerVerdict` itself models this honestly:

- `.winner(itemID, layer)` — one binding sits strictly lower than every other, so it wins cleanly.
- `.tied(itemIDs, layer)` — several bindings share the lowest layer; registration order decides.
- `.menuOrder` — every binding is a menu item, so macOS matches in menu order and the frontmost app is the only one playing.

`LayerVerdict.winningItemID` is therefore optional: it yields `nil` for ties and for menu-order cases, which is exactly the signal the UI should use to say "we cannot be sure".

```mermaid
flowchart TD
    Start(["LayerVerdict.evaluate(items)"]) --> Empty{"Any items?"}
    Empty -->|No| Nil["Return nil"]
    Empty -->|Yes| Classify["Classify each item into ShortcutLayer"]
    Classify --> Lowest["Find minimum layer"]
    Lowest --> MenuOnly{"Lowest layer is menuItem?"}
    MenuOnly -->|Yes| MO["Return .menuOrder"]
    MenuOnly -->|No| Contenders["Filter items at lowest layer"]
    Contenders --> Count{"Exactly one contender?"}
    Count -->|Yes| Winner["Return .winner(itemID, layer)"]
    Count -->|No| Tied["Return .tied(itemIDs, layer)"]
```

**Diagram sources**
- [ConflictDetector.swift:22-75](file://Kaname/Core/Pure/ConflictDetector.swift#L22-L75)

**Section sources**
- [ConflictDetector.swift:76-199](file://Kaname/Core/Pure/ConflictDetector.swift#L76-L199)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

### Verdict and layer resolution chain through `ConflictCenter`

`ConflictCenter` is the `@MainActor` orchestrator. It does not compute conflicts itself; it delegates to the nonisolated `ConflictDetector.detectConflicts(in:externals:)` running on a detached utility task, which calls `ConflictDetector.conflicts(in:items, external:externals)`.

The chain is:

1. `rescan()` collects `externalBindings = state.systemBindings + state.configBindings`.
2. For every running app (excluding Kaname itself), it loads the catalog via `catalogLoader.load(...)` and calls `detectConflicts(in:loaded.items, externals:externalBindings)`.
3. Results are accumulated in a `CrossAppConflictBuilder` and published at most once per second via `publishIfDue`, to avoid redrawing hundreds of cards sixteen times over.
4. On completion, the outcome is written to `state.crossAppScanState`, and if fully successful it is persisted through `ConflictCache.save(...)`.
5. `prepare()` first calls `loadCached()`, which reads `conflicts-cache.json` only if `crossAppConflicts` is empty.

Persistence format is deliberately minimal. Only `chordKey` and the raw `items` array are stored, because `category` and `verdict` are recomputed on load from `items`. The payload includes `schemaVersion` so an outdated file is discarded, and `scannedAt`. The file URL is exposed as `ConflictCache.fileURL` via `JsonFileStore(fileName: "conflicts-cache.json")`.

```mermaid
sequenceDiagram
    participant UI as "Settings Conflicts page"
    participant CC as "ConflictCenter"
    participant Task as "detached utility task"
    participant CD as "ConflictDetector"
    participant Loader as "CatalogLoader"
    participant Cache as "ConflictCache"

    UI->>CC: prepare()
    CC->>CC: loadCached()
    alt Cache exists and schema matches
        CC->>Cache: load()
        Cache-->>CC: ConflictCachePayload
        CC->>CC: map to BindingConflict.scoped(to:)
    else No cache or wrong schema
        CC->>CC: rescan()
    end
    CC->>Task: run detectConflicts(in: appItems, externals: externalBindings)
    Task->>CD: ConflictDetector.conflicts(in:externals)
    CD->>Loader: load(app, query)
    Loader-->>CD: [BindingItem]
    CD-->>Task: [BindingConflict]
    Task-->>CC: publishIfDue(sorted())
    CC->>CC: throttle to 1 publish/s
    CC->>Cache: save(conflicts, scannedAt)
    CC->>UI: state.crossAppConflicts updated
```

**Diagram sources**
- [ConflictCenter.swift:60-170](file://Kaname/Core/Engine/ConflictCenter.swift#L60-L170)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [ConflictDetector.swift:240-321](file://Kaname/Core/Pure/ConflictDetector.swift#L240-L321)

**Section sources**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)

### Config-tool scanning

`ConfigFileScanner.scan(homeDirectory:tools:)` iterates `ConfigTool.allCases` (or a supplied subset) and dispatches to each tool's dedicated scanner. Every tool contributes `ConfigBinding { chord, title }` values, which `item(_:tool:)` converts into a `BindingItem` with `source: .configFile`, `isEnabled: true`, and the tool attached as `configTool`. That `configTool` field is what ultimately drives `ShortcutLayer.classify(_:)`:

- `karabiner` → `driver` (virtual HID driver, beats everything macOS does)
- `skhd` / `betterTouchTool` / `keyboardMaestro` → `eventTap` (CGEvent taps)
- `hammerspoon` / `alfred` → `globalHotKey` (Carbon global hotkeys)

Because these layers sit below `system` and far below `menuItem`, a conflict between a tool and a menu item is classified correctly rather than collapsing to the generic "system beats menu" story.

Each tool enumerates relative search paths in `ConfigTool.relativeSearchPaths`; a missing file simply produces an empty list. Scanning is gated by the `scanConfigFiles` setting. `CatalogCoordinator.scanConfigFiles()` checks `state.settings.scanConfigFiles` and either runs `ConfigFileScanner.scan()` or returns an empty `ConfigScanResult`, then applies the result into `state.configBindings` and publishes a change only if the enabled state differs from before. The setting key is `scanConfigFiles` inside `AppSettingsSnapshot`, and the panel also exposes `showConfigToolsInPanel` for display purposes. The `karabinerPanelSignalEnabled` toggle writes Karabiner's `kaname_panel` variable while the panel is open, letting a rule tested with `variable_if` stand down.

```mermaid
flowchart TD
    S["CatalogCoordinator.scanConfigFiles()"] --> Check{"settings.scanConfigFiles"}
    Check -->|false| Empty["Return ConfigScanResult()"]
    Check -->|true| Scan["ConfigFileScanner.scan()"]
    Scan --> Loop["for each ConfigTool in tools"]
    Loop --> Bind["bindings(for:tool:) dispatch"]
    Bind --> K["KarabinerScanner.scan"]
    Bind --> S2["SkhdScanner.scan"]
    Bind --> KM["KeyboardMaestroScanner.scan"]
    Bind --> BTB["BetterTouchToolScanner.scan"]
    Bind --> H["HammerspoonScanner.scan"]
    Bind --> A["AlfredScanner.scan"]
    K --> Item["item(binding, tool): BindingItem"]
    S2 --> Item
    KM --> Item
    BTB --> Item
    H --> Item
    A --> Item
    Item --> Result["ConfigScanResult.items + counts"]
```

**Diagram sources**
- [ConfigFileScanner.swift:70-120](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L120)
- [ConfigTool.swift:40-69](file://Kaname/Core/Pure/ConfigTool.swift#L40-L69)
- [ShortcutLayer.swift:50-60](file://Kaname/Core/Pure/ShortcutLayer.swift#L50-L60)

**Section sources**
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [AppSettingsModel.swift:230-250](file://Kaname/Core/Pure/AppSettingsModel.swift#L230-L250)

### Combo lookup: owner-or-free

`ComboLookup.answer(forQuery:in:)` is intentionally stricter than search. Its purpose is to answer "what uses ⌘⇧4?" without forcing the user into a conflict list that only shows combos claimed by *two* things. A lone owner used to return an empty list, which read as "not scanned" rather than "nobody else wants this". Returning `.free(chord)` makes the silence meaningful.

The lookup path is:

1. `ComboQuery.chord(from:)` parses the string, normalising glyphs (`⌘`,`⌥`,`⇧`,`⌃`,`+`) into spaces so "⌥⌘t" and "cmd+t" split identically to "opt cmd t".
2. Tokens are validated: every token must resolve to a modifier or a key name, there must be exactly one key, and there must be at least one modifier. A bare "t" or "safari" returns `nil`.
3. On success, `answer(for:in:)` runs `owners(of:chord:in:)`, which filters by `chord.cacheKey` and deduplicates by `item.id`.
4. Empty owners → `.free(chord)`. Non-empty → `.claimed(chord, owners:)`.
5. `ComboQuery.modifier(forWord:)` accepts "cmd"/"command", "opt"/"option"/"alt", "shift", "ctrl"/"control".
6. `ComboQuery.key(forWord:)` accepts alias words ("escape"→"esc", "enter"→"return", "backspace"/"del"/"delete"→"delete", "pageup", "pagedown") and any token produced by `KeyMapper.token(forKeyCode:)` for codes 0–127.

Why free is preferred over reporting nothing: a free result is still a result. The UI can show "this combo is free — nobody else claims it" and let the user proceed confidently, rather than presenting an ambiguous empty state. `ComboLookup.Answer` is `Equatable`, so tests can assert on it directly.

```mermaid
flowchart TD
    Q["ComboQuery.chord(from:)"] --> Glyph["Normalise glyphs to spaces"]
    Glyph --> Parse["Split tokens"]
    Parse --> Mod{"Modifier token?"}
    Mod -->|Yes| AddMod["Add to modifiers set"]
    Mod -->|No| KeyCheck{"Known key word?"}
    KeyCheck -->|Yes| AddKey["Set key"]
    KeyCheck -->|No| Fail["Return nil"]
    AddMod --> NextTok["Next token"]
    AddKey --> NextTok
    NextTok --> Done{"Exactly one key<br/>and at least one modifier?"}
    Done -->|No| Fail
    Done -->|Yes| OK["Return KeyChord.combo(modifiers,key)"]
    OK --> Owners["ComboLookup.owners(of:in:)<br/>filter by cacheKey, dedup by id"]
    Owners --> Free{"Owners empty?"}
    Free -->|Yes| AnswerFree[".free(chord)"]
    Free -->|No| AnswerClaimed[".claimed(chord, owners:)"]
```

**Diagram sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

### Live shortcut test

The live test is the counterpart to `LayerVerdict`, which reasons purely from configuration. A real keypress settles questions a config file cannot.

The tap strategy is the crux of the design: macOS keeps event taps in an ordered chain, and a tap that claims a key stops it dead. So one listener goes at the **head** of the chain (ahead of everyone) and another at the **tail** (behind everyone). If the head hears the key but the tail never does, some other app's tap consumed it in between. This is a fact rather than an inference, and it is the one thing config files can never tell us. Both taps are **listen-only**, so Kaname cannot change or swallow a key while measuring.

`ShortcutTester.start(for:)` performs the full setup: `teardown()` anything previous, calls `machine.begin(chord:permissionGranted:)`, installs taps, enables activation watching, steps aside (restoring focus to the previously frontmost app so Kaname itself never spoils the result), and starts the countdown. `startCountdown()` polls every second until the window closes, calling `machine.tick(remaining:)`. When `keyAtHead` fires for a modifier combination with a pending press, the countdown is cancelled and a settle task waits `settleNanoseconds` (600 ms) — enough for the tail tap to fire and for an app that reacts to the hotkey to come forward. `keyAtTail` records `reachedTail = true`, and `appActivated` records the activating app, ignoring activations that match the frontmost app before the press or Kaname itself.

`ShortcutTestSession` owns all decision logic. Its states are `idle`, `unavailable(reason)`, `listening(secondsRemaining:)`, and `finished(observation?)`. The public API exposes `begin(chord:permissionGranted:)`, `abortTapsUnavailable()`, `cancel()`, `tick(remaining:)`, `keyAtHead(...)`, `keyAtTail(...)`, `appActivated(...)`, `settle()`, and `verdict(for:items:ownerNameForBundleID:)`.

`LiveTestVerdict.evaluate(...)` turns the observation against expected chord and known items:

1. Missing observation → `.nothingSeen`.
2. Chord mismatch → `.rewritten(expected, observed)` using `KeyFormatter.render(style:.symbols)`.
3. Build the candidate list of tools that hook `.eventTap` with this combo.
4. If the key did not reach the tail → `.swallowedByTap(candidates:)`.
5. If an app came to the front and matches a known item → `.reachedApp(itemID, ownerName, cameToFront:)`.
6. If an app came to the front but has no record → `.unregisteredApp(name:)`.
7. If the already-frontmost app matches a `.menu` item → `.reachedApp(itemID, ownerName, cameToFront: false)`.
8. Otherwise → `.survivedUnclaimed(ruledOut:)`.

Tone mapping is intentional:

| Verdict | Tone | Meaning |
|---------|------|---------|
| `swallowedByTap` with one candidate | `confirmed` | We watched one tool take it |
| `swallowedByTap` with many candidates | `informative` | One of several tools took it |
| `reachedApp` with `cameToFront == true` | `confirmed` | We saw the app come to front |
| `reachedApp` with `cameToFront == false` | `informative` | It was already frontmost |
| `unregisteredApp`, `rewritten` | `informative` | We learned something real but short of proof |
| `survivedUnclaimed`, `nothingSeen` | `inconclusive` | The key vanished somewhere unobservable |

`TapDiagnostics` carries the diagnostic payload shown alongside results: `trigger` (timeout or userInput), `attempt`, `trusted`, `enabled`, `stoodForMilliseconds`, and the `TapRecovery` decision. `detail` formats the measured fields; `line` appends the recovery description.

`TapHealth` implements the backoff policy: `backoff = [0]`, `recoveryWindow = 60 s`, `giveUpAfter = backoff.count + 1`. `recordDisable(trusted:now:)` refuses recovery when the process lost Accessibility, counts disables, looks up the delay index, and returns `.reEnable(after:)` only while the index is within bounds — otherwise `.tearDown`. `recordEvent(now:)` resets the consecutive-disable counter only when `now - lastDisableAt >= recoveryWindow`, because events arriving earlier than that are just the trickle of a stalling stream, not evidence the callback runs. `reset()` clears everything for a fresh tap.

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> listening : begin(chord, permissionGranted:true)
    idle --> unavailable : begin(permissionGranted:false)
    listening --> listening : tick(remaining--)
    listening --> finished : keyAtHead(key with modifier) then settle()
    listening --> finished(nil) : tick reaches 0
    finished --> idle : cancel()
    unavailable --> idle : cancel()
```

**Diagram sources**
- [ShortcutTestSession.swift:1-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L200)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)

**Section sources**
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Dependency Analysis

The dependency graph is layered by design. Pure value types depend on nothing in the project beyond `Foundation`. Engine and input types depend on those values and on AppKit. Services depend on neither.

```mermaid
graph LR
    Foundation["Foundation"]
    AppKit["AppKit"]
    BFI["BindingItem"]
    CT["ConfigTool"]
    SL["ShortcutLayer"]
    CD["ConflictDetector"]
    CL["ComboLookup"]
    CFS["ConfigFileScanner"]
    STS["ShortcutTestSession"]
    LTV["LiveTestVerdict"]
    TH["TapHealth"]
    TD["TapDiagnostics"]
    CC["ConflictCenter"]
    KC["ConflictCache"]
    LTC["LiveTestCoordinator"]
    LT["ShortcutTester"]
    CS["CatalogCoordinator"]

    Foundation --> BFI
    Foundation --> CT
    Foundation --> SL
    Foundation --> CD
    Foundation --> CL
    Foundation --> CFS
    Foundation --> STS
    Foundation --> LTV
    Foundation --> TH
    Foundation --> TD
    BFI --> CT
    SL --> BFI
    CT --> SL
    CFS --> BFI
    CFS --> CT
    CD --> BFI
    CD --> SL
    CL --> BFI
    LTV --> SL
    LT --> AppKit
    LT --> STS
    LTC --> LT
    CC --> CD
    CC --> KC
    CS --> CFS
```

**Diagram sources**
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)

## Performance Considerations

Several deliberate choices keep the Conflicts page responsive during expensive work:

- **Off-main-thread detection.** `detectConflicts(in:externals:)` runs on a detached utility task, so the AX walk over every running app never blocks the UI thread.
- **Throttled publishing.** `publishIfDue` limits redraws to one per second. Sixteen redraws of hundreds of cards would stall the Mac; throttling costs one property write per second instead.
- **Cached persistence.** `ConflictCache.load()` reads `conflicts-cache.json` once at launch. Scanning fifteen apps every visit made the page feel like it was hanging; the cached file makes it instant. The cache is only rewritten on a complete, user-initiated scan.
- **Minimal serialisation.** `CachedConflict` stores only `chordKey` and `items`; `category` and `verdict` are recomputed, so the payload cannot drift out of step with its items.
- **Small config files.** `ConfigFileScanner.maxConfigBytes = 50 MB` protects against corrupted files or symlinks to large targets becoming unbounded allocations.
- **One-retry test taps.** `ShortcutTester.reenableTaps()` retries disabled test taps only once. A tap that keeps timing out has callbacks that do not run; re-enabling it forever would keep asking the system for the same service. After one retry the taps are removed and the test reports the honest verdict instead of silently listening to nothing.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

Taps swallowed by the framework, taps lost to another application, permission changes, and Karabiner variable interference are the four most common failure modes. The logs use consistent tags you can grep.

**Taps swallowed by the framework.** A `swallowedByTap(candidates:)` verdict means the key reached the head tap but never reached the tail. The `candidates` array lists the tools that hook `.eventTap` with this combo. If it contains one entry, the tone is `confirmed`; if multiple, `informative`. Look for `[tap] event tap disabled by the system` lines, which carry the `TapDiagnostics` payload: `attempt`, `trusted`, `enabled`, and `stoodForMilliseconds`. When `stand_for` is very small after an enable, the events never reached the callback — the tap was disabled again before it could serve. `TapHealth.recordEvent` ignores events arriving before `recoveryWindow` (60 s) after a disable, precisely because those are the trickle of a stalling stream rather than evidence the callback runs.

**Taps lost to another application.** When the head hears the key but the tail does not, another app's tap may have consumed it. `swallowedByTap` lists every tool hooked at `.eventTap` with the combo as candidates; if the list is empty, the consumer was not among Kaname's known tools. Check whether the competing tool is running, and whether it was toggled off via `scanConfigFiles`. The `rewritten(expected,observed)` verdict indicates what reached macOS was not the combo under test — something rewrote it below the OS — and its `summarySecondArgument` is the observed chord rendered with symbols.

**Permission changes.** `TapHealth.recordDisable(trusted:...)` returns `.tearDown` immediately when the process has lost Accessibility, because a tap that lost the permission that created it can never answer `tapEnable`. `shortcut tester.start(countDown:)` gates session start on `PermissionCenter.hasAccessibility`, and `ShortcutTestSession.begin(chord:permissionGranted:)` lands on `.unavailable(...)` with the translated reason when the grant is missing. Also check secure input: password fields and login windows hide key events from every app, including Kaname. Log tag `[perm] secure input` identifies this; it is not a Kaname bug.

**Karabiner variable interference.** Karabiner rewrites the keyboard below Kaname's event tap, so a rule bound to the trigger key fires first and the panel receives the rule's result rather than the physical key. The fix is the `kaname_panel` variable. When `karabinerPanelSignalEnabled` is on (the default), Kaname writes this variable on every panel show and hide; add `conditions: [{"type":"variable_unless","name":"kaname_panel","value":1}]` to the triggering rule so it applies only while the panel is closed. `[settings]` logs `Karabiner panel signal not sent: …` once if the write fails or the CLI is missing. The full explanation, with the JSON, is in [FAQ.md](https://github.com/suliveevil/kaname/blob/main/docs/en/FAQ.md).

| Symptom | Grep tag | What the line tells you |
|---------|----------|-------------------------|
| Menu bar icon gone | `[ui]` | `menu bar item on screen at x=…` or `lost (…); rebuilding it` |
| Nothing happens at all | `[tap]` | `event tap installed` vs. `failed`; `disabled by the system` |
| Shortcuts dead after a password field | `[perm] secure input` | The OS hides key events while secure input is on |
| "It worked yesterday" | `[perm] accessibility` | The grant was revoked, usually by reinstalling under a new signature |
| Panel empty / built-in | `[scan]` | `state=noMenus`, `state=permissionDenied`, `menu-bar attribute missing`, `truncated at maxItems` |
| Panel shows "last scan" | `[scan] menu bar unreadable` | `menu-bar attribute missing` plus `standing in a scan from <n>s ago` |
| Panel slow every time | `[scan] cache-miss` | Why the disk cache did not answer |
| Menu item does nothing | `[inject]` | `ax-press failed err=<AXError>` plus whether a chord replay was available |
| Run key does nothing | `[run]` | `no row selected`, or the executed menu item and where it went |
| Settings reverted after restart | `storage` | `could not write settings.json: …` |

Diagnostics archive location: **Settings → General → Diagnostics → Export diagnostics archive…**. Daily logs live at `~/Library/Application Support/Kaname/logs/kaname-YYYY-MM-DD.log`, crash reports at `~/Library/Application Support/Kaname/crash/kaname-crash-<date>-<kind>.json`, the last 30 user actions at `~/Library/Application Support/Kaname/logs/last-actions.json`, and the session sentinel at `~/Library/Application Support/Kaname/logs/session.active`. Open the folder from **Settings → General → Diagnostics → Open log folder**, or run the equivalent shell command from the troubleshooting guide.

**Section sources**
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [ShortcutTester.swift:120-200](file://Kaname/Core/Input/ShortcutTester.swift#L120-L200)
- [AppSettingsModel.swift:234-250](file://Kaname/Core/Pure/AppSettingsModel.swift#L234-L250)
- [TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

## Conclusion

The Conflicts, Combo Lookup, and live shortcut test features form a coherent picture: classification names the *pairing* of conflicting parties (`ConflictCategory`), layer resolution guesses the winner when geometry alone cannot decide (`LayerVerdict`), combo lookup guarantees an answer even for solo owners (`ComboLookup.Answer.free`), and the live test verifies the real behaviour with two passive listeners that cannot interfere with the key being measured (`ShortcutTester` + `ShortcutTestSession` + `LiveTestVerdict`). External scanners feed `BindingItem` rows through `ConfigFileScanner`, scoped by `ConfigTool` and toggled by `scanConfigFiles`, so the conflict analysis includes whatever third-party keyboard tools the user has configured. All persistent state — `conflicts-cache.json` — is minimal and schema-versioned so upgrades never break the stored scan. The most frequent real-world problems map cleanly onto the logged tags, and `TapDiagnostics` plus `TapHealth` together explain why a disabled tap should sometimes be torn down rather than retried.

[No sources needed since this section summarizes without analyzing specific files]