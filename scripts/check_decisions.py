#!/usr/bin/env python3
"""Fails when a decision baseline is structurally unusable.

A decision baseline is the functional baseline: what was decided, which slices deliver it,
and how each slice is proven. Its value to the next session is that it is machine-checkable
— a slice without a `verify` command is a promise, not a contract, and a slice marked done
without evidence is the "I already verified it" that this repo exists to distrust.

Only front matter is read; the body is prose for humans and is deliberately not policed.

Layout, one directory per decision (`docs/ai/decisions/<slug>/`):

    README.md       front matter: status, slices
    NN-<slug>.md    front matter: status, verify, evidence (when done)

Rules:

  D1  front matter present and parseable (`---` fences on lines 1 and n)
  D2  no unknown keys (a typo must fail, not be ignored)
  D3  `status` one of proposed / approved / implementing / verified / abandoned
  D4  `slices` in README is an ordered inline list of slice stems
  D5  slice files are `NN-slug.md`, numbered 01..N without gaps, and exactly the declared set
  D6  approved and later: every slice has a `verify` command that starts with a real runner
  D7  every `done` slice has an `evidence` path (relative to the slice file) that exists
      and is non-empty, or an http(s) URL
  D8  decision `verified` requires every slice `done`; `implementing` requires at least one
  D9  the decision directory name is lower-kebab

Usage: check_decisions.py [repo-root]
Exit codes: 0 valid, 1 violations, 2 cannot scan.
"""

import os
import re
import sys

DECISIONS_DIR = "docs/ai/decisions"
SLUG = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
SLICE = re.compile(r"^[0-9]{2}-[a-z0-9]+(-[a-z0-9]+)*\.md$")
RUNNERS = ("swift", "xcodebuild", "python3", "bash", "sh", "./scripts/")
DECISION_STATES = {"proposed", "approved", "implementing", "verified", "abandoned"}
SLICE_STATES = {"pending", "done"}
README_KEYS = {"status", "slices"}
SLICE_KEYS = {"status", "verify", "evidence"}


class Violation(Exception):
    """A baseline that cannot be read at all; the message carries rule and line."""

    def __init__(self, rule, message):
        super().__init__(f"{rule}: {message}")
        self.rule = rule


def split_front_matter(path, text):
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        raise Violation("D1", f"{path}: no front matter (first line must be `---`)")
    for index in range(1, len(lines)):
        if lines[index].strip() == "---":
            return parse_front_matter(path, lines[1:index]), lines[index + 1:]
    raise Violation("D1", f"{path}: front matter is never closed")


def parse_front_matter(path, lines):
    fields = {}
    for offset, line in enumerate(lines, start=2):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not re.match(r"^[a-z_]+:", line):
            raise Violation("D1", f"{path}:{offset}: expected `key: value`, got {line!r}")
        key, _, raw = line.partition(":")
        value = raw.strip()
        if value.startswith("["):
            if not value.endswith("]"):
                raise Violation("D1", f"{path}:{offset}: unterminated list")
            items = [unquote(item.strip()) for item in value[1:-1].split(",")]
            value = [item for item in items if item]
        elif value.startswith("'") or value.startswith('"'):
            if value[0] != value[-1] or len(value) < 2:
                raise Violation("D1", f"{path}:{offset}: unterminated quoted value")
            value = value[1:-1]
        if value == "":
            raise Violation("D1", f"{path}:{offset}: empty value for {key}")
        fields[key] = value
    return fields


def unquote(value):
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        return value[1:-1]
    return value


def read_fields(path, allowed, rule, label=None):
    label = label or path
    try:
        with open(path, encoding="utf-8") as handle:
            fields, _ = split_front_matter(label, handle.read())
    except OSError as error:
        raise Violation("D1", f"{path}: unreadable: {error}")
    unknown = sorted(set(fields) - allowed)
    if unknown:
        raise Violation(rule, f"{path}: unknown key(s) {', '.join(unknown)}")
    return fields


def evidence_ok(base_dir, value):
    if value.startswith(("http://", "https://")):
        return True
    full = os.path.join(base_dir, value)
    try:
        return os.path.getsize(full) > 0
    except OSError:
        return False


