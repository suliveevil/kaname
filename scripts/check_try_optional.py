#!/usr/bin/env python3
"""Fails when an app source file grows a `try?` it is not allowed to have.

`try?` turns a failure into a nil, and a nil that means "absent" cannot be told apart from a
nil that means "broken" — the reader, and the next launch, both lose the difference. Every
remaining site under `Kaname/` is therefore listed in `scripts/try-optional-allowlist.txt`
with the reason it is allowed, and this script checks the tree against that list so a new
one cannot appear unnoticed.

`try? await Task.sleep(...)` is counted separately and needs no entry: discarding the
cancellation of a sleep is the point of the expression.

Usage: check_try_optional.py [repo-root]
"""

import os
import re
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")
ALLOWLIST = os.path.join(ROOT, "scripts", "try-optional-allowlist.txt")

SLEEP = re.compile(r"\btry\?\s*await\s+Task\.sleep")
ANY = re.compile(r"\btry\?")


def strip_comments_and_strings(src):
    """Blank out comments and string literals, keeping every newline.

    Comments have to go because several of them name `try?` while explaining why the code
    below does not use it. String literals have to go because a URL in a message would
    otherwise swallow the rest of its line as a comment.
    """
    out = []
    i, n = 0, len(src)
    while i < n:
        three = src[i:i + 3]
        two = src[i:i + 2]
        if three == '"""':
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            out.append("\n" * src.count("\n", i, j))
            i = j
        elif two == "//":
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif two == "/*":
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("\n" * src.count("\n", i, j))
            i = j
        elif src[i] == '"':
            j = i + 1
            while j < n and src[j] != '"':
                j += 2 if src[j] == "\\" else 1
            j = min(j + 1, n)
            out.append("\n" * src.count("\n", i, j))
            i = j
        else:
            out.append(src[i])
            i += 1
    return "".join(out)


def counts(path):
    """(swallowing sites, sleep sites) in one file, comments and strings removed."""
    with open(path, encoding="utf-8") as handle:
        code = strip_comments_and_strings(handle.read())
    total = len(ANY.findall(code))
    sleep = len(SLEEP.findall(code))
    return total - sleep, sleep


def read_allowlist():
    entries = {}
    if not os.path.exists(ALLOWLIST):
        return entries
    with open(ALLOWLIST, encoding="utf-8") as handle:
        for number, line in enumerate(handle, start=1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = [part.strip() for part in line.split("|")]
            if len(parts) != 3:
                raise SystemExit(f"{ALLOWLIST}:{number}: expected 'path | allowed | reason'")
            path, allowed, reason = parts
            if not allowed.isdigit():
                raise SystemExit(f"{ALLOWLIST}:{number}: '{allowed}' is not a count")
            if path in entries:
                raise SystemExit(f"{ALLOWLIST}:{number}: {path} listed twice")
            entries[path] = (int(allowed), reason)
    return entries


def main():
    allowed = read_allowlist()
    files = sorted(
        os.path.join(dirpath, name).replace(ROOT + "/", "", 1)
        for dirpath, _, names in os.walk(os.path.join(ROOT, "Kaname"))
        for name in names
        if name.endswith(".swift")
    )

    failures = []
    seen = set()
    total_sites = total_sleep = 0
    for path in files:
        sites, sleep = counts(os.path.join(ROOT, path))
        total_sites += sites
        total_sleep += sleep
        if sites == 0:
            continue
        seen.add(path)
        if path not in allowed:
            failures.append(f"{path}: {sites} `try?` site(s) and no allowlist entry")
            continue
        limit, _ = allowed[path]
        if sites > limit:
            failures.append(f"{path}: {sites} `try?` sites, allowlist allows {limit}")
        elif sites < limit:
            failures.append(
                f"{path}: {sites} `try?` sites, allowlist allows {limit} — lower the entry"
            )

    for path in sorted(set(allowed) - seen):
        failures.append(f"{path}: allowlist entry for a file with no `try?` left — remove it")

    print(f"try? sites that swallow an error: {total_sites} in {len(seen)} file(s)")
    print(f"try? await Task.sleep (not counted): {total_sleep}")
    for failure in failures:
        print(f"error: {failure}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
