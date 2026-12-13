# AGENTS.md

## 回答写法（面向用户）
1. **先结论。** 第一句给结论、做法或判断；限定与免责紧跟其后，全文只说一次。
2. **不确定写成事实句，不留否定式尾巴。** 用陈述句写清未知与条件（“X 只有两个样本”“该结论依赖 Y 假设”“这块我没读到”）；结论、来源、建议后不追加“不能证明/不能认定/不等于/不足以判断”这类稀释句。
3. **不替用户立稻草人。** 没人提出的推论，不要先设想出来再逐条否定。

## 项目与分层
Kaname 是 macOS 菜单栏快捷键浏览器：Swift 6、strict concurrency、新类型默认 MainActor 隔离，macOS 14+，零第三方依赖。并发设置在三处构建路径一致，由 `scripts/check_concurrency_settings.py` 守。

- 只有 `Kaname/Core/Pure` 进 SwiftPM 与 `Tests/KanameCoreTests`，其余源码只进 Xcode target。能脱离 AppKit 表达的决策放进 Pure，那里才测得到。
- Pure 不得引用 AppKit / SwiftUI / `NSWorkspace`（`scripts/check_pure_ui_imports.py`）；诊断只走 `Diag`，裸 `print(` 必须进 `scripts/print-allowlist.txt`（`scripts/check_print_logging.py`）。
- Pure 内分 `Keys/`、`Panel/`、`Search/`、`Config/`、`Support/` 加 `Resources/`：新文件必须落在其中之一；跨目录引用由 `scripts/check_pure_layering.py` 基线钉住，只降不升。
- 其余层：`Core/AX` 辅助功能与 `NSWorkspace`；`Core/Input` 事件 tap、注入与 AppKit→纯逻辑桥；`Core/Storage` 唯一碰磁盘；`Core/Engine` 协调各层；`UI` SwiftUI 视图与 `NSWindow` 控制器。

## 设计常量
面板/查询框宽度与行宽的关系由测试断言，改常量先改测试：`HeaderLayoutTests`、`SearchPaletteWidthTests`、`PanelPageFlowTests`、`PanelSizeStabilityTests`。超长标题交 `MarqueeText` 悬停滚动，不把面板撑满。

## 构建、测试、CI
- 测试：`swift test --disable-sandbox`。沙箱内不加参数会直接报 `sandbox_apply: Operation not permitted`，不是卡住等结果。
- 安装/构建：`scripts/install.sh` → `scripts/build_release.sh`（xcodebuild，失败回退 `scripts/build_swiftc.sh Release`）。构建真伪以日志里有没有 `error:` 为准；`sandbox-exec` 不可用时脚本自动传 `-disable-sandbox`。
- CI（`.github/workflows/ci.yml`）是最终门槛：双 toolchain、warnings-as-errors、跑测试与 DMG 打包自检、`Core/Pure` 行覆盖低于 70% 失败。`lint` 作业先跑 `scripts/` 下全部守卫。
- 改了代码就在同一次提交改对应的代码注释与文档，不留到“以后补”。

## 改动纪律
借自 Karpathy 的四条 LLM 编码守则，压成 Kaname 的形状。

1. **先写清再动手。** 不确定的写成假设进决策基线，或直接问；两种解法代价不同就都摆出来，不挑一种默默做完。
2. **只做被要求的那件事。** 没人要的配置项、抽象层、错误分支都不加；设置项要动六处是设计信号，不是待办。
3. **改动的行要能追溯到请求。** 不顺手改相邻注释与格式：`check_text_budget.py`、`code-metrics.py` 会把格式漂移变成成本；无关死代码只说不动。
4. **降基线单独提交。** 与第 3 条冲突时，先合功能，再用一次只改基线的提交降数字。
5. **每片一句 verify。** 小改动也写清跑哪条命令算过，不写「跑通了」。
6. **例外：** typo、一行文案不套上面五条。第 3 条不推翻「不留到以后补」——后者只管你动到的代码旁的注释与文档。

## 多 agent 协作（git）
主工作树固定在 `main`，只做集成、审查、发布；**1 个 agent = 1 个 detached worktree = 1 条 branch**，纯只读调研也开 worktree。

- **agent 硬边界**：只在自己 worktree 内读写；不 `checkout`/`merge`/`rebase` `main`，不 `push`，不跑 `scripts/install.sh`；不动 `/Applications`、备份目录、签名钥匙串；`build/`、`DerivedData/` 各自一份。
- **共享契约**：`AGENTS.md`、`scripts/`、图标资源、CI 只在主工作树改；`main` 推进后在自己分支 rebase 到最新 `main`（不改 `main` 本身）。
- **集成（唯一执行者，主工作树）**，顺序固定：① 测试全绿 → ② 合并 → ③ 清理 worktree 与 branch → ④ 仅当合并含代码改动才 `install.sh`。命令序列见 [CONTRIBUTING](docs/zh-CN/CONTRIBUTING.md)。
- 提交信息用 `type:` 前缀（`feat:`/`fix:`/`docs:`/`test:`/`chore:`），正文说改了什么、为什么；用户可见变更同一次提交进 `CHANGELOG.md` 的 `## [Unreleased]`。

## 安装、备份、签名、数据目录
- 只走 `scripts/install.sh`（沙箱外前台）；安装器拒绝 ad-hoc 包，`/Applications` 下只放一份 `Kaname.app`；备份写进 `~/Library/Application Support/Kaname/backups/`。
- 签名钥匙串、p12、回滚身份、数据目录三处拆分与排障环境变量（`KANAME_SKIP_BUILD` / `KANAME_SKIP_DMG` / `KANAME_INSTALL_PATH`）细节见 [RELEASING](docs/zh-CN/RELEASING.md)。
- 改路径时 `DataDirectory`、README、FAQ、PERMISSIONS、PRIVACY、TROUBLESHOOTING 与 cask 的 `zap` 清单要一起改；en/zh 文档成对由 `scripts/check_doc_pairs.py` 守。

## 文档导航
- [决策基线](docs/ai/decisions/README.md) — 跨 session 的功能先写基线：切片、`verify`、证据；`check_decisions.py` 守结构。
- [STATUS](docs/zh-CN/STATUS.md) — 判断「某功能/某安装是否已验证」先读；带保鲜期，过期即失效（`scripts/check_status_freshness.py` 盯着）。
- [CONTRIBUTING](docs/zh-CN/CONTRIBUTING.md) — 改设置项（六处）、加纯逻辑、开 worktree 的例外与上限前读。
- [ARCHITECTURE](docs/zh-CN/ARCHITECTURE.md) / [PERMISSIONS](docs/zh-CN/PERMISSIONS.md) / [TROUBLESHOOTING](docs/zh-CN/TROUBLESHOOTING.md) — 模块边界与数据流 / macOS 权限、TCC 与签名 / 构建与运行故障。
- [FAQ](docs/zh-CN/FAQ.md) / [RELEASING](docs/zh-CN/RELEASING.md) / [RELEASES](docs/zh-CN/RELEASES.md) / [PRIVACY](docs/zh-CN/PRIVACY.md) — 用户常见问题 / 发布与回滚 / 版本说明 / 隐私承诺。
