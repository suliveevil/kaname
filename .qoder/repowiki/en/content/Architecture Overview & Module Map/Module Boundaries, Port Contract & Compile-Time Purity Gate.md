# Module Boundaries, Port Contract & Compile-Time Purity Gate

<cite>
**Referenced Files in This Document **
- [Package.swift](file://Package.swift)
- [Main.swift](file://Kaname/App/Main.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [PreviewScenarios.swift](file://Kaname/App/PreviewScenarios.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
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

This document describes how the Kaname module boundaries are enforced at compile time and how a strict single dependency direction between the App layer and Core is kept intact through a small port contract. The four layers documented in this repository are:

| Layer | Responsibility | Example types |
|---|---|---|
| App | Application lifecycle, window ownership, menu bar item lifetime, automation glue | `AppDelegate`, `StatusItemController`, `SettingsWindowController`, `SurfacePanelController` |
| Orchestrator | Input, catalog, ranking, panel state, conflict coordination, row execution, diagnostics | `ShortcutEngine`, `PanelSession`, `SearchSession`, `CatalogCoordinator` |
| Platform Wiring | System access, input monitoring, persistence, external tool bridges | `KeyboardMonitor`, `AppContextService`, `KarabinerBridge`, `MenuScanner` |
| Pure Logic | Decisions about chords, filtering, pagination, search placement, usage analysis, scanners | Everything under `Core/Pure` such as `HotkeyMatcher`, `PanelPlacement`, `PrefixResolver` |

The boundary that matters for tests and concurrency correctness is between the App layer and the orchestrator-plus-pure engine. `ShortcutEngine` never imports SwiftUI, `NSWindowController`, or any App view type; instead it receives `EnginePresenters`, an object shaped by five protocols from `PresentationPorts.swift`. The App layer constructs those concrete controllers and passes them in through a closure factory. That reversal means `Core` can be compiled and tested without any UI code.

SwiftPM declares the pure layer as its own library target named `KanameCore`, targeting macOS 14 and building with Swift Tools 6.0 language mode plus experimental `StrictConcurrency`. The package manifest comment explains the purpose directly: because `Core/Pure` is checked first, a new non-`Sendable` decision type fails early — before the type can leak into a background event-tap callback where missing isolation would cause runtime crashes rather than clean build errors.

## Project Structure

The Swift Package Manager manifest is intentionally narrow: only one product target, one source directory, and one test target.

```mermaid
flowchart TD
    Manifest["Package.swift"]
    PureTarget["KanameCore target<br/>path: Kaname/Core/Pure"]
    TestTarget["KanameCoreTests target<br/>path: Tests/KanameCoreTests"]
    LanguageMode["Swift 6 language mode"]
    StrictConcurrency["StrictConcurrency.enable('complete')"]
    BuildPath["Pure target builds before<br/>any app-level component"]
    ErrorPoint["Build error location<br/>for non-Sendable decisions"]

    Manifest --> PureTarget
    Manifest --> TestTarget
    PureTarget --> LanguageMode
    PureTarget --> StrictConcurrency
    Manifest --> BuildPath
    BuildPath --> ErrorPoint
```

**Diagram sources **
- [Package.swift:1-28](file://Package.swift#L1-L28)

The manifest sets three things that shape every file inside `Core/Pure`:

1. `swift-tools-version: 6.0` selects the modern build path.
2. `paths: .target(name: "KanameCore", path: "Kaname/Core/Pure")` isolates the pure surface.
3. `swiftLanguageMode(.v6)` and `.enableExperimentalFeature("StrictConcurrency")` apply the same concurrency rules to the library target as the Xcode app does, so the two build paths agree.

Because `Core/Pure` has no declared dependencies, a new type added there must not import anything beyond Foundation. If it later needs a domain model that lives alongside the engine, it should be moved up to `Core/Engine` only after the App layer also depends on it, rather than letting `Core` pull in platform code.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Core Components

### EnginePresenters and PresentationPorts

`PresentationPorts.swift` defines the exact set of side effects the engine may perform:

| Protocol | Methods / Properties | Allowed caller |
|---|---|---|
| `PanelPresenting` | `presentPanel(state:settings:)`, `presentSearch()`, `resizeSearch()`, `close()`, `closeSearch()`, `searchTargetApplication`, `keyFocusDescription`, `targetVisibleFrame()` | Panel and search sessions |
| `NoticePresenting` | `show(chord:title:kind:)`, `showNotice(text:kind:)`, default overloads | Notification-producing paths |
| `SettingsPresenting` | `showSettings()`, `showConflicts()` | Settings and conflict pages |
| `PermissionsPresenting` | `showPermissions()` | Permission gate paths |
| `PermissionGuidePresenting` | `presentPermissionGuide(_ permission:localization:)` | Accessibility/injection guide flow |
| `EnginePresenters` | Five properties holding the above | ShortcutEngine |

`NoticeKind` is marked `nonisolated` and `Sendable`, which makes it safe to pass across isolation boundaries inside `show(chord:title:kind:)`. All presenters are marked `@MainActor`, so their methods can only be invoked from the main actor — matching the reality that they manipulate windows.

Five separate protocols were chosen deliberately instead of one large protocol. A controller that only renders the HUD cannot call `showSettings()`, and that limitation is enforced at compile time. Each protocol corresponds to exactly one window, so each has one reason to change.

`EnginePresenters` is a `@MainActor struct` rather than five function arguments. The engine's initializer already takes `settingsStore`, `usageStore`, and the presenter factory, and a six-parameter constructor would be unwieldy everywhere it is used. A struct keeps the `AppDelegate` construction site readable and lets a test build a fake instance field by field.

**Section sources**
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

### ShortcutEngine and the port injection site

`ShortcutEngine` declares the presentation contract as a type alias and stores the closure:

- `typealias PresenterFactory = @MainActor (ShortcutEngine) -> EnginePresenters`
- `private let makePresenters: PresenterFactory`
- `private lazy var presenters: EnginePresenters = makePresenters(self)`

The init signature takes `settingsStore`, `usageStore`, and `presenters makePresenters: @escaping PresenterFactory`. Calling the closure lazily defers controller creation until a presenter is actually needed and breaks the circular initialization requirement: every controller receives the back-reference `engine: self`, but the engine is not fully initialized until after the closures have been stored.

The engine calls into the presenters through several explicit sites:

| Caller site | Presenter role used | Purpose |
|---|---|---|
| Permission handling | `permissions.guide.presentPermissionGuide(permission, localization:)` | Show the drag-the-icon guide when the required permission is missing |
| Permissions menu route | `presenters.permissions.showPermissions()` | Open permissions from internal navigation |
| Info notices | `presenters.notices.showNotice(text:kind:)` | Secure-input and similar informational messages |
| Hook success notice | `presenters.notices.showNotice(...)` after successful registration | One-line confirmation |
| Settings routes | `panel.showSettings()` / `panel.showConflicts()` | Forward to the panel session, which reaches the settings window through `presenters.settings` |
| HUD entry | `showHUD(chord:title:kind:)` | Public facade behind the public API |

All other cross-cutting collaborators receive plain back-closure properties such as `dismissPanel`, `activatePanel`, `recomputeConflicts(for:)`, `publishInputState()`, and `availableVisibleFrame()`. Only `EnginePresenters` carries the App-layer dependencies. The rest of the object graph is constructed through local closures, so nothing in `Core` names any App class.

The following sequence shows the full App → Core → port round trip for opening the settings window.

```mermaid
sequenceDiagram
    participant User as "User"
    participant AppKit as "AppKit Main Menu"
    participant Delegate as "AppDelegate"
    participant Engine as "ShortcutEngine"
    participant Session as "PanelSession"
    participant Presenters as "EnginePresenters"
    participant Controller as "SettingsWindowController"

    User->>AppKit: Select “Open Settings” menu item
    AppKit->>Delegate: application(_:open:) responder
    Delegate->>Engine: showSettings()
    Engine->>Session: panel.showSettings()
    Session->>Presenters: settings.showSettings()
    Presenters->>Controller: open settings window
    Note over Engine,Controller: Core never sees SettingsWindowController;
    Controller only holds the shortcut engine back reference.
```

**Diagram sources **
- [AppDelegate.swift:355-360](file://Kaname/App/AppDelegate.swift#L355-L360)
- [ShortcutEngine.swift:1675-1676](file://Kaname/Core/Engine/ShortcutEngine.swift#L1675-L1676)

The reverse direction also exists at runtime. When the user clicks outside the panel, the controller calls back into `engine.dismissPanel()`. That is intentional: the *compile-time* dependency graph becomes a tree, while the runtime object graph remains mutual. Removing the back-reference was impossible here because the panels need to dismiss themselves, but removing the compile-time knowledge of the concrete controller classes is what makes the engine independently buildable and testable.

**Section sources**
- [ShortcutEngine.swift:22-24](file://Kaname/Core/Engine/ShortcutEngine.swift#L22-L24)
- [ShortcutEngine.swift:48-52](file://Kaname/Core/Engine/ShortcutEngine.swift#L48-L52)
- [ShortcutEngine.swift:227-234](file://Kaname/Core/Engine/ShortcutEngine.swift#L227-L234)
- [ShortcutEngine.swift:392-400](file://Kaname/Core/Engine/ShortcutEngine.swift#L392-L400)
- [ShortcutEngine.swift:658-660](file://Kaname/Core/Engine/ShortcutEngine.swift#L658-L660)
- [ShortcutEngine.swift:720-725](file://Kaname/Core/Engine/ShortcutEngine.swift#L720-L725)
- [ShortcutEngine.swift:1675-1676](file://Kaname/Core/Engine/ShortcutEngine.swift#L1675-L1676)
- [PresentationPorts.swift:13-20](file://Kaname/Core/Ports/PresentationPorts.swift#L13-L20)

### AppDelegate construction site

`AppDelegate` owns the single `lazy var engine = ShortcutEngine(settingsStore:usageStore:) { ... }`. The closure returns an `EnginePresenters` built entirely from concrete UI types:

- Panel: `SurfacePanelController(engine: engine)`
- Notices: `HUDPanelController()`
- Settings: `SettingsWindowController(engine: engine)`
- Permissions: `PermissionsWindowController(engine: engine) { [weak settings] in settings?.hostingWindow }`
- Guide: `PermissionGuidePanelController()`

Only this file knows which classes implement the five protocols. Any future presenter changes live here, not in `ShortcutEngine`. The settings controller is captured in a `private var` so the permissions controller can request its hosting window through the provided accessor closure — again, a compile-time-only coupling point.

`AppDelegate` also exercises `engine` outside the builder closure:

- `engine.start()` in launch and self-test mode
- `engine.diagnosticsReport()` in diagnostic export mode
- `engine.rescanCrossAppConflicts()` in headless rescan mode
- `engine.startPreview(mode:)` when `KANAME_PREVIEW` is set
- `engine.showSettings()` and `engine.showSearch()` from the manually installed main menu
- `engine.localization` when installing menu text
- `engine.refreshPermissions()` on activation

None of these calls break the rule: `AppDelegate` may call any public member of `ShortcutEngine`; `ShortcutEngine` may call back only through `EnginePresenters`. The closure factory is the single place where `App` reaches into `Core`.

**Section sources**
- [AppDelegate.swift:9-20](file://Kaname/App/AppDelegate.swift#L9-L20)
- [AppDelegate.swift:196-212](file://Kaname/App/AppDelegate.swift#L196-L212)
- [AppDelegate.swift:330-362](file://Kaname/App/AppDelegate.swift#L330-L362)

### PreviewScenarios usage

`PreviewScenarios.swift` demonstrates the port contract from another App-layer entry point. It is an extension on `ShortcutEngine`, so preview-specific helpers such as `beginPreview()`, `reloadSystemHotkeys()`, `rebuildPanel()`, `publishInputState()`, `refreshSearch()`, and `recomputeConflicts(for:)` can be reached without becoming part of the stable surface. The file comments explain why those members are `internal`: the screenshot fixture reads engine internals that would otherwise need duplication or awkward indirection.

Key behaviors include:

- `pinPreviewSettings()` changes in-memory state only, so screenshots do not pollute `settings.json`.
- The preview window owner is a static singleton with an optional `NSWindow` property, keeping the retained window out of `ShortcutEngine` itself.
- `startPreview(mode:)` initializes `state.hasAccessibility` and `state.hasInputMonitoring`, loads sample items, computes conflicts, publishes the search index, then opens either the settings window or the panel depending on the mode value.
- Several modes adjust `columnCount`, `panelPlacement`, `fixedPanelWidth`, `panelTheme`, and related fields so generated PNGs are deterministic.
- Mode-driven logic selects the initial settings tab, whether diagnostics expands, and whether the window is tall.

No preview code imports `EnginePresenters` directly. It uses the engine's own public and internal members, then relies on the same App-layer builders in `AppDelegate` to produce the actual presenter implementations. The separation between *what the engine asks for* (`EnginePresenters`) and *what the app provides* (`EnginePresenters` contents) remains unchanged.

**Section sources**
- [PreviewScenarios.swift:1-12](file://Kaname/App/PreviewScenarios.swift#L1-L12)
- [PreviewScenarios.swift:23-46](file://Kaname/App/PreviewScenarios.swift#L23-L46)
- [PreviewScenarios.swift:64-120](file://Kaname/App/PreviewScenarios.swift#L64-L120)
- [PreviewScenarios.swift:122-200](file://Kaname/App/PreviewScenarios.swift#L122-L200)

### @main entry point

`Main.swift` declares an enum with an isolated `static func main()` marked `@main`. Its responsibilities are minimal and deliberate:

1. Create `NSApplication.shared`.
2. Assign the weak `AppDelegate` delegate stored in an `@MainActor private static let delegate`.
3. Set activation policy to `.accessory` for normal operation.
4. Call `application.run()`.

The file's leading documentation explains why the app is not a SwiftUI `App`: a SwiftUI scene whose only content is `MenuBarExtra` hands the status item to the system with no handle returned to the process. If macOS or a menu-bar manager such as Thaw, Ice, or Bartender drops or re-parents the item, SwiftUI cannot notice the change, so the icon disappears while the process continues running. Replacing it with an agent that owns `NSStatusItem` directly avoids that blind spot. The old design also presented an empty `Settings` scene at launch; now every window is an `NSWindowController` opened on demand.

A SwiftUI `App` owns scenes but has no mechanism to observe `NSStatusItem` lifetime, which is precisely the condition this design corrects. `AppDelegate` therefore handles URL events before AppKit can install its own handler, manages the manually built main menu, tracks Dock icon preference, installs the single-instance guard, begins background activity, launches the engine, installs `StatusItemController`, and runs the shutdown sequence.

`NSApplication.delegate` must be retained, or the delegate would be deallocated immediately after `run()` begins and the process would appear to start without behavior. The static `delegate` constant and its `@MainActor` annotation keep it alive for the duration of `application.run()`.

**Section sources**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)

## Architecture Overview

The diagram below maps the allowed dependency direction and the single integration point between App and Core.

```mermaid
graph TB
    subgraph "App Layer"
        EntryPoint["@main entry point"]
        AppDelegate["AppDelegate"]
        StatusItem["StatusItemController"]
        WindowControllers["UI/WindowController subclasses"]
    end

    subgraph "Port Boundary"
        Presenters["EnginePresenters struct"]
        PanelPort["PanelPresenting"]
        NoticePort["NoticePresenting"]
        SettingsPort["SettingsPresenting"]
        PermissionsPort["PermissionsPresenting"]
        GuidePort["PermissionGuidePresenting"]
    end

    subgraph "Core"
        Engine["ShortcutEngine"]
        Collabs["PanelSession, SearchSession,<br/>CatalogCoordinator, RowRunner"]
        PureLayer["Core/Pure decision logic"]
    end

    subgraph "Platform"
        Keyboard["KeyboardMonitor"]
        AppContext["AppContextService"]
        Storage["SettingsStore, UsageStore"]
    end

    EntryPoint --> AppDelegate
    AppDelegate --> StatusItem
    AppDelegate --> Presenters
    WindowControllers --> Engine
    Presenters --> PanelPort
    Presenters --> NoticePort
    Presenters --> SettingsPort
    Presenters --> PermissionsPort
    Presenters --> GuidePort
    Engine --> Presenters
    Engine --> Collabs
    Collabs --> Engine
    Collabs --> Presenters
    Collabs --> PureLayer
    Storage --> Engine
    Keyboard --> Engine
    AppContext --> Engine
```

**Diagram sources **
- [PresentationPorts.swift:13-101](file://Kaname/Core/Ports/PresentationPorts.swift#L13-L101)
- [ShortcutEngine.swift:48-52](file://Kaname/Core/Engine/ShortcutEngine.swift#L48-L52)
- [AppDelegate.swift:9-20](file://Kaname/App/AppDelegate.swift#L9-L20)

Two facts define the structure:

- The compiler allows `App → Core` because the App target links against `KanameCore`.
- The compiler forbids `Core → App` because Core has no package dependency on the App target and because none of its files import `UI/` types.
- The port closure is written once in `AppDelegate` and passed through `ShortcutEngine.init`. Anything constructed inside that closure becomes unavailable to Core.

The traditional import direction is reversed. Previously, `ShortcutEngine` held properties such as `SurfacePanelController(engine: self)` and called the controller's AppKit methods directly. That made Core depend on the whole UI just to type-check. Today Core depends only on `EnginePresenters`, a protocol-shaped description of what the panel must do. The runtime still forms a cycle — a controller calls `engine.dismissPanel()` — but cycles in the runtime graph are acceptable here, whereas cycles in the compile-time graph made independent compilation impossible.

## Detailed Component Analysis

### The port protocol shape

`EnginePresenters` groups the five roles exposed by Core. Each role matches one user-visible surface:

```mermaid
classDiagram
    class EnginePresenters {
        +PanelPresenting panel
        +NoticePresenting notices
        +SettingsPresenting settings
        +PermissionsPresenting permissions
        +PermissionGuidePresenting guide
    }

    class PanelPresenting {
        <<protocol>>
        +presentPanel(state, settings) void
        +presentSearch() void
        +resizeSearch() void
        +close() void
        +closeSearch() void
        +searchTargetApplication NSRunningApplication?
        +keyFocusDescription String
        +targetVisibleFrame CGRect?
    }

    class NoticePresenting {
        <<protocol>>
        +show(chord, title, kind) void
        +showNotice(text, kind) void
        +show(chord, title) void
        +showNotice(text) void
    }

    class SettingsPresenting {
        <<protocol>>
        +showSettings() void
        +showConflicts() void
    }

    class PermissionsPresenting {
        <<protocol>>
        +showPermissions() void
    }

    class PermissionGuidePresenting {
        <<protocol>>
        +presentPermissionGuide(permission, localization) void
    }

    EnginePresenters --> PanelPresenting : "holds"
    EnginePresenters --> NoticePresenting : "holds"
    EnginePresenters --> SettingsPresenting : "holds"
    EnginePresenters --> PermissionsPresenting : "holds"
    EnginePresenters --> PermissionGuidePresenting : "holds"
```

**Diagram sources **
- [PresentationPorts.swift:13-101](file://Kaname/Core/Ports/PresentationPorts.swift#L13-L101)

The methods map directly to user actions. Showing a panel requires both state and settings snapshots; closing accepts no parameters because the panel decides whether something is open. Resizing the search palette is deliberately documented as debounced by the engine, so callers do not need per-keystroke safeguards. `targetVisibleFrame()` returns the frame of the screen the next panel will use, not `NSScreen.main`; that distinction matters because paging is computed against one screen and applied to another when the pointer or anchor window selects a different display.

`NoticePresenting` exposes chord+title and plain-text notices. The default overloads remove the burden of passing `.success` or `.info` on the common call sites, while the full overload preserves the ability for the permission and hook flows to distinguish outcomes. `show(chord:title:kind:)` produces the green checkmark notice for success and the longer-lived failure notice for problems.

**Section sources**
- [PresentationPorts.swift:21-36](file://Kaname/Core/Ports/PresentationPorts.swift#L21-L36)
- [PresentationPorts.swift:46-71](file://Kaname/Core/Ports/PresentationPorts.swift#L46-L71)
- [PresentationPorts.swift:73-84](file://Kaname/Core/Ports/PresentationPorts.swift#L73-L84)
- [PresentationPorts.swift:86-101](file://Kaname/Core/Ports/PresentationPorts.swift#L86-L101)

### Port injection into ShortcutEngine

The port arrives as a closure, and the engine materializes it lazily. This is the single most important structural detail.

```mermaid
flowchart TD
    Init["ShortcutEngine.init"]
    Store["Store PresenterFactory closure"]
    Lazy["first presenter call"]
    Factory["Execute factory closure"]
    Closures["Build window controllers<br/>with engine self-back-reference"]
    Result["Return EnginePresenters"]
    Use["Use presenters.panel,<br/>notices, settings, etc."]

    Init --> Store
    Store --> Lazy
    Lazy --> Factory
    Factory --> Closures
    Closures --> Result
    Result --> Use
```

**Diagram sources **
- [ShortcutEngine.swift:227-234](file://Kaname/Core/Engine/ShortcutEngine.swift#L227-L234)
- [ShortcutEngine.swift:48-52](file://Kaname/Core/Engine/ShortcutEngine.swift#L48-L52)

Two constraints force this shape:

1. Every controller takes `engine: self` as a parameter.
2. `self` cannot be used before the entire `init` body finishes.

Passing `engine` through the factory sidesteps both problems. The factory captures `self` and returns the completed `EnginePresenters`; the value is then assigned to `presenters` and cached. Because the storage is `lazy`, no controller exists until someone accesses a presenter property. Because the closure is `@escaping`, it survives past `init`. Because it is stored in `@MainActor ShortcutEngine`, invoking it is main-actor isolated, matching the contract stated on `PresenterFactory`.

Every collaborator that needs to close or reopen surfaces receives a tiny back-closure instead of a direct reference:

| Collaborator | Back-closure received |
|---|---|
| `RowRunner` | `frontmostBundleID()`, `injectionTargetForFrontmost()`, `dismissPanel()` |
| `CatalogCoordinator` | `isPreviewing()`, `frontmost`, `dismissPanel()`, `recomputeConflicts(for:)`, `resetOwnerFilterIfGone()`, `publishInputState()`, `rebuildPanel()`, `refreshSearch()` |
| `LiveTestCoordinator` | `externalBindings()`, `ownerName(bundleID:)`, `dismissPanel()`, `onListeningChanged(listening:)`, `appToRestore()` |
| `SearchSession` | `isStarted()`, `isPreviewing()`, `dismissPanel()`, `activatePanel()`, `adoptCursorReturnForCurrentSession()`, `scheduleCursorReturnForCurrentSession()`, `externalBindings()` |
| `PanelSession` | `isPreviewing()`, `availableVisibleFrame()`, `frontmostName()`, `injectionTargetForFrontmost()`, `dismissPanel()`, `dismissEverything()`, `onCapturedKeysChanged()`, `onInputStateChanged()` |

All are stored as `[weak self]` capture lists or closures returning optional values, so teardown never races an engine being destroyed. This is especially important because the engine registers notification observers in its lifecycle, and the deinit removes them explicitly on the main actor.

**Section sources**
- [ShortcutEngine.swift:73-96](file://Kaname/Core/Engine/ShortcutEngine.swift#L73-L96)
- [ShortcutEngine.swift:98-145](file://Kaname/Core/Engine/ShortcutEngine.swift#L98-L145)
- [ShortcutEngine.swift:147-170](file://Kaname/Core/Engine/ShortcutEngine.swift#L147-L170)

### Reverse-import pattern for testability

The old design put UI construction inside Core. The new design puts it in the App layer and expresses it as data shapes. The comparison is useful when evaluating whether a new dependency violates the rule.

| Aspect | Old approach | Current approach |
|---|---|---|
| Where windows are created | Inside `ShortcutEngine` | In `AppDelegate` and `PreviewScenarios` |
| How Core talks back | Direct method call on `NSWindowController` | `EnginePresenters` closures |
| What Core imports | SwiftUI, AppKit UI classes indirectly | Only `AppKit` and `Foundation` used by orchestrator types |
| Test wiring | Impossible without real windows | Fake `EnginePresenters` containing stub closures |
| Compile-time cycle | Yes | No |
| Runtime cycle | Yes | Yes, but only through back-closures, not through imported type graphs |

Adding a new test scenario means adding a new implementation of the affected protocol, or replacing a subset of `EnginePresenters` with a testing helper. It does not require changing `ShortcutEngine` unless the engine genuinely needs a new operation — and if it does, that operation belongs on one of the existing protocols rather than a new broad interface.

The same principle applies to the snapshot/preview path: `PreviewScenarios` reaches into `ShortcutEngine` through members annotated specifically for internal use, but it never constructs or holds `NSWindow` instances in the engine. The singleton `PreviewWindowOwner` retains the owned window, keeping the ownership cost visible and contained.

**Section sources**
- [PresentationPorts.swift:3-11](file://Kaname/Core/Ports/PresentationPorts.swift#L3-L11)
- [PreviewScenarios.swift:23-46](file://Kaname/App/PreviewScenarios.swift#L23-L46)

### Adding a new cross-cutting dependency to Core/Pure

A new dependency belongs in `Core/Pure` only if it satisfies all of the following checks:

1. **It compiles standalone.** Add a temporary target or test using only the Swift Package Manager build described in `Package.swift`, then delete the temporary scaffolding afterward. The manifest currently builds `Kaname/Core/Pure` with Swift 6 mode and complete concurrency. If the new type needs additional source files, add them to that directory rather than creating a sibling target; targets other than `KanameCore` and `KanameCoreTests` are not defined in the current manifest.
2. **It imports nothing beyond Foundation.** Foundation is the only permitted import for pure logic. Domain models may live beside the engine under `Core/Engine`, but those types are not yet covered by the `KanameCore` package target, so moving a file there changes what the manifest protects. Treat the current `path: "Kaname/Core/Pure"` setting as the definition of the purity gate until the manifest is extended deliberately.
3. **It has no testable side effects.** A pure decision should return a result from its inputs. I/O, timestamps, random state, global registries, logging, and AppKit calls belong elsewhere. If the code needs a timestamp, take it as a parameter. If it needs randomness, take a strategy object. If it needs settings, receive a read-only model rather than touching `UserDefaults` directly.
4. **It does not create `NSWindow`, `NSView`, `NSApplication`, or any SwiftUI type.** Even reading `ProcessInfo` for `KANAME_PREVIEW` crosses the line from pure logic into environment detection; `AppPermissions` already does this narrowly for its `previewDenied` argument. Prefer making that behavior explicit rather than leaking it deep inside a decision type.
5. **Its failures are modeled as values.** `Sanitizer.failedPatterns` and `CrashRecoveryStatus` are good examples of error-state types returned from functions. A new validation should return a descriptive value instead of throwing through a system framework unless the error itself crosses a layer boundary.
6. **It can be exercised by a test under `Tests/KanameCoreTests`.** If writing a unit test requires AppKit, the type probably belongs closer to the orchestrator or port boundary rather than inside the pure target.
7. **It respects Swift 6 isolation.** With strict concurrency enabled, exposing a `Sendable` interface for asynchronous or concurrent consumers requires choosing the correct isolation boundary. If the type holds mutable state accessed from multiple queues, document the owning actor or provide a value-oriented API.

The recommended verification workflow is:

```mermaid
flowchart TD
    Decision["New cross-cutting concern"]
    NeedIO{"Touches system I/O,<br/>screens, menus, or processes?"}
    PureDecision{"Decides output from input only?"}
    StandaloneCheck["Attempt SwiftPM-only build of Core/Pure"]
    ImportCheck["Verify only Foundation imports"]
    TestCheck["Write a value-based unit test"]
    ConcurrencyCheck["Validate Sendable and isolation rules"]
    Promote["Move toward Core/Engine if<br/>orchestrator state is required"]
    Reject["Reject placement in Core/Pure"]

    Decision --> NeedIO
    NeedIO -->|Yes| Reject
    NeedIO -->|No| PureDecision
    PureDecision -->|Yes| StandaloneCheck
    PureDecision -->|No| Promote
    StandaloneCheck --> ImportCheck
    ImportCheck --> TestCheck
    TestCheck --> ConcurrencyCheck
    ConcurrencyCheck -->|Clean| Accept["Keep in Core/Pure"]
    ConcurrencyCheck -->|Fails| Reject
```

### Launch and shutdown boundary

`Main.swift` starts the process and delegates further control to `AppDelegate`. `AppDelegate` performs startup in a fixed order and shutdown through a single exit sequence. Understanding this boundary clarifies when presenters are available:

| Phase | State | Presenter availability |
|---|---|---|
| `@main` entry | Application created, delegate retained | None; no engine exists yet |
| `applicationWillFinishLaunching` | GURL handler registered | Not yet ready for engine work |
| `applicationDidFinishLaunching` | Stores configured, crash reporter active | Engine constructed lazily |
| `engine.start()` | Monitors and observers begin | Presenters usable on request |
| User interaction | Panels, search, settings shown | Full `EnginePresenters` available |
| `performShutdown` | Stores flushed, status item uninstalled, engine stopped | Presenters torn down |
| Process termination | Clean sentinel marked | No longer valid |

`applicationDidFinishLaunching` branches around several special environment variables. `KANAME_SELFTEST` starts the engine, waits briefly, writes diagnostics, and terminates. `KANAME_EXPORT_DIAGNOSTICS=<path>` exports the report without showing UI and exits. `KANAME_RESCAN_CONFLICTS=1` runs the cross-app conflict scan and stays running for support sessions. `KANAME_PREVIEW=<mode>` schedules preview startup 0.8 seconds after launch. These modes exist because diagnostics, rescan, and screenshot workflows are best expressed as external invocations rather than UI flows.

The shutdown sequence is ordered by what cannot be recovered: clean-exit marker, background activity end, settings flush, usage flush, status-item uninstall, engine stop, and preview-session restoration. Every wait on the shutdown path is bounded, including `FileLogStore.flushNow`, usage writes, and Karabiner bridging commands. This ordering prevents the reported case where a wedged child process kept quitting alive indefinitely while edits remained only in memory.

**Section sources**
- [Main.swift:12-27](file://Kaname/App/Main.swift#L12-L27)
- [AppDelegate.swift:196-212](file://Kaname/App/AppDelegate.swift#L196-L212)
- [AppDelegate.swift:324-390](file://Kaname/App/AppDelegate.swift#L324-L390)
- [AppDelegate.swift:400-408](file://Kaname/App/AppDelegate.swift#L400-L408)

## Dependency Analysis

The constraint graph is narrow by design.

```mermaid
graph LR
    App["Kaname/App<br/>AppKit + Combine + os"]
    Ports["Core/Ports<br/>AppKit + Foundation"]
    Orchestrator["Core/Engine<br/>AppKit + Combine + CoreGraphics + Foundation + os"]
    AX["Core/AX<br/>AppKit + Foundation"]
    Input["Core/Input<br/>AppKit + Foundation"]
    Services["Core/Services<br/>Foundation"]
    Storage["Core/Storage<br/>Foundation"]
    Pure["Core/Pure<br/>Foundation only"]
    Tests["KanameCoreTests<br/>only Core/Pure"]

    App --> Orchestrator
    App --> Ports
    Orchestrator --> Ports
    Orchestrator --> AX
    Orchestrator --> Input
    Orchestrator --> Services
    Orchestrator --> Storage
    Orchestrator --> Pure
    AX --> Pure
    Input --> Pure
    Services --> Pure
    Storage --> Pure
    Pure --> Tests
```

`KanameCoreTests` depends only on `KanameCore`, which is the `Core/Pure` target. That test target is the enforcement surface: every file under `Tests/KanameCoreTests` exercises logic that must not rely on `NSWindow`, SwiftUI, or the event tap. A new test that suddenly requires an `NSApplication` suggests either the wrong test target or a side effect inside a type supposed to be pure.

The dependency reversals worth checking during review are:

| Direction | Allowed? | Reason |
|---|---|---|
| App → Core | Yes | Product dependency exists |
| Core → App | No | No package link; App types are unknown to Core |
| Core/Pure → Foundation | Yes | Explicitly declared by absence of other imports |
| Core/Pure → UIKit/SwiftUI | No | Would fail SwiftPM build |
| Core/Pure → AppKit | No | Violates the intended purity boundary |
| Core/Engine → Core/Ports | Yes | The explicit port contract |
| Core/Engine → Core/Pure | Yes | Decision logic is consumed by the orchestrator |
| Tests → Core/Pure | Yes | Primary test surface |

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [PresentationPorts.swift:1-4](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L4)

## Performance Considerations

The port abstraction adds one level of indirection for every UI-side effect. That is acceptable because the operations are infrequent compared to keystroke routing, and the alternative — tight coupling — introduces much larger maintenance costs.

The lazy presenter factory is selected over immediate construction for concrete reasons:

- `presenters` is a `lazy` property backed by a closure capturing `self`.
- Panel, settings, permissions, notice, and guide controllers are created only when first requested.
- This avoids constructing heavy `NSWindowController` hierarchies for diagnostic-only runs, preview runs with partial feature flags, or early-failure paths that terminate before any window appears.
- Back-closures avoid strong retention cycles between the engine and its collaborators.

Other performance-relevant details visible in the boundary code:

- `resizeSearch()` is called for search result changes, but the engine debounces it, so it is not executed per keystroke.
- `applicationDidBecomeActive` calls `refreshPermissions()` only when the app becomes foreground, avoiding repeated synchronous permission probing.
- The shutdown path bounds every long operation.
- `PreviewScenarios` pins column count, theme, placement, and sorting so screenshot runs remain cheap and deterministic.
- Preview overrides go through `beginPreviewSession()` and `endPreviewSession()` on the settings store, which writes normally only outside a preview. This keeps test outputs isolated without duplicating storage logic.

The most consequential performance characteristic of the design is predictability. Because UI interactions are routed through a well-defined set of ports, a regression in panel sizing, search width recalculation, or permission notice timing lands inside a small, auditable set of call sites. Reviewing a change to `EnginePresenters` reveals every place a presenter role is used, and reviewing `ShortcutEngine` reveals every place the engine is driven from outside the port interface.

## Troubleshooting Guide

| Symptom | Likely cause | Where to look |
|---|---|---|
| Non-`Sendable` build error originates inside Core | A new type migrated to `Core/Pure` carries mutable state or a non-isolated closure captured into a background caller | Check `Kaname/Core/Pure` imports and stored properties |
| Build succeeds in Xcode but fails in SwiftPM | Xcode may link UI code transitively even though `Core/Pure` has no declared dependency | Build with `swift build --package-path .` against `Package.swift` |
| Status item disappears on third-party menu-bar apps | `@main` owns `NSStatusItem` directly rather than handing ownership to SwiftUI; verify `StatusItemController.install()` still completes | `Main.swift`, `AppDelegate.applicationDidFinishLaunching` |
| Settings window appears empty at launch | An `NSWindowController` failed to create its content before becoming key | `AppDelegate` and the corresponding `SettingsWindowController` |
| Panel closes unexpectedly after a click | Outside-mouse press delivered through a `@Sendable` closure runs off the main queue | `ShortcutEngine.start()`, keyboard monitor handler |
| Permission notice never appears | `EnginePresenters.guide` is not built, or `permissionSecureInput` flow short-circuited | `AppDelegate`'s presenter factory and engine permission branch |
| Preview PNGs differ between machines | Environment variables changed theme, language, placement, column count, or item limits | `PreviewScenarios.pinPreviewSettings()` |
| Second instance does not activate | Single-instance guard did not find the running bundle | `AppDelegate.ensureSingleInstance()` |
| Shutdown hangs | Unbounded wait on a child Karabiner command or incomplete store flush | `AppDelegate.performShutdown()` |
| Logs contain malformed URL data | GURL parsing rejected the payload | `AppDelegate.handleGetURL` |

A general troubleshooting rule for this codebase: follow the dependency arrow outward. Start at the symptom, move to the calling code in App or Core, then to the nearest port or protocol. Avoid walking backward into AppKit or SwiftUI until the boundary crossing has been identified.

**Section sources**
- [PresentationPorts.swift:13-20](file://Kaname/Core/Ports/PresentationPorts.swift#L13-L20)
- [ShortcutEngine.swift:295-300](file://Kaname/Core/Engine/ShortcutEngine.swift#L295-L300)
- [AppDelegate.swift:196-212](file://Kaname/App/AppDelegate.swift#L196-L212)
- [AppDelegate.swift:324-390](file://Kaname/App/AppDelegate.swift#L324-L390)
- [PreviewScenarios.swift:64-120](file://Kaname/App/PreviewScenarios.swift#L64-L120)

## Conclusion

The module boundary in Kaname is defined by three cooperating choices:

1. A narrow SwiftPM manifest that builds `Core/Pure` with Swift 6 mode and complete strict concurrency, catching non-`Sendable` mistakes before they reach the event-tap callback.
2. A single port layer, `EnginePresenters` and its five protocols, declaring exactly what the engine needs from windows and notifications.
3. A factory closure injected at `ShortcutEngine` construction, allowing App to supply concrete `NSWindowController` implementations without Core importing anything from `UI/`.

The result is an App-first dependency direction with a strict compile-time prohibition on the opposite side. The runtime object graph is allowed to form a cycle only through back-closures such as `dismissPanel()`, because the panel must be able to close itself. Compiling that cycle away would remove needed functionality; removing the compile-time visibility of concrete window types does not.

When extending the system, the practical questions are narrow: does the new type decide output from input alone, does it compile under `Package.swift` with only Foundation available, does it have no testable side effects, and can its behavior be replaced by a fake presenter or value-based collaborator? Answering yes to those keeps Core pure, keeps the build fast, and keeps the concurrency guarantees meaningful.