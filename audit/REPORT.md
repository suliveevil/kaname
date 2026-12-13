# Kaname 仓库 · agent 文本审计报告

> 审计对象：仓库内所有面向 agent / 开发者的非结构化文本（指令文件、规则、架构/规格 markdown、会话产物、生成 wiki）。
> 基线提交：`c63822b`（v2.3.7），工作树初始干净。探针基线：**1084 tests, 0 failures**；8 个源码守卫全部通过。

## 0. 结论先行

1. **默认进入 agent 上下文的指令文件只有 `AGENTS.md` 一篇。** 瘦身后 **5,219 B（≈1.5K tokens）**；其余 298 篇 markdown 都必须由 agent 主动打开才会进入上下文。任何“把文档塞进提示词”的成本判断，都应以这一篇的体量为准。
2. **可执行的不变量已经由测试与守卫承载，不靠散文。** 130 个测试文件 / 1084 个纯逻辑测试 + 8 个源码守卫（4 个原有 + 4 个本次补齐）。自动化探针读代码、不读 markdown，因此剥离文本不会改变客观探针结果——这是实测 + 结构性结论，不是推断。
3. **本次补齐 4 个此前没有任何执行点的规则**（Pure 层 UI 依赖、绕过 `Diag` 的裸 `print`、en/zh 文档成对、并发设置三处一致），并把 `AGENTS.md` 从 10,278 B 压到 5,219 B（**−49%**）。
4. **静态可达性代理：22 篇被入口源引用，277 篇孤立。** 最大冗余面是 `.qoder/repowiki` 生成 wiki：247 篇 / 3.84 MB，不被任何入口文件引用，且与手写 `docs/` 重复。
5. **受限说明（必须先读）**：要求的“独立隔离 ×3 重复 + 独立裁判模型盲评”在本环境**无法执行**——没有可 spawn 的全新 agent 运行器，也没有第二个裁判模型。裁判分数一律留空（`null`），**未编造**。可复现的实验协议、探针结果与代理指标见第 6 节。

## 1. 范围与方法

### 1.1 纳入 / 排除
- 纳入：`AGENTS.md`、`docs/{en,zh-CN}/`、`.trae/`、`.zcode/`、`.workbuddy/`、`deliverables/`、`drafts/`、`.qoder/repowiki/`、`README*`、`CHANGELOG.md`。
- 排除：`build/`、`.build/`、资产目录、二进制图片、`*.xcassets`。
- 仓库内**不存在** `SKILL.md`、`.cursorrules`、`CLAUDE.md`、`GEMINI.md` 或其他规则清单；`git ls-files` 核实唯一被跟踪的 agent 指令清单就是 `AGENTS.md`。

### 1.2 三分类定义
- **Restates code/types（复述代码，删）**：主张只是把类型、配置、常量或测试断言换成人话；代码/测试本身已是权威。
- **Mechanically enforceable（可机执，转守卫/编译/类型/测试，再删散文）**：可由 linter、编译器、类型系统、基线脚本或测试在 CI 里判定通过/失败。
- **Irreducible judgment（不可化简的判断，仅在简洁时保留）**：协作边界、取舍理由、输出风格、环境故障判断；机器无法替 agent 做这个决定。

### 1.3 代理指标及其局限
- “从未打开”用**静态可达性**代理：若入口源（`AGENTS.md`、`README*`、CI、`scripts/`）按路径或文件名引用某篇 markdown，记为可达；否则孤立。这**不是**真实会话转录里的“文件打开记录”——本仓库没有记录历史 agent 打开了哪些文件。
- 文档发布说明 `releases/*.md` 由 `RELEASES.md` / `CHANGELOG.md` 间接串联，静态直链代理会把它们误判为孤立；已在第 5 节单独标注。

## 2. 清单总览

产物：`audit/inventory.tsv`（逐文件：分组 / 字节 / 是否被 git 跟踪 / 路径）。

