# ConfigBinding Row Contract

<cite>
**Referenced Files in This Document**
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [BuiltInCatalog.swift](file://Kaname/Core/Pure/BuiltInCatalog.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift)
- [BuiltInCatalogTests.swift](file://Tests/KanameCoreTests/BuiltInCatalogTests.swift)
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
10. [Appendices](#appendices)

## Introduction
This document describes the shared emitted row contract produced by every external config scanner in the project: the `ConfigBinding` value type, its fields, how it becomes a catalog-style `BindingItem`, how rows are turned into `BindingConflict`s so ConflictCenter can classify and explain clashes, and the invariants scanners must honor. It also documents the `ConfigFileScanner` base helpers used by scanners and how scanners report partial failures without aborting the whole scan, including guidance for writing a custom scanner.

The central message for implementers is simple: a custom scanner should only need to parse its tool's grammar into `[ConfigBinding]`. Everything else — file resolution, limits, encoding, group labels, stability, conflict classification — already lives outside the scanner.

## Project Structure
External config scanning is split deliberately into two layers:

- A pure parsing layer where each scanner converts text, data, or a decoded plist into `[ConfigBinding]`. Parsers never touch disk directly; they accept their input explicitly.
- A shared discovery and normalisation layer under `ConfigFileScanner` and `ConfigTool`, plus a uniform conversion into `BindingItem` that every scanner uses through `item(_:tool:)`.

```mermaid
graph TB
    subgraph "Pure Parsing Layer"
        Alfred["AlfredScanner"]
        Hammerspoon["HammerspoonScanner"]
        BTT["BetterTouchToolScanner"]
        KM["KeyboardMaestroScanner"]
        Karabiner["KarabinerScanner"]
        Skhd["SkhdScanner"]
    end

    subgraph "Shared Base Layer"
        ConfigFileScanner["ConfigFileScanner"]
        ConfigTool["ConfigTool"]
    end

    subgraph "Common Model"
        ConfigBinding["ConfigBinding"]
        KeyChord["KeyChord"]
        BindingItem["BindingItem"]
        BuiltInCatalog["BuiltInCatalog"]
    end

    subgraph "Downstream Consumers"
        ConflictDetector["ConflictDetector"]
    end

    Alfred --> ConfigBinding
    Hammerspoon --> ConfigBinding
    BTT --> ConfigBinding
    KM --> ConfigBinding
    Karabiner --> ConfigBinding
    Skhd --> ConfigBinding

    ConfigFileScanner --> Alfred
    ConfigFileScanner --> Hammerspoon
    ConfigFileScanner --> BTT
    ConfigFileScanner --> KM
    ConfigFileScanner --> Karabiner
    ConfigFileScanner --> Skhd

    ConfigBinding --> KeyChord
    ConfigFileScanner --> BindingItem
    ConfigTool --> BindingItem
    BuiltInCatalog --> BindingItem
    BindingItem --> ConflictDetector
    KeyChord --> ConflictDetector
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Core Components
The row contract is small on purpose. External scanners emit `ConfigBinding`, which contains exactly two meaningful pieces of discovered behaviour:

| Field | Type | Meaning | Scanner responsibility |
|---|---|---|---|
| `chord` | `KeyChord` | Normalised trigger sequence. Must represent an actual chord rather than a raw string. | Build it from modifiers and a `KeyToken`; do not leave it empty unless the tool genuinely exposes a single key. |
| `title` | `String` | Human-readable label extracted from the user's configuration. Already cleaned before display later, but scanners should still avoid meaningless boilerplate. | Prefer an explicit description, workflow name, macro title, command, message, or rule title over a generic label. |

`sourcePath`, `bundleID`, and `commandKey` are not part of `ConfigBinding` itself. They live at the next stage:

- `bundleID` becomes `appBundleID: nil` for config bindings. Ownership is expressed by `configTool` instead, because most of these tools register globally and there is no owning application window to attach a bundle ID to. For non-app sources such as Alfred and Hammerspoon, the scanner identity supplied by `ConfigTool` fills the ownership role that `bundleID` plays for menu-scanned commands.
- `commandKey` does not exist on `ConfigBinding`. The equivalent stable key for statistics is `BindingItem.usageKey`, built from `chord.cacheKey` when available, falling back to the menu path when a binding has no chord.
- `menuTitle` is likewise not a `ConfigBinding` field. It is derived after conversion: for a `.configFile` binding the first element of `group` is the tool's display name, while application-owned bindings use the top level of their menu path.

A practical consequence: if your scanner cannot determine whether a binding is app-specific, treat it as global. Do not invent a `bundleID`.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

## Architecture Overview
The normalisation pipeline has four stages:

1. **Scan** — Each scanner finds its configuration and parses it into `[ConfigBinding]`.
2. **Convert** — `ConfigFileScanner.item(_:tool:)` turns each binding into a `BindingItem` whose `group` is the tool name, `source` is `.configFile`, and `configTool` identifies the owner.
3. **Build** — `BindingItem` derives stable identifiers and usage keys.
4. **Classify** — `ConflictCategory.classify(_:)` groups rows by chord and decides whether the clash is menu-only, system shadow, tool overlap, or a multi-source collision.

```mermaid
sequenceDiagram
    participant Caller as "Caller"
    participant Scanner as "Specific Config Scanner"
    participant Base as "ConfigFileScanner"
    participant Model as "BindingItem"
    participant Detector as "ConflictCategory"

    Caller->>Scanner: "scan(homeDirectory)"
    Scanner->>Base: "firstExistingPath / readText / propertyList"
    Base-->>Scanner: "[ConfigBinding]"
    Caller->>Base: "item(binding, tool: ConfigTool)"
    Base->>Model: "init(chord, title, group, source: .configFile, configTool)"
    Model-->>Caller: "BindingItem"
    Caller->>Detector: "classify([BindingItem])"
    Detector-->>Caller: "ConflictCategory"
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

## Detailed Component Analysis

### `ConfigBinding`: The Emitted Row Contract
`ConfigBinding` is intentionally minimal: `chord` and `title`. This lets parsers assert on discovered behaviour without building or mocking a full `BindingItem`. The comment on the type makes this explicit — tests compare chords and labels before any id, usage-key, or localisation model is involved.

Because scanners are required to pass through `ConfigFileScanner.item(_:tool:)`, the following values are effectively part of the contract even though they are set later:

| Aspect | Expected value for config scanners | Reason |
|---|---|---|
| `chord` | Normalised through `KeyChord.combo(...)` | Enables exact comparison, deduplication, and stable chart keys. |
| `title` | Read from the user's configuration wherever possible | Users recognise a shortcut by its label. |
| `group` | Single-element array containing the tool's display name | There is no menu path under which to place config bindings. |
| `source` | `.configFile` | Distinguishes external config bindings from menus, built-in fallbacks, and system shortcuts. |
| `appBundleID` | `nil` | These bindings are generally global; ownership comes from `configTool`. |
| `configTool` | The `ConfigTool` case that owns the binding | Drives layer ranking, owner counting, and grouping. |
| `usageKey` | `"<tool>|<cacheKey>"` when `chord` is non-empty | Scans across the same tool's own history without colliding with another tool. |

`ConfigBinding` conforms to `Hashable` and `Sendable`, so it can move between threads and be compared in tests. The important implementation note for maintainers is that `Hashable` identity currently follows the two declared properties. If a future change stores extra metadata on `ConfigBinding`, the hash and equality semantics will also need review.

```mermaid
classDiagram
    class ConfigBinding {
        +KeyChord chord
        +String title
    }

    class KeyChord {
        +Array~KeyStep~ steps
    }

    class KeyStep {
        +ModifierSet modifiers
        +KeyToken? key
        +Array~KeyToken~ alternates
    }

    class KeyToken {
        +String raw
    }

    class ModifierSet {
        +Int rawValue
        +Bool isEmpty()
        +bool isSuperset(of)
        +Array~ModifierSet~ ordered()
    }

    ConfigBinding --> KeyChord : "contains"
    KeyChord --> KeyStep : "composed of"
    KeyStep --> KeyToken : "uses"
    KeyStep --> ModifierSet : "carries"
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

### Conversion to a Catalog-Style Row
The conversion is deliberately tiny. `ConfigFileScanner.item(_:tool:)` constructs a `BindingItem` with:

- `chord`: copied directly from the binding.
- `title`: copied directly from the binding.
- `group`: `[tool.displayName]`.
- `isEnabled`: `true`.
- `source`: `.configFile`.
- `appBundleID`: `nil`.
- `configTool`: the owning `ConfigTool`.

The group choice matters more than it looks. Because config bindings carry no accessibility path, the tool's human-readable name is the only authoritative heading for where the row came from. That is why `displayGroup` normally equals the tool name, while application-scoped rows obtain their heading from `group.first`, which holds the top-level menu folder.

`BindingItem`'s initializer also runs the title through `DescriptionCleaner`, so scanners should supply readable natural-language text rather than a raw JSON snippet or numeric code. The stable identifier and usage key are computed inside the initializer and depend on the same ownership fields described above.

| Input | `BuiltInCatalog` style output |
|---|---|
| `entry.bundleID` | Becomes `appBundleID`, which may be `nil` for system-wide entries. |
| `entry.descriptor` | Becomes `KeyChord(descriptor:)`. |
| Localised title | Becomes `BindingItem.title`. |
| `entry.group` | Becomes `group` via its localised `titleKey`. |
| Source | Explicitly `.builtIn`. |

For config bindings, the same destination shape is reached through `ConfigFileScanner.item(_:tool:)` instead of `BuiltInCatalog.items(language:)`. Both produce `BindingItem`, but `BuiltInCatalog` carries an optional real `appBundleID` and a genuine localisable group, whereas config bindings rely on `configTool`.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)

### Generating `BindingConflict` Rows for ConflictCenter
`ConflictDetector` receives `BindingItem` values. `ConfigBinding` never reaches it directly.

Two decisions happen at this point:

1. **Grouping** — Items sharing the same effective chord belong to one `BindingConflict`.
2. **Classification** — `ConflictCategory.classify(_:)` inspects layers and owners. A group with no always-on binding is `.menuOrder`, meaning the frontmost app resolves it internally. Otherwise the category ranges from a single-sided shadow through overlapping rules of one tool to collisions between two installed tools.

| Scenario | Classification outcome |
|---|---|
| Only menu items share the chord | `.menuOrder` |
| One macOS shortcut vs. one menu item | `.systemShadow` |
| One tool binding vs. one menu item | `.toolShadow` |
| Same tool declares the same chord twice | `.toolSelfOverlap` |
| Two macOS shortcuts | `.systemVsSystem` |
| System shortcut and one installed tool | `.systemVsTool` |
| Two installed tools | `.toolVsTool` |

Ownership is counted per distinct owner, not per row. This means a single tool that binds the same chord in two different rules contributes only one owner, and therefore does not masquerade as a cross-tool collision.

**Section sources**
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)
- [ConflictDetector.swift:201-321](file://Kaname/Core/Pure/ConflictDetector.swift#L201-L321)

### Invariants Every Scanner Must Honor
These rules follow from the design comments and from the way `BindingItem.makeID` and `makeUsageKey` assemble ownership:

- **`chord` must be normalised.** Emit `.combo(modifiers, token)` rather than a bare `KeyToken`. `KeyChord` is the shared representation used everywhere for comparison, sorting, cache keys, and conflict grouping.
- **Duplicate chords from the same source must not both emit rows unless they intentionally resolve differently.** If your tool lists the same combo twice, prefer emitting exactly one deterministic representative and let `ConflictCategory.toolSelfOverlap` describe the rest. Emitting multiple identical rows inflates owner counts and confuses ordering.
- **`bundleID` is optional and usually absent for non-app sources.** Set `appBundleID: nil` for Alfred, Hammerspoon, Karabiner, skhd, Keyboard Maestro, and BetterTouchTool unless your scanner genuinely resolves an owning application. Ownership is conveyed through `ConfigTool` for config bindings.
- **`sourcePath` must be stable across rescans.** The contract does not store a scanner-chosen path in `BindingItem`. Instead, stability comes from `configTool`, chord, group, title, and `axPath`. Rescanning the same tool therefore yields interchangeable values with the same identity.
- **Empty results are normal for missing or unreadable files.** A tool that is not installed is not an error. The scan loop records the count for that tool and continues.
- **Do not claim app scoping unless the tool says so.** BetterTouchTool scans do walk a parent chain and detect `BT.G`; everything else defaults to global ownership.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

### `ConfigFileScanner` Base Helpers
The base helper provides file traversal, size protection, format decoding, and character-to-token lookup. Individual scanners compose these rather than duplicating filesystem code.

| Helper | Responsibility | Important detail |
|---|---|---|
| `maxConfigBytes` | Cutoff preventing unbounded memory use | 50 MB by default; applies to both plist/JSON reads and the initial attribute check. |
| `functionKeyNames` | Shared spelling table for F1–F20 | Keeps Karabiner, Hammerspoon, and skhd consistent. |
| `scan(tools:)` | Orchestrates all registered tools | Records `counts[tool] = bindings.count`, including empty scanners. |
| `bindings(for:homeDirectory:)` | Dispatches to the correct scanner | New tools are added here and as a case of `ConfigTool`. |
| `item(_:tool:)` | Converts a `ConfigBinding` to `BindingItem` | Fixes `group` and ownership. |
| `firstExistingPath(candidates:homeDirectory:fileManager:)` | Selects the first present path among candidates | Relative paths are expanded against the home directory. |
| `readData(atPath:limit:fileManager:)` | Reads bytes and refuses oversized files | Checks `.size` first, then falls back to reading. Returns `nil` on size refusal or IO failure. |
| `readText(atPath:limit:fileManager:)` | UTF-8 decode of `readData` | Non-UTF-8 content returns `nil` rather than garbage. |
| `scanTextConfig(searchPaths:homeDirectory:fileManager:parse:)` | Common skeleton for text-based tools | Missing file, failed read, or malformed text all become an empty list. |
| `propertyList(from:)` | Decodes a plist tolerating non-plist data | Returns `nil` instead of throwing. |
| `jsonObject(from:)` | Decodes JSON tolerant of invalid data | Returns `nil` instead of throwing. |
| `token(forCharacter:)` | Maps single-character inputs to `KeyToken` | Used by several tools for plain letters, digits, and punctuation. |

Partial failures are handled uniformly:

- A missing config file produces zero bindings for that tool.
- An oversized file is rejected safely.
- Invalid JSON or plist contents cause the affected parse step to return `nil` and the binding to be skipped.
- A tool that simply does not exist is indistinguishable from one whose config was temporarily inaccessible — both contribute zero bindings and a recorded zero count.

This design is why the documentation objective can state that scanners report partial failures without aborting the scan: `scan(tools:)` iterates tools independently, and individual bind-building loops skip entries whose metadata could not be resolved.

```mermaid
flowchart TD
    Start(["scan(tools:)"]) --> Loop["For each ConfigTool"]
    Loop --> Find["firstExistingPath(candidates, home)"]
    Find --> Found{"Found?"}
    Found -->|"No"| Empty["Record count as 0"]
    Found -->|"Yes"| Read["readText(path, limit)"]
    Read --> Readable{"Readable?"}
    Readable -->|"No"| Empty
    Readable -->|"Yes"| Parse["parse(text) -> [ConfigBinding]"]
    Parse --> Convert["item(binding, tool) -> BindingItem"]
    Convert --> Collect["Collect into result.items"]
    Empty --> Next{"More tools?"}
    Collect --> Next
    Next -->|"Yes"| Loop
    Next -->|"No"| Done(["Return ConfigScanResult"])
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)

### How Each Scanner Realises the Contract
Every existing scanner follows the same template. This section summarises each implementation's choices rather than restating source lines.

| Scanner | Configuration location(s) | Title source | Special handling |
|---|---|---|---|
| `AlfredScanner` | `prefs.json` `current` bundle, standard `Alfred.alfredpreferences/workflows` | Workflow `name`, `bundleid`, or `"Alfred workflow"` | Requires non-empty `hotstring`; ignores disabled workflows. |
| `HammerspoonScanner` | `.hammerspoon/init.lua` | Third argument when present, otherwise `"Hammerspoon hotkey"` | Strips Lua comments; rejects variable-backed modifier tables. |
| `BetterTouchToolScanner` | Newest `btt_data_store.version_*` SQLite file | Trigger description, gesture notes, or predefined action name | Skips app-scoped rows except `BT.G`; reads database read-only. |
| `KeyboardMaestroScanner` | `Keyboard Maestro Macros.plist` | Group and macro names joined by `›` | Skips inactive groups and macros; filters only `HotKey` triggers. |
| `KarabinerScanner` | `karabiner.json` selected profile | Rule description or `"Karabiner rule"` | Requires non-empty mandatory modifiers; skips bare-key remaps. |
| `SkhdScanner` | `.config/skhd/skhdrc` or `.skhdrc` | Command portion of the line | Requires a final ` - ` separator and at least one modifier; skips mode blocks. |

All six ultimately append `ConfigBinding(chord: .combo(modifiers, token), title: ...)`. None inject a `bundleID`. All convert unknown named keys through shared tables or by falling back to `ConfigFileScanner.token(forCharacter:)`.

**Section sources**
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)

### Minimal Custom Scanner Example
To add support for a new third-party keyboard tool, follow this pattern:

1. Add a `ConfigTool` case. Give it `displayName`, `layer`, and `relativeSearchPaths`.
2. Add a case to `ConfigFileScanner.bindings(for:homeDirectory:)`.
3. Create a nonisolated `enum ToolScanner` with a static `scan(homeDirectory:fileManager:) -> [ConfigBinding]`.
4. Reuse `ConfigFileScanner.firstExistingPath`, `readText`, `propertyList`, and `jsonObject` rather than implementing filesystem logic.
5. Convert every viable trigger to `ConfigBinding(chord: .combo(modifiers, token), title: ...)`.
6. Skip ambiguous rows silently; do not throw to abort the scan.
7. If the tool owns app-scoped bindings, record the owning bundle ID in the caller and set `appBundleID` accordingly. Pure config bindings normally remain global.
8. Verify the parser with a fixture function similar to the existing tests, asserting chord composition and titles without touching disk.

A concise conceptual sketch of the call pattern is:

```swift
// Conceptual outline only.
func scan(homeDirectory: URL, fileManager: FileManager = .default) -> [ConfigBinding] {
    guard let path = ConfigFileScanner.firstExistingPath(
        searchPaths, homeDirectory: homeDirectory, fileManager: fileManager
    ),
          let text = ConfigFileScanner.readText(atPath: path, fileManager: fileManager)
    else {
        return []
    }

    var bindings: [ConfigBinding] = []
    for event in parsedEvents(in: text) {
        guard let modifiers = resolveModifiers(event),
              let token = resolveToken(event)
        else { continue }

        bindings.append(ConfigBinding(
            chord: .combo(modifiers, token),
            title: extractLabel(event)
        ))
    }

    return bindings
}
```

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigScannerTests.swift:1-200](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L1-L200)

