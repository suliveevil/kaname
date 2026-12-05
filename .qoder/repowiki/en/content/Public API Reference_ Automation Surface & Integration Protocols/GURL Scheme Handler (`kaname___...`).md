# GURL Scheme Handler (`kaname://...`)

<cite>
**Referenced Files in This Document**
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [Main.swift](file://Kaname/App/Main.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [Info.plist](file://scripts/Info.plist)
</cite>

## Table of Contents

1. [Introduction](#introduction)
2. [Project Structure](#project-structure)
3. [Supported URL Syntax](#supported-url-syntax)
4. [Request-to-Action Mapping](#request-to-action-mapping)
5. [Launch Behaviour and Queuing](#launch-behaviour-and-queuing)
6. [Worked Examples](#worked-examples)
7. [Security Model](#security-model)
8. [macOS URL Handler Registration](#macos-url-handler-registration)
9. [Troubleshooting Guide](#troubleshooting-guide)
10. [Conclusion](#conclusion)

## Introduction

Kaname exposes a custom Apple event–driven URL scheme, `kaname://`, so external scripts, automation frameworks, widgets, and launchers can perform presentation-only operations on the running Kaname process. The handler does **not** execute user-defined actions, write settings, export files, or accept typed parameters through query strings. Its contract is intentionally small: each recognised request maps to one pre-approved operation that opens or toggles one of Kaname's built-in panels.

This document describes:

- The exact URL structure handled by `AppDelegate.applicationWillFinishLaunching(_:)` and its selector.
- Allowed path segments and values.
- Escaping rules and what is rejected.
- How an accepted URL becomes an `AutomationAction` and is dispatched.
- Whether macOS starts a cold launch or reuses an already-running instance.
- Concrete worked examples for the search bar, panel controls, and Settings tabs.
- Security implications of untrusted URLs and fallback behaviour.
- The App Bundle registration required for `kaname://` to reach the app.
- Guidance when a URL appears to do nothing because another Kaname instance is already open.

## Project Structure

The scheme handler lives at the boundary between macOS event delivery and Kaname's automation layer:

| Layer | Responsibility | Key file |
|---|---|---|
| App entry point | Creates the shared delegate before `NSApplication.run()` | `Kaname/App/Main.swift` |
| App lifecycle | Registers the `kAEGetURL` Apple event handler and starts the engine | `Kaname/App/AppDelegate.swift` |
| Action model | Closed whitelist of supported automation commands | `Kaname/Core/Pure/AutomationAction.swift` |
| Dispatch logic | Maps `AutomationAction` values to `ShortcutEngine` methods | `Kaname/App/AutomationSupport.swift` |
| Bundle metadata | Registers `CFBundleURLTypes` with scheme `kaname` | `scripts/Info.plist` |

```mermaid
flowchart LR
    Subsystem["macOS LaunchServices"] --> Event["AEGetURL Apple event"]
    Event --> AppDelegate["AppDelegate.handleGetURL"]
    AppDelegate --> Parse["AutomationURL.parse"]
    Parse --> Action["AutomationAction enum case"]
    Action --> Router["AutomationRouter.perform"]
    Router --> Engine["ShortcutEngine"]
    Engine --> Panel["Panel / Search / Settings UI"]
```

**Diagram sources**
- [AppDelegate.swift:236-256](file://Kaname/App/AppDelegate.swift#L236-L256)
- [AutomationAction.swift:47-105](file://Kaname/Core/Pure/AutomationAction.swift#L47-L105)
- [AutomationSupport.swift:28-69](file://Kaname/App/AutomationSupport.swift#L28-L69)

**Section sources**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)
- [AppDelegate.swift:236-256](file://Kaname/App/AppDelegate.swift#L236-L256)

## Supported URL Syntax

The parser operates on a resolved `URL`, not on the raw string alone. Only the scheme, host, path, userinfo field, password field, port, and overall string length participate in validation; query strings are deliberately ignored.

### Canonical Shape

```text
kaname://[host]/path-segment[/remaining-path]
```

| Component | Required | Case | Value constraints |
|---|---|---|---|
| Scheme | Yes | Normalised to lowercase internally | Must be exactly `kaname` |
| Host | No | Normalised to lowercase | Treated as the first path segment when present |
| Path | Yes | Normalised to lowercase | Slash-delimited segments; leading and trailing slashes are stripped before splitting |
| Userinfo | Not allowed | — | Any `user@` field causes rejection |
| Password | Not allowed | — | A password field causes rejection |
| Port | Not allowed | — | Explicit ports cause rejection |
| Query string | Allowed but ignored | — | Present only for compatibility; it has no effect |
| Fragment | Allowed but ignored | — | Treated like other ignored components |
| Total character count | Limited | — | Absolute string length greater than 256 is rejected |

### Rejection Rules

- A malformed or non-string direct object from the Apple event descriptor is rejected as malformed input.
- Raw string decoding into `URL(string:)` must succeed; otherwise it is treated as invalid.
- Anything longer than 256 characters is rejected without logging the full content.
- A different scheme such as `http://`, `custom://`, or uppercased `KANAME://` is rejected.
- Presence of userinfo, a password, or an explicit port immediately rejects the request.
- Unrecognised top-level segments reject the whole request.
- For the `settings` endpoint, anything beyond one additional known tab is rejected rather than silently interpreted as something else.

The design explicitly prevents parameter smuggling through query keys. The action whitelist contains no arguments, so every valid request either resolves to a fixed command or is rejected. Future parameterised commands must be added as new cases rather than discovered dynamically.

**Section sources**
- [AutomationAction.swift:47-117](file://Kaname/Core/Pure/AutomationAction.swift#L47-L117)
- [AppDelegate.swift:236-256](file://Kaname/App/AppDelegate.swift#L236-L256)

## Request-to-Action Mapping

An accepted URL follows this deterministic chain:

1. `handleGetURL(_:_:)` reads the direct object string and bounds it by `AutomationURL.maxLength`.
2. It decodes the raw text into `URL`.
3. `AutomationURL.parse(_:)` validates scheme, authority fields, length, and path segments.
4. On success, the caller records the source as `"url"` and calls `handleAutomation(_:source:)`.
5. If the engine is not yet ready, the action is queued instead of dropped.
6. When `automationReady` becomes `true`, queued requests are flushed in order.
7. Each action reaches `AutomationRouter.perform(engine:openAbout:)`.
8. The router forwards to `ShortcutEngine`; only `.showAbout` reaches a closure owned by `AppDelegate`.

```mermaid
flowchart TD
    Start["GURL Apple event"] --> Read["Read direct-object string"]
    Read --> Length{"Length ≤ 256?"}
    Length -->|No| RejectLength["Reject oversized input"]
    Length -->|Yes| Decode["Decode URL"]
    Decode --> Valid{"Decoded successfully?"}
    Valid -->|No| RejectMalformed["Reject malformed event"]
    Valid -->|Yes| Validate["Validate scheme, userinfo, password, port"]
    Validate --> Allowed{"Known action?"}
    Allowed -->|No| RejectUnknown["Reject unrecognised URL"]
    Allowed -->|Yes| Ready{"Engine started?"}
    Ready -->|No| Queue["Append to pending automation"]
    Ready -->|Yes| Route["Call AutomationRouter.perform"]
    Queue --> Flush["Flush after engine start"]
    Flush --> Route
    Route --> Engine["ShortcutEngine method"]
```

**Diagram sources**
- [AppDelegate.swift:236-275](file://Kaname/App/AppDelegate.swift#L236-L275)
- [AutomationAction.swift:47-105](file://Kaname/Core/Pure/AutomationAction.swift#L47-L105)
- [AutomationSupport.swift:28-69](file://Kaname/App/AutomationSupport.swift#L28-L69)

### Complete Action Table

| URL key | Resulting action | Effect | Extra path tokens allowed? |
|---|---|---|---|
| `panel` | `.showPanel` | Show the Kaname panel | No |
| `toggle-panel` | `.togglePanel` | Toggle the pinned panel state | No |
| `search` | `.showSearch` | Open the shortcut search surface | No |
| `toggle-surface` | `.toggleSurface` | Toggle a shortcut surface | No |
| `close` | `.closeSurfaces` | Close all surfaces | No |
| `settings` | `.showSettings` | Open the main Settings window | None |
| `settings/conflicts` | `.showConflicts` | Open the conflict diagnostics pane | Nothing after `conflicts` |
| `permissions` | `.showPermissions` | Open the permissions window | None |
| `about` | `.showAbout` | Open the standard About panel | None |
| Unknown key | `nil` | Request is rejected | — |

A future `settings/*` subtab should add an explicit `.showSettings<tab>` case rather than accepting arbitrary paths.

**Section sources**
- [AutomationAction.swift:24-46](file://Kaname/Core/Pure/AutomationAction.swift#L24-L46)
- [AutomationAction.swift:63-105](file://Kaname/Core/Pure/AutomationAction.swift#L63-L105)
- [AutomationSupport.swift:28-69](file://Kaname/App/AutomationSupport.swift#L28-L69)

## Launch Behaviour and Queuing

### Cold Launch

When the app is not running, macOS asks LaunchServices to activate it and then delivers the URL through `AEGetURL`. In this situation, AppKit may deliver the automation event during process bootstrap, before `engine.start()` runs. The handler protects against this by storing the parsed action in `pendingAutomation` until `automationReady` is set during normal application startup.

Because the handler only queues an action instead of touching the lazy `engine` factory, there is no accidental early construction of every window controller. The queued action survives until `flushPendingAutomation()` runs after successful engine startup.

### Already-Running Instance

If Kaname is already running, `applicationDidFinishLaunching(_:)` calls `ensureSingleInstance()`. That guard detects a second process by bundle identifier, activates the existing instance with all its windows, and terminates the new process. The new process therefore does not install the URL handler permanently for itself: any subsequent URL is delivered directly to the original process.

Consequently:

- A second launch triggered by a URL **delegates to the existing instance**.
- The newly launched helper process exits rather than showing duplicate UI.
- Repeating a URL while Kaname is open re-invokes the same action on the running instance.
- Opening the same panel twice is idempotent by construction: every exposed action is presentation-only and has no side effects beyond activating or showing a surface.

```mermaid
stateDiagram-v2
    [*] --> ProcessStart
    ProcessStart --> RegisterHandler : "applicationWillFinishLaunching"
    RegisterHandler --> WaitingForEngine : "no engine yet"
    RegisterHandler --> Running : "engine started"
    WaitingForEngine --> Running : "engine.start()"
    Running --> HandleUrl : "external URL received"
    HandleUrl --> Parse : "validate and classify"
    Parse --> Reject : "invalid or unknown"
    Parse --> Perform : "valid action"
    Performing --> WaitingForEngine : "engine not yet ready"
    Performing --> Done : "action dispatched"
    Reject --> End([No visible change])
    Done --> HandleUrl
```

**Diagram sources**
- [AppDelegate.swift:90-143](file://Kaname/App/AppDelegate.swift#L90-L143)
- [AppDelegate.swift:236-275](file://Kaname/App/AppDelegate.swift#L236-L275)
- [AppDelegate.swift:398-408](file://Kaname/App/AppDelegate.swift#L398-L408)

**Section sources**
- [AppDelegate.swift:83-93](file://Kaname/App/AppDelegate.swift#L83-L93)
- [AppDelegate.swift:106-143](file://Kaname/App/AppDelegate.swift#L106-L143)
- [AppDelegate.swift:236-275](file://Kaname/App/AppDelegate.swift#L236-L275)

## Worked Examples

### Open the Kaname Panel

| Format | Notes |
|---|---|
| `kaname://panel` | Preferred canonical form |
| `kaname://panel?from=safari` | Accepted, but query is discarded |
| `kaname://PANEL` | Normalised to lowercase inside the parser |
| `kaname:///panel` | Leading slash survives normalization as an empty first segment; trailing slashes around the segment become part of the path split and still resolve correctly |
| `kaname://panel/foo` | Rejected, because only extra trailing tokens are meaningful where documented |

The intended invocation form is the three-token URL with an absolute empty authority.

### Launch Search

| Format | Notes |
|---|---|
| `kaname://search` | Opens the shortcut search surface |
| `kaname://Search` | Lowercase-normalised and accepted |
| `kaname://foo/search` | Treated as host `foo` followed by path `search`; this resolves identically to `kaname://search` |

Host-first routing exists so launchers that drop `//` or prepend their own host still obtain stable matching semantics. The remaining path cannot contain extra tokens for `search`, so `kaname://search/anything` rejects rather than silently passing through.

### Open the Main Settings Tab

| Format | Notes |
|---|---|
| `kaname://settings` | Opens the Settings window |
| `kaname://SETTINGS` | Accepted after lowercasing |
| `kaname://settings/` | Acceptable; normalized path strips the trailing separator before segment splitting |

### Open the Conflicts Diagnostics Tab

| Format | Notes |
|---|---|
| `kaname://settings/conflicts` | Opens the conflicts view |
| `kaname://settings/conflits` | Rejected; spelling is not fuzzy matched |
| `kaname://settings/conflicts/tab2` | Rejected; deeper nesting is not expanded automatically |
| `kaname://conflicts` | Rejected; the `conflicts` key is only meaningful under `settings` |

### Open Permissions or About

| Format | Notes |
|---|---|
| `kaname://permissions` | Opens the permissions window |
| `kaname://about` | Opens the standard About panel |

### Invalid and Near-Miss Examples

| Input | Behaviour |
|---|---|
| `kaname://do-something-risky` | Rejected as unknown |
| `kaname://panel?action=run` | Accepted as `panel`; the query is ignored |
| `kaname://admin@localhost/panel` | Rejected because userinfo is forbidden |
| `kaname://panel:1234` | Rejected because port is forbidden |
| `kaname://settings/conflicts/x/y` | Rejected as too deep |
| URL longer than 256 characters | Rejected as oversized |
| URL beginning with a different scheme | Rejected as unsupported scheme |

Note carefully that query-string acceptance is **compatibility only**: callers relying on `?query=value` will see the action happen without observing the value. Do not build workflows whose correctness depends on the query body being interpreted.

**Section sources**
- [AutomationAction.swift:63-105](file://Kaname/Core/Pure/AutomationAction.swift#L63-L105)
- [AutomationSupport.swift:28-69](file://Kaname/App/AutomationSupport.swift#L28-L69)

## Security Model

The scheme handler makes the following security choices:

1. **Closed whitelist.** Every supported verb is declared as a case. New functionality requires deliberate review rather than code-path discovery.
2. **No typed parameters.** There is no mechanism for URLs to write files, modify settings, execute menus, or reset data.
3. **Limited logging.** The raw URL string is never logged. Only whether it was rejected, and for the action, the action name is written.
4. **Authority hardening.** Usernames, passwords, and ports are rejected before path parsing.
5. **Input size cap.** Both the raw event string and the decoded URL are limited to 256 characters, bounding log output and avoiding unbounded work on attacker-controlled input.
6. **Presentation-only contract.** The public documentation for `AutomationAction` states that it is deliberately small, idempotent, and presentation-only precisely because URL dispatch lacks authentication and a reply channel.

The only privileged operation that leaves Core is opening the About panel, which is provided as a closure captured by `AutomationRouter.perform` rather than stored in the Core action enumeration.

The most important operational consequence for users is that this handler is not authenticated. Any process or URL on the machine that can trigger `koal://`, whichever scheme is actually registered, invokes Kaname's action whitelist. Malicious or broken automation should therefore expect only safe presentation-side behaviour and must not be trusted to run arbitrary commands.

**Section sources**
- [AutomationAction.swift:6-15](file://Kaname/Core/Pure/AutomationAction.swift#L6-L15)
- [AutomationAction.swift:47-61](file://Kaname/Core/Pure/AutomationAction.swift#L47-L61)
- [AutomationSupport.swift:28-69](file://Kaname/App/AutomationSupport.swift#L28-L69)
- [AppDelegate.swift:236-256](file://Kaname/App/AppDelegate.swift#L236-L256)

## macOS URL Handler Registration

`kaname://` reaches the app only if the operating system knows how to route it. Two pieces of metadata are involved:

| Property | Role |
|---|---|
| `CFBundleURLTypes` → `CFBundleURLSchemes` → `kaname` | Registers the URL type with LaunchServices |
| `CFBundleURLName` | Identifies the registered URL type |
| `LSUIElement` | Allows the app to run as a menu-bar agent |
| `NSAppleScriptEnabled` | Enables the companion Cocoa scripting interface |
| `OSAScriptingDefinition` | Points at `Kaname.sdef`, which declares the same nine verbs found in `AutomationAction` |

The `Info.plist` is merged into the built app through Xcode's `INFOPLIST_FILE` + `GENERATE_INFOPLIST_FILE` combination. The comment in the template explicitly lists those three automation keys as requiring alignment with the produced bundle. Because `CFBundleURLTypes` is an array of dictionaries, the source plist is necessary even though scalar keys can come from project settings.

If a build ships without this registration, LaunchServices cannot deliver `kaname://` events, and the app will appear not to respond to URLs even though the runtime parser would accept them. Always verify both the runtime result and the final app package.

**Section sources**
- [Info.plist:1-71](file://scripts/Info.plist#L1-L71)

## Troubleshooting Guide

### A URL Does Nothing While Kaname Is Already Open

This is expected behaviour, not a bug:

1. macOS sends the `AEGetURL` event to the active process owning the registered `kaname` scheme.
2. `ensureSingleInstance()` finds another running process sharing the bundle identifier.
3. It activates that process with all its windows visible.
4. The new process immediately terminates itself.
5. Nothing is shown again because the requested operation is intentionally idempotent.

To confirm that the URL reached the correct process, check the logs for a message describing the resolved action rather than looking for repeated UI. Replacing the URL with a genuinely distinct panel, such as switching from `panel` to `settings/conflicts`, should reveal whether the original call was already handled.

### A New URL Has No Visible Effect When Invoked Many Times

Every supported action is designed to be repeatable. Calling `kaname://panel` while the panel is already displayed does not necessarily produce a new visual change. Prefer verifying the resulting state of the relevant window rather than assuming repeated calls always toggle visibility.

### The URL Is Completely Ignored

Before inspecting runtime logic, determine whether LaunchServices can invoke the app:

- Confirm the installed app contains `CFBundleURLTypes` with scheme `kaname`.
- Ensure the bundle is actually installed rather than only present in derived or backup directories.
- Test directly through `open kaname://search` to remove an intermediary launcher from the diagnosis.
- Check whether a previous session failed to register the event handler or terminated prematurely before `applicationWillFinishLaunching(_:)` could run.

If the process launches but produces no error about the URL, it likely received the event and routed it to an already-visible idempotent surface.

### The Parser Reports a Rejection

Rejections fall into four categories:

| Evidence | Likely cause |
|---|---|
| Malformed or oversized event | The Apple event lacked a readable direct object or exceeded the 256-character limit |
| Unrecognised kaname URL | Unknown path key, unsupported authority, or deeper-than-supported `settings` nesting |
| URL longer than 256 characters | Either a deliberately long test input or encoded metadata past the safety bound |
| No rejection message | The URL was accepted but mapped to an already-displayed idempotent action |

Because the raw URL is never logged, investigation relies on the resolved action name and the surrounding log entries for that URL category.

### AppleScript vs URL Should Produce Identical Results

Cocoa scripting resolves `KanameAutomationCommand` through the Objective-C class name supplied in the script definition. Because Swift mangles names by default, the class uses an explicit Objective-C bridge name. Both entry points share `AutomationRouter.perform`, so any change to supported behaviour must touch the same switch statement rather than duplicating branch logic.

If a script works but the corresponding URL fails, trace the difference backwards through `AutomationAction.scriptCommandName` rather than assuming the URL branch is out of sync.

**Section sources**
- [AppDelegate.swift:90-99](file://Kaname/App/AppDelegate.swift#L90-L99)
- [AppDelegate.swift:236-275](file://Kaname/App/AppDelegate.swift#L236-L275)
- [AppDelegate.swift:398-408](file://Kaname/App/AppDelegate.swift#L398-L408)
- [AutomationSupport.swift:1-26](file://Kaname/App/AutomationSupport.swift#L1-L26)
- [AutomationAction.swift:24-46](file://Kaname/Core/Pure/AutomationAction.swift#L24-L46)

## Conclusion

The `kaname://` scheme is a narrow, closed automation channel rather than a general-purpose command interface. `AppDelegate.applicationWillFinishLaunching(_:)` registers the `AEGetURL` handler before AppKit performs its own launch handling, ensuring reliable delivery during both cold launch and activation of the existing instance. Accepted requests are classified into `AutomationAction`, buffered while the engine starts, and finally forwarded to `ShortcutEngine` through `AutomationRouter.perform`.

Practically, this means:

- Use bare path segments such as `panel`, `search`, `settings`, `settings/conflicts`, `permissions`, and `about`.
- Treat query strings as invisible: they are kept for robustness but have no operational meaning.
- Avoid supplying userinfo, password, or port, since those are rejected.
- Expect a URL sent to an already-open Kaname to activate and reuse the original process rather than open a second copy.
- Verify that the built app registers `CFBundleURLTypes` for `kaname`, because macOS will not invoke the app without it.
- Never assume the handler can execute arbitrary commands, alter settings, or report back results; its public contract is presentation-only, idempotent, and deliberately restricted.