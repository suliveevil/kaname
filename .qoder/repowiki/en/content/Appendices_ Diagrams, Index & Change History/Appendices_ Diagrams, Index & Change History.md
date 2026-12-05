# Appendices: Diagrams, Index & Change History

<cite>
**Referenced Files in This Document**
- [README.md](file://README.md)
- [assets/kaname-dataflow.html](file://assets/kaname-dataflow.html)
- [assets/kaname-interaction.html](file://assets/kaname-interaction.html)
- [qgraphflow/kaname-architecture/graph.json](file://qgraphflow/kaname-architecture/graph.json)
- [qgraphflow/kaname-architecture/index.html](file://qgraphflow/kaname-architecture/index.html)
- [docs/en/RELEASES.md](file://docs/en/RELEASES.md)
- [docs/zh-CN/RELEASES.md](file://docs/zh-CN/RELEASES.md)
- [docs/en/releases/v2.2.0.md](file://docs/en/releases/v2.2.0.md)
- [docs/en/releases/v2.3.2.md](file://docs/en/releases/v2.3.2.md)
- [docs/en/releases/v2.3.3.md](file://docs/en/releases/v2.3.3.md)
- [docs/en/releases/v2.3.4.md](file://docs/en/releases/v2.3.4.md)
- [docs/en/releases/v2.3.5.md](file://docs/en/releases/v2.3.5.md)
- [docs/en/STATUS.md](file://docs/en/STATUS.md)
- [docs/zh-CN/ARCHITECTURE.md](file://docs/zh-CN/ARCHITECTURE.md)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Diagram Index](#diagram-index)
3. [Architecture Graph Navigation](#architecture-graph-navigation)
4. [Data Flow Diagram Navigation](#data-flow-diagram-navigation)
5. [Interaction and Swimlane Diagram Navigation](#interaction-and-swimlane-diagram-navigation)
6. [Architecture Documentation Versions](#architecture-documentation-versions)
7. [Consolidated Change Log Summary](#consolidated-change-log-summary)
8. [Canonical Symbol Index for KanamaiCore](#canonical-symbol-index-for-kanamaicore)
9. [Navigation to the Five Volumes](#navigation-to-the-five-volumes)
10. [Freshness Rule for STATUS.md](#freshness-rule-for-statusmd)

## Introduction
This appendix is a navigational supplement rather than another explanation. It keeps the diagrams, change log pointers, public symbol index, and cross-volume links in one place so you do not have to search through the full documentation set to find them.

Use this appendix when you already know what Kaname does and need to jump straight at a diagram, a specific version note, or a symbol's home module. Readers who want to understand the product from scratch should start with Overview instead.

## Diagram Index
Kaname ships three self-contained presentation assets plus one interactive graph bundle. Each is described by reader role below so that the right visual is chosen without opening all of them.

| Artifact | Path | What it shows | Who should use it |
| --- | --- | --- | --- |
| Interactive architecture graph | `qgraphflow/kaname-architecture/graph.json` and `qgraphflow/kaname-architecture/index.html` | The structural topology of KanamaiCore and its surrounding layers, loaded by the host page as an interactive graph rather than a static picture. | Readers who need to explore module relationships by zooming, filtering, or clicking edges — especially maintainers adding or moving a type. |
| Data flow diagram | `assets/kaname-dataflow.html` | A six-column, sixteen-step chain split across two figures: steps 1–8 collect and model menu data into a catalog snapshot, and steps 9–16 drive state decisions and disk writes from a key event. Steps are numbered continuously across both figures; the first figure is input-oriented and the second is event-driven. | Readers who must trace ownership of AX handles, index construction, cache boundaries, and the invariant that execution returns to the target app rather than staying inside Kaname. |
| Interaction and swimlane diagram | `assets/kaname-interaction.html` | Six horizontal lanes grouped as external actors on the left and Kaname internals on the right, with main-chain panels for startup (steps 1–8) and filter-to-execution (steps 9–16), followed by seven side branches anchored to their branching point rather than placed in sequence. | Readers who need to understand user-facing control flow, including why navigation keys are consumed, when the panel closes, and how bypasses such as the global search palette, Karabiner handoff, restricted actions, and focus-based dismissal differ from the primary chain. |
| Screenshots used by README | `docs/images/overlay.png`, `docs/images/search.png`, `docs/images/settings.png`, `docs/images/permissions.png`, and related images | Installation-era screenshots captured from an already installed build. | Readers verifying whether a visible surface matches the current code; these should always be compared with `docs/en/STATUS.md` because the caption ties them to v2.3.4 unless otherwise stated. |

All three HTML diagrams are designed as standalone pages with embedded SVG, which means they open directly in a browser and print cleanly. Neither `assets/kaname-dataflow.html` nor `assets/kaname-interaction.html` requires a server.

### How to choose quickly

```mermaid
flowchart TD
    Start["Which question am I trying to answer?"] --> QuestionA["Where did this value<br/>come from and where can it leave memory?"]
    Start --> QuestionB["What did the user press and<br/>what changed because of it?"]
    Start --> QuestionC["Which object depends on which other<br/>object in KanamaiCore?"]
    Start --> QuestionD["Is this feature still documented<br/>as shipped?"]
    QuestionA --> DataFlow["Open assets/kaname-dataflow.html"]
    QuestionB --> Interaction["Open assets/kaname-interaction.html"]
    QuestionC --> Graph["Open qgraphflow/kaname-architecture/index.html"]
    QuestionD --> Status["Open docs/en/STATUS.md"]
    DataFlow --> End(["Follow the numbered step"])
    Interaction --> End
    Graph --> End
    Status --> End
```

[No sources needed since this diagram expresses selection logic, not a code structure]

## Architecture Graph Navigation
The architecture material lives in two cooperating files:

- `qgraphflow/kaname-architecture/graph.json` declares the nodes and edges.
- `qgraphflow/kaname-architecture/index.html` loads the JSON and renders the interaction layer around it.

Because the graph is data-driven, editing only the JSON changes the rendered topology. The host page supplies navigation UI, layout, and loading behavior; the JSON remains the source of truth for the model graph.

**Reader guidance:**
- Use the JSON if you want to verify or adjust a node label, relationship type, parent–child edge, or dependency direction without touching rendering code.
- Use the HTML page if you want the working navigation interface and do not plan to edit the model.
- Treat the bundle as a companion to `docs/en/ARCHITECTURE.md` and `docs/zh-CN/ARCHITECTURE.md`, which describe the same layering in prose. Do not assume every node name in the JSON exactly matches a Swift symbol; prefer the JSON grouping as the high-level topology and the Core module listings for exact types.

```mermaid
graph TB
    Host["index.html<br/>Graph viewer"]
    Model["graph.json<br/>Nodes and edges"]
    DocsEn["docs/en/ARCHITECTURE.md"]
    DocsZh["docs/zh-CN/ARCHITECTURE.md"]
    App["Kaname/App"]
    Core["Kaname/Core"]
    UI["Kaname/UI"]
    Tests["Tests/KanameCoreTests"]

    Host --> Model
    Host --> DocsEn
    Host --> DocsZh
    DocsEn --> Core
    DocsZh --> Core
    Core --> App
    Core --> UI
    Core --> Tests
```

**Diagram sources**
- [qgraphflow/kaname-architecture/index.html](file://qgraphflow/kaname-architecture/index.html)
- [qgraphflow/kaname-architecture/graph.json](file://qgraphflow/kaname-architecture/graph.json)
- [docs/en/ARCHITECTURE.md](file://docs/en/ARCHITECTURE.md)
- [docs/zh-CN/ARCHITECTURE.md](file://docs/zh-CN/ARCHITECTURE.md)

## Data Flow Diagram Navigation
The data flow asset presents one continuous chain in two figures. Both share the same six modules: external input, Core/Adapter, Core/Pure, Engine, UI, and local storage. Gray blocks mark system or boundary layers; blue blocks mark Kaname's own modules. Horizontal arrows cross lanes and show inter-module passes rather than UI redraw paths.

### First figure: collection and modeling (steps 1–8)
This half explains how the running application list becomes usable query data:

1. Foreground switch detected.
2. Menu-bar ownership is locked before the scan begins.
3. Accessibility scanning occurs with a short timeout.
4. Raw AX results become normalized binding records.
5. Application menu results, built-in catalog results, and configuration-file results are merged with generation guards.
6. Prefixes and searchable corpora are produced.
7. Results are written to disk behind short-lived and long-lived caches.
8. `CatalogSnapshot` is created, which allows later matches to skip scanning — but not AX calls entirely, because executable AX elements cannot be serialized.

The important boundary is between step 7 and step 8: caching prevents repeated scans, whereas step 8 is the point where callers can ask whether a particular combination was found.

### Second figure: events, decisions, and persistence (steps 9–16)
This half reverses the direction: a physical key press eventually causes a keystroke or menu activation to reach the target application.

9. A key event arrives from the event tap.
10. Input interception and swallowing are recorded per key code.
11. A three-phase state machine routes the key to panel, search, or pass-through mode.
12. `EngineState` produces an immutable snapshot for the current decision.
13. The composed prefix is resolved against the scanned or cataloged entries.
14. Affected zones are repainted based on subscription state.
15. Execution prefers pressing the menu item directly and falls back to injection only when the direct press is unavailable.
16. Usage statistics and settings are written atomically.

```mermaid
flowchart TD
    Step1["Step 1<br/>Foreground change"] --> Step2["Step 2<br/>Lock owner"]
    Step2 --> Step3["Step 3<br/>AX scan"]
    Step3 --> Step4["Step 4<br/>Normalize"]
    Step4 --> Step5["Step 5<br/>Merge three sources"]
    Step5 --> Step6["Step 6<br/>Build indexes"]
    Step6 --> Step7["Step 7<br/>Disk cache"]
    Step7 --> Step8["Step 8<br/>Catalog snapshot"]
    Step8 --> Step9["Step 9<br/>Key event"]
    Step9 --> Step10["Step 10<br/>Listen and swallow"]
    Step10 --> Step11["Step 11<br/>Three-phase route"]
    Step11 --> Step12["Step 12<br/>Immutable snapshot"]
    Step12 --> Step13["Step 13<br/>Compose prefix"]
    Step13 --> Step14["Step 14<br/>Paint affected regions"]
    Step14 --> Step15["Step 15<br/>Press then inject"]
    Step15 --> Step16["Step 16<br/>Atomic persist"]
```

**Diagram sources**
- [assets/kaname-dataflow.html](file://assets/kaname-dataflow.html)

## Interaction and Swimlane Diagram Navigation
The interaction diagram separates user-visible flow from internal module flow more aggressively than the data flow diagram. It uses the same six-lane discipline but labels them as User, Front App, macOS System, Kaname Trigger, Kaname Engine, and Kaname UI. The main chain splits into two parts and the seven side flows follow them.

| Panel | Lane meaning | Typical use |
| --- | --- | --- |
| Main chain A: startup to panel | Traces the foreground application, permission readiness, menu scanning, trigger, capture, list assembly, and floating overlay placement. | Confirm that the panel opens on the expected Space and whose shortcut list is shown. |
| Main chain B: filtering to completion | Traces modifier and letter filtering, navigation consumption, run versus copy, direct menu press versus injection, and closing after success. | Explain why pressing Esc does not reach the app while the panel is open, and why a completed shortcut still reaches the front app. |
| Side branch table | Lists B1 through B7 with branching point, participating roles, user action, system result, and cross-reference chapter. | Determine which escape hatch applies to a reported behavior without reading the main timeline. |

### Important ordering rule
Side branches are **not** appended to the main chain as additional steps. Each branch originates from a numbered step and describes an alternative outcome or an ancillary operation. Use the branching-point column when troubleshooting a timing claim; use the side-branch body when deciding which actor performs the final effect.

```mermaid
flowchart TD
    ChainA["Main chain A<br/>Steps 1–8"] --> BranchPoint4["Branch from step 4"]
    ChainA --> BranchPoint5["Branch from step 5"]
    ChainA --> BranchPoint8["Branch from step 8"]
    ChainB["Main chain B<br/>Steps 9–16"] --> BranchPoint12["Branch from step 12"]
    ChainB --> BranchPoint16["Branch from step 16"]

    BranchPoint4 --> B3["B3 Conflict detection<br/>and key test"]
    BranchPoint5 --> B4["B4 Global search palette"]
    BranchPoint8 --> B5["B5 Karabiner handoff"]
    BranchPoint12 --> B6["B6 Managed actions"]
    BranchPoint16 --> B7["B7 Three exit paths"]
```

**Diagram sources**
- [assets/kaname-interaction.html](file://assets/kaname-interaction.html)

## Architecture Documentation Versions
The English and Chinese architecture documents are intended as peer translations rather than independent histories. Both are linked together from their respective header lines and both reference the same repository locations when they discuss Core module boundaries.

| Location | Language | Role |
| --- | --- | --- |
| `docs/en/ARCHITECTURE.md` | English | Primary engineering view for English-speaking maintainers. |
| `docs/zh-CN/ARCHITECTURE.md` | Simplified Chinese | Synchronized translation; differences should be intentional localization rather than divergent behavior descriptions. |
| `docs/en/README.md` and root `README.md` | English | Product overview that cross-links Architecture. |
| `README.zh-CN.md` | Simplified Chinese | Chinese product overview equivalent. |

When updating architecture claims, keep both files synchronized. A change made only to the English file breaks the bilingual parity policy described in the release notes for v2.3.2 and in the shared-documentation audit findings recorded in STATUS.

### Cross-reference checklist before claiming identical behavior
- Does the Chinese paragraph contain the same module name and phase count as the English one?
- Is the commit or tag cited in the metadata line still reachable at that revision?
- Has a newly introduced Core-only detail been added to both architecture pages?
- Do release notes point readers to CHANGELOG rather than restating every behavioral fix here?

## Consolidated Change Log Summary
For fast triage of releases since the first public preview, consult the per-version files under `docs/en/releases/` and `docs/zh-CN/releases/`. The bilingual landing page for each version links its opposite language variant. `docs/en/RELEASES.md` and `docs/zh-CN/RELEASES.md` summarize what matters during upgrade, while the per-version files carry the version-specific highlights.

| Version | File path | One-line summary |
| --- | --- | --- |
| v2.2.0 | [v2.2.0.md](file://docs/en/releases/v2.2.0.md) | First public release introducing live menu scanning, which-key narrowing, global search, and a permission drag-guide window. |
| v2.3.2 | [v2.3.2.md](file://docs/en/releases/v2.3.2.md) | Documentation parity release; the only real user-visible fix is making title-bar modifier chips read the same pending-state source as the row highlight. |
| v2.3.3 | [v2.3.3.md](file://docs/en/releases/v2.3.3.md) | Reliability release ensuring correct Space placement, preserved rows over full-screen apps, cancellation of stale chord replays after a surface stops, and steadier launch/quit behavior. |
| v2.3.4 | [v2.3.4.md](file://docs/en/releases/v2.3.4.md) | Full-screen Space membership fix, stable panel height across paging cards, session-owned replay completions, focus-change attribution logging, and restored build compatibility on macOS 27.3. |
| v2.3.5 | [v2.3.5.md](file://docs/en/releases/v2.3.5.md) | Adds URL scheme and AppleScript automation with nine safe actions, per-key rounded keycaps, scrolling truncated command names without changing row geometry, relocation of the unavailable marker, and one consistent build identifier in the About tab. |

### Breaking changes and deprecations
- v2.2.0 does not break an existing user base; it is the first released build.
- v2.3.2 contains no behavior-breaking change beyond the chip state fix.
- v2.3.3, v2.3.4, and v2.3.5 preserve the bundle identifier and signing identity within their families, so Accessibility grants survive standard upgrades. No public API contract outside the app was published, so breaking changes affect installation or automation entry points rather than a third-party library ABI.
- v2.3.5 deliberately does **not** expose dangerous automation: URL schemes cannot run menu items, replay keystrokes, modify settings, export diagnostics, reset usage statistics, or quit the app. Unknown hosts, extra path segments, userinfo, ports, overlong strings, and query strings are rejected.
- A code-signature or bundle-identifier change remains a breaking change for existing Accessibility grants and requires a privacy permissions regrant. This policy is stated in the upgrade notes of [RELEASES.md](file://docs/en/RELEASES.md).

### Where to find the complete history
The per-version release notes end by pointing to the top-level changelog, which is the canonical master list referenced by both language versions:

| Purpose | Path |
| --- | --- |
| English consolidated release guide and upgrade rules | [RELEASES.md](file://docs/en/RELEASES.md) |
| Simplified Chinese consolidated release guide | [RELEASES.md](file://docs/zh-CN/RELEASES.md) |
| Full chronological changelog | Root `CHANGELOG.md` |
| Per-version English notes | [v2.2.0](file://docs/en/releases/v2.2.0.md), [v2.3.2](file://docs/en/releases/v2.3.2.md), [v2.3.3](file://docs/en/releases/v2.3.3.md), [v2.3.4](file://docs/en/releases/v2.3.4.md), [v2.3.5](file://docs/en/releases/v2.3.5.md) |
| Per-version Simplified Chinese notes | Corresponding files under `docs/zh-CN/releases/` |

### Choosing the right note for a reported problem

```mermaid
flowchart TD
    Issue["Reported issue"] --> Type{"Category"}
    Type -->|Panel placement or Space| V233["v2.3.3 highlights"]
    Type -->|Menu unreadable in full screen| V234["v2.3.4 highlights"]
    Type -->|Automation caller fails| V235["v2.3.5 automation notes"]
    Type -->|Accessibility grant lost| ReleaseUpgrade["docs/en/RELEASES.md upgrade notes"]
    Type -->|Committing a behavior change| Changelog["Root CHANGELOG.md"]
    Type -->|Rebuilding locally| Status["docs/en/STATUS.md"]
```

**Diagram sources**
- [docs/en/releases/v2.3.3.md](file://docs/en/releases/v2.3.3.md)
- [docs/en/releases/v2.3.4.md](file://docs/en/releases/v2.3.4.md)
- [docs/en/releases/v2.3.5.md](file://docs/en/releases/v2.3.5.md)
- [docs/en/RELEASES.md](file://docs/en/RELEASES.md)
- [docs/en/STATUS.md](file://docs/en/STATUS.md)

## Canonical Symbol Index for KanamaiCore
The following table lists the public symbol surface currently shipped inside KanamaiCore. KanamaiCore is the AppKit-free Swift Package core that holds pure models, scanners, policies, and engine-related value types, while `Kaname/App` owns the application lifecycle, `Kaname/UI` owns presentation surfaces, and `Kaname/Core` holds adapters, services, and storage.

Symbols are grouped by the directory that defines them in the repository and by purpose. Module names match the folder structure shown in the project overview.

### Pure models and domain types

| Symbol | Module / Directory | One-line purpose |
| --- | --- | --- |
| `BindingItem` | `Core/Pure` | Immutable representation of a scanned binding that can enter pure logic and be persisted. |
| `AutomationAction` | `Core/Pure` | Parameterless automation request enum exposed through URL scheme and AppleScript entry points. |
| `BuiltInCatalog` | `Core/Pure` | Fallback shortcut catalogue used when an app has no menu bar or scanning failed. |
| `CatalogQuery` | `Core/Pure` | Typed description of a catalog lookup, including scope and filtering intent. |
| `ChordComposition` | `Core/Pure` | Multi-stroke prefix tracked while the panel is open. |
| `ComboLookup` | `Core/Pure` | Answers which process owns a typed combination or reports it free. |
| `CommandDoubleTap` | `Core/Pure` | Recognizes a deliberate double-tap summon separate from holding a modifier. |
| `ComposedSwallow` | `Core/Pure` | Records a swallowed physical press independently of other keys until its matching release. |
| `ConflictDetector` | `Core/Pure` | Detects overlapping bindings across menu order, system shortcuts, and third-party tools. |
| `DescriptionCleaner` | `Core/Pure` | Normalizes display text such as accessibility titles and context menus. |
| `DoubleTapTiming` | `Core/Pure` | Holds timestamp margins used to distinguish tap from hold behavior. |
| `EnginePhase` | `Core/Pure` | Stable phase describing whether the engine is inactive, observing triggers, driving the panel, or driving search. |
| `EnginePolicy` | `Core/Pure` | Declares which behaviors may run depending on safety and configuration. |
| `FavoritesPolicy` | `Core/Pure` | Determines which results belong to the favorites partition. |
| `FilterChordCompletion` | `Core/Pure` | Advances chord resolution while modifiers and letters remain in the filter queue. |
| `FocusChangeGate` | `Core/Pure` | Decides whether a focus change should close the active surface. |
| `HotkeyMatcher` | `Core/Pure` | Matches pressed modifier combinations against configured triggers. |
| `HyperEscape` | `Core/Pure` | Handles hyper-style multi-modifier triggers and the escape behavior. |
| `IgnoredCommands` | `Core/Pure` | Stores globally or per-application ignored menu-item titles. |
| `InjectionPlan` | `Core/Pure` | Represents an immutable, preflighted sequence of keyboard steps ready for injection. |
| `InjectionTargetPolicy` | `Core/Pure` | Restricts which applications may receive injected events. |
| `InputMailbox` | `Core/Pure` | Asynchronous input queue backed by event taps, used by both panel and search sessions. |
| `InputWatchdog` | `Core/Pure` | Monitors whether input delivery continues during longer operations. |
| `KarabinerPanelSignal` | `Core/Pure` | Request or signal carried through the Karabiner bridge when the panel opens. |
| `KeyChord` | `Core/Pure` | Parsed representation of a modifier-plus-keys shortcut. |
| `KeyEvent` | `Core/Pure` | Source-agnostic record of an incoming key event. |
| `KeyEventRouter` | `Core/Pure` | Routes key events to panel, search, pass-through, or ignore. |
| `KeyFormatter` | `Core/Pure` | Renders localized modifier symbols and key chords consistently. |
| `KeyMapper` | `Core/Pure` | Maps a chord to its alternate representations for matching and conflict analysis. |
| `KeySwallowRules` | `Core/Pure` | Defines which pressed keys are swallowed while the panel or search is capturing input. |
| `LifecycleState` / sentinel values | `Core/Pure` | Tracks whether the engine is starting, running, stopped, or shutting down. |
| `LatchedTicks` | `Core/Pure` | Holds persistent ticked modifiers separately from held modifiers. |
| `LiveTestVerdict` | `Core/Pure` | Classifies whether a tested combination was confirmed, informative, or inconclusive. |
| `LogLevelFilter` | `Core/Pure` | Reduces diagnostic output to severity levels selected in settings. |
| `LogRotationPolicy` | `Core/Pure` | Controls when old log files are rotated or retained. |
| `LogTailResult` | `Core/Pure` | Result of reading recent log entries for diagnostics. |
| `MarkdownExporter` | `Core/Pure` | Converts the current palette sheet into Markdown shortcut groups. |
| `MenuCachePolicy` | `Core/Pure` | Governs how long scanned menu results stay valid. |
| `MenuContentPolicy` | `Core/Pure` | Determines which menu rows appear and how disabled rows are displayed. |
| `MenuShortcutModifiers` | `Core/Pure` | Extracts and normalizes the modifier portion of a menu shortcut. |
| `ModifierTapTracker` | `Core/Pure` | Distinguishes a tapped modifier from a held one for filter behavior. |
| `NavigationKey` | `Core/Pure` | Identifies directional and command keys handled while a panel is open. |
| `NumericSettingInput` | `Core/Pure` | Validates numeric entries in settings such as panel widths or limits. |
| `OutsideClickPolicy` | `Core/Pure` | Decides whether clicking outside a surface should close it. |
| `OverlayMetrics` | `Core/Pure` | Tracks panel width, height budget, column allocation, and measurement stability. |
| `OverlayPlacement` | `Core/Pure` | Selects among cover, fixed-size, fill-screen, and beside-window placement modes. |
| `PaginationPlan` | `Core/Pure` | Plans how many results fit in one page given current metrics. |
| `PagingKeyPlan` | `Core/Pure` | Resolves punctuation pairs and arrow keys into pagination actions. |
| `PanelAnchorCache` | `Core/Pure` | Caches position anchors between panel invocations. |
| `PanelBudget` | `Core/Pure` | Caps the number of group cards and rows before paging is applied. |
| `PanelColumnFill` | `Core/Pure` | Distributes remaining empty columns across the panel. |
| `PanelEmptyKind` | `Core/Pure` | Distinguishes empty, filtering, and loading panel states. |
| `PanelFilter` | `Core/Pure` | Applies modifier and letter tokens to menu results. |
| `PanelFilterPlan` | `Core/Pure` | Describes how filtering affects the result order and partitions. |
| `PanelHighlighter` | `Core/Pure` | Produces progressive highlight ranges for matched prefixes. |
| `PanelKeyIntake` | `Core/Pure` | Parses physical keys into filter, navigation, run, or copy actions. |
| `PanelOrdering` | `Core/Pure` | Chooses between flat chord order and menu-group order. |
| `PanelPageFlow` | `Core/Pure` | Moves forward and backward through paginated groups. |
| `PanelPlacement` | `Core/Pure` | Computes screen coordinates respecting window bounds and spacing. |
| `PanelRowBuilder` | `Core/Pure` | Builds a single row from a binding, its description, and availability information. |
| `PanelSections` | `Core/Pure` | Divides results into application, system, and configuration-tool sections. |
| `PanelSelection` | `Core/Pure` | Holds the currently focused row and ensures selection stays in range. |
| `PanelSortOrder` | `Core/Pure` | Orders rows before paging and highlighting. |
| `PanelState` | `Core/Pure` | Immutable snapshot representing the visible panel contents. |
| `PanelTheme` | `Core/Pure` | Holds contrast-sensitive colors, font style, and layout density. |
| `PanelTriggerAudit` | `Core/Pure` | Records why a panel could not be opened. |
| `PendingModifiers` | `Core/Pure` | Represents modifiers that are currently held and participate in filtering. |
| `PermissionGuideFlight` | `Core/Pure` | Controls visibility of the permission guide according to previous flight outcomes. |
| `PermissionGuidePlacement` | `Core/Pure` | Positions the guide relative to the current System Settings pane. |
| `PermissionGuideState` | `Core/Pure` | Tracks required, optional, granted, and denied permissions. |
| `PrefixResolver` | `Core/Pure` | Expands a typed prefix into possible application scopes for search. |
| `RecordingPolicy` | `Core/Pure` | Declares which executions should count toward usage statistics. |
| `RestrictedActionPolicy` | `Core/Pure` | Blocks unsafe automation targets such as sleep, restart, lock, logout, and force quit. |
| `RingBuffer` | `Core/Pure` | Memory-backed circular buffer used by input tracking and diagnostics. |
| `RowKeys` | `Core/Pure` | Encodes the run and copy keys for a given surface. |
| `RowLayout` | `Core/Pure` | Measures and aligns a row's shortcut, command, and menu columns. |
| `RunFailureNotice` | `Core/Pure` | Presents a limited-time notice when execution cannot proceed. |
| `Sanitizer` | `Core/Pure` | Removes unsafe content from settings, logs, and diagnostic reports. |
| `ScanRequestGate` | `Core/Pure` | Prevents overlapping catalog rescans for the same application. |
| `ScanState` | `Core/Pure` | Tracks progress and cancellation of background scanning work. |
| `SearchIndex` | `Core/Pure` | Supports tokenized, pinyin-aware, and word-initial search across catalogs. |
| `SearchKeyRouter` | `Core/Pure` | Routes keys typed in the search palette to filtering and execution. |
| `SearchPaletteWidth` | `Core/Pure` | Derives palette width from the percentile of result-row widths. |
| `SearchPlacement` | `Core/Pure` | Positions the palette next to the current front window. |
| `SearchResultLimits` | `Core/Pure` | Limits how many results are kept in memory and drawn. |
| `SearchScopePlan` | `Core/Pure` | Chooses the scoped application and its index. |
| `SearchSnapshot` | `Core/Pure` | Immutable snapshot of palette results and selected result. |
| `SearchSortOrder` | `Core/Pure` | Chooses relevance, alphabetical, or matching-order sorting in the palette. |
| `SemanticVersion` | `Core/Pure` | Compares application and update-check versions. |
| `SentinelState` | `Core/Pure` | Records crash prevention and shutdown status without blocking termination. |
| `SessionOwnership` | `Core/Pure` | Guarantees that asynchronous AX work completes for its originating surface. |
| `SettingsPaneProbe` | `Core/Pure` | Locates whether the permissions pane is already open. |
| `SettingsPayload` | `Core/Pure` | Typed container for settings being persisted to storage. |
| `SettingsSidebarMetrics` | `Core/Pure` | Measures the fixed-width settings sidebar from localized labels. |
| `ShiftHintLayer` | `Core/Pure` | Toggles the hint layer showing available modifier chords. |
| `ShortcutLayer` | `Core/Pure` | Represents one level of chord composition above the initial trigger. |
| `ShortcutTestSession` | `Core/Pure` | Runs a one-shot listener pair to determine whether a key reached another app. |
| `SpaceRescanGate` | `Core/Pure` | Throttles catalog rescans triggered by desktop switching. |
| `SystemHotkeyNames` | `Core/Pure` | Maps Carbon symbolic hotkeys to human-readable names. |
| `TapDiagnostics` | `Core/Pure` | Collects evidence about swallowed or missing key events. |
| `TapHealth` | `Core/Pure` | Checks whether the input monitor is still reporting events. |
| `TapRecoveryGate` | `Core/Pure` | Coordinates delayed retry and escalation when event tapping fails. |
| `ToolSectionFold` | `Core/Pure` | Tracks the collapsed or expanded state of each configuration-tool section. |
| `TriggerNarrowGate` | `Core/Pure` | Ensures the triggering modifier narrows the panel only when the panel was summoned by that modifier. |
| `UsageBreakdown` | `Core/Pure` | Aggregates usage counts by application and shortcut for the statistics view. |
| `UsageSorting` | `Core/Pure` | Orders usage rows by shortcut, owning application, or command description. |
| `UsageStatistics` | `Core/Pure` | Persistent per-app, per-shortcut counters capped at the configured limit. |

### Scanner and catalog adapters

| Symbol | Module / Directory | One-line purpose |
| --- | --- | --- |
| `AlfredScanner` | `Core/Pure` | Reads Alfred workflow shortcuts from its configuration format. |
| `BetterTouchToolScanner` | `Core/Pure` | Reads shortcuts stored by Better Touch Tool. |
| `ConfigFileScanner` | `Core/Pure` | Dispatches a discovered configuration file to the appropriate parser. |
| `HammerspoonScanner` | `Core/Pure` | Parses Hammerspoon Lua bindings into Kaname-compatible entries. |
| `KarabinerScanner` | `Core/Pure` | Reads Karabiner-Elements rule files for conflict analysis. |
| `KeyboardMaestroScanner` | `Core/Pure` | Reads Keyboard Maestro macros that resemble shortcuts. |
| `SkhdScanner` | `Core/Pure` | Parses skhd configuration files for known shortcuts. |

### Services and infrastructure interfaces

| Symbol | Module / Directory | One-line purpose |
| --- | --- | --- |
| `ActionRecorder` | `Core/Services` | Records executed actions for usage statistics and diagnostics. |
| `ConflictCache` | `Core/Services` | Keeps previously computed conflicts to avoid unnecessary rescans. |
| `CrashReporter` | `Core/Services` | Serializes and stores crash context for later review. |
| `Diag` | `Core/Services` | Central logging entry point used by core components. |
| `DiagnosticsExporter` | `Core/Services` | Assembles a runnable diagnostic archive for bug reports. |
| `FileLogStore` | `Core/Services` | Rotated, durable log backend on disk. |
| `KarabinerBridge` | `Core/Services` | Communicates panel-open signals to and from Karabiner. |
| `Localization` | `Core/Services` | Loads user-facing strings for the current locale. |
| `UpdateChecker` | `Core/Services` | Performs manual version checks against GitHub releases without automatic polling. |
| `PresentationPorts` | `Core/Ports` | Declares the contract between pure engine logic and any concrete presenter. |
| `AppContextService` | `Core/AX` | Supplies the current frontmost application and workspace information. |
| `AppDirectory` | `Core/AX` | Resolves application directories and metadata. |
| `AppPermissions` | `Core/AX` | Queries Accessibility and Input Monitoring permission state. |
| `CatalogLoader` | `Core/AX` | Orchestrates scanning of application menu bars. |
| `MenuScanCache` | `Core/AX` | Persists short-lived and long-lived results of menu scanning. |
| `MenuScanner` | `Core/AX` | Walks accessibility attributes and builds binding entries. |
| `MenuTrigger` | `Core/AX` | Observes menu-bar changes that require rescanning. |
| `PermissionCenter` | `Core/AX` | Coordinates permission requests, polls, and settings updates. |
| `SettingsWindowLocator` | `Core/AX` | Finds the system Settings window for deep links. |
| `SystemHotkeyReader` | `Core/AX` | Reads macOS symbolic system hotkeys through Carbon. |
| `WindowGeometry` | `Core/AX` | Reads window frames and screen geometry used by placement logic. |
| `WorkspaceObservation` | `Core/AX` | Watches application activation, space changes, and workspace events. |
| `KeyboardMonitor` | `Core/Input` | Owns low-level event monitoring and forwarding. |
| `ModifierFlags` | `Core/Input` | Normalizes platform modifier values into a typed flag set. |
| `PopupGate` | `Core/Input` | Prevents triggering from nested popup windows that reject modal input. |
| `ShortcutInjector` | `Core/Input` | Posts synthetic events when a direct menu press cannot be used. |
| `ShortcutTester` | `Core/Input` | Provides the listen-only probe used by the live shortcut test. |
| `AppSettingsModel` | `Core/Pure` | Types for user settings loaded from and saved to `settings.json`. |
| `AppVersion` | `Core/Pure` | Resolves marketing and build version numbers from bundled metadata. |
| `ArtifactRetentionPolicy` | `Core/Pure` | Determines which archived artifacts may be deleted while keeping retention guarantees. |
| `ConfigTool` | `Core/Pure` | Identifies a third-party configuration tool from its scanner result. |
| `CrashLogFormatter` | `Core/Pure` | Turns crash payload fields into readable diagnostic lines. |
| `CrashRecoveryStatus` | `Core/Pure` | Remembers whether recovery was attempted and succeeded after a crash. |
| `DiagModel` | `Core/Pure` | Typed schema for exported diagnostic payloads. |
| `DiagnosticsRedactor` | `Core/Pure` | Removes secrets from settings and logs before export. |
| `DiagnosticsReportBuilder` | `Core/Pure` | Composes report files and printable command summaries. |
| `DisabledNoticeGate` | `Core/Pure` | Limits repeated notices such as unavailable menu items. |
| `InjectionPlan` | `Core/Pure` | See pure model table above. |
| `L10n` | `Core/Pure` | Lightweight localization lookup used in pure code without network access. |
| `MacroPluginHost` / sandbox helpers | `Core/Pure` | Support macros and extension contexts when available without crashing in a restricted sandbox. |
| `MarkdownExporter` | `Core/Pure` | See pure model table above. |
| `MenuItemPathWeight` | `Core/Pure` | Assigns positional weight to menu paths for stable sorting. |
| `MenuPress` | `Core/AX` | Presses a menu item through Accessibility rather than replaying its shortcut. |
| `SettingsDefaults` | `Core/Pure` | Provides default settings for a new or migrated install. |
| `StorageSafety` | `Core/Storage` | Guards corrupted files and verifies atomic writes. |
| `UsageStore` | `Core/Storage` | Persists per-app and per-shortcut usage under `~/Library/Application Support/Kaname/`. |

The index above treats each Swift type, struct, protocol, and exported function as a public symbol in the package sense. Because KanamaiCore excludes AppKit, symbols that own window creation, drawing, or SwiftUI views live outside this module and are intentionally absent from the canonical Core index.

## Navigation to the Five Volumes
The five documented volumes are named in README navigation, and every link here returns to the canonical location rather than duplicating introductory text.

| Volume | Primary location | When to use it |
| --- | --- | --- |
| Overview | [README.md](file://README.md) and `docs/en/README.md` | Understand what Kaname is, what it does not do, and whether its design fits your workflow. |
| Getting Started | `README.md` sections for Install and First Run, plus [PERMISSIONS.md](file://docs/en/PERMISSIONS.md) | Install the app, approve Accessibility, and resolve the common first-run issues listed in the release notes. |
| Functional Reference | Configuration, features, search, panel behavior, conflicts, statistics, and export in `README.md` and `docs/en/` | Look up a setting or keyboard action by name. |
| Architecture | `docs/en/ARCHITECTURE.md` and `docs/zh-CN/ARCHITECTURE.md` | Study module boundaries, scanning, state, and engine phases before changing Core types. |
| Appendices | This document and the `Appendix` volume | Find diagrams, version summaries, the symbol index, and cross-links without rereading earlier chapters. |

Other useful cross-references include [TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md) for repeated failure symptoms, [PRIVACY.md](file://docs/en/PRIVACY.md) for storage and network boundaries, and `CONTRIBUTING.md` in both languages for development setup.

## Freshness Rule for STATUS.md
Before declaring that a feature works, inspect `docs/en/STATUS.md`. That file records a verification date, the current git HEAD, the Xcode and Swift testing environment, actual test counts and coverage percentages, and the difference between verified behavior and unverified assumptions.

Read the status file in this order:
1. Check the header date and note that older files record only what was true when written.
2. Confirm `git rev-parse --short HEAD` and `origin/main` agree with the commit stated in `Current code state`.
3. Verify that a local `swift test --disable-sandbox` run agrees with the test count and failure count recorded in Last Verification.
4. Compare the modified source with the statements in Current audit changes.
5. Treat Remaining validation and design items as unverified until the corresponding interactive or runtime check is added.

If the current output disagrees with this file, the current output wins for that session — but the status file must then be updated. STATUS is not a permanent record of correctness; it is the freshness boundary for claims made elsewhere in the documentation.

**Section sources**
- [docs/en/STATUS.md:1-111](file://docs/en/STATUS.md#L1-L111)
- [README.md:1-20](file://README.md#L1-L20)
- [assets/kaname-dataflow.html:1-20](file://assets/kaname-dataflow.html#L1-L20)
- [assets/kaname-interaction.html:1-20](file://assets/kaname-interaction.html#L1-L20)
- [docs/en/RELEASES.md:1-30](file://docs/en/RELEASES.md#L1-L30)
- [docs/zh-CN/RELEASES.md:1-30](file://docs/zh-CN/RELEASES.md#L1-L30)
- [docs/en/releases/v2.3.2.md:1-20](file://docs/en/releases/v2.3.2.md#L1-L20)
- [docs/en/releases/v2.3.4.md:1-30](file://docs/en/releases/v2.3.4.md#L1-L30)
- [docs/en/releases/v2.3.5.md:1-30](file://docs/en/releases/v2.3.5.md#L1-L30)