## Dependency Analysis
`ConfigBinding` depends only on `KeyChord`. `BindingItem` depends on `KeyChord`, `BindingSource`, `ConfigTool`, and `DescriptionCleaner`. `ConflictDetector` consumes `BindingItem` values together with `ShortcutLayer` and `ConflictCategory`.

```mermaid
graph LR
    KeyChord["KeyChord"] --> ConfigBinding["ConfigBinding"]
    ConfigFileScanner["ConfigFileScanner"] --> ConfigBinding
    ConfigTool["ConfigTool"] --> BindingItem["BindingItem"]
    ConfigFileScanner --> BindingItem
    DescriptionCleaner["DescriptionCleaner"] --> BindingItem
    ShortcutLayer["ShortcutLayer"] --> ConflictCategory["ConflictCategory"]
    BindingItem --> ConflictCategory
    BuiltInCatalog["BuiltInCatalog"] --> BindingItem
    BindingItem --> BindingConflict["BindingConflict"]
    BindingConflict --> ConflictCategory
```

**Diagram sources**
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

### Coupling Notes
- Scanners depend on `ConfigFileScanner` for safe I/O and normalised key tokens, but they remain free of SwiftUI, Accessibility APIs, and presentation concerns.
- `BindingItem` absorbs id and usage-key generation, so downstream consumers see one immutable object with stable identity.
- `ConflictDetector` depends on layered classification rather than storing ownership strings itself. This keeps category derivation in one place and prevents stale state after rescans.
- There is no circular dependency between the scanning layer and the conflict layer; config scanners do not import `ConflictDetector`.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

