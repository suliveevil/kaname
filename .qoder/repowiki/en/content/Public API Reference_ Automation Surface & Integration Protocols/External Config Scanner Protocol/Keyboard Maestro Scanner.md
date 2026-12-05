# Keyboard Maestro Scanner

<cite>
**Referenced Files in This Document**
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
- [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift)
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

The Keyboard Maestro scanner is a pure, nonisolated configuration reader that discovers enabled hot key triggers inside Keyboard Maestro's macro library and emits one binding row per shortcut. It lives in the "pure" layer alongside other third-party tool scanners (Karabiner, skhd, BetterTouchTool, Hammerspoon, Alfred), which allows it to be unit-tested against fixture data without touching the file system.

Its job is intentionally narrow: given a decoded property list or an already-read `.plist` blob, it walks groups, macros, and triggers, and produces a `ConfigBinding` for every trigger whose type is `"HotKey"`. That binding is later wrapped into a `BindingItem` by `ConfigFileScanner.item(_:tool:)`, which attaches the tool name as the display group and sets `source` to `.configFile`.

## Project Structure

The scanner is composed of a small set of collaborating types spread across three files:

| File | Responsibility |
| --- | --- |
| `KeyboardMaestroScanner.swift` | Discovers and parses Keyboard Maestro's macro plist; produces `ConfigBinding` rows |
| `ConfigFileScanner.swift` | Shared file I/O, path resolution, plist decoding, and `ConfigBinding` → `BindingItem` conversion |
| `ConfigTool.swift` | Declares the `keyboardMaestro` case, its display name, layer (`eventTap`), and search paths |
| `BindingItem.swift` | The shared model consumed downstream; carries `appBundleID`, `usageKey`, `id`, and source |
| `KeyMapper.swift` | Maps macOS virtual key codes (e.g. `kVK_ANSI_C`) into stable token strings such as `"c"` |
| `ConfigScannerTests.swift` | Fixture-driven tests covering active/inactive filtering and non-HotKey skip logic |

```mermaid
graph TB
    subgraph "Consumer"
        CFS["ConfigFileScanner<br/>bindings(for:)"]
    end

    subgraph "Pure Scanners"
        KMS["KeyboardMaestroScanner<br/>scan + bindings(fromPlist:)"]
    end

    subgraph "Shared Infrastructure"
        CT["ConfigTool<br/>keyboardMaestro"]
        CFSP["ConfigFileScanner<br/>firstExistingPath / readData / propertyList"]
        CMS["CarbonModifierMask"]
        KM["KeyMapper<br/>token(forKeyCode:)"]
        CB["ConfigBinding<br/>chord + title"]
        BI["BindingItem<br/>final model"]
    end

    CFS --> KMS
    KMS --> CFSP
    KMS --> CMS
    KMS --> KM
    CFSP --> BI
    BI --> CT
```

**Diagram sources**
- [KeyboardMaestroScanner.swift:14-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L14-L73)
- [ConfigFileScanner.swift:70-115](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L115)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

**Section sources**
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Core Components

### KeyboardMaestroScanner

`KeyboardMaestroScanner` is declared `nonisolated enum` with two entry points:

- `scan(homeDirectory:fileManager:)` — resolves the on-disk plist path through `ConfigTool.keyboardMaestro.relativeSearchPaths`, reads it, decodes it as a property list, and forwards to `bindings(fromPlist:)`. It returns an empty array if the file does not exist, cannot be read, or fails to parse.
- `bindings(fromPlist:)` — the pure parser. It accepts two shapes: a dictionary containing a `MacroGroups` array (the live `Keyboard Maestro Macros.plist`), or the bare group array used by exported `.kmmacros` bundles. Any other shape yields an empty array.

Inside the nested loops the scanner applies these filters:

1. **Group-level deactivation** — groups whose `IsActive` is `false` are skipped entirely.
2. **Macro-level deactivation** — macros whose `IsActive` is `false` are skipped.
3. **Trigger-type gate** — only entries where `MacroTriggerType == "HotKey"` are processed; everything else (e.g. `TypedString`, menu navigation, app launch) is silently ignored.
4. **Key-code range gate** — the `KeyCode` integer must be within `UInt16` bounds before it is passed to `KeyMapper.token(forKeyCode:)`; otherwise the trigger is skipped.

