#!/usr/bin/env python3
"""Rewrites the mechanical facts in both STATUS.md files for a release.

STATUS records what was actually verified, and most of it cannot be written by a script: test
counts, coverage, codesign results and the smoke tests are things somebody ran. Four facts can
be derived from the repository, and they are the ones that silently rot — the "as of" date, the
recorded HEAD, the Xcode version, and the sentence saying which tree the table's results came
from.

So this rewrites those and nothing else. `--verified` is the assertion that the table below
them was re-run on this tree: without it the script only prints what it would change and exits
non-zero, because a STATUS whose date moved while its results did not is exactly the fiction
the file warns about.

    python3 scripts/update_status.py . --tag v2.3.8
    python3 scripts/update_status.py . --tag v2.3.8 --verified

Anything else in the file that names the previous release is reported, not rewritten: those
lines are prose, and a wrong automated edit there would be worse than a stale one.
"""

from __future__ import annotations

import argparse
import datetime as dt
import re
import sys
from pathlib import Path

# Each field is (pattern, replacement template). A pattern that matches zero or several times
# is an error rather than a no-op: a reworded STATUS must fail loudly, not silently stop being
# updated. `results` is written only with --verified, because it claims the table's rows were
# produced on this tree.
LANGUAGES = {
    "zh-CN": {
        "path": "docs/zh-CN/STATUS.md",
        "fields": {
            "date": (r"截至 \*\*\d{4}-\d{2}-\d{2}\*\*", "截至 **{date}**"),
            "head": (r"代码 HEAD：`[^`]+`", "代码 HEAD：`{tag}`"),
            "version": (
                r"Xcode 工程版本 \*\*[^*]+\(build \d+\)\*\*",
                "Xcode 工程版本 **{version} (build {build})**",
            ),
            "results": (
                r"以下结果来自 \d{4}-\d{2}-\d{2} 在 `[^`]+` 的工作树上",
                "以下结果来自 {date} 在 `{tag}` 的工作树上",
            ),
        },
    },
    "en": {
        "path": "docs/en/STATUS.md",
        "fields": {
            "date": (r"As of \*\*\d{4}-\d{2}-\d{2}\*\*", "As of **{date}**"),
            "head": (r"Code HEAD: `[^`]+`", "Code HEAD: `{tag}`"),
            "version": (
                r"The Xcode project version is \*\*[^*]+\(build \d+\)\*\*",
                "The Xcode project version is **{version} (build {build})**",
            ),
            "results": (
                r"These results come from checks actually run on the `[^`]+` working tree on "
                r"\d{4}-\d{2}-\d{2}\.",
                "These results come from checks actually run on the `{tag}` working tree on "
                "{date}.",
            ),
        },
    },
}

VERIFIED_ONLY = {"results"}

# Prose this script does not own but that goes stale with the release.
STALE_PROSE = re.compile(r"本地标签|Local tags|/Applications/Kaname\.app")


def project_versions(root: Path) -> tuple[str, str]:
    text = (root / "Kaname.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    marketing = re.search(r"MARKETING_VERSION = ([^;]+);", text)
    build = re.search(r"CURRENT_PROJECT_VERSION = (\d+);", text)
    if not marketing or not build:
        raise SystemExit("error: could not read MARKETING_VERSION / CURRENT_PROJECT_VERSION")
    return marketing.group(1).strip(), build.group(1).strip()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", default=".")
    parser.add_argument("--tag", required=True, help="the release tag, e.g. v2.3.8")
    parser.add_argument("--date", default=dt.date.today().isoformat())
    parser.add_argument(
        "--verified",
        action="store_true",
        help="assert every row in the verification table was re-run on this tree",
    )
    args = parser.parse_args()

    root = Path(args.root).resolve()
    version, build = project_versions(root)
    if args.tag != f"v{version}":
        print(
            f"error: {args.tag} does not match MARKETING_VERSION {version}; bump the project "
            "version first, or pass the tag the project actually carries",
            file=sys.stderr,
        )
        return 1

    try:
        dt.date.fromisoformat(args.date)
    except ValueError:
        print(f"error: --date is not a date: {args.date}", file=sys.stderr)
        return 1

    fields = {"tag": args.tag, "date": args.date, "version": version, "build": build}
    changes: list[str] = []
    warnings: list[str] = []
    rewritten: list[tuple[Path, str]] = []

    for spec in LANGUAGES.values():
        relative = str(spec["path"])
        path = root / relative
        if not path.is_file():
            print(f"error: {relative} does not exist", file=sys.stderr)
            return 1
        text = path.read_text(encoding="utf-8")

        for name, (pattern, template) in spec["fields"].items():
            if name in VERIFIED_ONLY and not args.verified:
                continue
            replacement = template.format(**fields)
            text, count = re.subn(pattern, lambda _: replacement, text)
            if count != 1:
                print(
                    f"error: {relative} matched the '{name}' pattern {count} times; the file "
                    "was reworded and this script can no longer find its facts",
                    file=sys.stderr,
                )
                return 1
            changes.append(f"{relative}: {name} → {replacement}")

        for line in text.splitlines():
            if STALE_PROSE.search(line) and args.tag not in line:
                warnings.append(f"{relative}: still describes an older release: {line.strip()}")

        rewritten.append((path, text))

    # Written only once every file has been rewritten without error: a half-updated pair
    # would leave the two languages recording different releases.
    if args.verified:
        for path, text in rewritten:
            path.write_text(text, encoding="utf-8")

    for change in changes:
        print(f"  {change}")
    for warning in warnings:
        print(f"warning: {warning}", file=sys.stderr)

    if not args.verified:
        print(
            "error: nothing was written. Re-run every check in the verification table on this "
            "tree, edit the results into it, then repeat with --verified.",
            file=sys.stderr,
        )
        return 1

    print(f"status updated for {args.tag} ({version} build {build}, {args.date})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
