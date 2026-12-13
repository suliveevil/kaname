#!/usr/bin/env python3
"""Fails when STATUS.md has drifted far enough from the repository to mislead.

AGENTS.md tells anyone to read STATUS before deciding whether something is verified, so a
STATUS that quietly ages into fiction is worse than no STATUS at all. The file itself says
"stale means void"; this guard is what makes staleness loud instead of silent.

Three things are checked, per language, and the two languages must agree:

1. The recorded commit still exists in this repository.
2. The recorded commit is at most `--max-commits` behind the current HEAD.
3. The "as of" date is at most `--max-days` old.

A fourth applies to releases only: when STATUS records a tag, no newer tag may exist in the
history HEAD carries. A release commit has to name its own tag — the file cannot contain its
own hash — so "the newest tag in this branch" is the one fact that must match exactly. Every
other commit is measured with the loose thresholds below.

The recorded HEAD may be a hash or a release tag (`v2.3.7`). A tag is what a release commit
has to record: the file is part of the commit it describes, so it cannot contain that commit's
own hash, and naming the previous release would make the file lie about what it verified. A tag
resolves to a commit here exactly as a hash does.

The thresholds are deliberately loose. STATUS is a snapshot, not a changelog: forcing it to
match HEAD on every commit would make CI red for reasons unrelated to the change under test.
Ten commits or fourteen days is the point where "read this first" stops being good advice —
the previous STATUS was three releases and 17 commits behind and still read as authoritative.

    python3 scripts/check_status_freshness.py .
    python3 scripts/check_status_freshness.py . --max-commits 30 --max-days 30
"""

from __future__ import annotations

import argparse
import datetime as dt
import re
import subprocess
import sys
from pathlib import Path

# Both files lead with the same two facts in their own language. The patterns are anchored on
# the surrounding words rather than on the bare hash so a hash mentioned anywhere else in the
# document (a tag, an example) cannot be mistaken for the recorded HEAD.
LANGUAGES = {
    "zh-CN": {
        "path": "docs/zh-CN/STATUS.md",
        "date": re.compile(r"截至 \*\*(\d{4}-\d{2}-\d{2})\*\*"),
        "head": re.compile(r"代码 HEAD：`([0-9a-f]{7,40}|v\d+\.\d+\.\d+)`"),
    },
    "en": {
        "path": "docs/en/STATUS.md",
        "date": re.compile(r"As of \*\*(\d{4}-\d{2}-\d{2})\*\*"),
        "head": re.compile(r"Code HEAD: `([0-9a-f]{7,40}|v\d+\.\d+\.\d+)`"),
    },
}


def git(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(root), *args],
        capture_output=True,
        text=True,
        check=False,
    )


def newest_tag(root: Path) -> str | None:
    """The highest version tag reachable from HEAD, or None when there is none.

    Only tags in this branch's own history count: a pull request that legitimately lags behind
    main must not fail because main carries a release it has not merged yet.
    """
    result = git(root, "tag", "--merged", "HEAD", "--sort=-v:refname", "--list", "v*")
    if result.returncode != 0:
        return None
    tags = result.stdout.split()
    return tags[0] if tags else None


def read_facts(root: Path, spec: dict[str, object]) -> tuple[str, dt.date] | str:
    """Returns (head, date), or a sentence saying what could not be read."""
    path = root / str(spec["path"])
    if not path.is_file():
        return f"{spec['path']} does not exist"
    text = path.read_text(encoding="utf-8")

    head_match = spec["head"].search(text)
    if not head_match:
        return f"{spec['path']} has no recognisable 'code HEAD' line"
    date_match = spec["date"].search(text)
    if not date_match:
        return f"{spec['path']} has no recognisable 'as of' date"

    try:
        date = dt.date.fromisoformat(date_match.group(1))
    except ValueError:
        return f"{spec['path']} has an unparsable 'as of' date: {date_match.group(1)}"
    return head_match.group(1), date


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", default=".")
    parser.add_argument("--max-commits", type=int, default=10)
    parser.add_argument("--max-days", type=int, default=14)
    args = parser.parse_args()

    root = Path(args.root).resolve()
    problems: list[str] = []
    facts: dict[str, tuple[str, dt.date]] = {}

    for language, spec in LANGUAGES.items():
        result = read_facts(root, spec)
        if isinstance(result, str):
            problems.append(result)
            continue
        facts[language] = result

    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        return 1

    heads = {language: head for language, (head, _) in facts.items()}
    dates = {language: date for language, (_, date) in facts.items()}
    if len(set(heads.values())) > 1:
        problems.append(f"the two STATUS files record different commits: {heads}")
    if len(set(dates.values())) > 1:
        problems.append(f"the two STATUS files record different dates: {dates}")

    # One commit is checked for both languages: they are required to agree above, and
    # reporting the same drift twice would only make the message longer.
    head = next(iter(heads.values()))
    date = next(iter(dates.values()))

    if git(root, "cat-file", "-e", f"{head}^{{commit}}").returncode != 0:
        problems.append(
            f"STATUS records HEAD {head}, which is not a commit in this repository "
            "(a rewritten history, a shallow clone without it, or a tag that does not exist yet)"
        )
    else:
        behind = git(root, "rev-list", "--count", f"{head}..HEAD")
        if behind.returncode != 0:
            # A shallow clone cannot answer this; say so rather than passing a check that
            # never ran. CI checks out full history for this job.
            problems.append(
                f"could not count how far {head} is behind HEAD: {behind.stderr.strip()}"
            )
        else:
            count = int(behind.stdout.strip() or "0")
            if count > args.max_commits:
                problems.append(
                    f"STATUS records HEAD {head}, which is {count} commits behind "
                    f"(limit {args.max_commits}); re-verify and update both STATUS files"
                )

    age = (dt.date.today() - date).days
    if age > args.max_days:
        problems.append(
            f"STATUS is dated {date.isoformat()}, {age} days ago (limit {args.max_days}); "
            "re-verify and update both STATUS files"
        )

    if head.startswith("v"):
        latest = newest_tag(root)
        if latest and latest != head:
            problems.append(
                f"STATUS records {head}, but {latest} is tagged in this history; the release "
                "commit has to name its own tag, so re-verify and update both STATUS files"
            )

    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        return 1

    behind_count = git(root, "rev-list", "--count", f"{head}..HEAD").stdout.strip()
    print(
        f"status freshness: {head} is {behind_count} commits behind, dated "
        f"{date.isoformat()} ({age} days ago)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
