# STATUS

[English](../en/STATUS.md) · [中文](STATUS.md)

截至 **2026-12-05**（Asia/Shanghai）。

**过期即失效：这份文件只记录写下这一刻的事实。** 接手前先运行 `git log -1` 与
`swift test --disable-sandbox`，再按「最后一次验证」重跑相关命令；当前输出与本文不一致时，
以当前输出为准并更新本文。`scripts/check_status_freshness.py` 在 CI 里盯着这份文件：记录的
HEAD 落后超过 10 个提交、或「截至」日期超过 14 天，lint 作业就会失败。

## 当前代码状态

- 代码 HEAD：`v2.3.7`。这份文件就在它描述的那个提交里，写不下自己的哈希，所以记 tag；`v2.3.6` 之后的
  23 个提交已压成这一个提交。
- Xcode 工程版本 **2.3.7 (build 237)**。`scripts/Info.plist` 刻意不写版本号，由工程生成。
- 本地标签：`v2.1.0`、`v2.3.0`–`v2.3.7`。
- `/Applications/Kaname.app` 在打 tag 之前是 **2.3.6 (236)**、`KanameCommit=fbe41b0`；`v2.3.7` 的构建在
  发布之后由 `scripts/install.sh` 装入并冒烟。
- 数据目录已按 P0-3 搬家：缓存 `~/Library/Caches/com.suliveevil.kaname/`、日志与崩溃报告
  `~/Library/Logs/com.suliveevil.kaname/`，Application Support 只剩 `settings.json`、`usage.json`
  与 `backups/`；签名凭据在 `~/.config/kaname/signing/`。
- 设置 schema **13**；`usage.json` schema **1**；菜单缓存 schema **6**。

## 最后一次验证

以下结果来自 2026-12-05 在 `v2.3.7` 的工作树上实际运行的检查。

| 检查 | 结果 |
| --- | --- |
| `swift test --disable-sandbox` | **1084 tests, 0 failures** |
| `swift test --disable-sandbox --enable-code-coverage` 加 `llvm-cov export`（CI 同款口径，排除 `Tests/`） | `Core/Pure` 行覆盖 **92.94%**（函数 89.03%、区域 86.95%）；CI 门槛为 70% |
| `KANAME_OUT=… ./scripts/build_swiftc.sh Debug` | 成功，日志中无 `error:`；产物自报 2.3.7 (237)，含 `en.lproj` 与 `zh-Hans.lproj` 各 382 键 |
| `./scripts/build_release.sh` | 通过：xcodebuild Release（universal：x86_64 + arm64）、`Kaname-2.3.7.dmg` 与 sha256、`codesign --verify --strict` 通过；发布时按 `v2.3.7` 的 HEAD 重建 |
| `python3 scripts/code-metrics.py . --check` | `no ratcheted metric got worse` |
| `python3 scripts/check_try_optional.py .` | 19 处 `try?`、10 个文件，全部在白名单内 |
| `python3 scripts/check_pure_layering.py . --check` | 138 对跨目录引用，无一超过基线 |
| Karabiner 面板信号（Karabiner-Elements 17.0.0） | 退出时写 `kaname_panel: 0` 成功，日志中不再出现 `not sent` 警告 |
| `python3 scripts/check_status_freshness.py .` | 记录 `v2.3.7`、日期 2026-12-05，均在阈值内 |

## 剩余验证与设计事项

1. **实机交互验收。** VoiceOver、真实第二个实例、跨 Space 指针行为以及真实 AX／注入竞态仍需在
   运行中的安装包上做交互验证。
2. **事件 tap 恢复。** 恢复 backoff 当前配置仍为 `[0]`；调整它属于设计决策，需要单独做运行时验证。
3. **主线程看门狗。** 主线程 wedge 时事件 tap 仍然 active、继续吞全局热键而引擎收不到，disable
   通知也送不进来。修法需要真实 wedge 注入验证之后再动。

## 环境与操作边界

- 沙箱内测试使用 `swift test --disable-sandbox`；缺少该参数时可能直接报
  `sandbox_apply: Operation not permitted`。
- `xcodebuild` 在嵌套沙箱中可能出现环境性失败；真伪以回退构建日志中的 `error:` 及沙箱外结果为准。
- `swift test` 只编译 `Core/Pure`：绿灯不代表 App 可编译，也不代表 Engine／AX／UI 已验证。
- 改动历史与用户可见变更见 `CHANGELOG.md`；每版发布说明在 `docs/*/releases/vX.Y.Z.md`。
  `docs/*/RELEASES.md` 是产品说明与升级注意事项，不含逐版条目。
