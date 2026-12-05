## 概述

Kaname 是原生 macOS AppKit/SwiftUI 应用，不使用 CSS、Tailwind 或任何第三方 UI 框架。前端视觉风格通过 Swift 代码中的**设计令牌（design tokens）**与纯类型尺寸常量集中管理，所有悬浮面板、设置窗口与权限引导界面均遵循同一套主题体系。`Kaname/UI/Design/` 作为共享“设计层”，由 `Theme.swift`、`Interaction.swift`、`AppIconDragSource.swift`、`Keycap.swift`、`TextComposition.swift`、`MarqueeText.swift` 构成；布局与尺寸阈值则集中在 `Core/Pure/` 下的不可变纯类型（`OverlayMetrics`、`HeaderLayout`、`PanelPageFlow`、`RowLayout`、`OverlayPlacement` 等）。

## 使用的系统与工具

- **SwiftUI + AppKit**：所有视图均为 SwiftUI；需要拖拽等原生能力时通过 `NSViewRepresentable`/`NSDraggingSource` 桥接 AppKit。
- **无外部样式依赖**：没有 `.css`/`.scss`/`tailwind.config` 等文件，也没有引入任何第三方主题库。
- **纯 Swift 核心库（Core/Pure）**：`PanelTheme.swift` 作为不可变枚举暴露给 UI 层，保证“主题选择”这一状态可被单元测试覆盖（见 `PanelThemeTests.swift`）。

## 关键文件

| 文件 | 职责 |
|---|---|
| `Kaname/UI/Design/Theme.swift` | 全局设计令牌：字号阶梯、图标尺寸、圆角、行高/间距、语义色、浅色/深色调色板、材质背景 |
| `Kameleon/Core/Pure/PanelTheme.swift` | 用户可配置的三态主题枚举（system/light/dark），含旧值迁移（paper/graphite/midnight → light/dark） |
| `Kameleon/Core/Pure/PanelPageFlow.swift` | 页面内卡片跨列流式排版纯类型：Card/Placement/Layout/solve/fittedHeight/stackedHeight，把卡片按网格列排布并计算 band/contentHeight；替代“每卡占满整行”的旧行为（如 15 行的系统热键不再独占第一列） |
| `Kameleon/Core/Pure/HeaderLayout.swift` | Header 字号档位与搜索字段宽度常量：searchCharacters=60、searchFieldWidth、searchMinimumWidth（≈searchFieldWidth+516），以及 full/tight/minimal 三档 width 断点 ≥600 / ≥460 |
| `Kameleon/Core/Pure/OverlayMetrics.swift` | 面板几何元数据：columnWidth=248、rowHeight=30、padding、cardVerticalInset、groupHeaderHeight、headerHeight、footerHeight、chromeHeight、denseColumnStride=300；`heightForState` 通过 `PanelPageFlow.fittedHeight` 反求窗口高度 |
| `Kameleon/Core/Pure/OverlayPlacement.swift` | 定位与尺寸：在 search 模式下以 `searchMinimumWidth` 保证 60 字符字段，`searchSize(searchFrame)` 返回最小 460pt 高且不超过可见区域 |
| `Kameleon/UI/Design/MarqueeText.swift` | 单行滚动文本原语：悬停单向滚动到最后一位字符后停止离开即重置，通过 PreferenceKey 回传内容尺寸 |
| `Kameleon/UI/Design/Interaction.swift` | 共享交互原语：`IconButtonStyle`、`DragAppIcon`、`ExportPanel`、装饰性形状扩展 |
| `Kameleon/UI/Design/AppIconDragSource.swift` | 基于 `NSDraggingSource` 的真实拖拽实现 |
| `Kameleon/UI/Design/TextComposition.swift` | 组合键文本布局与描边 |
| `Kameleon/UI/Overlay/OverlayView.swift` | 主快捷键面板顶层视图，消费上述全部 design 原语，并在搜索模式下使用 `HeaderLayout.searchFieldWidth`/fieldMin 约束字段宽度；`hovering` 作为 `MarqueeText.isActive` |

## 架构与设计约定

### 1. 设计令牌分层

- **字体层级 `TypeScale`**：固定五个字号（display=15 / body=13 / callout=12 / caption=11 / micro=10），注释明确禁止在视图中直接写裸点数字面量——“panel 足够密集，一个 9.5 或 11.5 就会破坏节奏”。
- **图标层级 `IconScale`**：仅两个档位（large=20 / hero=22）。
- **几何令牌**：圆角四档（window/card/control/tag = 12/8/6/4），行高、内边距、列间距全部委托给 `OverlayMetrics` 与 `RowLayout`（纯类型）。
- **颜色令牌**：`Theme.favoriteStar`、`Theme.warning` 通过 `adaptiveColor(light:dark:)` 返回不同色值；状态色使用 `systemGreen/systemOrange/systemRed`。

### 2. 主题模型

`PanelTheme` 是 `Codable` 枚举，只暴露 system/light/dark 三种外观，内部维护两套 `PanelPalette`（light/dark），每个 palette 定义 backgroundSolid、text、secondaryText、tertiaryText、disabledText、rule、selection、hover、controlHover、key、border 等字段；`palette(isDarkSystem:)` 将用户选择映射到具体调色板。

### 3. 可访问性与对比度约束