## Performance Considerations
Several explicit safeguards affect scanner performance:

- **Size limits:** `maxConfigBytes` protects against corrupted files and symlinks pointing at very large targets. `BetterTouchToolScanner` performs a similar pre-check before opening its store.
- **Single pass through config trees:** Alfred enumerates workflow directories once and reads each `info.plist` up to the size limit. Karabiner and skhd work on flat JSON/text inputs.
- **Read-only database access:** BetterTouchTool opens its store with `SQLITE_OPEN_READONLY` and avoids WAL checkpoints, so a running tool cannot stall or mutate during the scan.
- **Parse isolation:** Text-based scanners keep parsing pure and separate from disk I/O, which also keeps test fixtures cheap.
- **No unbounded recursion:** BetterTouchTool bounds its parent-chain walk to 32 hops to defend against cyclic container chains.
- **Avoid duplicate rows:** Emitting one row per logical binding reduces post-scan grouping cost and prevents inflated owner counts.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)

## Troubleshooting Guide

| Symptom | Likely cause | Where to look |
|---|---|---|
| A scanner emits nothing even though the tool is installed | Configuration path does not match `ConfigTool.relativeSearchPaths` | `ConfigFileScanner.firstExistingPath` and the tool's `relativeSearchPaths`. |
| A huge plist or JSON silently disappears | File exceeds `maxConfigBytes` | `ConfigFileScanner.maxConfigBytes` and `readData`. |
| One Alfred workflow appears as a bare letter conflict | Unassigned trigger passed validation | Alfred requires a non-empty `hotstring`. |
| A Hammerspoon binding is skipped entirely | Modifiers or key reference variables | `HammerspoonScanner.modifiers(fromModsArgument:)`. |
| A Karabiner rule does not appear | No mandatory modifiers were declared | `KarabinerScanner.mandatoryModifiers(in:)`. |
| A skhd line is ignored | Missing ` - ` separator, missing modifiers, or mode block | `SkhdScanner.bindings(from:)`. |
| Multiple rows claim the same conflict | Duplicate chord emitted from one tool | Consolidate into one representative row. |
| A conflict is labelled `.menuOrder` unexpectedly | No always-on binding shares the chord | `ConflictCategory.classify(_:)`. |
| Owner count seems too high | Duplicate rows from the same tool | Ensure one deterministic representative per logical binding. |
| A BTT trigger is absent | Row is app-scoped to something other than `BT.G` | `BetterTouchToolScanner.containerBundleID(of:jsonByPK:parentByPK:)`. |
| A KM trigger is absent | Macro or group is inactive, or trigger is not `HotKey` | `KeyboardMaestroScanner.bindings(fromPlist:)`. |

