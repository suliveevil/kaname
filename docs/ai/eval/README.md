# 盲评实验

目的只有一个：证明剩下的指令文本**值**它占的上下文。证明不了就删。

规则写在 `prereg.json` 里，跑之前把它的 sha256 记进 issue 或提交信息；`audit/score.py --expect-sha256` 会拒绝规则被事后改过的运行。

## 两个任务

- `settings-option`：新增一个设置项。横跨类型、UI、L10n、文档、CHANGELOG——正是"六处"清单原来用散文覆盖的地方。
- `pagination-boundary`：一个纯逻辑边界特性（面板分页的取舍规则）。只动 `Core/Pure` 与测试，可 `swift test` 证明。

两个任务都有客观的通过信号：构建、`swift test`、全部守卫、覆盖率 ≥70%、目标测试或 E2E 脚本的退出码。

## 三个条件

| 条件 | 树里有什么 |
|---|---|
| A | 当前全量：AGENTS.md + 该任务相关的 docs + 任何 skill |
| B | 只保留该领域的文档（如 CONTRIBUTING 的相关章节），根指令仍为当前版本 |
| C | 最小根指令：约 20 行，只含命令、worktree 边界、提交格式 |

三棵树来自同一个 commit，用 `git archive` 展开后**只覆盖与文本相关的文件**，其余逐字节相同。每个条件 3 次独立复现，每次一个新 session、无历史。

## 防泄漏

- 目录名与分支名用盲码（`r1-a`、`r1-b`…），不带条件含义。
- 用 PreToolUse hook（或等价机制）记录每次 `Read`/`Bash` 的 `file_path`；跑完比对"实际打开的文件"与"系统提示里存在的文件"。没被打开过的文档，无论多长都不算成本。
- 评分只读产物：diff、测试输出、证据文件。剥掉分支名、SHA、提交说明。
- 客观 8 分由 `audit/score.py` 从产物算；剩下 2 分由另一个模型盲评，输入只有 diff 与测试输出。

## 运行

    mkdir -p /tmp/ablation/results
    # 9 次复现，每次产出 results/<盲码>.json（格式见 audit/score.py 的 docstring）
    python3 audit/score.py /tmp/ablation/results --expect-sha256 <注册时的哈希>

## 判读

每个任务单独比；A 必须在**两个任务上**都不低于 C 且至少高 2 分才保留，B 同理。平局算输——赢不了的文本不该占常驻上下文。

被删掉的文本，如果它防的是一个真实错误，那个错误要变成守卫或测试，而不是换一种说法再写回来。
