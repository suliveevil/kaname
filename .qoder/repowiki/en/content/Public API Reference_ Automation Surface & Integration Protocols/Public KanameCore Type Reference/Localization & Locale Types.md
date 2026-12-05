# Localization & Locale Types

<cite>
**Referenced Files in This Document**   
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [Localization.swift](file://Kaname/Core/Services/Localization.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift)
- [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift)
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [LocalizationTests.swift](file://Tests/KanameCoreTests/LocalizationTests.swift)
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
This document explains Kaname’s localization surface and its locale-safe design. The project keeps domain enums as pure types while attaching `L10nKey` labels only where a user-facing label is needed. A small runtime service then resolves the active language, fetches a translated string, and formats it with arguments. Pure types never carry localized text, so they remain deterministic, serializable, testable, and free of locale-side effects.

The main concepts are:
- `L10nKey`: a stable, code-backed identifier for every user-visible string.
- `titleKey`: an optional property on setting enums that converts a pure value into an `L10nKey`.
- `Localization`: a main-thread service that reads the active language and exposes `text(_:)` and `format(_:arguments:)`.
- Translation tables stored alongside `L10nKey`, providing English and Simplified Chinese values.

The enforcement rules are visible in the test suite, which checks that every key has both translations and does not fall back to its raw name.

## Project Structure
Localization spans three layers:

| Layer | Responsibility | Key file |
|---|---|---|
| Pure data model | Defines `L10nKey`, language options, translation entries, and locale-free enum labels | [L10n.swift](file://Kaname/Core/Pure/L10n.swift) |
| Core settings enums | Represent configuration choices without embedded strings; expose `titleKey` when a UI label exists | [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift) |
| Runtime service | Resolves the effective language and returns formatted strings | [Localization.swift](file://Kaname/Core/Services/Localization.swift) |
| Presentation layer | Displays resolved strings through SwiftUI | [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift), [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift) |
| Direct callers | Use `L10n.string` when no shared service instance is available | [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift), [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift), [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift), [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift) |

```mermaid
graph TB
    Pure["Pure L10nKey<br/>and translation table"] --> Service["Localized string lookup"]
    SettingsEnums["Setting enums<br/>with titleKey"] --> Pure
    Service --> View["UI view models"]
    View --> Text["SwiftUI labels and buttons"]
    DirectCallers["Direct L10n.string callers"] --> Service
    Tests["Verification tests"] --> Pure
```

**Diagram sources**
- [L10n.swift:9-775](file://Kaname/Core/Pure/L10n.swift#L9-L775)
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [OverlayView.swift:22-1158](file://Kaname/UI/Overlay/OverlayView.swift#L22-L1158)
- [LocalizationTests.swift:1-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L1-L33)

**Section sources**
- [L10n.swift:9-775](file://Kaname/Core/Pure/L10n.swift#L9-L775)
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)

## Core Components

### L10nKey
`L10nKey` is the single source of truth for user-visible identifiers. It is a nonisolated, `String`-backed Swift enumeration that conforms to `CaseIterable` and `Sendable`. The `.rawValue` is stable but should not be treated as readable text; the documentation must use keys such as `triggerKey`, not their underlying string values.

Translation rows associate each key with two plain strings: English and Simplified Chinese. The lookup prefers the current language and falls back to the key’s raw name when a row is missing.

**Design implications:**
- Every case can be iterated automatically by the test suite.
- New keys can be validated without editing multiple view files.
- String formatting uses standard argument placeholders instead of concatenated strings.

**Section sources**
- [L10n.swift:19-775](file://Kaname/Core/Pure/L10n.swift#L19-L775)
- [Localization.swift:11-20](file://Kaname/Core/Services/Localization.swift#L11-L20)
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)

### AppLanguage and Language Resolution
`AppLanguage` expresses a user preference as one of:
- System language
- English
- Chinese

The system choice is resolved through `L10n.resolvedLanguage(preference:preferred:)`. When the preference is `.system`, the first preferred locale is lowercased and checked for the `"zh"` prefix. If none matches, the result is `.english`. Calling code supplies either the actual user preference or an explicit default language.

```mermaid
flowchart TD
    Start(["Resolved language call"]) --> Check{"Preference is .system?"}
    Check -->|"No"| ReturnExplicit["Return the requested language"]
    Check -->|"Yes"| TakeFirst["Take first preferred locale"]
    TakeFirst --> Normalize["Lowercase the locale"]
    Normalize --> HasFallback{"Has valid value?"}
    HasFallback -->|"No"| UseEnglish["Use English as fallback"]
    HasFallback -->|"Yes"| IsChinese{"Starts with zh?"}
    IsChinese -->|"Yes"| UseChinese["Use Chinese"]
    IsChinese -->|"No"| UseEnglish
    UseExplicit["Explicit preference"] --> End(["Concrete AppLanguage"])
    UseChinese --> End
    UseEnglish --> End
```

**Diagram sources**
- [L10n.swift:4-73](file://Kaname/Core/Pure/L10n.swift#L4-L73)

**Section sources**
- [L10n.swift:4-73](file://Kaname/Core/Pure/L10n.swift#L4-L73)
- [LocalizationTests.swift:22-29](file://Tests/KanameCoreTests/LocalizationTests.swift#L22-L29)

### titleKey on Setting Enums
Setting enums represent application behavior and appearance options. They store configuration values, not localized labels. When a UI needs a human-readable option name, the enum adds a computed `titleKey: L10nKey` property and maps each case explicitly.

Examples include:
- `KeyPosition.left` and `.right` mapping to their respective location labels.
- `TriggerGesture.hold` and `.doubleTap` mapping to gesture descriptions.
- `TriggerKey.anyModifier` and the side-specific modifier keys mapping to trigger key labels.

These properties keep the enum portable and avoid embedding any language-dependent content into persisted or serialized settings.

```mermaid
classDiagram
    class KeyPosition {
        +left
        +right
        +titleKey() L10nKey
    }

    class TriggerGesture {
        +hold
        +doubleTap
        +titleKey() L10nKey
    }

    class TriggerKey {
        +anyModifier
        +leftControl
        +leftOption
        +leftCommand
        +rightCommand
        +rightOption
        +titleKey() L10nKey
    }

    class L10nKey {
        <<enumeration>>
        +rawValue : String
    }

    KeyPosition --> L10nKey : "returns a locale identifier"
    TriggerGesture --> L10nKey : "returns a locale identifier"
    TriggerKey --> L10nKey : "returns a locale identifier"
```

**Diagram sources**
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [L10n.swift:19-73](file://Kaname/Core/Pure/L10n.swift#L19-L73)

**Section sources**
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [L10n.swift:19-73](file://Kaname/Core/Pure/L10n.swift#L19-L73)

### Localization Service
`Localization` is declared on the main actor and publishes the resolved language. Callers obtain a string by passing an `L10nKey`, and obtain a formatted result by passing format arguments. Internally, the service delegates to `L10n.string(key, language:)`.

This layer isolates UI and engine code from the dictionary lookup. Services and pure modules should generally ask for a keyed string or format call rather than read the translation table directly, except in cases where a non-SwiftUI path cannot hold a `Localization` instance.

```mermaid
sequenceDiagram
    participant View as "UI View"
    participant Service as "Localization"
    participant Engine as "L10n Lookup"
    participant Table as "Translation Table"

    View->>Service: text(.triggerKey)
    Service->>Engine: string(.triggerKey, language)
    Engine->>Table: look up .triggerKey
    alt Found entry
        Table-->>Engine: (en, zh)
        Engine-->>Service: selected-language string
        Service-->>View: resolved text
    else Missing entry
        Engine-->>Service: key.rawValue
        Service-->>View: fallback string
    end
```

**Diagram sources**
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [L10n.swift:48-67](file://Kaname/Core/Pure/L10n.swift#L48-L67)

**Section sources**
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [L10n.swift:48-67](file://Kaname/Core/Pure/L10n.swift#L48-L67)

### Direct L10n.string Usage
Some callers do not participate in the `Localization` object graph. They invoke `L10n.string(_:, language:)` directly, usually choosing English as the safe fallback display language. These include:
- Diagnostic and live-test sessions that need an independent localized message.
- Markdown export and scanner helpers that produce language-appropriate output.
- Keyboard monitoring errors reporting system limitations.

Because these calls specify the target language explicitly, they bypass the `Localization` cache. That is acceptable for one-off messages, but repeated presentation code should prefer the service method.

**Section sources**
- [ShortcutTestSession.swift:83-92](file://Kaname/Core/Pure/ShortcutTestSession.swift#L83-L92)
- [MarkdownExporter.swift:27](file://Kaname/Core/Pure/MarkdownExporter.swift#L27)
- [SystemHotkeyReader.swift:56](file://Kaname/Core/AX/SystemHotkeyReader.swift#L56)
- [KeyboardMonitor.swift:15-16](file://Kaname/Core/Input/KeyboardMonitor.swift#L15-L16)

## Architecture Overview

```mermaid
graph LR
    AppLanguage["AppLanguage Preference"] --> Resolver["L10n.resolvedLanguage"]
    Resolver --> ActiveLang["Active AppLanguage"]
    ActiveLang --> ServiceText["Localization.text / format"]
    SettingsEnums["Setting enums<br/>KeyPosition, TriggerGesture,<br/>TriggerKey"] --> TitleKeys["titleKey → L10nKey"]
    TitleKeys --> ServiceText
    DirectCalls["Direct L10n.string<br/>call sites"] --> ServiceText
    ServiceText --> Strings["Localized String Values"]
    TestSuite["LocalizationTests"] --> Strings
```

**Diagram sources**
- [L10n.swift:4-775](file://Kaname/Core/Pure/L10n.swift#L4-L775)
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)

The architecture separates four concerns:
1. **Identifiers**: `L10nKey` identifies strings without carrying translated text.
2. **Labels**: `titleKey` converts a pure setting enum into a locale identifier.
3. **Resolution**: `resolvedLanguage` computes the effective language from the preference and system preferences.
4. **Presentation**: `Localization` exposes thread-safe accessors used by views and higher-level services.

## Detailed Component Analysis

### Pure Enum Label Pattern
Every setting enum that appears in a picker, menu, HUD message, or panel label should follow this pattern:
- Keep the enum case names technical and persistence-friendly.
- Add a `var titleKey: L10nKey` returning exactly one case per value.
- Never embed human-readable text into the enum itself.

Current examples:
- `KeyPosition` maps left and right positions to localized position labels.
- `TriggerGesture` maps hold and double-tap actions to gesture labels.
- `TriggerKey` maps modifier choices to localized trigger key names.

When adding a new configuration option, create a new case in the corresponding enum, add the translation row, return a dedicated `L10nKey` from `titleKey`, and update any UI using that setting.

```mermaid
flowchart TD
    CreateCase["Add enum case"] --> AddRow["Add L10nKey case<br/>and (en, zh) row"]
    AddRow --> MapTitleKey["Map case to L10nKey<br/>in titleKey"]
    MapTitleKey --> ViewCall["Display via<br/>localization.text(key.titleKey)"]
    ViewCall --> RunTest["Run LocalizationTests"]
    RunTest --> Verify["Verify both languages<br/>and placeholder counts"]
```

**Diagram sources**
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [L10n.swift:19-775](file://Kaname/Core/Pure/L10n.swift#L19-L775)
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)

**Section sources**
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [L10n.swift:19-775](file://Kaname/Core/Pure/L10n.swift#L19-L775)

### UI Call Site Examples
UI components receive a `Localization` instance and request text directly with an `L10nKey`. Common patterns include:
- Displaying titles: `localization.text(.comboLookupTitle)`
- Displaying dynamic counts: `localization.format(.overlayCountFormat, count)`
- Choosing between two labels based on state, such as selected search scope or enabled filters
- Using an enum’s `titleKey` for setting pickers

For example, a button or label can select a localized trigger key through `newValue.panelOrder.titleKey` and present it inside a status indicator or HUD.

```mermaid
sequenceDiagram
    participant User as "User Interaction"
    participant ViewModel as "ViewModel"
    participant Localizer as "Localization"
    participant Table as "Translation Table"

    User->>ViewModel: Change panel order
    ViewModel->>Localizer: text(.panelOrderByModifier)
    Localizer->>Table: get entry for .panelOrderByModifier
    Table-->>Localizer: localized string
    Localizer-->>ViewModel: localized label
    ViewModel-->>User: Update UI with localized label
```

**Diagram sources**
- [OverlayView.swift:22-1158](file://Kaname/UI/Overlay/OverlayView.swift#L22-L1158)
- [ComboLookupBanner.swift:22-75](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L22-L75)
- [ShortcutEngine.swift:531](file://Kaname/Core/Engine/ShortcutEngine.swift#L531)

**Section sources**
- [OverlayView.swift:22-1158](file://Kaname/UI/Overlay/OverlayView.swift#L22-L1158)
- [ComboLookupBanner.swift:22-75](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L22-L75)
- [ShortcutEngine.swift:531](file://Kaname/Core/Engine/ShortcutEngine.swift#L531)

### Adding a New Translatable String
Adding a user-visible string follows a strict sequence:

1. Declare a new `L10nKey` case.
2. Add an `(en, zh)` translation row.
3. Connect existing enums with `titleKey` when the string represents a configuration option.
4. Replace literal strings in UI with `localization.text(newKey)` or `localization.format(newKey, args...)`.
5. Run `LocalizationTests` to verify both translations exist and placeholder counts match.
6. Rebuild and visually confirm the active locale displays the correct value.

The test suite enforces:
- No empty English translation.
- No empty Chinese translation.
- No accidental fallback to the key’s raw name.
- Identical placeholder counts between languages.

```mermaid
flowchart TD
    Declare["Declare L10nKey case"] --> Row["Add English and zh-CN row"]
    Row --> Connect["Attach to titleKey if it belongs to a setting enum"]
    Connect --> Replace["Replace literal string at call site"]
    Replace --> Validate["Run LocalizationTests"]
    Validate --> Valid{"All keys present?"}
    Valid -->|"No"| Fix["Add missing translation"]
    Valid -->|"Yes"| Preview["Preview active language"]
    Preview --> Done["Localization complete"]
```

**Diagram sources**
- [L10n.swift:19-775](file://Kaname/Core/Pure/L10n.swift#L19-L775)
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)

**Section sources**
- [L10n.swift:19-775](file://Kaname/Core/Pure/L10n.swift#L19-L775)
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)

### Call-Site Example Summary
A typical call site retrieves a localized label by passing an `L10nKey`. When the label comes from a setting enum, the view asks the enum for `titleKey` and passes that to the localizer. For dynamic text, the view uses `format(_:arguments:)`.

Representative locations include:
- Overlay view displaying panel actions, hints, badges, and search labels.
- Combo lookup banner showing owner information and results.
- Shortcut engine updating a HUD title from a selected panel ordering option.

**Section sources**
- [OverlayView.swift:22-1158](file://Kaname/UI/Overlay/OverlayView.swift#L22-L1158)
- [ComboLookupBanner.swift:22-75](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L22-L75)
- [ShortcutEngine.swift:531](file://Kaname/Core/Engine/ShortcutEngine.swift#L531)

## Dependency Analysis

```mermaid
graph TB
    L10nFile["L10n.swift"] --> LocalizationFile["Localization.swift"]
    L10nFile --> AppSettingsModelFile["AppSettingsModel.swift"]
    LocalizationFile --> OverlayViewFile["OverlayView.swift"]
    LocalizationFile --> ComboLookupBannerFile["ComboLookupBanner.swift"]
    L10nFile --> ShortcutTestSessionFile["ShortcutTestSession.swift"]
    L10nFile --> MarkdownExporterFile["MarkdownExporter.swift"]
    L10nFile --> SystemHotkeyReaderFile["SystemHotkeyReader.swift"]
    L10nFile --> KeyboardMonitorFile["KeyboardMonitor.swift"]
    OverlayViewFile --> ShortcutEngineFile["ShortcutEngine.swift"]
    LocalizationTests["LocalizationTests.swift"] --> L10nFile
```

**Diagram sources**
- [L10n.swift:1-775](file://Kaname/Core/Pure/L10n.swift#L1-L775)
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [OverlayView.swift:22-1158](file://Kaname/UI/Overlay/OverlayView.swift#L22-L1158)
- [ComboLookupBanner.swift:22-75](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L22-L75)
- [ShortcutTestSession.swift:83-92](file://Kaname/Core/Pure/ShortcutTestSession.swift#L83-L92)
- [MarkdownExporter.swift:27](file://Kaname/Core/Pure/MarkdownExporter.swift#L27)
- [SystemHotkeyReader.swift:56](file://Kaname/Core/AX/SystemHotkeyReader.swift#L56)
- [KeyboardMonitor.swift:15-16](file://Kaname/Core/Input/KeyboardMonitor.swift#L15-L16)
- [ShortcutEngine.swift:531](file://Kaname/Core/Engine/ShortcutEngine.swift#L531)
- [LocalizationTests.swift:1-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L1-L33)

Dependency rules worth enforcing during review:
- Pure modules depend on `L10nKey` and static translation lookup.
- Only UI-facing paths should own a `Localization` instance.
- Configuration enums depend on `L10nKey`, not on `Localization` or any UI type.
- Tests cover the full `L10nKey.allCases` set.

**Section sources**
- [L10n.swift:1-775](file://Kaname/Core/Pure/L10n.swift#L1-L775)
- [Localization.swift:1-20](file://Kaname/Core/Services/Localization.swift#L1-L20)
- [AppSettingsModel.swift:3-75](file://Kaname/Core/Pure/AppSettingsModel.swift#L3-L75)
- [LocalizationTests.swift:1-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L1-L33)

## Performance Considerations
The translation lookup performs:
- A dictionary lookup by `L10nKey`.
- One language branch selecting the English or Chinese entry.
- Optional `String(format:)` formatting with CVarArg parameters.

Cost analysis:
- Dictionary lookup is constant time relative to the number of keys.
- Formatting cost scales with the number and complexity of placeholders.
- No I/O occurs during string resolution.

Recommendations:
- Avoid calling `format(_:arguments:)` inside tight redraw loops when the result is unchanged across frames.
- Cache expensive formatted results in a view model where appropriate.
- Prefer stable `L10nKey` selection over conditional construction of temporary format strings.
- Do not move heavy localization work off the main actor unless the result is passed as plain string data.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

| Symptom | Likely cause | Resolution |
|---|---|---|
| English string equals the raw key name | Missing translation row for the `L10nKey` | Add an `(en, zh)` row for the key |
| Chinese string is empty | Incomplete translation pair | Complete the Chinese string for the key |
| Placeholder positions differ between languages | Format specifiers changed in one language but not the other | Align `%` placeholders across both translations |
| System language shows unexpected English | Preferred locale does not start with `zh`, or the preference is explicitly `.english` | Confirm `Locale.preferredLanguages` or pass an expected preferred list |
| Static error message still shows English | Code called `L10n.string` with explicit `.english` | Decide whether the message should honor active language or intentionally stay English for diagnostics |
| A setting dropdown shows English regardless of locale | UI fetched a hardcoded string instead of `titleKey` | Route the displayed label through `localization.text(key.titleKey)` |

Verification steps:
- Run `LocalizationTests`.
- Inspect failing keys for missing rows or placeholder mismatches.
- Change the active language and confirm each `titleKey` renders correctly.
- Audit direct `L10n.string` calls to determine whether they intentionally use English.

**Section sources**
- [LocalizationTests.swift:4-33](file://Tests/KanameCoreTests/LocalizationTests.swift#L4-L33)
- [L10n.swift:48-67](file://Kaname/Core/Pure/L10n.swift#L48-L67)
- [KeyboardMonitor.swift:15-16](file://Kaname/Core/Input/KeyboardMonitor.swift#L15-L16)
- [ShortcutTestSession.swift:83-92](file://Kaname/Core/Pure/ShortcutTestSession.swift#L83-L92)

## Conclusion
Kaname’s localization approach separates identity from display text. `L10nKey` carries a stable identifier, while translated strings live in a compact bilingual table. Setting enums express configuration values and attach localized labels only through `titleKey`, preserving purity and persistence safety. The `Localization` service centralizes language resolution and string retrieval, and the test suite guarantees that no key silently falls back to its raw identifier. Following this discipline keeps localization predictable, testable, and fully reversible across languages.

[No sources needed since this section summarizes without analyzing specific files]