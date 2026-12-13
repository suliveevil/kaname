#!/usr/bin/env python3
"""Static reachability proxy: which tracked docs are referenced by an entry/load source.

Real agent "file opened" events are not recorded in this repo, so this is a proxy, not a
transcript audit. Entry sources are the files an agent or reader lands on first:
AGENTS.md (auto-loaded), README*, the CI workflow, and the guard scripts. A markdown
target counts as reachable only if an entry source names it by repo-relative path or
basename. Links inside .qoder repowiki or deliverables do not count as entry reachability:
those are themselves on-demand artifacts.

Usage: audit/reachability.py [repo-root]
"""

import os
import subprocess
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")

ENTRY_SOURCES = ["AGENTS.md", "README.md", "README.zh-CN.md", ".github/workflows/ci.yml"]


def git_ls():
    out = subprocess.run(["git", "-C", ROOT, "ls-files"], capture_output=True, text=True, check=True)
    return [p for p in out.stdout.splitlines() if p.endswith(".md")]


def read(path):
    try:
        with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


def main():
    targets = git_ls()
    entry_text = {src: read(src) for src in ENTRY_SOURCES if os.path.exists(os.path.join(ROOT, src))}
    # Guard scripts also count as entry sources: a guard that names a doc keeps it reachable.
    scripts_dir = os.path.join(ROOT, "scripts")
    if os.path.isdir(scripts_dir):
        for name in os.listdir(scripts_dir):
            if name.endswith((".py", ".sh")):
                entry_text[f"scripts/{name}"] = read(os.path.join("scripts", name))

    reachable, orphan = [], []
    for rel in targets:
        base = os.path.basename(rel)
        refs = []
        for src, text in entry_text.items():
            if rel in text or base in text:
                refs.append(src)
        row = (rel, len(refs), ",".join(refs))
        (reachable if refs else orphan).append(row)

    print("### REACHABLE from entry sources ###")
    for rel, n, refs in sorted(reachable):
        print(f"{n}\t{rel}\t{refs}")
    print("\n### ORPHAN (not named by any entry source) ###")
    for rel, n, refs in sorted(orphan):
        print(f"0\t{rel}")
    print(f"\nreachable={len(reachable)} orphan={len(orphan)} total={len(targets)}")


if __name__ == "__main__":
    sys.exit(main())