| 分组 | 文件数 | 字节 | 近似 tokens | 性质 |
| --- | ---: | ---: | ---: | --- |
| repowiki（`.qoder` 生成 wiki） | 247 | 3,843,971 | ≈1.10M | 生成快照，孤立，与 docs 重复 |
| docs-dev（架构/复审/设计，en+zh） | 20 | 640,382 | ≈183K | 含历史段落与历史复审 |
| docs-user（FAQ/权限/隐私/排障/发布说明） | 24 | 223,037 | ≈64K | 用户-facing，非 agent 上下文 |
| agent-memory（`.workbuddy` 会话日记） | 9 | 198,950 | ≈57K | 本地、gitignore，未跟踪 |
| readme-changelog | 3 | 198,537 | ≈57K | 产品入口与变更记录 |
| deliverables（复审/QA/分析） | 7 | 194,407 | ≈56K | 工作论文（3 篇被历史跟踪） |
| specs（`.trae`/`.zcode` 规格计划） | 10 | 49,263 | ≈14K | 本地、gitignore，未跟踪 |
| drafts（产品草稿） | 1 | 22,640 | ≈6.5K | 历史草稿（被跟踪） |
| root-instruction（`AGENTS.md`） | 1 | 5,219（原 10,278） | ≈1.5K | **唯一默认注入** |
| **合计** | **322** | **5,376,406** | **≈1.54M** | 磁盘口径；跟踪 markdown 299 篇 |

## 3. 根指令逐条分类（原 `AGENTS.md`）

| 原主张 | 分类 | 执行点 | 处置 |
| --- | --- | --- | --- |
| 回答先结论；不写否定式尾巴；不立稻草人；自检删稀释句 | 不可化简判断 | 无（输出风格） | **保留**，精简为 3 条 |
| Swift 6 / strict concurrency / MainActor 默认隔离 / macOS 14+ / 零依赖 | 复述配置 | `Package.swift`、pbxproj、`build_swiftc.sh`；新 `check_concurrency_settings.py` | 压成一句项目身份，细节交守卫 |
| 只有 `Core/Pure` 进 SwiftPM 与测试 | 复述配置 | `Package.swift` target 路径（PM/编译强制） | 指针保留 |
| Pure 不许 AppKit/SwiftUI/NSWorkspace | 可机执 | **新** `check_pure_ui_imports.py` | 散文删，守卫拦截 |
| 诊断只走 `Diag`，不用 `print` | 可机执 | **新** `check_print_logging.py` + `print-allowlist.txt` | 散文删，守卫拦截 |
| 能脱离 AppKit 的决策放 Pure（那里才测得到） | 不可化简判断 | 无（设计取舍） | 保留一句 |
| Pure 分五目录 + Resources；新文件必须落其中；跨目录引用只降不升 | 可机执 | 原有 `check_pure_layering.py` | 散文压成指针 |
| 编译参数改动同步三处（Xcode Debug/Release、`build_swiftc.sh`、`Package.swift`） | 可机执 | **新** `check_concurrency_settings.py` | 散文删，守卫拦截 |
| 查询框 20–60 字符；90 百分位；面板宽度夹在最小/最大之间 | 复述测试 | `HeaderLayoutTests`、`SearchPaletteWidthTests` | 散文删，留测试指针 |
| 变化不足 12 pt 不动窗口；防抖 280 ms 重排 | **未被任何源码集中/断言** | 无 | 判为未核实散文，**删除**（未杜撰为测试；见 8.1） |
| 超长标题交 `MarqueeText`，不撑满面板 | 设计行为，部分有测试 | `PanelSizeStabilityTests` 等 | 压成一句 |
| 卡片流进同一列网格；高度与布局共用 `PanelPageFlow`；空列对半 | 复述测试 | `PanelPageFlowTests` | 散文压成指针 |
| `swift test --disable-sandbox`；沙箱内不加参数是报错不是卡住 | 不可化简判断（环境） | 无 | 保留精简 |
| `install.sh`→`build_release.sh`→`build_swiftc.sh` 回退；真伪看日志 `error:` | 复述脚本 + 环境判断 | 脚本自身；判断部分不可机执 | 压成指针 + 一条判断 |
| CI 双 toolchain / warnings-as-errors / 测试 + DMG / Pure 覆盖 ≥70% | 复述 CI 配置 | `.github/workflows/ci.yml` 自述 | 压成一句指针，不复制阈值 |
| 改代码同提交改注释与文档，不留到以后补 | 不可化简判断（流程） | 无 | 保留一句 |
| 多 agent：worktree/branch 拓扑、硬边界、集成顺序、不 push/不安装 | 不可化简判断（协作信任边界） | 无（刻意不机执） | 压成硬边界清单 + 指向 CONTRIBUTING |
| 提交信息 `type:` 前缀；用户可见变更同提交进 `CHANGELOG.md` | 流程规则，**部分可机执** | 暂无守卫（见 8.2） | 保留精简；后续可转 commit-msg 钩子 |
| 安装/备份/签名钥匙串/数据目录三处拆分/排障环境变量 | 部分复述脚本，部分参考 | `install.sh`/`setup_signing.sh`/`backup_app.sh`/`DataDirectory.swift`；细节在 RELEASING | 压成要点 + 指针，根指令不复述钥匙串路径 |
| en/zh 文档成对 | 可机执 | **新** `check_doc_pairs.py` | 散文删，守卫拦截 |
| 文档导航（STATUS/CONTRIBUTING/ARCHITECTURE/…） | 不可化简判断（导航） | 无 | 保留精简清单 |

