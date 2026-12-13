---
status: done
verify: python3 -m unittest discover -s scripts/tests -p 'test_guards.py'
evidence: evidence/03-guard-fixtures.txt
---
# 决策基线校验器

## 输入输出

每个决策目录一页 README（`status` + `slices`），每片一页切片（`status`、`verify`、`evidence`）。`check_decisions.py` 只读 front matter，输出违规清单并以非零码退出。

## 约束

- 切片编号连续，文件名与 README 的 `slices` 完全一致。
- `approved` 起每片必须有 `verify`，且指向真实 runner；`verified` 要求全部切片 `done`。
- 未知字段报错——拼错就是错，不静默忽略。
- 字段值不许为空；`verify` 不许是 `echo`、`true` 这类永远成功的占位。

## 验收

- 本仓库全部决策目录通过校验（输出见 `evidence/03-decisions-check.txt`）。
- 7 条 fixture 覆盖：编号断档、文件名不符、done 缺证据、approved 缺 verify、占位 verify、未知字段、verified 前置未完成。

## 若被推翻

若认为 front matter 太重，先说明在哪里用一句散文替它、以及那句话如何被自动检查；没有替代检查就不删。
