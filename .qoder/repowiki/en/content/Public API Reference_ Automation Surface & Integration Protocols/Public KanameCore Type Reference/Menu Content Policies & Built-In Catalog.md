# Menu Content Policies & Built-In Catalog

<cite>
**Referenced Files in This Document**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [MenuCachePolicy.swift](file://Kaname/Core/Pure/MenuCachePolicy.swift)
- [MenuShortcutModifiers.swift](file://Kaname/Core/Pure/MenuShortcutModifiers.swift)
- [FavoritesPolicy.swift](file://Kaname/Core/Pure/FavoritesPolicy.swift)
- [RecordingPolicy.swift](file://Kaname/Core/Pure/RecordingPolicy.swift)
- [RestrictedActionPolicy.swift](file://Kaname/Core/Pure/RestrictedActionPolicy.swift)
- [IgnoredCommands.swift](file://Kaname/Core/Pure/IgnoredCommands.swift)
- [BuiltInCatalog.swift](file://Kaname/Core/Pure/BuiltInCatalog.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [MenuScanCache.swift](file://Kaname/Core/AX/MenuScanCache.swift)
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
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
This document describes the menu content decision types consumed by `MenuScanner` and `CatalogLoader`, and written through `AppSettingsSnapshot`. It covers every policy value that shapes panel visibility, how a raw Accessibility menu row is converted into a unified binding row, and why each type is `nonisolated`, `Hashable`/`Equatable`, or both. The focus is on:

- Trigger configuration: `KeyPosition`, `RowAction`, `TriggerGesture`, `TriggerKey`, and `HotkeySpec`.
- Policy values: `MenuContentPolicy`, `MenuCachePolicy`, `MenuShortcutModifiers`, `FavoritesPolicy`, `RecordingPolicy`, `RestrictedActionPolicy`, `IgnoredCommands`.
- Fallback data: `BuiltInCatalog`.
- The unified row value: `BindingItem`.

A recurring design rule is that only Foundation is an allowed dependency for these types; AppKit and the AX API are confined to the scanners and loaders so the pure decision code stays testable and free of UI/threading concerns.

## Project Structure
The files form two cooperating layers:

- Pure policy layer under `Kaname/Core/Pure`: enums and structs with no AppKit import except where needed for localized group titles.
- Scanner/loading layer under `Kaname/Core/AX`: `MenuScanner` walks the Accessibility tree, applies `MenuContentPolicy`, converts results into `BindingItem` rows, and caches them through `CatalogLoader` and `MenuScanCache`.

```mermaid
graph TB
    MS["MenuScanner"]
    MCP["MenuContentPolicy"]
    MSI["MenuShortcutModifiers"]
    IC["IgnoredCommands"]
    BI["BindingItem"]
    CL["CatalogLoader"]
    MSC["MenuScanCache"]
    MCPolicy["MenuCachePolicy"]
    BIC["BuiltInCatalog"]

    MS --> MCP
    MS --> MSI
    MS --> IC
    MS --> BI
    CL --> MS
    CL --> BIC
    CL --> MSC
    MSC --> MCPolicy
```

**Diagram sources**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanCache.swift:1-120](file://Kaname/Core/AX/MenuScanCache.swift#L1-L120)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [IgnoredCommands.swift:1-69](file://Kaname/Core/Pure/IgnoredCommands.swift#L1-L69)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)

**Section sources**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanCache.swift:1-120](file://Kaname/Core/AX/MenuScanCache.swift#L1-L120)

## Core Components
The snapshot below summarizes the nonisolated public shape covered here.

| Type | Kind | Purpose | Hashable / Equatable | Key consumers |
|---|---|---|---|---|
| `KeyPosition` | Enum | Panel keycap side | Hashable | Settings view, `PanelRowBuilder` |
| `RowAction` | Enum | Whether a row executes or copies | Hashable | Row runner, conflict aggregator |
| `TriggerGesture` | Enum | Hold versus double-tap gesture | Hashable | Input engine |
| `TriggerKey` | Enum | Physical modifier trigger plus key codes | Hashable | Input engine, swallow rules |
| `HotkeySpec` | Struct | KeyCode plus modifiers plus matching helpers | Hashable | Hotkey router, conflict detector |
| `AppSettingsSnapshot` | Struct | Persisted settings including trigger layout | Equatable | Settings store, migration |
| `MenuContentPolicy` | Enum + `Decision` struct | Show/hide per bundle and depth | `Decision` Equatable | `MenuScanner` |
| `MenuCachePolicy` | Enum | Cache fingerprint, age limits, entry usability | — | `MenuScanCache` |
| `MenuShortcutModifiers` | Struct | AX bit field decode | Equatable | `MenuScanner` chord builder |
| `FavoritesPolicy` | Struct | Filter and pin favorites | Equatable | Search/build pipeline |
| `RecordingPolicy` | Enum + `RecordingDecision` | What recording accepts | `RecordingDecision` Equatable | `ShortcutEngine` |
| `RestrictedActionPolicy` | Enum | Blocked system actions | — | Row activation plan |
| `IgnoredCommands` | Struct + enum | Hide menu commands | `IgnoredCommand` Hashable | Scan result filter |
| `BuiltInCatalog` | Enum | ~100 fallback rows | — | `CatalogLoader` |
| `BindingItem` | Struct | Unified AX and scanner row | Identifiable, Hashable, Codable | Every consumer |

**Section sources**
- [AppSettingsModel.swift:1-387](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L387)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [IgnoredCommands.swift:1-69](file://Kaname/Core/Pure/IgnoredCommands.swift#L1-L69)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Architecture Overview
```mermaid
sequenceDiagram
    participant Caller as "Panel/Search Session"
    participant Loader as "CatalogLoader"
    participant Cache as "MenuScanCache"
    participant Policy as "MenuCachePolicy"
    participant Scanner as "MenuScanner"
    participant Decision as "MenuContentPolicy"
    participant Model as "AppSettingsSnapshot"

    Caller->>Loader: load(app, language, includeBuiltIn, showAppleMenu, force)
    Loader->>Cache: load(identity, fingerprint)
    Cache->>Policy: control/current fingerprint, entryUsable
    Policy-->>Cache: true or false
    alt cache valid
        Cache-->>Loader: cached BindingItem array
    else cache miss
        Loader->>Scanner: scan(pid, bundleID, showAppleMenu)
        Scanner->>Decision: decideDataMenu / decideOpenMenu / decideSubmenu
        Decision-->>Scanner: Decision(childCount, visit limit, keepsShortcutless)
        Scanner-->>Loader: ScannedMenu.BindingItem rows
        Loader->>Loader: add BuiltInCatalog items when requested
        Loader->>Cache: save(identity, fingerprint, items)
    end
    Loader->>Caller: CatalogSnapshot(items, elements, state)
    Note over Model,Decision: Settings such as excludedBundleIDs and ignoredCommands further filter the final list before use.
```

**Diagram sources**
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

## Detailed Component Analysis

### Trigger Configuration Types
`AppSettingsModel` supplies the trigger surface. These types are nonisolated because they hold no thread state and are passed across queues into input handling and hotkey matching.

#### `KeyPosition`
Cases: `left`, `right`. The only behavior is localization of the picker title through `titleKey`. Valid range is the two cases of `CaseIterable`; defaults to `.right`.

#### `RowAction`
Cases: `execute`, `copy`. A documented invariant is what each action does rather than which physical key triggers it: execute closes the surface and replays the chord, copy leaves the surface open and touches only the pasteboard. The keys themselves come from `runRowKey`/`copyRowKey`. Valid values are exactly those two cases.

#### `TriggerGesture`
Cases: `hold`, `doubleTap`. Both produce localized titles through `titleKey`. Default in the snapshot is `.hold`.

#### `TriggerKey`
Cases:

- `anyModifier`
- `leftControl`
- `leftOption`
- `leftCommand`
- `rightCommand`
- `rightOption`

Valid ranges are bounded by this case list. `keyCodes` maps each case to the exact `UInt16` codes reported by `flagsChanged`. The default value is `.rightCommand`.

`modifier` returns `nil` for `anyModifier` and the corresponding `ModifierSet` for the other five cases.

`isPressed(keyCode:modifiers:)` answers whether a `flagsChanged` event belongs to this trigger while additional modifier state is considered. For named modifier triggers the key code must be present and the corresponding modifier must be down. For `anyModifier`, the press counts when any modifier is present except Shift alone.

`swallowedKeyCodes` equals `keyCodes`. These are pressed during the live trigger; Shift and Caps Lock are deliberately not swallowed because the front app must still receive them.

#### `HotkeySpec`
Fields:

| Field | Type | Default | Notes |
|---|---|---|---|
| `keyCode` | `UInt16` | Stored value, never defaulted by `init()` | Resolved to a `KeyToken` through `KeyMapper.token(forKeyCode:)` |
| `modifiers` | `ModifierSet` | Stored value, never defaulted by `init()` | Empty set is allowed for row keys |

Computed and static members:

| Member | Behavior |
|---|---|
| `chord` | Builds a `KeyChord.combo` using the mapped token or a `keyN` fallback |
| `matches(keyCode:modifiers:)` | True when `KeyAliases.enterCodes(for:keyCode)` contains the incoming code **and** modifier sets are equal |
| `capturedIdentifiers` | One `(keyCode, modifiers)` pair per Enter-like equivalent of the stored keyCode |
| `panelDefault` | Return code 40 with `[.control, .option, .command]` |
| `searchDefault` | Code 3 with `[.control, .option, .command]` |
| `switchDefault` | Code 1 with `[.control, .option, .command]` |
| `runRowDefault` | Space code with no modifiers |
| `copyRowDefault` | Return key with no modifiers |
| `legacyRunRowDefault` | Return key with no modifiers, retained only for v4 migration |
| `legacyCopyRowDefault` | Return key with `[.command]`, retained only for v4 migration |

Because `HotkeySpec` conforms to `Hashable`, its stored fields are the entire identity. That is important when several bindings share a chord: hash equality drives aggregation across rescans.

**Section sources**
- [AppSettingsModel.swift:1-140](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L140)
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)

### `AppSettingsSnapshot` Fields and Migration
The snapshot is the single source of persisted trigger and panel preferences. Defaults ensure missing keys from older builds never break decoding.

Selected fields relevant to menu visibility and trigger configuration:

| Field | Type | Default | Meaning |
|---|---|---|---|
| `triggerMode` | `TriggerMode?` | `nil` | Legacy-only read field; cleared after migration and never re-encoded |
| `modifierTriggerEnabled` | `Bool` | `true` | Modifier-gesture switch |
| `hotkeyTriggerEnabled` | `Bool` | `true` | Global-panel/search/switcher switch |
| `triggerGesture` | `TriggerGesture` | `.hold` | Gesture style |
| `triggerKey` | `TriggerKey` | `.rightCommand` | Physical trigger key |
| `holdDelay` | `Double` | `0.5` | Normalized to `0.3...0.9`, rounded to 0.1 steps |
| `panelHotkey` | `HotkeySpec?` | `.panelDefault` | Global panel hotkey |
| `searchHotkey` | `HotkeySpec?` | `.searchDefault` | Global search hotkey |
| `switchHotkey` | `HotkeySpec?` | `.switchDefault` | Global switcher hotkey |
| `showAppleMenu` | `Bool` | `false` | Include system Apple menu |
| `includeBuiltInCatalog` | `Bool` | `true` | Add built-in fallback entries |
| `excludedBundleIDs` | `[String]` | `[]` | Bundles dropped before row assembly |
| `ignoredCommands` | `[IgnoredCommand]` | `[]` | Commands hidden by title or scope |
| `runRowKey` / `copyRowKey` | `HotkeySpec?` | `.runRowDefault` / `.copyRowDefault` | Row activation keys |

Migration behavior:

1. `SettingsMigrator.migrate(_: )` reads an outdated schema version and produces an upgraded `AppSettingsSnapshot`.
2. Version 4 upgrades exactly the legacy run/copy default pair; a hand-recorded pair is preserved even if one half changed.
3. Version 5 converts `triggerMode` into three v5 fields. `disabled` turns off global hotkeys and falls back to hold+`.rightCommand`; `.holdModifiers` becomes enabled hold with `.anyModifier`; `.doubleTapCommand` becomes enabled hold with `.doubleTap` and `.anyModifier`; `.hotkey` disables the gesture. After conversion the snapshot's own `triggerMode` is set to `nil`, and the custom encoder omits the legacy key.
4. Versions 6–13 are additive. Only versions 4, 5, and 9 mutate existing records: v9 forces `showConfigToolsInPanel = false`, and v13 copies the hint panel's `keyStyle` and `keyPosition` into the new palette fields.
5. After migration, `normalized()` clamps numeric ranges, trims and deduplicates `ignoredCommands`, and drops unknown paging pairs. Because `describeFields` is maintained together with the property declarations, adding a property without updating the described set fails tests.

A caller example: `SettingsStore.load` detects an outdated file, calls `migrate`, and proceeds only when automatic rewrite is permitted; a future file is shown from the decoded subset but not rewritten automatically.

**Section sources**
- [AppSettingsModel.swift:140-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L564)
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)

### `MenuContentPolicy`
This enum decides whether an Accessibility node is a command menu or user data. Its arithmetic is deliberately background-safe.

Static constants:

| Constant | Value | Rule |
|---|---|---|
| `maxCommandChildren` | `200` | Above this count, the node is treated as a data list |
| `commandPrefix` | `48` | Only this many children may become rows |
| `sampleLimit` | `8` | Shortcut samples are read up to this count |
| `sampleThreshold` | `12` | Fewer children are too small to sample meaningfully |

Public API:

| Function | Input | Output |
|---|---|---|
| `isDataMenu(title:)` | Localized menu title | Normalized lowercased name compared against known data-menu spellings |
| `decideDataMenuByTitle(childCount:)` | Top-level menu child count | Known data menu: keep at most 48 shortcut-carrying children |
| `decideOpenMenu(childCount:)` | Top-level unknown menu | Small enough is kept fully; large is truncated to 48 |
| `decideSubmenu(childCount:, sampledShortcut:)` | Submenu child count and optional short-cut sample | Large → truncate to 48; small without shortcut → skip entirely |
| `needsSample(childCount:)` | Child count | False below `sampleThreshold` |

`MenuContentPolicy.Decision`:

| Field | Type | Meaning |
|---|---|---|
| `looksLikeContent` | `Bool` | Whether the node should be rendered as a heading/list rather than a flat command |
| `childrenToVisit` | `Int` | Number of children to read; `0` means skip the whole node |
| `keepsShortcutlessChildren` | `Bool` | Whether a child without a shortcut still gets a row |
| `skipsNodeEntirely()` | Computed | `childrenToVisit == 0 && looksLikeContent` |

Valid input ranges clamp negatives to zero before use. Real Safari was measured as 2 184 rows at depth 3; the sampling rule reduces the catalog to about 144 rows while keeping every real command, including shortcutless ones inside small menus.

A caller example: `MenuScanner.readMenu` chooses between `decideDataMenuByTitle` and `decideOpenMenu`, then collects at most `decision.childrenToVisit` children with `decision.keepsShortcutlessChildren` deciding whether shortcutless rows are accepted.

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuScanner.swift:100-200](file://Kaname/Core/AX/MenuScanner.swift#L100-L200)

### `MenuCachePolicy`
This enum owns the lifetime model for the per-app disk cache used by `MenuScanCache`.

Constants and functions:

| Member | Value / Behaviour |
|---|---|
| `schemaVersion` | `6`; bumping it rejects entries written by older builds |
| `entryMaxAge` | `600` seconds; normal visible-window cache life |
| `fingerprint(showAppleMenu:)` | Returns `"schema=6;appleMenu=<0\|1>"` |
| `isControlCurrent(controlFingerprint:fingerprint:)` | Exact comparison, also rejecting a missing control |
| `isEntryUsable(scannedAt:entryFingerprint:fingerprint:now:)` | Exact fingerprint match, non-negative age strictly less than `entryMaxAge` |
| `standInMaxAge` | `12 × 3600` seconds; looser cap for a menu bar that could not be read |
| `mayStandIn(...)` | Same matching rules as `isEntryUsable` with `standInMaxAge` |

A practical example: an entry written 15 minutes ago with a matching fingerprint is usable. An entry written exactly 600 seconds ago is rejected because `age < entryMaxAge` is strict. An entry whose fingerprint says it was generated under `appleMenu = 1` is rejected when the current fingerprint says `0`. A future timestamp is rejected regardless of fingerprint so a backwards clock jump cannot resurrect an old scan.

`MenuScanCache.load` combines the control check, the entry fingerprint check, and `MenuCachePolicy.isEntryUsable`, returning a typed `CacheMiss` (`control`, `fingerprint`, `entryFingerprint`, `expired`, `decode`) instead of throwing. `loadStandIn` uses `mayStandIn` when the caller must offer rows even though the menu bar could not be walked right now.

**Section sources**
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuScanCache.swift:1-150](file://Kaname/Core/AX/MenuScanCache.swift#L1-L150)

### `MenuShortcutModifiers`
Raw AX menu-shortcut modifier bits do not map 1:1 to SwiftUI modifier sets, so this decoder is recorded and incomplete by design.

| Attribute | Value |
|---|---|
| `knownBits` | Bits 0, 1, 2, 3, and 4 combined |
| `modifiers` | Decoded `ModifierSet` |
| `suppressesCommand` | Bit 3 |
| `unknownBits` | High bits of the raw integer, masked with `~knownBits` |
| `isComplete` | `true` when `unknownBits == 0` |

Bit-to-modifier mapping applied by `decode(rawValue:)`:

| Bit | Meaning |
|---|---|
| 0 | Shift |
| 1 | Option |
| 2 | Control |
| 3 | Suppresses implied Command |
| 4 | Function/Globe key |
| Command | Implied unless `suppressesCommand` is set |
| Anything above bit 4 | Stored in `unknownBits`; never silently discarded |

A transformation example comes from macOS 26 Safari measurements. Raw `1` becomes Shift plus the implied Command. Raw `24` has only bit 4 and no suppressed command, so `isComplete` is true; the bit above bit 4 belongs to the function/Globe key. Raw `28` has both bit 3 and bit 4 set, producing an option/control-free chord with the Globe bit recorded as part of the known bit group and no unknown remainder. Any caller that constructs a chord from an incomplete decode refuses it rather than emitting a wrong shortcut.

**Section sources**
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)

### `FavoritesPolicy`
`FavoritesPolicy` replaces earlier triple boolean fields so filtering, pinning, and search sharing share one value.

| Field | Type | Default | Meaning |
|---|---|---|---|
| `showsFavoritesOnly` | `Bool` | `false` | Star toggle narrows rows |
| `pinToTop` | `Bool` | `true` | Favorites are placed before non-favorites |
| `canBeFiltered` | `Bool` | `false` | Favorites may appear even when their title does not match the query |

Functions:

| Method | Rules |
|---|---|
| `favoritesOnly(_:isFavorite:)` | Returns all rows when `showsFavoritesOnly` is false; otherwise filters to favorites only |
| `pinningFavoritesFirst(_:isFavorite:)` | Returns original order when `pinToTop` is false; otherwise concatenates favorites and remaining rows |

A call example appears in panel rebuilds and search build pipelines, where the same policy instance is read once and passed as a single cache-key argument.

**Section sources**
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)

### `RecordingPolicy`
`RecordingPolicy` is the decision table for keyboard capture. It used to live inside `ShortcutEngine.handleRecording` and is now independently testable.

| Member | Value / Behaviour |
|---|---|
| `reservedRowKeyCodes` | Escape plus the arrow key codes |
| `decision(for:event:target:)` | Returns `.consume`, `.cancel`, or `.assign(HotkeySpec(...))` |

Event rules:

- `.flagsChanged` and `.keyUp` are always `.consume`; modifier edges belong to recorder bookkeeping.
- `.interruption` is `.cancel`.
- Repeat key-down events are `.consume`.
- Esc with empty modifiers is `.cancel`.
- Target-specific acceptance follows next.

Target acceptance:

- For `.runRow` and `.copyRow`, Esc/arrows are rejected, a bare character is rejected, and bare space is accepted because the panel already owns the keyboard. Non-character and non-space keys are accepted even without modifiers.
- For `.panel`, `.search`, and `.switcher`, at least one of Command, Option, or Control must be held; otherwise typing would trigger a global shortcut.

Related `HotkeyTarget` cases are `panel`, `search`, `switcher`, `runRow`, and `copyRow`. Related `RecordingDecision` cases are `consume`, `cancel`, and `assign(HotkeySpec)`.

A caller example is the shortcut-recording path: an event either extends recording, cancels it, or writes one immutable `HotkeySpec`.

**Section sources**
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [AppSettingsModel.swift:1-140](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L140)

### `RestrictedActionPolicy`
System-wide termination and power actions are discoverable but never runnable, with no second confirmation. The restriction is determined from the chord, not the localized title, because one action can appear twice under different names.

`RestrictedAction` cases:

- `sleep`
- `restart`
- `shutdown`
- `lockScreen`
- `logOut`
- `forceLogOut`
- `forceQuit`

`Restriction` distinguishes `.allowed` from `.restricted(RestrictedAction)` and exposes `isRestricted` and `action`.

Rules in chord form:

| Action | Modifiers | Key | Alternates |
|---|---|---|---|
| `sleep` | Option + Command | Power | None |
| `restart` | Control + Command | Power | None |
| `shutdown` | Control + Option + Command | Power | None |
| `lockScreen` | Control + Command | `q` | None |
| `logOut` | Shift + Command | `q` | None |
| `forceLogOut` | Option + Shift + Command | `q` | None |
| `forceQuit` | Option + Command | `esc` | None |

Important detail: plain ⌘Q is intentionally absent. Quitting the front application is ordinary panel behaviour and must remain runnable.

Public decision points:

- `restriction(for item:)` passes through `.configFile` rows as `.allowed` so that unsupported-source and restricted reasons stay separate in the UI. Otherwise it delegates to chord-based checking.
- `restriction(for chord:)` requires exactly one step before matching; a prefix chord is therefore a different shortcut and remains runnable.
- `PanelRowActionPlan.outcome(request:restriction:source:hasChord:)` unifies click, execute, shortcut-copy, and menu-item-copy requests behind four outcomes: `run`, `copyShortcut`, `copyMenuItem`, `noticeUnsupportedSource`, `noticeRestricted`, and `noticeNothingToCopy`.

A caller example: the same decision function is queried from the panel, the search palette, and the defensive guard in `RowRunner` so a config row cannot be runnable on one surface while only copying on another.

**Section sources**
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)

### `IgnoredCommands`
Each rule hides one menu-title combination. If `appBundleID` is `nil`, the rule applies globally; otherwise it matches only that bundle.

`IgnoredCommand` members:

| Member | Type | Behaviour |
|---|---|---|
| `title` | `String` | Case-insensitive needle |
| `appBundleID` | `String?` | `nil` means global scope |
| `id` | `String` | Stable `scope\|lowercased(title)` identity used by the settings list |
| `scopeKey` | `String` | Bundle ID or `"*"` for grouping |

`IgnoredCommands` public methods:

| Method | Behaviour |
|---|---|
| `isIgnored(_ title:bundleID:in:)` | True when title matches lowercased and scope agrees, or when the rule has no bundle scope |
| `normalized(_:)` | Trims, drops blanks, de-duplicates by `id`, then sorts by scope followed by localized title comparison |
| `scopes(in:)` | Global scope first, then sorted bundle IDs |

A normalization example: duplicate `{ title: "Reload Page", appBundleID: "com.apple.Safari" }` entries collapse to one, and leading/trailing whitespace is removed before identity comparison. Unknown paging pairs behave the same way in `AppSettingsSnapshot`: an unrecognized member is dropped while the rest survive.

**Section sources**
- [IgnoredCommands.swift:1-69](file://Kaname/Core/Pure/IgnoredCommands.swift#L1-L69)
- [AppSettingsModel.swift:387-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L387-L564)

### `BuiltInCatalog`
When an application reports no readable menu bar, `CatalogLoader` fills the gap with bundled fallback shortcuts. The primary source remains `MenuScanner`, but this catalog covers global actions such as screenshots, Spotlight, and Emacs-style text-editing bindings that do not appear in a single application's menus.

Groups:

- `system`
- `finder`
- `textEditing`
- `screenshot`
- `browser`

A `BuiltInEntry` stores English and Chinese titles, its group, and an optional bundle ID. Finder and Safari rows carry their app bundle; system, text editing, and screenshot entries apply globally.

The `entries` array contains roughly 100 commands:

| Group | Representative entries | Bundle scope |
|---|---|---|
| System | Cut, Copy, Paste, Undo, Redo, Select All, Find/Next/Previous, Hide App/Others, Minimize, Open, Print, Save, New Tab, Close Window, Quit App, Force Quit, Spotlight, Emoji & Symbols, Full Screen, App Switcher, Cycle Windows, Settings, Lock Screen, Log Out options, Duplicate | Global |
| Finder | Duplicate, Eject, Get Info, Refresh, View Options, Connect to Server, New Window/Smart Folder/Folder, Computer, Desktop, Recents, Home, iCloud Drive, Network, Downloads, Documents, Preview, AirDrop, Tab Bar, Utilities, Sidebar, Path Bar, Toolbar, Status Bar, Move Item Here, Quick Look, Icon/List/Column/Gallery View | `com.apple.finder` |
| Text Editing | Bold, Underline, Save As/Duplicate, Jump to Search Field, Copy Style, Inspector, Paste and Match Style, Delete Word Left, Delete Character Left/Right, Kill to End of Paragraph, Movement and line controls, Transpose | Global |
| Screenshot | Full-screen selection, Selection rectangle, Controls | Global |
| Browser | Address Bar, Reload, Reload Ignoring Cache, Back, Forward, Previous/Next Tab, Switch to Tabs 1–4, Reopen Closed Tab | `com.apple.Safari` |

`BuiltInCatalog.items(language:)` builds `BindingItem` rows with `source: .builtIn`, resolved English or Chinese title, localized group header, and `isEnabled: true`.

**Section sources**
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)

### `BindingItem`
`BindingItem` is the unified value representing both an Accessibility menu row and a scanner-generated row. It must be `Hashable` and `Equatable` because conflicts are aggregated across scans and across sources.

Fields:

| Field | Type | Source |
|---|---|---|
| `id` | `String` | Unique SwiftUI identity; includes owner, chord cache key, group path, source, cleaned title, and AX path |
| `chord` | `KeyChord` | Generated chord or descriptor-derived chord |
| `title` | `String` | Already cleaned through `DescriptionCleaner` |
| `group` | `[String]` | Top-level menu down to submenu |
| `isEnabled` | `Bool` | Row availability |
| `source` | `BindingSource` | `menu`, `builtIn`, `system`, `user`, `configFile` |
| `appBundleID` | `String?` | Owning application bundle |
| `axPath` | `String?` | Menu path such as `"2,0,5"` |
| `configTool` | `ConfigTool?` | Third-party tool owning a `.configFile` row |
| `usageKey` | `String` | Statistically stable key independent of localized title |

`BindingSource` cases are `menu`, `builtIn`, `system`, `user`, and `configFile`. `displayGroup` is the first menu level; `subgroup` is the remainder joined with `" › "` when more than one level exists. `isAppScoped` is true when `appBundleID` is set.

`makeUsageKey(chord:appBundleID:configTool:axPath:path:)` namespaces system hotkeys under `"system|..."` so they never collide with the generic `"*"` bucket. When the chord is empty, the ax path or caller-supplied path is used instead of the chord cache key, because shortcutless commands must keep separate statistics.

`makeID(...)` includes the ax path as well as chord, group, source, title, and owner. Without the ax path, dynamic menus with repeated titles would merge rows, AX elements, click targets, and usage statistics together.

Identity and hashability examples:

- Two AX rows with identical titles in different apps differ because `appBundleID` differs.
- Two shortcutless rows with the same title in the same app differ because `axPath` differs.
- A built-in row and a scanned row sharing a chord but differing in `source` and `group` compare unequal, allowing conflict detection to report the collision rather than silently losing one.
- After a rescan, `BindingItem` equality and hashing allow callers to merge old and new lists without rebuilding every UI row.

**Section sources**
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)

### Dependency Rule: Only Foundation Is Allowed
These decision types intentionally avoid AppKit and the AX layer:

- `MenuContentPolicy`, `MenuCachePolicy`, `MenuShortcutModifiers`, `FavoritesPolicy`, `RecordingPolicy`, `RestrictedActionPolicy`, `IgnoredCommands`, `BuiltInCatalog`, `BindingItem`, and `HotkeySpec` depend on Foundation and local pure Swift helpers.
- `MenuContentPolicy`, `MenuShortcutModifiers`, `AppSettingsSnapshot`, `BindingItem`, and several other types carry `nonisolated` explicitly so they are not captured by Swift's default actor isolation and cannot accidentally start calling main-thread UI APIs.
- AppKit imports belong in `MenuScanner`, `CatalogLoader`, and `MenuScanCache`, where actual AX and file access occur.
- Concurrency contracts are expressed through `Sendable` and explicit isolation annotations, not through UI locks.

The consequence is that the policy layer can be exercised without launching the overlay, starting the event tap, or instantiating AppKit objects. Tests for `FavoritesPolicy`, `MenuCachePolicy`, `RecordingPolicy`, `RestrictedActionPolicy`, `IgnoredCommands`, `HotkeyMatcher`, `KeyEventRouter`, and related logic depend on this separation.

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [IgnoredCommands.swift:1-69](file://Kaname/Core/Pure/IgnoredCommands.swift#L1-L69)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)

## Dependency Analysis
```mermaid
classDiagram
    class AppSettingsSnapshot {
        +Bool modifierTriggerEnabled
        +Bool hotkeyTriggerEnabled
        +TriggerGesture triggerGesture
        +TriggerKey triggerKey
        +Double holdDelay
        +HotkeySpec panelHotkey
        +HotkeySpec searchHotkey
        +HotkeySpec switchHotkey
        +Bool showAppleMenu
        +Bool includeBuiltInCatalog
        +[String] excludedBundleIDs
        +[IgnoredCommand] ignoredCommands
        +HotkeySpec runRowKey
        +HotkeySpec copyRowKey
        +normalized() AppSettingsSnapshot
    }

    class MenuContentPolicy {
        <<enumeration>>
        +static maxCommandChildren
        +static commandPrefix
        +static sampleLimit
        +static sampleThreshold
        +isDataMenu(title) Bool
        +decideOpenMenu(childCount) Decision
        +decideDataMenuByTitle(childCount) Decision
        +decideSubmenu(childCount, sampledShortcut) Decision
    }

    class MenuCachePolicy {
        <<enumeration>>
        +static schemaVersion
        +static entryMaxAge
        +static standInMaxAge
        +fingerprint(showAppleMenu) String
        +isControlCurrent(_, fingerprint) Bool
        +isEntryUsable(scannedAt, entryFingerprint, fingerprint, now) Bool
        +mayStandIn(scannedAt, entryFingerprint, fingerprint, now) Bool
    }

    class MenuShortcutModifiers {
        +ModifierSet modifiers
        +Bool suppressesCommand
        +Int unknownBits
        +isComplete Bool
        +decode(rawValue) MenuShortcutModifiers
    }

    class FavoritesPolicy {
        +Bool showsFavoritesOnly
        +Bool pinToTop
        +Bool canBeFiltered
        +favoritesOnly(rows, isFavorite) [T]
        +pinningFavoritesFirst(rows, isFavorite) [T]
    }

    class RecordingPolicy {
        <<enumeration>>
        +reservedRowKeyCodes
        +decision(for event, target) RecordingDecision
    }

    class RestrictedActionPolicy {
        <<enumeration>>
        +restriction(for item) Restriction
        +restriction(for chord) Restriction
    }

    class IgnoredCommands {
        <<enumeration>>
        +isIgnored(title, bundleID, commands) Bool
        +normalized(commands) [IgnoredCommand]
        +scopes(in commands) [String?]
    }

    class BuiltInCatalog {
        <<enumeration>>
        +items(language) [BindingItem]
    }

    class BindingItem {
        +String id
        +KeyChord chord
        +String title
        +[String] group
        +Bool isEnabled
        +BindingSource source
        +String appBundleID
        +String axPath
        +ConfigTool configTool
        +String usageKey
    }

    MenuScanner --> MenuContentPolicy : "queries"
    MenuScanner --> MenuShortcutModifiers : "decodes"
    MenuScanner --> BindingItem : "builds"
    CatalogLoader --> MenuCachePolicy : "uses lifetimes"
    CatalogLoader --> BuiltInCatalog : "adds fallbacks"
    CatalogLoader --> BindingItem : "stores in snapshot"
    AppSettingsSnapshot --> IgnoredCommands : "normalizes"
    AppSettingsSnapshot --> HotkeySpec : "holds default bindings"
    RestrictedActionPolicy --> BindingItem : "classifies rows"
    RecordingPolicy --> HotkeySpec : "writes bindings"
```

**Diagram sources**
- [AppSettingsModel.swift:1-387](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L387)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [IgnoredCommands.swift:1-69](file://Kaname/Core/Pure/IgnoredCommands.swift#L1-L69)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

**Section sources**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)

## Performance Considerations
- `MenuContentPolicy.decide*` is O(1) given child counts and avoids scanning deeper nodes for large menus. The sample limit of eight children is paid only when a menu has at least twelve children.
- `MenuCachePolicy.fingerprint` is a cheap constant-length string; `isControlCurrent` compares fingerprints before touching any entry.
- `isEntryUsable` and `mayStandIn` are pure comparisons over `Date`, avoiding file reads on the fast path until `MenuScanCache.load` actually opens a record.
- `BindingItem.makeID` and `makeUsageKey` concatenate strings, so unique identities are built once per scanned row and reused for conflict checks and statistics lookups.
- `catalogLoader` serializes concurrent scans to two slots and enforces a 1.5-second deadline per app, falling back to cache or built-in catalog rather than blocking the panel.
- `MenuScanCache.save` prunes according to `ArtifactRetentionPolicy.menuCache`, excluding the newly written entry and `control.json`.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide
Common failure modes and the values that detect them:

| Symptom | Likely cause | Relevant check |
|---|---|---|
| Cached panel shows no rows even though the app has a menu bar | Control file is missing or undecodable | `MenuScanCache.CacheMiss.control` |
| Old panel survives a settings change | Control or entry fingerprint mismatch | `isControlCurrent` and `isEntryUsable` |
| Rows from a previous session appear when the menu bar is unreadable | Stale stand-in entry was within `standInMaxAge` | `mayStandIn` |
| A screenshot shortcut is listed but clicking does nothing | Chord matches a restricted system action | `RestrictedActionPolicy.restriction(for:)` |
| A shortcut disappears after relaunch | It was an old `triggerMode` value and `triggerMode` was cleared by migration | `SettingsMigrator.migrate` |
| Favorite rows disappear unexpectedly | `pinToTop` is false, or `canBeFiltered` changed search inclusion | `FavoritesPolicy` |
| A global key triggers Kaname while typing | It lacks a modifier and was accepted as a row key | `RecordingPolicy.accepted(target:runRow,copyRow):` |
| Two shortcutless commands merge unexpectedly | They share `axPath`, `title`, and owner | `BindingItem.id` and `makeID` |
| `menu-cache` grows over time | Pruning runs after saves; failed deletions leave stale entries logged | `MenuScanCache.prune` |

**Section sources**
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [AppSettingsModel.swift:140-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L564)
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Conclusion
`AppSettingsSnapshot`, `MenuContentPolicy`, `MenuCachePolicy`, `MenuShortcutModifiers`, `FavoritesPolicy`, `RecordingPolicy`, `RestrictedActionPolicy`, `IgnoredCommands`, `BuiltInCatalog`, and `BindingItem` together define how a menu bar is read, filtered, categorized, cached, and presented. The trigger-related values live in the snapshot, while the decision types remain pure, `nonisolated`, and Foundation-only. `HotkeySpec` supplies defaults and exact matching; `BindingItem` guarantees that AX and scanner rows can be distinguished and merged consistently; and `MenuContentPolicy` prevents large data menus from flooding the panel. `MenuCachePolicy` bounds staleness while `MenuScanCache` translates mismatches into actionable `CacheMiss` reasons. The safest automation actions are discovered, but their chords refuse to run unless they are ordinary app commands.