## 4. 本次补齐的守卫

四个新守卫均为 Linux/lint 作业可跑的纯文本/Python 检查，沿用仓库既有的“基线/白名单只降不升”模式；已在当前树跑绿，并做了**负向测试**（注入违规 → 守卫失败 → 还原 → 工作树干净）。

| 守卫 | 拦截什么 | 负向测试结果 |
| --- | --- | --- |
| `scripts/check_pure_ui_imports.py` | Pure 层 import `AppKit`/`SwiftUI`/`Cocoa`，或引用 `NSWorkspace` | 给 Pure 文件加 `import AppKit` → 报 `forbidden UI framework AppKit`，exit 1；还原后干净 |
| `scripts/check_print_logging.py` + `scripts/print-allowlist.txt` | 绕过 `Diag` 的裸 `print(`；白名单逐文件记次数与理由，只降不升 | 给非白名单 app 文件加 `print("x")` → 报 `no allowlist entry`，exit 1；还原后干净 |
| `scripts/check_doc_pairs.py` | `docs/en` 与 `docs/zh-CN` markdown 不成对（含 `releases/` 子目录、根 README 对） | 当前成对，exit 0 |
| `scripts/check_concurrency_settings.py` | Swift 6 / complete strict concurrency / MainActor 在 `Package.swift`、`build_swiftc.sh`、Xcode target（Debug+Release）三处不一致 | 当前一致，exit 0 |

CI 接入：四个守卫已加入 `.github/workflows/ci.yml` 的 `lint` 作业（源码守卫，无需工具链，秒级报错）。

### 4.1 原有守卫（本次未改逻辑，仅核对覆盖）
- `check_try_optional.py` — `try?` 吞错逐文件白名单（当前 19 处 / 10 文件）。
- `code-metrics.py` — 长函数 / 重复块 / `try!` / `assumeIsolated` / `@unchecked Sendable` / `nonisolated(unsafe)` / `unsafeDowncast` 基线只降不升。
- `check_pure_layering.py` — Pure 五目录外文件失败；跨目录引用文件对只降不升（当前 138 对）。
- `check_status_freshness.py` — 中英 STATUS 记录的 HEAD/日期一致、commit 存在、落后 ≤10 提交、≤14 天。

## 5. 可达性 / 泄漏审计

产物：`audit/reachability.txt`。

### 5.1 可达（22 篇）——被入口源引用
`AGENTS.md`、`README.md`、`README.zh-CN.md`、`CHANGELOG.md`，以及 9 篇 `docs/zh-CN/*` + 9 篇 `docs/en/*`（ARCHITECTURE、CONTRIBUTING、FAQ、PERMISSIONS、PRIVACY、RELEASES、RELEASING、STATUS、TROUBLESHOOTING）。这些是 agent 按需最可能打开的参考。

### 5.2 孤立（277 篇）——不被任何入口源引用
| 类别 | 数量 | 处置倾向 |
| --- | ---: | --- |
| `.qoder/repowiki` 生成 wiki（en+zh+knowledge） | 247 | 生成快照、可再生成、与 docs 重复；**建议移出 git 跟踪并加入 `.gitignore`**（见 7.2） |
| docs-dev 历史复审/设计：`code-review-2026-11-02/02-round2/03`、`observability-architecture`、`engine-split-design`、`audit-fixes-2026-10-24.tdd`（en+zh） | 12 | 时点工作论文；**建议归档**（移 `archive/` 或不跟踪），代码与现行 docs 冲突时以代码为准 |
| `docs/*/releases/v2.*.md` | 14 | 间接由 RELEASES/CHANGELOG 串联；静态代理误判孤立，**保留** |
| `deliverables/` 历史复审/QA/分析 | 7 | 工作论文；3 篇被历史跟踪，**建议取消跟踪**（磁盘保留） |
| `drafts/产品设计草稿.md` | 1 | 历史草稿；**建议取消跟踪** |
| `.workbuddy/`、`.trae/`、`.zcode/` | 21 | 已 gitignore、未跟踪；本地会话数据，**不入库**（现状保持） |

