---
status: done
verify: python3 scripts/check_text_budget.py .
evidence: evidence/02-text-budget.txt
---
# 文本预算

## 输入输出

`scripts/text-budget.json` 记两行基线：`instruction`（AGENTS.md 这类常驻指令）与 `agent-doc`（`docs/en`、`docs/zh-CN` 下的开发文档）。两者都按 git 索引计字节，不是磁盘。

## 约束

- 只降不升：超出基线即失败。
- 要涨必须显式 `--update`，并在提交里写清删掉了什么、为什么剩下的必须变长。
- 不覆盖 README、FAQ、release notes 等产品文档。

## 验收

- `check_text_budget.py .` 通过并打印两个当前值。
- fixture 测试证明：正常仓库通过；超 1 字节失败；`--update` 能写入新基线；磁盘脏文件不计入。

## 若被推翻

预算的意义是让"再加一段说明"产生成本。若某次确实需要整体放宽，就在提交信息里给出新增字节的去向；不做无理由的批量上调。
