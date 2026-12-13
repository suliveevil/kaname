# 决策基线

每个需要跨 session 的功能，在这里留一份机器可读的功能基线：决定了什么、否掉了什么、由哪几个切片交付、每片怎么证明。

`scripts/check_decisions.py` 只读 front matter；正文写给人看，不做字数检查。

## 目录

    decisions/<slug>/README.md       决策本身：status 与 slices
    decisions/<slug>/01-<slug>.md    一个可独立交付的切片
    decisions/<slug>/02-<slug>.md

切片从 `01` 连续编号，不能跳号；目录里的文件必须与 README 的 `slices` 完全一致。

## 状态

    proposed → approved → implementing → verified
    任何阶段都可以 → abandoned

- 从 `approved` 起，每片必须有 `verify:`，值是一行真能跑的命令（`swift` / `xcodebuild` / `python3` / `bash` / `./scripts/`）。
- 每片标 `done` 必须有 `evidence:`，指向仓库里非空的文件，或一个 http(s) 链接。
- `verified` 要求全部切片 `done`；`implementing` 要求至少一片 `done`。

## front matter

README 只允许 `status`、`slices`；切片只允许 `status`、`verify`、`evidence`。拼错或多余字段直接报错，不静默忽略。

## 命令

    python3 scripts/check_decisions.py .

新增决策：复制 `_template/`，把 `slices` 填成 `[01-xxx, 02-yyy]` 并在同目录建同名文件。
