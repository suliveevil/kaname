# Formatting, Sanitization & Export Types

<cite>
**Referenced Files in This Document**
- [Sanitizer.swift](file://Kaname/Core/Pure/Sanitizer.swift)
- [DescriptionCleaner.swift](file://Kaname/Core/Pure/DescriptionCleaner.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [KeyFormatter.swift](file://Kaname/Core/Pure/KeyFormatter.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [SanitizerTests.swift](file://Tests/KanameCoreTests/SanitizerTests.swift)
- [DescriptionCleanerTests.swift](file://Tests/KanameCoreTests/DescriptionCleanerTests.swift)
- [MarkdownExporterTests.swift](file://Tests/KanameCoreTests/MarkdownExporterTests.swift)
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
This document describes three pure (stateless) types that sit at the boundary between raw UI data and what is shown to the user or written out for export: `Sanitizer`, `DescriptionCleaner`, and `MarkdownExporter`. They exist because data arriving from accessibility APIs and diagnostic pipelines is noisy and sometimes unsafe — it must be cleaned, redacted, grouped, and formatted before it reaches the panel rows or an exported file.

All three types live in the pure target (`Kaname/Core/Pure`), are marked `nonisolated`, and perform only string manipulation. They do not touch the network, the filesystem, or application settings directly; I/O and state access happen in the callers around them.

## Project Structure
The three types form a small layer of "presentation-safe" transformations that higher layers (menu scanning, search session, diagnostics logging) call into:

```mermaid
graph TB
    subgraph "Pure presentation types"
        Sanitizer["Sanitizer"]
        DescriptionCleaner["DescriptionCleaner"]
        MarkdownExporter["MarkdownExporter"]
    end

    subgraph "Shared presentation helpers"
        KeyFormatter["KeyFormatter"]
        L10n["L10n"]
    end

    subgraph "Consumers"
        SearchSession["SearchSession<br/>(makeSearchMarkdown)"]
        FileLogStore["FileLogStore<br/>(log write boundary)"]
        PanelRowBuilder["Panel row builders"]
    end

    SearchSession --> MarkdownExporter
    MarkdownExporter --> KeyFormatter
    MarkdownExporter --> L10n
    FileLogStore --> Sanitizer
    PanelRowBuilder --> DescriptionCleaner
```

**Diagram sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [SearchSession.swift:294-306](file://Kaname/Core/Engine/SearchSession.swift#L294-L306)

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

## Core Components

| Type | Purpose | Public API | Side effects |
| --- | --- | --- | --- |
| `Sanitizer` | Redact secrets and clamp lengths in any string that may reach disk or logs. | `prepare(message:homePrefix:)` → `String`<br/>`redact(_:)` → `String`<br/>`stripControlCharacters(_:)` → `String`<br/>`clamp(_:limit:)` → `String` | None. All rules are compiled once; failures are recorded in `failedPatterns`. |
| `DescriptionCleaner` | Normalize AX menu titles so identical logical commands do not produce duplicate rows. | `clean(_:)` → `String`<br/>`truncate(_:maxLength:)` → `String` | None. Uses the shared placeholder constant `placeholder`. |
| `MarkdownExporter` | Render shortcut search results as grouped Markdown suitable for copy-paste or save. | `render(appName:items:style:language:generatedAt:timeZone:)` → `String` | None. Formats using `KeyFormatter` and `L10n`. |

All public initializers are static functions on `enum` values; none take instance state.

**Section sources**
- [Sanitizer.swift:22-156](file://Kaname/Core/Pure/Sanitizer.swift#L22-L156)
- [DescriptionCleaner.swift:11-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L11-L45)
- [MarkdownExporter.swift:2-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L2-L64)

## Architecture Overview

```mermaid
sequenceDiagram
    participant Log as "FileLogStore"
    participant San as "Sanitizer"
    participant Cleaner as "DescriptionCleaner"
    participant Session as "SearchSession"
    participant Exporter as "MarkdownExporter"
    participant KF as "KeyFormatter"
    participant L as "L10n"

    Log->>San: prepare(message, homePrefix)
    San->>San: stripControlCharacters(message)
    San-->>Log: lines with newlines neutralised
    Note over Log,San: then redact URL query values, tokens, emails, hex, base64

    Session->>Exporter: render(appName, items, style, language)
    Exporter->>L: string(.groupSystem, language)
    L-->>Exporter: localized group label
    Exporter->>KF: render(chord, style)
    KF-->>Exporter: formatted key string
    Exporter-->>Session: markdown string

    PanelRowBuilder->>Cleaner: clean(rawTitle)
    Cleaner-->>PanelRowBuilder: normalized title
```

**Diagram sources**
- [Sanitizer.swift:100-155](file://Kaname/Core/Pure/Sanitizer.swift#L100-L155)
- [DescriptionCleaner.swift:20-44](file://Kaname/Core/Pure/DescriptionCleaner.swift#L20-L44)
- [MarkdownExporter.swift:6-63](file://Kaname/Core/Pure/MarkdownExporter.swift#L6-L63)
- [SearchSession.swift:294-306](file://Kaname/Core/Engine/SearchSession.swift#L294-L306)
- [KeyFormatter.swift:8-118](file://Kaname/Core/Pure/KeyFormatter.swift#L8-L118)
- [L10n.swift:197](file://Kaname/Core/Pure/L10n.swift#L197)

## Detailed Component Analysis

### Sanitizer

`Sanitizer` is a `nonisolated enum` that provides four static entry points plus one read-only observation point. It does not hold mutable global state — the rule table is built once by a closure and cached inside a `private static let`. A compile-time tolerance is implemented so a malformed regex skips the offending rule instead of crashing the app.

#### Public API

| Member | Signature | Returns | Notes |
| --- | --- | --- | --- |
| `prepare` | `(message: String, homePrefix: String? = nil) -> String` | Prepared message | Strips control characters, optionally replaces `homePrefix` with `"~"`, then applies redaction. Idempotent against re-entry into log boundaries. |
| `redact` | `(_ line: String) -> String` | Redacted line | Applies every compiled rule in order. Range is recomputed per rule so prior replacements never invalidate subsequent `NSRange`s. |
| `stripControlCharacters` | `(_ text: String) -> String` | Sanitized text | Replaces characters below `0x20` (except tab) and `0x7F` with spaces, guaranteeing one logical input stays one log line. |
| `clamp` | `(_ text: String, limit: Int = 80) -> String` | Clamped text | At most `limit` characters; when trimmed it appends `"…"`. Zero or negative budget returns `""`. Budget of `1` returns `"…"` only. |
| `redactedMarker` | `static let` | `"<redacted>"` | Placeholder inserted in place of secret payloads. |
| `failedPatterns` | `static var` | `[String]` | Patterns that could not compile. Empty after tests run. |

#### Redaction rules applied in order
1. Sensitive URL query keys (`api_key=`, `token=`, etc.) followed by their value.
2. Any other URL query segment (`?...=`) rewritten to `?<query>`, guarded by requiring `=`.
3. Bearer and Basic authorization headers with credentials ≥ 8 characters.
4. Bare `key=value` / `key: value` pairs for recognized key names.
5. Email addresses.
6. Long hex strings (≥ 32 hex digits).
7. Long base64 blobs (≥ 40 base64 chars, optional padding).

#### Valid-input examples
- `"why?because"` passes through unchanged because it has no `=` after `?`.
- `"GET https://api.example.com/v1/search?q=secret&token=abc123"` keeps the hostname but replaces query segments with `?<query>` and the sensitive token value with `<redacted>`.
- A plain Chinese message such as `"扫描完成：42 条快捷键 ✓"` survives intact.
- `"code=0a1b2c3d"` survives because it is under the 32-hex-digit threshold, so short hex values are not misclassified as secrets.

#### Invalid-input examples
- `"Authorization: Bearer abcdef1234567890"` retains the `"Bearer"` keyword but replaces the credential payload with `<redacted>`.
- `"contact someone@example.com about it"` becomes `"... <email> ..."`.
- `"token: ghp_0123456789abcdef"` becomes `"token: <redacted>"`.
- Input containing `\n`, `\r`, or `0x7F` is converted so those bytes cannot smuggle a second line into the log.

#### Invariants enforced by tests
- **Every pattern compiles**: `testEveryRuleCompiles` calls `redact` to force compilation and asserts `failedPatterns` is empty.
- **Redaction is idempotent**: running `redact` twice on the same line produces the same result, because markers contain no `=`-bearing payloads.
- **Household prefix becomes tilde**: `/Users/someone/...` with `homePrefix: "/Users/someone"` becomes `~/...`.
- **Clamp edges never trap**: budgets of `0`, `-1`, and `1` return `""`, `""`, and `"…"` respectively without crashing.
- **Menu titles stay bounded**: a 200-character input clamped to `80` yields exactly 80 characters ending in `"…"`.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [SanitizerTests.swift:1-130](file://Tests/KanameCoreTests/SanitizerTests.swift#L1-L130)

#### Data flow for `prepare`

```mermaid
flowchart TD
    Start(["prepare(message, homePrefix)"]) --> Strip["stripControlCharacters(message)"]
    Strip --> CheckPrefix{"homePrefix provided<br/>and non-empty?"}
    CheckPrefix -->|Yes| Replace["Replace homePrefix with ~"]
    CheckPrefix -->|No| Skip["Skip prefix replacement"]
    Replace --> Redact["Apply each compiled redaction rule"]
    Skip --> Redact
    Redact --> Return(["Return sanitized string"])
```

**Diagram sources**
- [Sanitizer.swift:100-127](file://Kaname/Core/Pure/Sanitizer.swift#L100-L127)

### DescriptionCleaner

`DescriptionCleaner` is a `nonisolated enum` whose job is to make AX menu titles safe for a fixed-width panel column. Accessibility returns raw titles that often contain tabs, newlines, non-breaking spaces, trailing shortcut glyphs like `⌘S`, duplicated whitespace, and a leading `+` marker used by some apps.

#### Public API

| Member | Signature | Returns | Notes |
| --- | --- | --- | --- |
| `placeholder` | `static let` | `"—"` | Used when cleaning yields an empty string. Chosen specifically because it reads as "nothing here" rather than repeating the shortcut. |
| `clean` | `(_ raw: String) -> String` | Cleaned title | Normalizes whitespace, strips trailing shortcut hints and leading `+`, then trims again. |
| `truncate` | `(_ text: String, maxLength: Int) -> String` | Truncated title | Guarantees at most `maxLength` characters, appending `"…"` when cut. Budget ≤ 1 returns the input unchanged. |

#### Cleaning steps
1. Replace literal `\t`, `\n`, and `0x00A0` (non-breaking space) with a regular space.
2. Split on any whitespace character and rejoin with a single space (collapses repeated runs).
3. Trim leading/trailing whitespace.
4. Strip a trailing hint matching `\<modifier><alphanumerics>$` where modifiers are `⌘⌥⌃⇧`; this prevents the title from duplicating the keycap shown beside it.
5. Trim again.
6. Repeatedly remove a leading `+` and trim after each removal.
7. If the result is empty, return `placeholder` instead of an empty string.

#### Valid-input examples
- `"  Save   As…\t⌘S "` → `"Save As…"`.
- `"Open\u{00A0}Recent"` → `"Open Recent"`.
- `"Continue →"` remains `"Continue →"` because the trailing arrow is not a modifier glyph pattern.

#### Invalid-input examples
- `"+file"` → `"file"`.
- An overly long title passed to `truncate("abcdefghij", maxLength: 5)` → `"abcd…"`.
- A title shorter than the budget passes through unchanged, e.g. `truncate("abc", maxLength: 5)` → `"abc"`.

#### Invariants enforced by tests
- Whitespace collapsing and hint stripping both pass.
- A meaningful trailing arrow is preserved.
- Leading `+` is removed.
- Truncation counts include the ellipsis, with exact counts verified for both truncated and untruncated cases.

**Section sources**
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)
- [DescriptionCleanerTests.swift:1-23](file://Tests/KanameCoreTests/DescriptionCleanerTests.swift#L1-L23)

### MarkdownExporter

`MarkdownExporter` is a `nonisolated enum` that renders a list of `BindingItem` values into a Markdown document grouped by display group, with a heading per application and a two-column Shortcut/Action table. It is used by the search palette export action via `SearchSession.makeSearchMarkdown()`.

#### Public API

| Member | Signature | Returns | Notes |
| --- | --- | --- | --- |
| `render` | `(appName: String, items: [BindingItem], style: KeyFormatter.Style, language: AppLanguage, generatedAt: Date = .now, timeZone: TimeZone = .current) -> String` | Markdown string | Produces a top-level H1, an italicized generation banner, a separate `##` section per group, and a pipe-delimited table per group. |

#### Output format
- Line 1: `# Kaname — {appName}`
- Line 2: blank
- Line 3: `_Generated {ISO8601 timestamp} · {count} shortcuts_`
- One block per group: `## {group}`, blank, table header `| Shortcut | Action |`, blank, one `| {chord} | {title} |` row per item, then a blank line.
- Footer: a horizontal rule, a blank line, and a generated-by line pointing to the repository.

#### Grouping behavior
- Items are bucketed by `item.displayGroup`.
- If `displayGroup` is empty, the localized fallback `L10n.string(.groupSystem, language: language)` is used.
- Groups appear in first-seen order.
- Empty buckets are skipped.

#### Column formatting rules
- **Shortcut column**: uses `KeyFormatter.render(item.chord, style:)`; if `item.chord` is empty, falls back to `KeyFormatter.noShortcutPlaceholder` (`"—"`). Pipe characters are escaped as `\|` so the table is not broken.
- **Action column**: uses `item.title` with pipes escaped. If `item.isEnabled` is `false`, ` _(unavailable)_` is appended.

#### Link to the search palette export action
`SearchSession.makeSearchMarkdown()` builds the title from either the scope name (when a scope is active) or the app name, and chooses between `searchItems` (no query) and `state.search.results` (query present) before delegating to `MarkdownExporter.render` with the palette's current `searchKeyStyle` and localization language. This means exporting always matches the rendered style the user sees.

#### Valid-input example
Two items — `Copy | Paste` in group `Edit` and `Save As` in group `File` with `isEnabled == false` — produce:
- `# Kaname — Demo`
- `## Edit`
- `| \u{0060}⌘C\u{0060} | Copy \\| Paste |`
- `## File`
- `| \`⌘S\` | Save As _(unavailable)_ |`

#### Invariants enforced by tests
- The top-level heading contains the application name.
- Each distinct group appears as its own `##` section.
- Pipe characters in titles are escaped.
- Disabled items carry the `_(unavailable)_` suffix.

**Section sources**
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [MarkdownExporterTests.swift:1-24](file://Tests/KanameCoreTests/MarkdownExporterTests.swift#L1-L24)
- [SearchSession.swift:294-306](file://Kaname/Core/Engine/SearchSession.swift#L294-L306)

#### Grouping algorithm

```mermaid
flowchart TD
    Start(["render(appName, items, ...)"]) --> BuildBanner["Append H1 and italicized banner"]
    BuildBanner --> InitBuckets["Initialize order + buckets"]
    InitBuckets --> LoopItems{"More items?"}
    LoopItems -->|Yes| DecideGroup{"displayGroup empty?"}
    DecideGroup -->|Yes| UseFallback["Use L10n.groupSystem(language)"]
    DecideGroup -->|No| UseLabel["Use displayGroup"]
    UseFallback --> AppendBucket["Append group to order if new"]
    UseLabel --> AppendBucket
    AppendBucket --> Collect["Append item to buckets[group]"]
    Collect --> LoopItems
    LoopItems -->|No| LoopGroups{"More groups?"}
    LoopGroups -->|Yes| EmitHeader["Emit '## {group}' and table header"]
    EmitHeader --> EmitRows{"More rows in group?"}
    EmitRows -->|Yes| EmitRow["Escape pipes in chord and title,<br/>append disabled suffix if needed"]
    EmitRow --> EmitRows
    EmitRows -->|No| LoopGroups
    LoopGroups -->|No| EmitFooter["Emit separator and generated-by line"]
    EmitFooter --> Join(["Join all lines with newlines"])
```

**Diagram sources**
- [MarkdownExporter.swift:6-63](file://Kaname/Core/Pure/MarkdownExporter.swift#L6-L63)
- [KeyFormatter.swift:8-40](file://Kaname/Core/Pure/KeyFormatter.swift#L8-L40)
- [L10n.swift:197](file://Kaname/Core/Pure/L10n.swift#L197)

## Dependency Analysis

```mermaid
classDiagram
    class Sanitizer {
        +redactedMarker : String
        +failedPatterns : [String]
        +prepare(message, homePrefix) String
        +redact(line) String
        +stripControlCharacters(text) String
        +clamp(text, limit) String
    }

    class DescriptionCleaner {
        +placeholder : String
        +clean(raw) String
        +truncate(text, maxLength) String
    }

    class MarkdownExporter {
        +render(appName, items, style, language, generatedAt, timeZone) String
    }

    class KeyFormatter {
        <<enum>>
        +Style : symbols, words
        +render(chord, style) String
        +segments(for, style) [Segment]
        +noShortcutPlaceholder : String
    }

    class L10n {
        <<enum>>
        +string(key, language) String
    }

    class BindingItem {
        +chord : KeyChord
        +title : String
        +displayGroup : [String]
        +isEnabled : Bool
    }

    MarkdownExporter --> KeyFormatter : "uses"
    MarkdownExporter --> L10n : "uses"
    MarkdownExporter --> BindingItem : "consumes"
```

**Diagram sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [KeyFormatter.swift:8-118](file://Kaname/Core/Pure/KeyFormatter.swift#L8-L118)
- [L10n.swift:197](file://Kaname/Core/Pure/L10n.swift#L197)

- `Sanitizer` depends only on `Foundation` and owns its own immutable rule table.
- `DescriptionCleaner` depends only on `Foundation` and uses a private set of modifier glyph characters.
- `MarkdownExporter` depends on `KeyFormatter` for chord rendering and `L10n` for the system group fallback, and consumes the `BindingItem` model.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

## Performance Considerations

- **Compilation of sanitization rules happens once.** `Sanitizer.compilation` is a `private static let` evaluated lazily on first use, and `compiled` caches the compiled rules. Tests assert it never fails, so the production path has zero allocation cost beyond the first invocation.
- **Rule matching recomputes ranges.** Because each replacement changes the string length, the range is recomputed per rule rather than reused. This trades a small amount of work for safety: reusing a stale range was historically the exact crash vector this code exists to avoid.
- **`DescriptionCleaner.clean` performs a handful of linear passes** over a short title: a few `replacingOccurrences`, one `split`-based collapse, one trimming pass, a single regex match for the trailing hint, and repeated `removeFirst` calls for leading `+`. For menu titles this is negligible and avoids repeated parsing in views.
- **`MarkdownExporter.render` scans the item list twice:** once to build ordered buckets, once to emit rows. Bucket building uses a dictionary keyed by group name; insertion is O(1) per item. Table emission is strictly linear in the number of items.
- **Formatting reuse.** `KeyFormatter.segments` splits chords once for the segmented view, so `MarkdownExporter.render` can join segments without reparsing the whole chord.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

| Symptom | Likely cause | Resolution |
| --- | --- | --- |
| A token or email still appears in a log file. | A custom pattern was added that did not trigger the expected rule, or `failedPatterns` is non-empty. | Inspect `Sanitizer.failedPatterns`. Every failing pattern is named in the failure record. Run the sanitizer test suite — `testEveryRuleCompiles` will fail on any typo. |
| A host name disappeared from a URL line. | Rule 2 matched a bare segment without `=`. This is guarded by requiring `=`; a genuine regression would surface through `testQueryWithoutEqualsIsLeftAlone`. | Add a regression case. The existing test guarantees `"why?because"` is untouched. |
| A log line split across multiple rows unexpectedly. | Control characters were present and escaped the boundary. Verify `stripControlCharacters` replaced them with spaces. | Add a test covering the specific byte. `testControlCharactersCannotForgeASecondLine` covers `\n`, `\r`, and `0x7F`. |
| Menu row titles contain duplicates for logically identical commands. | `DescriptionCleaner` did not strip a trailing hint or collapsed whitespace differently than expected. | Check whether the title ends with a modifier glyph pattern and whether `leading +` handling applies. See `testCollapsesWhitespaceAndStripsHint`. |
| Exported Markdown breaks inside tables. | A title contained a pipe `|` that was not escaped. | Ensure titles are escaped before rendering. `testRendersGroupedTable` asserts the escaped form. |
| Disabled shortcut rows show no indicator. | `item.isEnabled` was true when it should have been false, or the suffix was stripped somewhere else. | Verify `isEnabled` flows through to the exporter. |
| Export style differs from the panel. | The palette uses `searchKeyStyle`, which must be passed to `render` instead of a snapshot style. | Confirm `makeSearchMarkdown()` forwards `state.settings.searchKeyStyle`. |

**Section sources**
- [SanitizerTests.swift:1-130](file://Tests/KanameCoreTests/SanitizerTests.swift#L1-L130)
- [DescriptionCleanerTests.swift:1-23](file://Tests/KanameCoreTests/DescriptionCleanerTests.swift#L1-L23)
- [MarkdownExporterTests.swift:1-24](file://Tests/KanameCoreTests/MarkdownExporterTests.swift#L1-L24)
- [SearchSession.swift:294-306](file://Kaname/Core/Engine/SearchSession.swift#L294-L306)

## Conclusion

`Sanitizer`, `DescriptionCleaner`, and `MarkdownExporter` provide a consistent contract for turning messy AX and diagnostic strings into presentation-safe output. `Sanitizer` guarantees that nothing sensitive escapes to disk, that messages stay one line, and that lengths never explode — all backed by a compile-checked rule table. `DescriptionCleaner` removes the cosmetic noise of AX titles so identical logical commands produce single panel rows. `MarkdownExporter` turns search results into a human-readable, group-localized, keyboard-style-consistent Markdown sheet, consumed directly by the search palette's export action. None of the three touch the network or the filesystem; they accept values and return values, making them straightforward to test and compose.

[No sources needed since this section summarizes without analyzing specific files]