### 5.3 泄漏审计方法（真正会话复盘时怎么做）
本次只能做静态代理。真实复盘应记录：每个条件下 agent 实际 `open/read` 的文件路径集合，与“被塞进系统提示词但从未打开”的清单对比；把转录里出现的分支名 / SHA / 备注剥离后再交裁判。本环境无此记录与运行器，故未执行。

## 6. 消融实验

### 6.1 预注册规则（跑之前先定）
> 除非较大文本集合的裁判中位数比较小集合**高出 ≥2 分**（0–10 分量表），且每个条件有 **≥3 个全新隔离重复**，否则砍掉较大集合。所有条件的自动化探针必须通过；任一探针失败即判该条件失败。

### 6.2 条件（仅文本不同，代码树相同）
| 条件 | 文本集合 | 文件 | 字节 | 近似 tokens |
| --- | --- | ---: | ---: | ---: |
| A full | 磁盘上全部 markdown | 322 | 5,376,406 | ≈1.54M |
| B domain | 根指令 + `docs/` + README/CHANGELOG（无 repowiki/deliverables/drafts/会话记忆） | 48 | 1,067,175 | ≈305K |
| C minimal | 仅瘦身后的根指令，0 额外文档 | 1 | 5,219 | ≈1.5K |

### 6.3 实跑结果（自动化探针，共享代码树）
产物：`audit/scorecard.json`。

| 探针 | 结果 |
| --- | --- |
| `swift test --disable-sandbox` | ✅ 1084 / 1084 通过 |
| `check_try_optional.py` | ✅ |
| `code-metrics.py --check` | ✅ |
| `check_pure_layering.py --check` | ✅ |
| `check_status_freshness.py` | ✅ |
| `check_pure_ui_imports.py` | ✅ |
| `check_print_logging.py` | ✅ |
| `check_doc_pairs.py` | ✅ |
| `check_concurrency_settings.py` | ✅ |

**结构说明**：探针只编译/运行纯逻辑与扫描源码树，不读取任何 markdown。因此 A/B/C 三条件下探针结果必然一致——实测一致（全绿），这印证了第 0.2 条：客观不变量由代码/守卫承载，剥离散文不动探针分数。

### 6.4 未执行的部分（诚实标注）
- **裁判评分：`null`。** 需要全新隔离的 agent 运行器，在干净提交上分别跑 A/B/C 各 3 次；再由**单独的裁判模型**对剥离分支名/SHA/备注后的 diff 与产物盲评。本环境两者都不具备，故**没有**给出 A/B/C 的优劣分，也没有据此判任何一篇文档“失败”。
- **代表性任务（协议已定，待有运行器后执行）**：
  - T1 纯逻辑：在 `Core/Pure` 加一个策略/校验纯函数并补单测。验收：`swift test` 绿、新测试覆盖边界、守卫全绿、Pure 无 UI 依赖。
  - T2 设置项端到端：加一个设置键。验收：模型 + `L10n` + xcstrings 成对 + 默认值/解码测试；文档成对守卫绿；`CHANGELOG.md` 的 `[Unreleased]` 有条目。
- **要补齐真实盲评，需要**：可批量 spawn 的 CLI agent（每条件独立 worktree/缓存）、一个与执行者不同的裁判模型、剥离身份信息后的 diff/产物投喂、按 6.1 规则做中位数比较。

### 6.5 可复现命令
```sh
python3 audit/inventory.py > audit/inventory.tsv   # 清单 + 分组字节
python3 audit/reachability.py .                    # 可达/孤立代理
python3 audit/ablation.py .                        # 条件 payload + 探针 + scorecard.json
swift test --disable-sandbox                        # 纯逻辑探针
for s in check_try_optional check_doc_pairs check_concurrency_settings \
         check_pure_ui_imports check_print_logging; do python3 scripts/$s.py .; done
python3 scripts/code-metrics.py . --check
python3 scripts/check_pure_layering.py . --check
python3 scripts/check_status_freshness.py .
```

