## What system/approach is used

Kaname is a native macOS AppKit + SwiftUI application — it has **no CSS, Sass, Tailwind, or web tooling at all**. All visual styling is expressed in Swift via `Kaname/UI/Design/` (the shared style layer) consumed by SwiftUI views under `Kaname/UI/{Menu,Overlay,Permissions,Settings,HUD,Surface}/`.

- Styling framework: **SwiftUI** (`View`, `ViewBuilder`, `.modifier(...)`) plus an AppKit bridge layer where needed (`NSColor`, `NSWorkspace`).
- Design-token approach: hand-authored `enum`s and `struct`s that centralize every size, color, radius, opacity and material used by the UI.
- No external component library is referenced — `Keycap`, `MarqueeText`, `AppIconDragSource` are first-party primitives; the rest of the UI composes them directly.
- Theming supports light/dark/system appearance and pairs with `PanelTheme` (pure model in `Core/Pure`) which decides which `PanelPalette` is chosen; accessibility overrides (`reduceTransparency`, `increaseContrast`) come from `NSWorkspace`.

There are zero `*.css` / `*.scss` / `tailwind.*` files in the repo, confirming that this is not a hybrid/web-stack project.

## Key files

- `Kaname/UI/Design/Theme.swift` — the token surface: `TypeScale` (10/11/12/13/15 pt), `IconScale`, four corner radii (window 12 / card 8 / control 6 / tag 4), palette opacities, semantic accents (`favoriteStar`, `warning`), status dot colors and emphasis ladder (`completedRowEmphasis`, `pressedRowEmphasis`, `selectedGutterEmphasis`), plus `PanelPalette` and its light/dark variants.
- `Kaname/UI/Design/Keycap.swift` — reusable keycap chrome (`KeycapChrome` ViewModifier) and `KeycapSequence` that splits a chord string into per-key rounded squares.
- `Kaname/UI/Design/MarqueeText.swift`, `TextComposition.swift`, `Interaction.swift`, `AppIconDragSource.swift` — additional shared SwiftUI primitives used across panels.
- `Kaname/Core/Pure/PanelTheme.swift` — the theme-mode model whose `palette(isDarkSystem:)` produces the actual `PanelPalette`.
- `Kaname/UI/Overlay/OverlayView.swift` — the single shared window shell for the shortcut panel and search palette (`OverlayHeader/Content/Footer` subviews); contains the flow-layout grid logic (`OverlayPanelContentView`, `bandView`).
- `Kaname/UI/Surface/SurfacePanelController.swift` — owns the backing `NSPanel`; `panelSize(for:settings:screen:)` derives window height from `OverlayMetrics.size(for:settings:width:)` plus `OverlayPlacement.coveredHeight` so each page's band count drives the window frame.
- Layout coordination lives in `Core/Pure/OverlayMetrics.swift`, `Core/Pure/OverlayPlacement.swift`, `Core/Pure/HeaderLayout.swift`, `Core/Pure/PanelPageFlow.swift`, `Core/Pure/PanelColumnFill.swift`, `Core/Pure/RowLayout.swift`; these values are re-exposed on `Theme` so layout and painting stay consistent.

## Architecture and conventions

