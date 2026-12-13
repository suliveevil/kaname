#!/usr/bin/env python3
"""Fails when app source grows a bare `print(` that bypasses the `Diag` facade.

Every diagnostic goes through `Diag` (one facade, one file sink, one action ring). A bare
`print(` writes to stdout only and vanishes after the launch, which is the unreproducible
bug report the facade exists to prevent. The one site that stays — the headless terminal
diagnostics export, which has no UI or log sink to write to — is listed in
`scripts/print-allowlist.txt` with its reason; any new `print(` fails here.

`fingerprint(` does not match: the `\b` boundary keeps the `p` in `fingerprint` from
counting as a `print` call.

Usage: check_print_logging.py [repo-root]
"""

import os
import re
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")
ALLOWLIST = os.path.join(ROOT, "scripts", "print-allowlist.txt")

PRINT = re.compile(r"\bprint\s*\(")


def strip_comments_and_strings(src):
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
    total = 0
    for path in files:
        with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
            code = strip_comments_and_strings(handle.read())
        sites = len(PRINT.findall(code))
        total += sites
        if sites == 0:
            continue
        seen.add(path)
        if path not in allowed:
            failures.append(f"{path}: {sites} bare `print(` site(s) and no allowlist entry")
            continue
        limit, _ = allowed[path]
        if sites > limit:
            failures.append(f"{path}: {sites} `print(` sites, allowlist allows {limit}")
        elif sites < limit:
            failures.append(f"{path}: {sites} `print(` sites, allowlist allows {limit} — lower the entry")

    for path in sorted(set(allowed) - seen):
        failures.append(f"{path}: allowlist entry for a file with no `print(` left — remove it")

    print(f"bare `print(` sites bypassing Diag: {total} in {len(seen)} file(s)")
    for failure in failures:
        print(f"error: {failure}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
