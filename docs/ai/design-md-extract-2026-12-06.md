# DESIGN.md 提取：能用在 APP UI 上的规则

写或改 UI 时的规范输入。来源 [VoltAgent/awesome-design-md](https://github.com/VoltAgent/awesome-design-md)（134 份 `DESIGN.md`，全部按营销落地页提取），文中的份数与比例均为对该仓库 YAML front matter 的统计，日期 2026-12-06。

这不是决策基线，不进 `decisions/`：它给的是"照抄哪些硬数字、别照抄哪些段"，不含切片与 `verify`。

## 三条结论

1. 语料能用的是**格式与数字**：两层文件结构、4pt 网格、单一强调色、表面阶梯代替阴影、极小的动效预算。
2. 语料不能用的是**布局体系**：状态矩阵残缺、没有 appearance 双套、组件全是网页组件、`Responsive Behavior` 段对桌面是负资产。
3. **现成的 macOS App DESIGN.md 不存在**。能当规范读的只有 HIG 语料（123 篇原文 markdown）与 iOS 侧的 SwiftUI 风味包。

## 一、格式这一层最值钱：两层结构

每份文件 = YAML front matter（tokens）+ 8 个 `##` 段（prose）。段序固定：

    Overview → Colors → Typography → Layout → Elevation & Depth → Shapes → Components → Do's and Don'ts

front matter 的 token 家族固定五个：`colors` / `typography` / `rounded` / `spacing` / `components`，组件用点号引用别的 token（`{colors.primary}`、`{typography.button}`、`{rounded.md}`）。这套是 Google Stitch 的 DESIGN.md 规范（`@google/design.md`，alpha）：带 linter，查 token 引用断链与组件对的 WCAG AA 对比度，可导出 Tailwind 或 DTCG tokens。

之所以有效：**tokens 是规范值，prose 只解释为什么**。组件一次把常态 + hover + pressed + disabled 写进 token 表，模型就不会自己发明状态。

## 二、能搬的规则

1. **4pt 网格，8 个间距档。** 123 份有 `spacing` 的文件里 68 份所有值都是 4 的倍数，其余只多出 2/6 这类半档，没有一份用纯 8 的倍数。典型 8 档：4 / 8 / 12 / 16 / 24 / 32 / 48 / 96。
2. **圆角是阶梯，同一层级只用一个半径。** 最常见 7 档（41/123 份）：4 / 6 / 8 / 12 / 16 / 24 / pill。Apple 那份的 Don't 原话：*Don't mix radii grammars*。
3. **层级靠表面色阶梯，不靠阴影。** Linear 4 级 surface（`#010102` → `#0f1011` → `#141516` → `#18191a`）+ 3 级 hairline；Raycast 把规则写成 Don't：elevation 只从 surface ladder 来。134 份里只有 47 份定义了 shadow token，119 份用 hairline 描边——边框承担分层是主流。
4. **只允许一个强调色，且只给"可点的东西"。** Apple 全站只有 Action Blue `#0066cc`；Linear 只有 `#5e6ad2`，只出现在品牌标、focus ring、少数 CTA。语义色（success / danger）不算第二个强调色，两者不互借。
5. **字号用跳档，不用微调。** Linear 13 档字阶，80px display 配 -3.0px 字距（≈ -0.037em），正文 16px/1.5；Apple 正文 17px/1.47/-0.374px，并明写"多这 1px 就是品牌的阅读节奏"。大字号必须负字距，小字号不调。
6. **密度是设计决策，且比直觉更紧。** Raycast 命令面板行：padding 6×10、圆角 6、选中态只把底色提一档（surface-card），不加边框不加阴影；卡片内边距 16–24，明文禁止 32 全边。
7. **选中态必须独立于 hover。** Linear 行选中只做颜色 cross-fade（90ms），不位移、不缩放。键盘 App 里这条比动效曲线重要：选中要一眼可辨、不抖。
8. **动效预算极小，并且可关。** Linear：面板开 120ms ease-out、行选中 90ms、折叠 spring 0.3 / damping 0.85；Apple：所有按钮按压统一 `scale(0.95)`。配套要求是接 reduce-motion。
9. **快捷键是 UI 的一部分，得当组件画。** Raycast 的 keycap 是 token：高 20px、padding 1×6、圆角 xs、底色 surface-card。
10. **分隔靠对比，不靠线。** Apple 用 light / dark 全幅 tile 交替，颜色切换本身就是分隔线，卡片不加阴影不加渐变。大区块同理：靠底色差，不靠 divider + shadow 双保险。
11. **字体替代写成可执行补偿。** 每份都有 `Note on Font Substitutes`：换掉品牌字体时，字距 -0.01em、行高 -0.03 一起补，否则形似而神不对。
12. **Do / Don't 必须是可验证断言。** 每条写成"X 用于 Y，不用于 Z"，并带反例数字（"don't pad cards 32px+"）。这是全份文件里模型最容易执行、也最容易验收的一段。

## 三、不能照抄的部分

- **状态矩阵是最薄的一层。** front matter 里 pressed 35 份、disabled 37 份，**hover 只有 9 份**；出现 "focus" 字样的 40 份多半是 `primary-focus` 颜色（按压色），真正的 focus ring 几乎没有。抄了颜色不补状态表，等于只抄一半。
- **没有 appearance 双套。** 99 份提到 dark、91 份提到 light，绝大多数是营销页的明暗色块，不是同一套语义色在两种 appearance 下的映射（Apple 的 `inverse-*` 就是这种块，不是适配）。
- **单位是 px / rem，不是 pt。** 且没有语义色层（label / secondaryLabel / quaternaryLabel），没有 material 与 vibrancy 层级。
- **组件全是网页组件。** hero、pricing、footer、store card——没有 titlebar、sidebar、toolbar、menu bar、popover、inspector。
- **`Responsive Behavior` 段对 Mac 是负资产。** 断点折叠、44pt 触控目标属于 web 与手机；桌面是窗口可缩放（28×28 默认、20×20 最小点击区）+ 键盘。
- **无障碍只剩口号。** 少数提到对比度阈值，几乎没有 Dynamic Type、VoiceOver 标签、Reduce Motion 的具体口径。

## 四、Swift / macOS 能用的资源

| 资源 | 是什么 | 可用度 |
|---|---|---|
| [`dickwu/apple-design-skill`](https://github.com/dickwu/apple-design-skill) | `SKILL.md` + `references/hig/` 123 篇 HIG 原文 markdown，含 designing-for-macos、windows、the-menu-bar、sidebars、toolbars、panels、materials、focus-and-selection、pointing-devices；另有一篇手写的 `liquid-glass.md`、`code-audit.md`、`cross-platform.md` | **最高。** 唯一能当 macOS 规范文件直接读的东西，Apple 原文，带 source URL 与更新日期；不必装成 skill，直接读对应页面 |
| [`Meliwat/awesome-ios-design-md`](https://github.com/Meliwat/awesome-ios-design-md) | 200 个 App × 4 风味：`DESIGN.md` / `DESIGN-swiftui.md` / `-expo` / `-android`；SwiftUI 版是可直接粘的 `Color` / `Font` extension、`ViewModifier`、`NavigationSplitView` 骨架、SF Symbols 清单、`.sensoryFeedback` | 中。代码形态对、平台不对：StatusBar / TabBar / Dynamic Type 是 iPhone 的。`productivity/` 下的 linear、notion、craft、obsidian、bear、things-3 在 Mac 上也有原型，借视觉语言，不借布局 |
| [`davepoon/buildwithclaude`](https://github.com/davepoon/buildwithclaude) 的 `ios-hig-design-guide` | HIG 抓取全文 + curated 摘要 + 每页 JSON | 中低，iOS 定向 |
| HIG Doctor（`hig-mcp`） | 14 skills / 156 topics + `llms.txt` + `/raw/<slug>` 纯文本 + 一致性审计 MCP | 中，适合审现有 UI 是否违 HIG，不适合生成 |
| [`bergside/awesome-design-skills`](https://github.com/bergside/awesome-design-skills) | 按风格（brutalism、editorial 等）给规则 + 组件状态 + 无障碍 | 中低。做差异化时比品牌站语料有用，仍不懂原生控件 |
| [`NerdSnipe-Inc/design-foundation`](https://github.com/NerdSnipe-Inc/design-foundation) | SwiftUI token + `DFTheme` 环境注入 + Liquid Glass，SPM 依赖 | 现成实现，不是文档，只能当参照物 |

### Liquid Glass（macOS 26 / Tahoe）

- 两层模型：glass 只属于浮在内容之上的导航与控件层；内容层永远不用 glass（滑块、开关被操作时的瞬时玻璃态是唯一例外）。
- 一个视图最多一两个着色主操作，着色加在背景上，不加在图标或文字上。
- 多个玻璃元素用 `GlassEffectContainer` 合并，禁止 glass 叠 glass。
- `clear` 变体只用于压在照片、视频上；亮底上补约 35% 的 dimming 层。
- 三态回退：降低透明度 → 不透明；增强对比 → 更实的填充加边框；减弱动效 → 去掉形变。
- SwiftUI：`glassEffect(_:in:)`、`.tint()`、`.buttonStyle(.glass / .glassProminent)`；AppKit：`NSGlassEffectView`。

## 五、给原生 App 写一份的骨架

照 Stitch 的 8 段，把 web 段换掉：

| 段 | Web 写法 | 原生改成 |
|---|---|---|
| Colors | 品牌色 + 表面阶梯 + hairline | 语义色优先（label / secondary / tertiary / separator / accent + 3 级 surface），品牌色只留 accent 一个 |
| Typography | px 字阶 + display 字距 | pt 字阶 + 系统字号 + Dynamic Type 映射（macOS 正文 13pt） |
| Layout | spacing + grid + container | spacing + 窗口最小尺寸 + 分栏宽度 + 行高（列表行 24/28pt） |
| Elevation | shadow 表 | surface 阶梯 + material 选择（侧栏用 `.thinMaterial` 还是不透明） |
| Shapes | radius 阶梯 | 同心圆角（嵌套形状跟随外层），一个层级一个半径 |
| Components | button / card / input | toolbar、sidebar、list row、popover、search field、segmented control，每个写四态 |
| Do / Don't | 品牌断言 | 可验收的原生断言：禁硬编码色、禁固定字号、禁自定义 blur、列表行不放 glass |
| `Responsive Behavior` | 断点、触控目标 | 删掉，换成窗口尺寸 / 键盘可达性 / 菜单栏命令覆盖 |

写进 `## Do's and Don'ts` 的验收清单：

1. 没有一处硬编码颜色或字号，全走语义色与动态字体。
2. 每个可交互元素都有常态 / 选中 / 禁用 / 键盘焦点四态，焦点环可见。
3. glass 只出现在标题栏、侧栏、工具栏、面板外壳。
4. 一个视图只有一个着色主操作。
5. 所有动效都能被 Reduce Motion 关掉。
6. 键盘可达：Tab 遍历、Esc 关闭、方向键换行、Return 执行。
7. 最小点击区 20×20pt，控件高度跟随系统。