## 7. 处置决定

### 7.1 已在本次提交落盘
- ✅ 新增 4 个守卫并接入 CI（第 4 节）。
- ✅ `AGENTS.md` 瘦身 10,278 → 5,219 B；复述测试/配置/CI 的散文删除，不可化简的判断与导航指针保留。
- ✅ 中英 `CONTRIBUTING.md` 源码守卫清单与实际脚本对齐（成对更新，`check_doc_pairs` 绿）。

### 7.2 建议但**未**代为删除（待确认，可逆）
| 对象 | 建议 | 理由 |
| --- | --- | --- |
| `.qoder/repowiki/`（247 篇 / 3.84MB） | 加入 `.gitignore` 并 `git rm -r --cached .qoder`（**磁盘保留**，历史可追溯） | 生成快照、孤立、与手写 docs 重复；再生成即可 |
| `deliverables/` 3 篇被历史跟踪的复审 | 取消跟踪（`git rm --cached`，磁盘保留） | 仓库 `.gitignore` 本就把 `deliverables/` 定位为本地工作论文 |
| `drafts/产品设计草稿.md` | 同上取消跟踪 | 历史草稿 |
| docs-dev 历史复审/设计 12 篇（en+zh） | 归档到 `archive/` 或取消跟踪 | 时点记录；与现行代码冲突时以代码为准 |

> 这些删除/取消跟踪**尚未执行**：第 6.4 的盲评未能跑成，按预注册规则不能凭静态代理就判它们“失败”。确认后可按上表可逆操作。

### 7.3 明确保留（不可化简或用户-facing）
- `docs/user` 类（FAQ/PERMISSIONS/PRIVACY/TROUBLESHOOTING/RELEASES/releases）：用户-facing，不属于 agent 上下文冗余。
- 协作边界、输出风格、环境故障判断：机器不可替代，已在根指令精简保留。
- 现行 ARCHITECTURE / CONTRIBUTING / RELEASING / STATUS：可达参考，按需打开。

## 8. 遗留缺口（ recurring 失败模式 → 后续转测试/守卫，而不是新散文）

### 8.1 未核实常量
`12 pt` 不动窗口阈值、`280 ms` 防抖在源码里没有集中常量或断言。**处置**：先在 Pure 抽出常量并补 `PanelSizeStabilityTests` 风格的断言，再谈写进文档；在那之前根指令不重复这两个数字。

### 8.2 提交规范
`type:` 前缀、CHANGELOG 同提交条目目前无执行点。可转为：
- 仓库根 `commit-msg` 钩子校验前缀；或 CI 对 pushed 提交信息做正则检查；
- CHANGELOG 条目与代码改动同提交：可用 `git log` 配对检查（该提交 diff 触达 `Kaname/` 时必须触达 `CHANGELOG.md`）。

### 8.3 设置项六处清单
“加设置键动六处”目前：模型属性/CodingKeys/`decodeIfPresent` 靠编译；xcstrings 成对由 `LocalizationTests` 守；默认值/解码由 `SettingsDefaultsTests` 等守。**缺口**：UI 控件行、README/FAQ 配置表没有自动交叉检查。可加一个守卫：新增 `L10nKey` case 时，断言 README/FAQ 对应配置表已含该键（或显式标注“非用户可见”）。

### 8.4 文档英式拼写
“正文用英式拼写（behaviour/favourite）”是文体约定，不适合用脆 linter 判定；保留为判断，不转守卫。

## 9. 产物清单
- `audit/inventory.py` / `audit/inventory.tsv` — 逐文件清单与字节、跟踪状态。
- `audit/reachability.py` / `audit/reachability.txt` — 入口可达性代理。
- `audit/ablation.py` / `audit/scorecard.json` — 条件 payload、探针结果、裁判留空记录。
- `audit/REPORT.md` — 本报告。
- 新增产品守卫：`scripts/check_pure_ui_imports.py`、`scripts/check_print_logging.py`、`scripts/print-allowlist.txt`、`scripts/check_doc_pairs.py`、`scripts/check_concurrency_settings.py`。