- `reduceTransparency`：预览构建或系统“降低透明度”开启时，`Theme.surface` 回退为纯色而非 `regularMaterial`（因 `cacheDisplay` 无法捕获材质）。
- `increaseContrast`：读取系统“增强对比度”偏好。
- `MarqueeText` 以 `.accessibilityHidden(true)` 声明自己不参与 VoiceOver，行视图负责朗读完整 title。

### 4. 流式卡片布局（core_pure）

`PanelPageFlow` 是纯算术枚举，把卡片从左到右排进 `columns`×`rowsPerBand` 的网格：
- `Card` 携带 `rowCount` 与 `hasTitle`；`chrome(of:)` 返回行间内边距 + 标题条 + 下划线。
- `layout(cards:columns:rowsPerBand:)` 逐卡片计算 `needed = ceil(rows/capacity)`、`span = min(needed, columns)`；超宽卡片占满整页，再由 `PanelColumnFill.counts(rows,into:capacity:)` 均匀分列，避免溢出。
- `fittedHeight(_ layout:cards:)` 累加 content padding + 每张带标题的 card + `bandCount - 1` 个 `cardGap` + 每 band 中最 tall 卡片高度；`stackedHeight` 始终 `>= fittedHeight`（单调性由测试断言）。
- 外层 `OverlayMetrics.heightForState` 用 `fittedHeight` 反求窗口高度，保证视图与窗口计算永不分歧。

### 5. Header 字号档位与搜索字段约束

`HeaderLayout` 以纯算术控制标题栏裁减顺序：结果计数最先消失，随后收藏切换、副标题与应用名，最后才是搜索字段收缩，设置与关闭按钮始终保留。
- `searchCharacters=60`、`searchCharacterAdvance=7`、`searchFieldChrome=64`，得到 `searchFieldWidth`。
- `searchHeaderChrome=516`（经测量），“名称过长相让的是 name 而不是 query”。
- `searchMinimumWidth = searchFieldWidth + searchHeaderChrome`；`OverlayPlacement` 以此为基准保证字段显 60 字，屏幕 `<600pt` 时退为 tight（≥460pt）、minimal 两档。
- `full/tight/minimal` 由初始化器按 `width >= 600` / `>= 460` 判定。

### 6. 滚动文本原语的动画与 reduceMotion 协作

同前：不自行监听 hover、单次单向滚动、延迟恢复、线性缓动、离开即取消、尺寸回传 PreferenceKey、尾部渐隐提示；减少动态效果需配合 `accessibilityReduceMotion`。

### 7. 视图组织惯例

- 视图文件位于 `Kaname/UI/<Surface>/`（Overlay、Settings、Permissions、HUD、MenuBar、Surface）。
- 跨视图共享样式集中在 `Kaname/UI/Design/`。
- 布局计算下沉到 Core/Pure 纯类型，UI 层只消费这些常量。
- `SurfacePanelController` 在切换到搜索面板时使用 `OverlayPlacement.searchSize(windowFrame:visible:)` 获得最小 460pt 高、宽度不超过可见区域的尺寸。
- `PermissionsView`、`PermissionsWindowController`、`PreviewScenarios` 仅做对应 UI 适配与预览参数注入，无行为变更。

## 观察到的约定（描述性）

- 字号一律通过 `TypeScale.*` 引用，未观察到视图中直接使用裸 CGFloat 字号。
- 圆角一律通过 `Theme.radius*` 引用。
- 面板背景统一通过 `Theme.surface` 获取。
- 语义色从 `Theme` 取用，不在视图中写死 hex/RGB。
- 主题切换通过 `PanelTheme` 枚举驱动。
- 所有装饰性 UI 调用 `.decorative()` 扩展以 `allowsHitTesting(false)`。
- 拖拽逻辑集中在 `AppIconDragSource`，并通过 `DragCue` 区分形态。
- MarqueeText 不接受额外的点击目标，其 GeometryReader 高度严格等于内容高度。
- 搜索字段在 `OverlayView` 中受 `HeaderLayout.fieldMin` 裁剪；超宽卡片通过 `PanelPageFlow` + `PanelColumnFill.counts` 多列铺放。

## 规则（有强制来源）

- **字号必须使用 `TypeScale`**：`Theme.swift` 注释声明“Views must use these tokens instead of raw point sizes”。
- **圆角必须使用 `Theme.radius*`**：“four steps and no more”，已收敛为 window/card/control/tag 四档。
- **主题值只允许 system/light/dark**：`PanelTheme` 仅三个 case，旧值 paper/graphite/midnight 在解码时映射到 light/dark，未知值回退 system。
- **截图预览禁用材质**：环境变量 `KANAME_PREVIEW` 存在时 `Theme.isPreview=true`，`Theme.surface` 强制返回 `Color(white: 0.12)`。
- **装饰元素不得拦截点击**：`View.decorative()` 统一返回 `allowsHitTesting(false)`。
- **MarqueeText 不得持有 hover 状态**：isActive 完全由行视图传入。
- **名称宽度变化时应使用 marquee 而非省略号**：`OverlayView` 在短标题列裁剪长名称的两处统一改用 `MarqueeText`。
- **搜索字段宽度来自 HeaderLayout 常量**：`OverlayView` 用 `HeaderLayout.searchFieldWidth` 作为字段 preferred width 并受 `fieldMin` 约束裁剪；`searchMinimumWidth` 保证字段至少能显示 60 字符；`OverlayPlacement.searchSize/searchFrame` 以此作为调色板宽度基准（≥460pt 高）。