def check_slice(root, path, decision_state):
    rel = os.path.relpath(path, root)
    fields = read_fields(path, SLICE_KEYS, "D2", rel)
    state = fields.get("status")
    if state not in SLICE_STATES:
        raise Violation("D3", f"{rel}: status must be one of {sorted(SLICE_STATES)}")
    if decision_state in ("approved", "implementing", "verified"):
        verify = fields.get("verify")
        if not verify:
            raise Violation("D6", f"{rel}: approved slices need a `verify` command")
        if not verify.startswith(RUNNERS):
            raise Violation("D6", f"{rel}: `verify` must start with a real runner ({', '.join(RUNNERS)})")
    if state == "done":
        evidence = fields.get("evidence")
        if not evidence:
            raise Violation("D7", f"{rel}: a `done` slice needs `evidence`")
        if not evidence_ok(os.path.dirname(path), evidence):
            raise Violation("D7", f"{rel}: evidence is missing or empty: {evidence}")
    return state


def check_decision(root, folder):
    slug = os.path.basename(folder)
    if not SLUG.match(slug):
        raise Violation("D9", f"{DECISIONS_DIR}/{slug}: name must be lower-kebab")
    readme = os.path.join(folder, "README.md")
    if not os.path.isfile(readme):
        raise Violation("D4", f"{DECISIONS_DIR}/{slug}: no README.md")
    rel_readme = os.path.relpath(readme, root)
    fields = read_fields(readme, README_KEYS, "D2", rel_readme)
    state = fields.get("status")
    if state not in DECISION_STATES:
        raise Violation("D3", f"{rel_readme}: status must be one of {sorted(DECISION_STATES)}")
    declared = fields.get("slices", [])
    if not isinstance(declared, list):
        raise Violation("D4", f"{rel_readme}: `slices` must be an inline list")

    actual = sorted(
        name for name in os.listdir(folder)
        if name.endswith(".md") and name != "README.md"
    )
    stems = []
    for name in actual:
        if not SLICE.match(name):
            raise Violation("D5", f"{DECISIONS_DIR}/{slug}/{name}: slices are NN-slug.md")
        stems.append(name[:-3])
    numbers = [int(name[:2]) for name in stems]
    if numbers != list(range(1, len(stems) + 1)):
        raise Violation("D5", f"{DECISIONS_DIR}/{slug}: slice numbers are {numbers}, want 01..N")

    if declared != stems:
        raise Violation("D5", f"{rel_readme}: declares {declared}, directory has {stems}")

    if state in ("approved", "implementing", "verified") and not stems:
        raise Violation("D4", f"{rel_readme}: {state} needs at least one slice")

    states = []
    for name in actual:
        states.append(check_slice(root, os.path.join(folder, name), state))

    if state == "verified" and any(slice_state != "done" for slice_state in states):
        raise Violation("D8", f"{rel_readme}: verified with a slice that is not done")
    if state == "implementing" and "done" not in states:
        raise Violation("D8", f"{rel_readme}: implementing with nothing done yet")


def main(argv):
    root = (argv[1] if len(argv) > 1 else ".").rstrip("/") or "."
    base = os.path.join(root, DECISIONS_DIR)
    if not os.path.isdir(base):
        print(f"error: {DECISIONS_DIR}/ does not exist", file=sys.stderr)
        return 2

    failures = []
    for slug in sorted(os.listdir(base)):
        folder = os.path.join(base, slug)
        if slug.startswith(("_", ".")) or not os.path.isdir(folder):
            continue
        try:
            check_decision(root, folder)
        except Violation as violation:
            failures.append(f"{violation}")

    for failure in failures:
        print(f"error: {failure}")
    if failures:
        print(f"\n{len(failures)} decision baseline(s) unusable; see docs/ai/decisions/README.md")
        return 1
    print("decisions: every baseline is structurally complete")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Violation as violation:  # scanning itself failed before any decision was read
        print(f"error: {violation}", file=sys.stderr)
        sys.exit(2)
