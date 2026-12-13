#!/usr/bin/env python3
"""Fails when `Kaname/Core/Pure` reaches for a UI/AppKit framework it must not know about.

The pure layer is the only code compiled by SwiftPM and the only code under test, so it
must stay free of AppKit, SwiftUI and `NSWorkspace`: a decision that can be expressed
without the windowing system belongs here, where it can be tested. The SwiftPM build
already links no AppKit, but the Xcode app target does, so an import would slip past the
app build and only show up as an untestable dependency. This check fails it in the fast
Linux lint job instead.

Allowed pure dependencies today: Foundation, CoreGraphics (plain rects/maths), SQLite3
(read-only config scanners). Anything UI-facing must move to `Core/AX`, `Core/Input`,
`Core/Storage`, `Core/Engine` or `UI`.

Usage: check_pure_ui_imports.py [repo-root]
"""

import os
import re
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")
PURE = os.path.join(ROOT, "Kaname", "Core", "Pure")

# Framework modules that drag in the windowing system or the shared app workspace.
FORBIDDEN_IMPORTS = {"AppKit", "SwiftUI", "Cocoa", "ApplicationServices"}
# Symbols that only make sense on the AppKit side and must not appear in pure logic.
FORBIDDEN_SYMBOLS = {"NSWorkspace"}

IMPORT = re.compile(r"^\s*import\s+([A-Za-z0-9_]+)", re.MULTILINE)
SYMBOL = re.compile(r"\b(" + "|".join(FORBIDDEN_SYMBOLS) + r")\b")


def strip_comments_and_strings(src):
    """Blank comments and string literals, keeping newlines (see check_try_optional.py)."""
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


def main():
    failures = []
    files = sorted(
        os.path.join(dirpath, name).replace(ROOT + "/", "", 1)
        for dirpath, _, names in os.walk(PURE)
        for name in names
        if name.endswith(".swift")
    )
    for path in files:
        with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
            code = strip_comments_and_strings(handle.read())
        for module in IMPORT.findall(code):
            if module in FORBIDDEN_IMPORTS:
                failures.append(f"{path}: imports forbidden UI framework `{module}`")
        for symbol in SYMBOL.findall(code):
            failures.append(f"{path}: references AppKit-side symbol `{symbol}`")

    for failure in failures:
        print(f"error: {failure}")
    if not failures:
        print(f"pure layer: {len(files)} file(s) free of AppKit/SwiftUI/NSWorkspace")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