Validation guidance:

- Check chord equality in unit tests using `KeyChord.combo(...)`.
- Assert titles against fixture fixtures rather than relying on random workspace state.
- Confirm that missing tools contribute zero bindings and a zero entry in `ConfigScanResult.counts`.
- Use `BuiltInCatalog` tests as a reference for no-duplicate-chord checks within one scope.

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigScannerTests.swift:1-200](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L1-L200)
- [BuiltInCatalogTests.swift:1-34](file://Tests/KanameCoreTests/BuiltInCatalogTests.swift#L1-L34)

## Conclusion
The shared emitted row contract is deliberately narrow: `ConfigBinding` carries a normalised `KeyChord` and a user-facing `title`. Everything else — owner attribution, stability, group headings, exclusion of app-scoped BTT bindings, conflict categorisation, and partial-failure reporting — belongs to the surrounding infrastructure. A well-written custom scanner needs to understand only its own grammar and the three rules that matter most: normalise the chord, preserve the real title, and emit at most one logical row per unambiguous binding.

## Appendices

### Reference: `ConfigBinding` Field Summary

| Property | Type | Required? | Notes |
|---|---|---|---|
| `chord` | `KeyChord` | Yes | Must represent the discovered trigger. Prefer `.combo(modifiers, token)` for shortcuts. |
| `title` | `String` | Yes | Keep it descriptive. Generic fallbacks make conflict triage harder. |

| Related contract field | Where it is set | Purpose |
|---|---|---|
| `bundleID` | Usually `nil` for config bindings | Ownership is represented by `ConfigTool.configTool` instead. |
| `menuTitle` | Not stored on `ConfigBinding` | Derived from `group.first`, normally the tool display name. |
| `sourcePath` | Not stored on `BindingItem` | Stability comes from `configTool`, chord, group, title, and `axPath`. |
| `commandKey` | Not present | Use `binding.chord.cacheKey` or `BindingItem.usageKey`. |

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)