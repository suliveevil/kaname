#!/usr/bin/env python3
"""Fails when a developer/user doc exists in one language but not its sibling.

`docs/en/` and `docs/zh-CN/` are maintained as pairs: a change to one half lands in the
other in the same commit. A doc that exists only on one side is either an orphan that will
drift, or a translation that was forgotten. This check compares the top-level markdown and
the `releases/` subdirectory on both sides.

README.md / README.zh-CN.md live at the root and are checked the same way by convention.

Usage: check_doc_pairs.py [repo-root]
"""

import os
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")

PAIRS = [
    ("docs/en", "docs/zh-CN"),
    ("docs/en/releases", "docs/zh-CN/releases"),
    ("", ""),  # root README pair handled below by name
]


def markdown_files(folder):
    base = os.path.join(ROOT, folder)
    if not os.path.isdir(base):
        return set()
    return {name for name in os.listdir(base) if name.endswith(".md")}


def main():
    failures = []

    for en, zh in PAIRS[:2]:
        en_files, zh_files = markdown_files(en), markdown_files(zh)
        for name in sorted(en_files - zh_files):
            failures.append(f"{en}/{name} has no {zh}/{name} sibling")
        for name in sorted(zh_files - en_files):
            failures.append(f"{zh}/{name} has no {en}/{name} sibling")

    # Root README pair.
    readme_en = os.path.exists(os.path.join(ROOT, "README.md"))
    readme_zh = os.path.exists(os.path.join(ROOT, "README.zh-CN.md"))
    if readme_en != readme_zh:
        failures.append("README.md and README.zh-CN.md are not both present")

    for failure in failures:
        print(f"error: {failure}")
    if not failures:
        print("doc pairs: en/zh-CN siblings match")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
