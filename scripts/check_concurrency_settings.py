#!/usr/bin/env python3
"""Fails when the Swift concurrency settings drift between the three build paths.

Swift 6 language mode, complete strict concurrency and MainActor default isolation are
declared in three places that must agree: the Xcode target (Debug and Release), the
`build_swiftc.sh` fallback, and `Package.swift` for the SwiftPM test target. A setting
changed in only one path would build under a different isolation model on one leg, which is
exactly the silent divergence the dual-toolchain build cannot reliably catch.

Usage: check_concurrency_settings.py [repo-root]
"""

import os
import re
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as handle:
        return handle.read()


def main():
    failures = []

    package = read("Package.swift")
    for token, label in [
        (".swiftLanguageMode(.v6)", "Swift 6 language mode"),
        ('"StrictConcurrency"', "StrictConcurrency feature"),
    ]:
        if token not in package:
            failures.append(f"Package.swift: missing {label} (`{token}`)")

    swiftc = read(os.path.join("scripts", "build_swiftc.sh"))
    for token, label in [
        ("-swift-version 6", "Swift 6 language mode"),
        ("-default-isolation MainActor", "MainActor default isolation"),
        ("-strict-concurrency=complete", "complete strict concurrency"),
    ]:
        if token not in swiftc:
            failures.append(f"scripts/build_swiftc.sh: missing {label} (`{token}`)")

    pbx = read(os.path.join("Kaname.xcodeproj", "project.pbxproj"))
    # Target-level Debug and Release must each carry the setting; the project-level configs
    # inherit, so each token appears exactly twice.
    expected = {
        "SWIFT_VERSION = 6.0;": "Swift version 6.0",
        "SWIFT_STRICT_CONCURRENCY = complete;": "complete strict concurrency",
        "SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor;": "MainActor default isolation",
    }
    for token, label in expected.items():
        count = pbx.count(token)
        if count != 2:
            failures.append(f"project.pbxproj: {label} appears {count} time(s), expected 2 (Debug + Release)")

    for failure in failures:
        print(f"error: {failure}")
    if not failures:
        print("concurrency settings: agree across Package.swift, build_swiftc.sh and the Xcode target")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
