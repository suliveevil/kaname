# Adding a New Scanner

<cite>
**Referenced Files in This Document**
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift)
- [SettingsView.swift](file://Kaname/UI/Settings/SettingsView.swift)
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

This document explains how to add support for one more external configuration scanner to Kaname — that is, an application that keeps its global hotkeys inside config files rather than registering them through the Accessibility menu API. The project already ships six scanners (Karabiner-Elements, skhd, Keyboard Maestro, BetterTouchTool, Hammerspoon, Alfred), and a new scanner must follow exactly the same shape so it participates automatically in scanning, conflict detection, settings toggles, and display.

The key idea behind every existing scanner: **a pure parser plus a file finder**. A `static func scan(homeDirectory: FileManager: ) -> [ConfigBinding]` locates the file on disk; the parsing logic lives in a separate method or module so it can be tested against text fixtures instead of a real user home directory. This split is what makes the parsers testable without depending on any specific tool being installed.

A third-party config scanner matters because those tools hook the keyboard *below* where an app's menu lives, meaning they can swallow a key before the frontmost app ever sees it. Without scanning their config files, the conflict list can only say "two things want ⌘⇧4"; with them, Kaname can also report "⌘⇧4 will never reach Safari."

[No sources needed since this section provides general guidance]

## Project Structure

Scanners live under `Kaname/Core/Pure/`. Each scanner is declared as a `nonisolated enum`, which keeps it free of MainActor isolation while allowing static entry points that the rest of the engine calls during scans. The shared infrastructure sits beside them in the same folder.

```mermaid
graph TB
    subgraph "Kaname/Core/Pure"
        ConfigFileScanner["ConfigFileScanner<br/>shared I/O + parsing helpers"]
        ConfigTool["ConfigTool<br/>identity + search paths + layer"]
        BindingItem["BindingItem<br/>display model"]
        KeyChord["KeyChord<br/>modifiers + token normalisation"]
        AlfredScanner["AlfredScanner"]
        KarabinerScanner["KarabinerScanner"]
        SkhdScanner["SkhdScanner"]
        KeyboardMaestroScanner["KeyboardMaestroScanner"]
        BetterTouchToolScanner["BetterTouchToolScanner"]
        HammerspoonScanner["HammerspoonScanner"]
    end
    subgraph "Kaname/Core/Engine"
        CatalogCoordinator["CatalogCoordinator"]
    end
    subgraph "Kaname/Core/Pure"
        AppSettingsModel["AppSettingsModel"]
    end
    ConfigFileScanner --> BindingItem
    ConfigFileScanner --> ConfigTool
    ConfigFileScanner --> KeyChord
    AlfredScanner --> ConfigFileScanner
    KarabinerScanner --> ConfigFileScanner
    SkhdScanner --> ConfigFileScanner
    KeyboardMaestroScanner --> ConfigFileScanner
    BetterTouchToolScanner --> ConfigFileScanner
    HammerspoonScanner --> ConfigFileScanner
    ConfigFileScanner --> CatalogCoordinator
    CatalogCoordinator --> AppSettingsModel
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

### Existing Scanners as Reference Examples

| Scanner | File | Data Format | Entry Point | Layer |
|---|---|---|---|---|
| Karabiner-Elements | `KarabinerScanner.swift` | JSON (`karabiner.json`) | `scan` / `bindings(fromJSON:)` | `.driver` |
| skhd | `SkhdScanner.swift` | Text (`skhdrc`) | `scan` / `bindings(from:)` | `.eventTap` |
| Keyboard Maestro | `KeyboardMaestroScanner.swift` | Plist | `scan` / `bindings(fromPlist:)` | `.eventTap` |
| BetterTouchTool | `BetterTouchToolScanner.swift` | SQLite Core Data store | `scan` / `bindings(from:)` | `.eventTap` |
| Hammerspoon | `HammerspoonScanner.swift` | Lua source (`init.lua`) | `scan` / `bindings(from:)` | `.globalHotKey` |
| Alfred | `AlfredScanner.swift` | Plist per workflow (`info.plist`) | `scan` / `bindings(fromWorkflow:)` | `.globalHotKey` |

All six are reachable through `ConfigFileScanner.bindings(for:homeDirectory:)`, which switches on the `ConfigTool` case.

**Section sources**
- [ConfigFileScanner.swift:96-113](file://Kaname/Core/Pure/ConfigFileScanner.swift#L96-L113)
- [ConfigTool.swift:7-69](file://Kaname/Core/Pure/ConfigTool.swift#L7-L69)

## Core Components

Three types govern everything a scanner produces. Understanding them before writing code is essential because they define the contract.

**`ConfigBinding`** — the minimal representation of one shortcut read from a config file. It carries only two fields: a `chord` (the normalised modifier set plus key token) and a human-readable `title`. It deliberately does not carry `id`, usage-key, or localisation rules, which belong to `BindingItem`. See the struct definition path.

**`BindingItem`** — the full display model used by panels, palettes, and the conflict list. Its initialiser computes `usageKey` and `id` from `configTool` when present, giving each config tool its own owner namespace even though it has no bundle ID. Two bindings from different tools that happen to use the same chord and title remain distinct rows.

**`ConfigTool`** — the stable identity consumed by settings toggles. It is a `CaseIterable` enum with an identifier, display name, `layer`, and relative search paths. Adding a new tool means adding a case here, which automatically enrolls the new scanner into iteration across `ConfigTool.allCases`.

**`KeyChord`** — the normalised chord representation. Modifiers are a `ModifierSet` following macOS order (Control, Option, Shift, Command), and the non-modifier part is a `KeyToken` whose raw value is lowercased for stability. The composer `KeyChord.combo(modifiers, token)` is what every scanner uses.

**Section sources**
- [ConfigFileScanner.swift:9-14](file://Kaname/Core/Pure/ConfigFileScanner.swift#L9-L14)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

## Architecture Overview

The scanning lifecycle flows from a settings toggle through the coordinator into a background task, then back onto the main actor to update state and rebuild UI.

```mermaid
sequenceDiagram
    participant User as "User in Settings"
    participant SettingsView as "SettingsView"
    participant Engine as "ShortcutEngine"
    participant Coordinator as "CatalogCoordinator"
    participant Scanner as "ConfigFileScanner"
    participant Tool as "NewScanner"

    User->>SettingsView: Toggle config scanning on/off
    SettingsView->>Engine: scanConfigFiles()
    Engine->>Coordinator: scanConfigFiles()
    Coordinator->>Coordinator: increment generation counter
    Coordinator->>Scanner: scan() [detached task, utility priority]
    Scanner->>Scanner: bind(for:) switch over ConfigTool
    Scanner->>Tool: scan(homeDirectory:)
    Tool-->>Scanner: [ConfigBinding]
    Scanner-->>Coordinator: ConfigScanResult
    Coordinator->>Coordinator: applyConfigScan(result)
    Coordinator->>Coordinator: recomputeConflicts + rebuildPanel + refreshSearch
    Coordinator-->>SettingsView: updated state on main actor
```

**Diagram sources**
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)
- [ConfigFileScanner.swift:96-113](file://Kaname/Core/Pure/ConfigFileScanner.swift#L96-L113)

The `CatalogCoordinator.scanConfigFiles()` method owns the generation counters and stale-result guards: a slow old scan cannot overwrite a newer result, and cancellation is checked at both the task level and the result level. The actual work runs detached at utility priority, and only a `Bool` crosses the boundary back to the main actor — keeping `self` out of the detached closure removes a data-race surface.

**Section sources**
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

## Detailed Component Analysis

### Step 1 — Choose Where to Place the Scanner File

Place a new file under `Kaname/Core/Pure/` alongside the other scanners, e.g. `YourToolScanner.swift`. There is no separate directory per tool; the convention is one top-level file per scanner. Keep the file self-contained except for imports into the shared helpers described below.

### Step 2 — Define the Required Public Surface

Every existing scanner exposes the same public surface:

- A `static func scan(homeDirectory: URL, fileManager: FileManager = .default) -> [ConfigBinding]` that finds the file and returns bindings.
- One or more `static func bindings(...)` methods accepting decoded data (text, JSON, plist, SQL rows) and returning `[ConfigBinding]`. These are the functions unit tests call directly.

The pattern used by the simpler scanners is to delegate file discovery to `ConfigFileScanner` and keep all grammar handling in the `bindings(_:)` method. Two representative shapes exist in the codebase:

- **Text-based scanners** (skhd, Hammerspoon) use `ConfigFileScanner.scanTextConfig(searchPaths:homeDirectory:parse:)`, which resolves the first existing path, reads it with the size cap, and hands the resulting string to the parser. This is the right shape for newline-delimited or source-code grammars.
- **Structured-data scanners** (Karabiner, Keyboard Maestro, Alfred, BetterTouchTool) call `ConfigFileScanner.firstExistingPath` and `readData` directly, then parse the bytes themselves, because formats like property lists, nested JSON, or a direct SQLite handle need custom handling.

The `bindings(from:)` family is what the test file exercises; never depend on disk access from tests.

**Section sources**
- [SkhdScanner.swift:18-29](file://Kaname/Core/Pure/SkhdScanner.swift#L18-L29)
- [KarabinerScanner.swift:18-36](file://Kaname/Core/Pure/KarabinerScanner.swift#L18-L36)
- [ConfigFileScanner.swift:158-172](file://Kaname/Core/Pure/ConfigFileScanner.swift#L158-L172)

### Step 3 — Normalise Shortcuts with the Shared Builders

Use `KeyChord.combo(modifiers, token)` to build chords, and obtain tokens through the shared lookup tables rather than ad-hoc strings:

- For named keys each scanner defines its own local map falling back to `ConfigFileScanner.token(forCharacter:)` for single characters. This is the correct approach: every tool spells names differently (Karabiner says `return_or_enter`, skhd says `return`), but single-character keys agree, so the shared table avoids five duplicate spellings of `"a"`.
- Modifier masks come from `CarbonModifierMask`, declared in `ConfigFileScanner.swift` so scanners stay free of `import Carbon`. Use `fromCocoaRawValue:` for mask values stored as raw Cocoa bits (Alfred, BetterTouchTool) and `fromCarbonMask:` for values passed directly to `RegisterEventHotKey` (Keyboard Maestro).
- Function keys should be resolved through `ConfigFileScanner.functionKeyNames`, which is merged into each scanner's own map using `{ current, _ in current }` precedence, guaranteeing a single source of truth for `f1`–`f20`.

Representing modifiers as a `ModifierSet` (an `OptionSet` following macOS canonical order) means conflicts match identically whether the input came from a live event or from a config file — there is no separate normalisation step between the two paths.

```mermaid
flowchart TD
    Start(["Bindings text"]) --> SplitLine["Split into lines"]
    SplitLine --> SkipEmpty{"Empty or comment?"}
    SkipEmpty -->|Yes| NextLine["Skip line"]
    SkipEmpty -->|No| ParseParts["Parse mod + key parts"]
    ParseParts --> TokenLookup{"Token valid?"}
    TokenLookup -->|No| NextLine
    TokenLookup -->|Yes| BuildChord["KeyChord.combo(modifiers, token)"]
    BuildChord --> Append["Append ConfigBinding"]
    Append --> NextLine
    NextLine --> End([Return bindings])
```

**Diagram sources**
- [SkhdScanner.swift:31-70](file://Kaname/Core/Pure/SkhdScanner.swift#L31-L70)

### Step 4 — Set `bundleID` Correctly

Config-tool bindings do not belong to any running application, so `appBundleID` is always `nil`. This is applied by the shared factory in `ConfigFileScanner.item(_:tool:)`, which builds the item with `appBundleID: nil` and sets `source` to `.configFile`. Consequently `BindingItem.makeUsageKey` falls back to the tool's `rawValue` for the owner component, which is what makes `item.id` begin with something like `"karabiner|"`.

If your scanner is application-scoped (like BetterTouchTool, which walks a parent chain to find an app container), pass the resolved bundle ID into the item builder rather than forcing `nil`. The rule is: if the shortcut fires globally, `appBundleID` is `nil`; if it fires only in one app, propagate the resolved ID.

**Section sources**
- [ConfigFileScanner.swift:125-135](file://Kaname/Core/Pure/ConfigFileScanner.swift#L125-L135)
- [BindingItem.swift:88-107](file://Kaname/Core/Pure/BindingItem.swift#L88-L107)

### Step 5 — Register the Scanner in the Catalog and Settings

Registration happens in three places.

**First, `ConfigTool`**: add a new case to the `ConfigTool` enum. Supply a display name for headings and a `layer` describing where the tool hooks the event stack. The `layer` drives ordering: `.driver` outranks `.eventTap`, which outranks `.globalHotKey`. Also supply `relativeSearchPaths` listing candidate locations relative to the home directory. Because `ConfigTool` is `CaseIterable`, this single addition pulls the scanner into `ConfigFileScanner.bindings(for:)` via the switch and into `ConfigFileScanner.scan(tools:)`'s iteration.

**Second, `ConfigFileScanner.bindings(for:homeDirectory:)`**: add a `case` that routes to your scanner's `scan(homeDirectory:fileManager:)` method. Add a matching `case` in `ConfigTool.layer` (if you changed it) and ensure `relativeSearchPaths` is populated.

**Third, the settings gate**: the global switch controlling whether any config file outside Kaname's own data folder is opened is `AppSettingsSnapshot.scanConfigFiles` (boolean, defaults `true`). When it is off, `CatalogCoordinator.applyConfigScan` short-circuits to an empty `ConfigScanResult`, so a brand-new scanner is effectively disabled until the user enables it. Display visibility of the tool cards is separately governed by `showConfigToolsInPanel` (defaults `false`) in the same snapshot; toggling either setting causes `ShortcutEngine` to call `scanConfigFiles()` again. The settings screen renders the controls in `SettingsView`.

```mermaid
stateDiagram-v2
    [*] --> Disabled : scanConfigFiles == false
    Disabled --> Enabled : user enables toggle
    Enabled --> Scanning : catalogCoordinator.scanConfigFiles()
    Scanning --> Applying : ConfigFileScanner.scan()
    Applying --> Idle : applyConfigScan updates state
    Idle --> Scanning : toggle changes or manual rescan
```

**Diagram sources**
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)
- [AppSettingsModel.swift:233-250](file://Kaname/Core/Pure/AppSettingsModel.swift#L233-L250)

**Section sources**
- [ConfigTool.swift:7-69](file://Kaname/Core/Pure/ConfigTool.swift#L7-L69)
- [ConfigFileScanner.swift:96-113](file://Kaname/Core/Pure/ConfigFileScanner.swift#L96-L113)
- [AppSettingsModel.swift:233-250](file://Kaname/Core/Pure/AppSettingsModel.swift#L233-L250)

### Step 6 — Add Unit Tests

Create a test file under `Tests/KanameCoreTests/` and import `@testable import KanameCore` so the non-public parsing internals of your scanner become accessible to tests. Follow the shape of `ConfigScannerTests.swift`:

- **Representative input → bindings output**: write assertions against parsed `ConfigBinding` objects — chord equality, modifier composition, and title selection. Prefer asserting on `chord` (a `KeyChord`) and `title`, not on `BindingItem`, since bindings are deliberately decoupled from the display model.
- **Error resilience on malformed data**: assert that corrupt JSON, invalid plist content, truncated files, and unknown field layouts produce empty binding arrays rather than throwing. Each existing scanner demonstrates this: Karabiner skips bare-key remaps, Alfred requires an assigned `hotstring`, Hammerspoon refuses to guess unresolvable modifier variables, and BetterTouchTool gives up silently on a schema it does not recognise.
- **Idempotency across repeated scans**: run your scanner twice over the same data and assert the second result equals the first. This guarantees no mutation of caller-supplied state and that the parser is purely functional.
- **Edge cases**: comments/mode blocks skipped, inactive/disabled entries dropped, missing optional fields, and bounds checks on integer key codes.

Because parsers accept text or decoded data rather than paths, tests instantiate fixtures directly and never touch `FileManager`.

**Section sources**
- [ConfigScannerTests.swift:1-314](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L1-L314)

### Step 7 — Update the Configuration Reference and Documentation

After the code changes, update the project documentation so the change remains discoverable. Relevant locations are under `docs/en/`. Add the new tool to the third-party config scanner list in the architecture reference, note its file location and hook layer, and describe the new scanner alongside the existing six. If the tool introduces settings behaviour beyond the shared `scanConfigFiles` gate, explain that explicitly.

[No sources needed since this section describes documentation maintenance]

## Dependency Analysis

The scanner subsystem is intentionally layered so that a new scanner depends only on the shared base, never on another scanner.

```mermaid
graph LR
    CatalogCoordinator --> ConfigFileScanner
    ConfigFileScanner --> ConfigTool
    ConfigFileScanner --> BindingItem
    ConfigFileScanner --> KeyChord
    ConfigFileScanner --> CarbonModifierMask
    KarabinerScanner --> ConfigFileScanner
    SkhdScanner --> ConfigFileScanner
    KeyboardMaestroScanner --> ConfigFileScanner
    BetterTouchToolScanner --> ConfigFileScanner
    HammerspoonScanner --> ConfigFileScanner
    AlfredScanner --> ConfigFileScanner
    AppSettingsModel --> ConfigTool
    SettingsView --> AppSettingsModel
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

Key properties of this layout:

- **Low coupling**: no scanner imports another scanner. Cross-scan shared data lives in `ConfigFileScanner` (`functionKeyNames`, `token(forCharacter:)`, `propertyList(from:)`, `jsonObject(from:)`, `maxConfigBytes`).
- **Single registration point**: `ConfigFileScanner.bindings(for:homeDirectory:)` is the only place routing `ConfigTool` to implementations, so adding a case here is the wiring step.
- **Stable identity**: `ConfigTool` acts as the key in `ConfigScanResult.counts`, so it is the natural holder of tool metadata rather than the scanner itself.
- **No circular dependencies**: `BindingItem` references `ConfigTool` only via its `rawValue`, keeping the layer separation clean.

**Section sources**
- [ConfigFileScanner.swift:96-113](file://Kaname/Core/Pure/ConfigFileScanner.swift#L96-L113)
- [BindingItem.swift:88-107](file://Kaname/Core/Pure/BindingItem.swift#L88-L107)

## Performance Considerations

External config files are trusted to be reasonably sized, but a scanner must respect the shared budget.

- **Never bypass `readData(atPath:limit:fileManager:)`**, which rejects anything larger than `ConfigFileScanner.maxConfigBytes` (50 MB) based on the attribute-reported size before reading. BetterTouchTool additionally inspects file attributes ahead of opening the store.
- **Prefer the shared text skeleton** (`scanTextConfig`) over manual `firstExistingPath` + `readText` chaining unless the format needs custom parsing; it centralises the cap and the "missing or unreadable file yields []" policy.
- **Keep scanners purely functional.** Every `bindings(_:)` function mutates nothing on the stack and returns fresh arrays, which makes them safe to call repeatedly (idempotence) and cheap to rerun after every settings change.
- **Cap loops over structural data.** BetterTouchTool caps parent-chain traversal at 32 hops specifically to prevent a cyclic chain from hanging the scan — adopt the same guard when walking any linked structure.
- **Open read-only.** BTT opens its store with `SQLITE_OPEN_READONLY` and forces no WAL checkpoint, so a running tool is never interfered with.
- **Background work is bounded.** `CatalogCoordinator` cancels the prior scan task before starting a new one and increments a generation counter, so a slow scan initiated by a quick setting change cannot publish outdated results.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

Common problems and how the existing code handles them.

| Symptom | Likely Cause | Where to Look |
|---|---|---|
| Scanner is never called | Missing `case` in `ConfigTool` or `ConfigFileScanner.bindings(for:...)` | `ConfigTool.swift`, `ConfigFileScanner.swift` |
| Settings toggle has no effect on the new tool | Scanner not enrolled in `ConfigTool.allCases` | `ConfigTool.swift` |
| New tool appears but reports zero shortcuts | `relativeSearchPaths` wrong, or file not found | `ConfigTool.swift`, scanner's `firstExistingPath` call |
| Malformed file crashes the app | Parser did not wrap decode in `try?` | Each scanner's `bindings` method |
| Conflicts duplicated across tools | `ConfigTool.displayName` collides with another tool | `ConfigTool.swift` |
| Large file consumes memory | Bypassed `maxConfigBytes` | Scanner file I/O path |
| Idempotence fails | Mutable shared state mutated in-place | Scanner parser implementation |
| File permissions error | Unhandled `try?` around `contents` or `attributes` | `ConfigFileScanner.readData`, `firstExistingPath` |
| Tool appears even when `scanConfigFiles` is off | Not wired through the `enabled ? ... : ConfigScanResult()` branch | `CatalogCoordinator.scanConfigFiles` |

Two concrete resilience patterns appear throughout the codebase:

- **Silent drop on unknown schema.** BetterTouchTool treats a missing table or column as "this is a layout we do not know how to read, not an error worth surfacing," returning an empty list instead of propagating the failure. Do the same for any version of your tool you do not yet understand.
- **Tolerant decoding with fallbacks.** `AppSettingsModel` decodes each field against a `fallback` object so older payloads never fail the whole file. A scanner should do the same: unknown members of a collection are dropped, and a missing field stays at its default.

Permission failures and inaccessible directories must not surface to the user. All existing scanners return `[]` when paths do not exist or contents cannot be read, and log diagnostics only through `Diag.debug(.scan, ...)`. If a permission problem is genuinely unusual, record it there instead of throwing.

**Section sources**
- [ConfigFileScanner.swift:158-172](file://Kaname/Core/Pure/ConfigFileScanner.swift#L158-L172)
- [BetterTouchToolScanner.swift:88-105](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L88-L105)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

## Conclusion

Adding a new scanner is a small, well-localised set of steps because the existing codebase enforces a strict convention: a `nonisolated enum` with a `scan` entry point and `bindings(_:)` parsers, registered in `ConfigTool` and routed through `ConfigFileScanner`, gated by `scanConfigFiles`, and exercised against fixture data rather than disk. The six working examples cover both ends of the complexity spectrum — newline-delimited text for skhd/Hammerspoon and structured persistence for Karabiner/Keyboard Maestro/BetterTouchTool/Alfred — so pick the one closest to your tool's format and mirror its shape. Respect the shared builders (`KeyChord.combo`, `ConfigFileScanner.token`, `CarbonModifierMask`), keep parsers pure and idempotent, enforce the byte cap, and treat unknown schemas as silent no-ops. Following that pattern guarantees your scanner participates in scanning, conflict detection, display, and settings without introducing coupling or data races.

[No sources needed since this section summarizes without analyzing specific files]