For each qualifying trigger the scanner builds a chord from the Carbon-modifier mask plus the key token, and a title composed of the group name and macro name joined by `" › "`. If a group has no name or an empty name, only the macro name is shown.

### ConfigFileScanner

`ConfigFileScanner` owns the shared plumbing used by all config-file scanners:

- `maxConfigBytes = 50 MB` — a hard cap so a corrupted file or symlink cannot inflate memory unbounded.
- `firstExistingPath(_:homeDirectory:fileManager:)` — iterates candidate relative paths resolved against the home directory and returns the first existing one.
- `readData(atPath:limit:fileManager:)` — refuses anything exceeding `maxConfigBytes`, then delegates to `FileManager.contents(atPath:)`.
- `propertyList(from:)` — wraps `PropertyListSerialization.propertyList` in a try/catch so a malformed plist is treated as absent rather than fatal.
- `item(_:tool:)` — converts a `ConfigBinding` into a `BindingItem` with `source: .configFile`, `group: [tool.displayName]`, and `isEnabled: true`.
- `bounds(for:homeDirectory:)` — dispatches to the correct scanner implementation; for `keyboardMaestro` it calls `KeyboardMaestroScanner.scan`.

`carbonModifierMask` constants (`command = 256`, `shift = 512`, `option = 2048`, `control = 4096`) are declared at the bottom of this file so scanners never need to `import Carbon`.

### ConfigTool

`ConfigTool` declares the `keyboardMaestro` case and provides:

| Property | Value for `keyboardMaestro` |
| --- | --- |
| `displayName` | `"Keyboard Maestro"` |
| `layer` | `.eventTap` |
| `relativeSearchPaths` | `["Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist"]` |

Note that the search path is relative to the home directory; the full location resolved in practice is `~/Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist`. The scanner reads only this single path — it does not enumerate user macro packages under the same directory.

### BindingItem and KeyChord

`BindingItem` is the canonical in-memory representation of a discovered shortcut. For Keyboard Maestro–sourced items it receives:

- `source = .configFile`
- `group = ["Keyboard Maestro"]`
- `appBundleID = nil` (config file bindings have no application owner)
- `configTool = .keyboardMaestro`

Because `appBundleID` is `nil`, `isAppScoped` is `false` and the usage key owner becomes `*`, placing these rows under the generic bucket rather than per-application statistics.

### KeyMapper

`KeyMapper.token(forKeyCode:)` maps macOS virtual key codes into stable tokens such as `"c"`, `"f1"`, `"left"`, or `"power"`. The comment in the file explains the rationale: macOS compares menu shortcuts by *virtual key code*, not by the character produced under the current layout, so letters, punctuation, arrows, function keys, and delete keys all go through this table.

