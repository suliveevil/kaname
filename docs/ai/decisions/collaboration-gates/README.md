---
status: verified
slices: [01-settings-key, 02-text-budget, 03-decisions-check]
---
# 协作闸门

## 目标

把"加一个设置项要改六处""切片要有验收"这类靠记忆维持的约定，换成会让 CI 失败的检查；让常驻指令只降不升，让每个跨 session 的功能留一份机器可读的基线。

## 约束

- 零第三方依赖；lint 在 Linux 上几秒失败，不等 30 分钟的 macOS 构建。
- 闸门自己必须有正负例测试，否则等于没有闸门。
- 既有行为不变：全量单元测试与原有 8 个守卫继续通过。

## 被否掉的方案

- **用脚本 grep "六处"。** 符号改名、格式差异都会漏，规则越查越脆。改为让键清单只剩一份类型（`SettingsKey` 就是 `CodingKeys`），再用真实 JSON 往返证明行为。
- **给所有 markdown 设字数上限。** 会误伤 README、FAQ、release notes 这些产品资产。只对常驻指令与开发文档计费，且按 git 索引计数。
- **用散文规定"切片要有验收"。** 无法执行。改为 front matter + `check_decisions.py`，字段拼错就报错。

## 切片

- `01-settings-key`：设置键单一真源，三条契约测试。
- `02-text-budget`：instruction / agent-doc 字节棘轮，超预算即失败。
- `03-decisions-check`：决策基线 schema 与校验器，连同它自己的 fixture 测试。