- **Tokens over literals.** `Theme` centralizes sizes and colors; view bodies read `Theme.radiusCard`, `Theme.statusReady`, etc., instead of hard-coded numbers. The `TypeScale` comment documents why — a stray 9.5/11.5 pt breaks panel rhythm since macOS never renders text below 10 pt.
- **Radii as a fixed ladder.** Only four steps exist (12/8/6/4). The file explicitly records the historical reason: nine ad-hoc values were reduced to this set.
- **Semantic color categories**, not arbitrary hues: accent/emphasis colors (`favoriteStar`, `warning`), execution-status dots (`statusReady` green, `statusDegraded` orange, `statusBlocked` red), and emphasis ladder opacities keyed to context (completion > pressed > selection gutter).
- **Two-layer palettes**: `PanelTheme` selects among `light`/`dark`/`system`, then `PanelPalette` provides per-surface colors (`backgroundSolid`, `text`, `secondaryText`, `tertiaryText`, `disabledText`, `rule`, `selection`, `hover`, `controlHover`, `key`, `border`). Light and dark variants ship separately.
- **Accessibility-by-measurement.** Colors document measured contrast ratios against their surfaces (e.g. `tertiaryText` 0.45 = ~4.5:1; `disabledText` kept above 4.5:1 because 48% dimming dropped it to ~2:1).
- **Adaptive system colors**: `adaptiveColor(light:dark:)` picks Aqua vs DarkAqua; preview builds override materials to flat colors for `cacheDisplay` compatibility.
- **Pure-model / view split**: `PanelTheme` lives in `Core/Pure` (no AppKit), while `Theme` and `Keycap` live in `UI/Design` and consume those models. Layout metrics live in `Core/Pure` but are mirrored on `Theme` so assertions can verify parity between pure layout and rendered output.
- **Composable modifiers**: the `keycap(fill:border:cornerRadius:...)` extension on `View` wraps `KeycapChrome` so callers supply tokens rather than constructing shapes themselves.
- **Flow-layout grid replaces full-width bands.** In `OverlayPanelContentView`, cards are laid out in columns across the panel width via `GeometryReader` → `OverlayMetrics.columns(forWidth:)` → `PanelPageFlow.solve(cards:columns:availableHeight:)`. Each card's `columnSpan` determines how many columns it occupies, so a wide app card naturally flows into the next column instead of forcing another band. The band loop (`ForEach(0..<flow.bandCount) { band in bandView(band, groups:groups, flow:flow, columnWidth:) }`) renders one horizontal run of cards per band.
- **Band snapshot contract.** `groups = state.panel.groups` is captured once before the `PanelPageFlow` solve and passed into `bandView`. The inline comment explains that a `ForEach` child closure runs later than the pass that built it, so reading `state.panel.groups` inside one would pair a stale `cardIndex` with a resized array and index-out-of-range. This convention ensures every row comes from one solved layout.
- **Single-column-width source of truth.** `columnWidth` is derived once via `RowLayout.rowWidth(contentWidth:columns:)` and supplied down to `groupSection` so two adjacent cards line up with the panel's grid rather than inventing different widths.
- **Window height follows content, not the reverse.** `SurfacePanelController.panelSize(for:settings:screen:)` now calls `OverlayMetrics.size(for:settings:width:)` and, for `panelPlacement == .coverWindow`, applies `OverlayPlacement.coveredHeight(contentHeight:coverHeight:limit:)`. This replaced the previous fixed-height path so the number of bands computed by the flow dictates the final frame.
- **Centred last-band alignment.** `bandView` computes `lead = Double(flow.freeColumns(in:band)) / 2` and adds `padding(.leading, lead * (columnWidth + RowLayout.columnSpacing))`, so a leftover partial column centers the final band instead of pinning it left.

## Conventions and constraints observed

- Every point size is drawn from `TypeScale` constants; raw sizes in view bodies are described as intentional exceptions only when documented.
- Four corner radii form the entire radius vocabulary; new sizes should extend this ladder rather than introduce new literals.
- Opacity-based emphasis (0.38/0.28/0.18…) is preferred over hue shifts for row states.
- Status dots are always reserved even when self-check is off so switching settings does not reflow labels; `statusDotSize` is 6pt.
- Contrast-ratio documentation accompanies colors that sit near the 3:1 / 4.5:1 thresholds; changes to `PanelPalette` should keep the same relationship between secondary/tertiary/disabled tiers.
- Panel materials fall back to flat `Color(white: 0.12)` when `KANAME_PREVIEW` environment variable is set (driven by `Theme.isPreview`).
- `KeycapChrome` defaults come from `Theme.radiusControl` and `Theme.radiusTag`; callers may override but should not drift from the established opacities.
- Flow layout changes must go through `PanelPageFlow.solve`, `PanelColumnFill`, and `PanelPageFlow.Placement`; `OverlayPanelContentView` owns only the capture of `state.panel.groups` and the `bandCount` iteration.
- When adding a new view that reads panel state, prefer the snapshot-and-pass pattern already used in `OverlayPanelContentView` rather than reading `state.panel.groups` directly inside a `ForEach` child closure.