**Section sources**
- [KeyboardMaestroScanner.swift:14-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L14-L73)
- [ConfigFileScanner.swift:20-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L20-L226)
- [ConfigTool.swift:9-69](file://Kaname/Core/Pure/ConfigTool.swift#L9-L69)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [KeyMapper.swift:1-60](file://Kaname/Core/Pure/KeyMapper.swift#L1-L60)

## Architecture Overview

The high-level flow from disk to panel row is:

```mermaid
sequenceDiagram
    participant Engine as "ConfigFileScanner.bindings(for:)"
    participant Tool as "ConfigTool.keyboardMaestro"
    participant Scanner as "KeyboardMaestroScanner.scan"
    participant IO as "ConfigFileScanner<br/>firstExistingPath/readData"
    participant Plist as "Property List"
    participant Mapper as "KeyMapper / CarbonModifierMask"
    participant Item as "ConfigFileScanner.item"

    Engine->>Tool: resolve search paths
    Tool-->>Engine: relativeSearchPaths
    Engine->>Scanner: scan(homeDirectory:)
    Scanner->>IO: firstExistingPath(relativeSearchPaths)
    IO-->>Scanner: "~/.../Keyboard Maestro Macros.plist"
    Scanner->>IO: readData(path)
    IO-->>Scanner: Data (or nil if unreadable)
    Scanner->>IO: propertyList(from:)
    IO-->>Scanner: parsed plist
    Scanner->>Scanner: bindings(fromPlist:)
    loop groups → macros → triggers
        Scanner->>Mapper: token(forKeyCode:) + modifierSet()
        Mapper-->>Scanner: KeyChord + Modifiers
        Scanner->>Item: bind ConfigBinding
    end
    Scanner-->>Engine: [ConfigBinding]
    Engine->>Item: item(binding, tool:)
    Item-->>Engine: BindingItem
```

**Diagram sources**
- [ConfigFileScanner.swift:70-115](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L115)
- [KeyboardMaestroScanner.swift:16-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L16-L73)

The scanner deliberately only inspects top-level trigger nodes. It does not walk action trees, so actions nested deep inside a macro execute even when they would otherwise be unreachable — the scanner's view is limited to what appears in `<Triggers>`.

## Detailed Component Analysis

### Field Mapping: XML → BindingRow

The mapping from Keyboard Maestro's internal plist structure to Kaname's row fields is:

| Row field | Source in plist | Notes |
| --- | --- | --- |
| `chord` | `<Hotkey>` child via `KeyCode` + `Modifiers` | Assembled from `KeyMapper.token(forKeyCode:)` and `CarbonModifierMask.modifierSet()` |
| `title` | Macro `<Name>` | Group name joined with `›` when present; falls back to the raw macro name |
| `group` | Tool display name | Always `["Keyboard Maestro"]` for config-file sourced rows |
| `source` | Hard-coded | `.configFile` |
| `appBundleID` | Not populated | `nil` — config bindings carry no application owner |
| `usageKey` owner | Derived | `*` when `appBundleID` is nil |

**Important caveat about the objective's requested field names:** the current implementation does **not** produce fields named `menuTitle`, `bundleID`, or `sourcePath`. Specifically:

- There is no `menuTitle` property; the human-readable label is stored under `title` and assembled from `<Name>` values, not a dedicated menu-title element.
- There is no `bundleID` field set for Keyboard Maestro bindings; `appBundleID` remains `nil`, which makes `isAppScoped` false. Consequently there is no `<AppSpecific>` block parsing and no global-vs-app-scoped distinction based on application bundle IDs in this scanner.
- There is no `sourcePath` field; the enclosing macro `.macro` or `.plist` file path is available only transitively via `ConfigTool.keyboardMaestro.relativeSearchPaths`, which points at the container plist, not at the individual macro file.

This matters because it means global vs. application-scoped behaviour is represented by the presence or absence of `appBundleID` elsewhere in the system, not by an `<AppSpecific>` block. In Keyboard Maestro semantics, a macro that runs globally registers its hot key system-wide, while a macro scoped to an app registers only while that app is frontmost — but this scanner flattens all matching HotKey triggers into rows with `appBundleID = nil`. Downstream consumers decide matching scope using `appBundleID`; since it is always nil here, Keyboard Maestro shortcuts are effectively treated as app-agnostic.

### Trigger Inspection Gate

```mermaid
flowchart TD
    Start(["bindings(fromPlist:)"]) --> Shape{"Root shape?"}
    Shape -->|dict with MacroGroups| UseGroups["Use MacroGroups array"]
    Shape -->|bare array| UseGroups
    Shape -->|anything else| ReturnEmpty["return []"]

    UseGroups --> LoopGroups["iterate groups"]
    LoopGroups --> GroupActive{"IsActive == false?"}
    GroupActive -->|yes| SkipGroup["skip group"]
    GroupActive -->|no| GetMacros["get Macros array"]
    GetMacros --> NoMacros{"Macros missing?"}
    NoMacros -->|yes| LoopGroups
    NoMacros -->|no| LoopMacros["iterate macros"]

    LoopMacros --> MacroActive{"IsActive == false?"}
    MacroActive -->|yes| SkipMacro["skip macro"]
    MacroActive -->|no| GetTriggers["get Triggers array"]
    GetTriggers --> NoTriggers{"Triggers missing?"}
    NoTriggers -->|yes| LoopMacros
    NoTriggers -->|no| LoopTriggers["iterate triggers"]

    LoopTriggers --> TypeCheck{"MacroTriggerType == HotKey?"}
    TypeCheck -->|no| LoopTriggers
    TypeCheck -->|yes| KeyValid{"KeyCode in UInt16 range?"}
    KeyValid -->|no| LoopTriggers
    KeyValid -->|yes| Tokenize["KeyMapper.token + CarbonModifierMask"]
    Tokenize --> Append["append ConfigBinding"]
    Append --> LoopTriggers
    SkipGroup --> LoopGroups
    SkipMacro --> LoopMacros
    ReturnEmpty --> End(["return bindings"])
    LoopTriggers --> End
```

**Diagram sources**
- [KeyboardMaestroScanner.swift:31-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L31-L73)

### Example Macro Snippet and Resulting Bindings

A minimal valid plist fragment that the scanner recognises looks like this (shown conceptually):

- A root dictionary with `MacroGroups` containing one group entry.
- The group has `Name`, `IsActive: true`, and a `Macros` array.
- Inside, a macro with `Name` and `IsActive: true` contains a `Triggers` array with one entry.
- The trigger has `MacroTriggerType: "HotKey"`, an integer `KeyCode`, and an integer `Modifiers`.

Given the fixture used in the test suite — `KeyCode: 8` (which `KeyMapper` maps to `"c"`) with `Modifiers: 256 + 512` (command + shift) — the resulting `ConfigBinding` resolves to:

- `chord = KeyChord.combo([.command, .shift], "c")`
- `title = "Everyday › Open Notes"`

The test also asserts that a macro marked `IsActive: false` at either the group or macro level contributes zero bindings, and that a trigger whose `MacroTriggerType` is not `"HotKey"` (for example `"TypedString"`) is completely ignored.

### Caveats

| Caveat | Behaviour |
| --- | --- |
| Unreadable macro bundles | Skipped silently — `guard let data = ... && let plist = ... else { return [] }` short-circuits to an empty result |
| Bundled macros may have no shortcuts | A macro with no `Triggers`, or none of them of type `HotKey`, contributes nothing — exactly as documented |
| Deeply nested action trees are not walked | Only top-level trigger nodes are inspected; actions embedded inside a macro's execution graph are invisible to the scanner |
| Non-HotKey triggers are excluded | `TypedString`, menu navigation, and other trigger types fall through and produce no binding |
| Invalid or out-of-range `KeyCode` | Guarded by `rawKeyCode >= 0 && rawKeyCode <= Int(UInt16.max)` before calling `KeyMapper.token(forKeyCode:)` |
| Global vs. app-scoped distinction | Not implemented via `<AppSpecific>`; `appBundleID` is always `nil` for config-file sourced bindings, making `isAppScoped` false |

**Section sources**
- [KeyboardMaestroScanner.swift:16-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L16-L73)
- [ConfigScannerTests.swift:108-150](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L108-L150)
- [BindingItem.swift:104-128](file://Kaname/Core/Pure/BindingItem.swift#L104-L128)
- [ConfigFileScanner.swift:200-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L200-L226)

## Dependency Analysis

```mermaid
graph LR
    KMS["KeyboardMaestroScanner"] --> CT["ConfigTool"]
    KMS --> CFSP["ConfigFileScanner"]
    KMS --> KM["KeyMapper"]
    KMS --> CMS["CarbonModifierMask"]
    KMS --> CB["ConfigBinding"]
    CFSP --> BI["BindingItem"]
    BI --> CT
    BI --> KM
    BI --> CMS
```

**Diagram sources**
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

Coupling is intentionally shallow: `KeyboardMaestroScanner` depends only on `ConfigTool` (for the search path), `ConfigFileScanner` (for I/O and plist helpers), `KeyMapper` (for key-tokenisation), and `CarbonModifierMask` (for modifier interpretation). It does not know about `BindingItem` directly; the conversion to the public model happens in `ConfigFileScanner.item(_:tool:)`. This keeps the parser free of id, usage-key, and localisation rules, which is exactly why it can be tested against fixture plists without constructing a model first.

**Section sources**
- [ConfigFileScanner.swift:70-115](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L115)
- [KeyboardMaestroScanner.swift:16-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L16-L73)

## Performance Considerations

- **Memory ceiling:** `ConfigFileScanner.maxConfigBytes` caps every config file at 50 MB, preventing a corrupted or symloned file from allocating unbounded memory.
- **Early-out on errors:** Every failure point — missing file, unreadable contents, invalid plist — collapses to an empty array rather than throwing up the stack.
- **Single-path lookup:** `relativeSearchPaths` for `keyboardMaestro` is a one-element array, so path resolution is O(1) with respect to number of candidates.
- **Flat triple-nested loop:** Group → macro → trigger is the maximum depth; there is no recursive traversal of action trees, keeping worst-case work proportional to the number of triggers in the entire macro library.
- **Nonisolated evaluation:** `KeyboardMaestroScanner` is `nonisolated`, allowing it to run off the main actor alongside other scanners without context switches.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

| Symptom | Likely cause | Where to look |
| --- | --- | --- |
| Zero bindings reported | `Keyboard Maestro Macros.plist` missing at the expected path | `ConfigTool.relativeSearchPaths` for `keyboardMaestro` |
| Zero bindings despite macros being active | All triggers use a non-`HotKey` type | `MacroTriggerType` guard in the trigger loop |
| Some macros appear to have no shortcut | Macro has no `Triggers`, or all triggers fail validation | `Triggers` array existence + `KeyCode` range check |
| Wrong key shown for a keycap | `KeyCode` mapped incorrectly by `KeyMapper` | `KeyMapper.table` |
| Modifier combination looks wrong | Stored carbon mask misinterpreted | `CarbonModifierMask.modifierSet(fromCarbonMask:)` |
| Rows appear under the wrong group | `group` is always `[tool.displayName]` for config sources | `ConfigFileScanner.item(_:tool:)` |

Diagnostic hooks worth inspecting: `ConfigScanResult.unreadable` collects tools whose file exists but could not be read or parsed, `ConfigScanResult.counts` records how many shortcuts each tool contributed (including empty ones), and `ConfigFileScanner.maxConfigBytes` governs the size gate.

**Section sources**
- [ConfigFileScanner.swift:20-60](file://Kaname/Core/Pure/ConfigFileScanner.swift#L20-L60)
- [KeyboardMaestroScanner.swift:16-73](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L16-L73)
- [ConfigTool.swift:48-58](file://Kaname/Core/Pure/ConfigTool.swift#L48-L58)

## Conclusion

The Keyboard Maestro scanner is a compact, dependency-light parser whose responsibility chain is short and testable. It locates `Keyboard Maestro Macros.plist`, decodes it into a flat list of groups/macros/triggers, and emits one `ConfigBinding` per `HotKey` trigger whose key code and modifier mask are valid. The resulting row carries a chord built from the carbon-mask-derived modifiers and the `KeyMapper`-derived key token, and a title derived from the group and macro names.

Two design realities stand out for anyone extending the feature:

1. **Field contract is different from the documented intent.** The scanner does not emit `menuTitle`, `bundleID`, or `sourcePath`. Display labels live in `title`, ownership is expressed via `appBundleID` (always `nil` here), and the source file location is not persisted per row. Any new feature that needs application scoping must introduce those fields explicitly rather than relying on an `<AppSpecific>` block, which this scanner does not parse.
2. **Scope is flattened.** Because `appBundleID` is never set for Keyboard Maestro bindings, all matched hot keys behave as app-agnostic rows. The distinction between globally registered macros and app-scoped macros is not represented in the emitted data.

These are intentional simplifications that keep the parser pure and cheap; they should be revisited only if per-macro application scoping or explicit source provenance becomes a requirement.

[No sources needed since this section summarizes without analyzing specific files]