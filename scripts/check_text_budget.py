#!/usr/bin/env python3
"""Fails when agent-facing text grows past its recorded budget.

The budget is a ratchet, not a target: every sentence an agent must read is context it
cannot spend on code, and the cheapest way to "fix" a drift is to add a paragraph, which
is how a 5 KB instruction file becomes a 40 KB one. Deleting prose is therefore the only
direction that passes without an explicit, reviewable act.

Two scopes are counted, and both are text an agent is expected to read to do the work:

  instruction  root agent instructions and skills — loaded into every session
  agent-doc    current developer docs under docs/{en,zh-CN} — read on demand

Not counted, on purpose: user-facing docs (FAQ, PERMISSIONS, PRIVACY, TROUBLESHOOTING,
RELEASES, releases/) are a product surface, not agent context; CHANGELOG and README are
append-only or user-facing; decision baselines under docs/ai/ grow one per feature by
design and are governed by check_decisions.py instead of a byte cap.

Only files in the git index are measured, so an uncommitted draft cannot trip the gate and
CI measures exactly the commit under review. Sizes are raw UTF-8 byte counts, so a rewrite
that shortens prose shows up as a real decrease.

Usage:
    check_text_budget.py [repo-root]            # verify
    check_text_budget.py [repo-root] --explain  # per-file sizes, sorted
    check_text_budget.py [repo-root] --update   # rewrite the baseline (deliberate)

Exit codes: 0 within budget, 1 over budget, 2 cannot measure.
"""

import json
import os
import subprocess
import sys

BASELINE_NAME = "text-budget.json"
INSTRUCTION_NAMES = {"AGENTS.md", "CLAUDE.md", "GEMINI.md", "SKILL.md", ".cursorrules"}
USER_DOC_NAMES = {"FAQ.md", "PERMISSIONS.md", "PRIVACY.md", "TROUBLESHOOTING.md", "RELEASES.md"}
SCOPES = ("instruction", "agent-doc")


def scope_of(rel):
    name = os.path.basename(rel)
    if name in INSTRUCTION_NAMES:
        return "instruction"
    parts = rel.split("/")
    if (
        len(parts) >= 3
        and parts[0] == "docs"
        and parts[1] in ("en", "zh-CN")
        and parts[2] not in ("releases",)
        and parts[2] not in USER_DOC_NAMES
        and rel.endswith(".md")
    ):
        return "agent-doc"
    return None


def tracked_files(root):
    """Every path in the index, or a hard failure: a silent empty result would pass."""
    try:
        out = subprocess.run(
            ["git", "-C", root, "ls-files", "-z"],
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"error: cannot list tracked files under {root}: {error}")
    return sorted(path for path in out.stdout.split("\0") if path)


def measure(root, files):
    sizes = {}
    for rel in files:
        scope = scope_of(rel)
        if scope is None:
            continue
        full = os.path.join(root, rel)
        try:
            sizes.setdefault(scope, {})[rel] = os.path.getsize(full)
        except OSError as error:
            raise SystemExit(f"error: tracked file is unreadable: {rel}: {error}")
    return sizes


def totals(sizes):
    return {scope: sum(files.values()) for scope, files in sizes.items()}


def print_table(limit, current):
    print(f"{'scope':<12}{'budget':>10}{'current':>10}{'delta':>9}")
    for scope in SCOPES:
        if scope not in limit and scope not in current:
            continue
        cap = limit.get(scope, 0)
        now = current.get(scope, 0)
        print(f"{scope:<12}{cap:>10,}{now:>10,}{now - cap:>+9,}")


def explain(sizes):
    for scope in SCOPES:
        files = sizes.get(scope, {})
        print(f"\n{scope}: {sum(files.values()):,} bytes in {len(files)} files")
        for rel, size in sorted(files.items(), key=lambda item: (-item[1], item[0])):
            print(f"{size:>9,}  {rel}")


def main(argv):
    root = "."
    action = "--check"
    for arg in argv[1:]:
        if arg == "--update":
            action = "--update"
        elif arg == "--explain":
            action = "--explain"
        elif arg in ("-h", "--help"):
            print(__doc__)
            return 0
        elif arg.startswith("-"):
            print(f"error: unknown option {arg}", file=sys.stderr)
            return 2
        else:
            root = arg
    root = root.rstrip("/") or "."

    files = tracked_files(root)
    sizes = measure(root, files)
    current = totals(sizes)
    baseline_path = os.path.join(root, "scripts", BASELINE_NAME)

    if action == "--explain":
        explain(sizes)
        print()
        print_table({}, current)
        return 0

    if action == "--update":
        payload = {scope: current.get(scope, 0) for scope in SCOPES}
        try:
            with open(baseline_path, "w", encoding="utf-8") as handle:
                json.dump(payload, handle, indent=2, sort_keys=True)
                handle.write("\n")
        except OSError as error:
            print(f"error: cannot write {baseline_path}: {error}", file=sys.stderr)
            return 2
        print(f"updated {baseline_path}")
        print_table({}, current)
        return 0

    try:
        with open(baseline_path, encoding="utf-8") as handle:
            limit = json.load(handle)
    except (OSError, ValueError) as error:
        print(f"error: no readable {baseline_path}: {error}", file=sys.stderr)
        print("hint: run scripts/check_text_budget.py --update", file=sys.stderr)
        return 2

    if not isinstance(limit, dict) or set(limit) - set(SCOPES):
        print(f"error: {baseline_path} must map {SCOPES} to byte counts", file=sys.stderr)
        return 2

    empty = [scope for scope in SCOPES if not current.get(scope)]
    if empty:
        print(f"error: scope(s) matched no tracked files: {', '.join(empty)}", file=sys.stderr)
        print("hint: a missing AGENTS.md is a missing contract, not a smaller budget", file=sys.stderr)
        return 2

    over = {scope: current[scope] - limit.get(scope, 0) for scope in current}
    over = {scope: delta for scope, delta in over.items() if delta > 0}
    if not over:
        print_table(limit, current)
        print("text budget: within budget")
        return 0

    for scope, delta in sorted(over.items()):
        print(
            f"error: {scope} text is {current[scope]:,} bytes, {delta:,} over its "
            f"{limit.get(scope, 0):,} budget"
        )
        files = sizes.get(scope, {})
        print("  largest contributors:")
        for rel, size in sorted(files.items(), key=lambda item: (-item[1], item[0]))[:5]:
            print(f"    {size:>9,}  {rel}")
    print(
        "\nfix: delete or merge prose. To raise the budget deliberately, run\n"
        "  scripts/check_text_budget.py --update\n"
        "in a commit whose message names what was removed and why the rest must grow."
    )
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
