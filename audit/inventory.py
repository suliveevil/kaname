#!/usr/bin/env python3
"""Audit inventory: enumerate agent/developer-facing text, byte size, git-tracked, group.

Writes a TSV to stdout. Excludes build/, .build/, asset catalogs, binary images.
Group taxonomy:
  root-instruction   AGENTS.md and any other root-level agent rule file
  docs-dev           docs/{en,zh-CN} developer/architecture/process docs
  docs-user          docs/{en,zh-CN} user-facing docs (FAQ, PERMISSIONS, PRIVACY, TROUBLESHOOTING, RELEASES, releases/)
  specs              .trae/specs, .zcode/plans
  agent-memory       .workbuddy, .freebuff, other session memory
  deliverables        deliverables/ (reviews, digests, analyses)
  drafts              drafts/
  repowiki           .qoder generated knowledge wiki
  readme-changelog    README*, CHANGELOG.md
"""
import os, subprocess, sys, csv

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXCLUDE_DIRS = {"build", ".build", ".git", ".screenshots", "DerivedData", "Assets.xcassets", "audit"}

def tracked_files():
    try:
        out = subprocess.run(["git", "-C", ROOT, "ls-files"], capture_output=True, text=True, check=True)
        return set(out.stdout.splitlines())
    except Exception:
        return set()

def group_for(rel):
    parts = rel.split(os.sep)
    top = parts[0]
    if rel in ("AGENTS.md",) or rel.endswith(("AGENTS.md", "CLAUDE.md", "GEMINI.md", ".cursorrules")):
        return "root-instruction"
    if top in ("README.md", "README.zh-CN.md", "CHANGELOG.md"):
        return "readme-changelog"
    if top == "docs":
        user_names = {"FAQ.md", "PERMISSIONS.md", "PRIVACY.md", "TROUBLESHOOTING.md", "RELEASES.md"}
        if len(parts) >= 3 and parts[1] in ("en", "zh-CN"):
            if parts[2] in user_names or (len(parts) >= 4 and parts[2] == "releases"):
                return "docs-user"
        return "docs-dev"
    if top == ".trae" or top == ".zcode":
        return "specs"
    if top in (".workbuddy", ".freebuff"):
        return "agent-memory"
    if top == "deliverables":
        return "deliverables"
    if top == "drafts":
        return "drafts"
    if top == ".qoder":
        return "repowiki"
    return "other"

def main():
    tracked = tracked_files()
    rows = []
    totals = {}
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in EXCLUDE_DIRS]
        for fn in filenames:
            if not fn.endswith((".md", ".mdc", ".cursorrules", ".toml")):
                continue
            full = os.path.join(dirpath, fn)
            rel = os.path.relpath(full, ROOT)
            try:
                size = os.path.getsize(full)
            except OSError:
                continue
            grp = group_for(rel)
            rows.append((grp, size, rel, rel in tracked))
            totals[grp] = totals.get(grp, 0) + size
    rows.sort(key=lambda r: (r[0], -r[1]))
    w = csv.writer(sys.stdout, delimiter="\t")
    w.writerow(["group", "bytes", "tracked", "path"])
    for grp, size, rel, tr in rows:
        w.writerow([grp, size, "y" if tr else "n", rel])
    sys.stderr.write("\n=== group totals (bytes) ===\n")
    for grp, size in sorted(totals.items(), key=lambda kv: -kv[1]):
        sys.stderr.write(f"{size:>10}  {grp}\n")
    sys.stderr.write(f"{'':>10}  total files={len(rows)}\n")

if __name__ == "__main__":
    main()
