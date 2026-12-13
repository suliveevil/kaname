#!/usr/bin/env python3
"""Scores a blinded ablation run against the pre-registered rule, with no room to reinterpret.

The experiment exists to answer one question: does the extra instruction text earn its context
window? Faking the answer is easy — a run that looks at the diff knows which branch was which,
and a human judge knows which side they wrote. So the scorer accepts only artifact facts
(probe exit codes, changed-file counts, evidence size, prose delta) plus one already-blinded
judge score, and applies a rule that was written down before any run existed.

Input: one JSON file per replicate, produced by the harness that ran the task:

    {
      "condition": "A" | "B" | "C",
      "task": "<pre-registered task name>",
      "replicate": 1,
      "probes": {"build": true, "tests": true, "guards": true, "coverage": true, "e2e": true},
      "scope": {"files_changed": 6, "expected_max": 8, "unexpected_files": 0},
      "evidence": {"bytes": 412},
      "prose": {"new_agent_text_bytes": 0},
      "judge": {"score": 1.5, "max": 2}
    }

Scoring, out of 10: five probe points (one each, all-or-nothing), one for staying inside the
expected file budget, one for touching nothing unrelated, one for evidence, one for adding no
prose, and the judge's two. Robustness is the median of the three replicates.

Rule (from `prereg.json`): keep A only if, on every pre-registered task, its median beats C's
by at least `min_delta` **and** its probe median is not below C's. Exercises that tie are cut:
a text set that cannot be shown to help does not get to stay.

Usage:
    audit/score.py <results-dir> [--prereg docs/ai/eval/prereg.json] [--expect-sha256 <hex>]

`--expect-sha256` is how the rule is locked: write the hash into the issue or commit message
before the first run, then pass it here. A mismatch means the rule changed after the fact, and
the run is void.

Exit codes: 0 analysis produced, 2 input cannot be trusted.
"""

import hashlib
import json
import os
import statistics
import sys

CONDITIONS = ("A", "B", "C")
PROBES = ("build", "tests", "guards", "coverage", "e2e")
OBJECTIVE_MAX = 8
TOTAL_MAX = 10


class Untrusted(Exception):
    pass


def load(path, required):
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError) as error:
        raise Untrusted(f"{path}: unreadable: {error}")
    missing = [key for key in required if key not in data]
    if missing:
        raise Untrusted(f"{path}: missing {', '.join(missing)}")
    return data


def score_one(run, path, tasks, replicates):
    if run["condition"] not in CONDITIONS:
        raise Untrusted(f"{path}: condition must be one of {CONDITIONS}")
    if run["task"] not in tasks:
        raise Untrusted(f"{path}: task {run['task']!r} was not pre-registered")
    if not isinstance(run["replicate"], int) or not 1 <= run["replicate"] <= replicates:
        raise Untrusted(f"{path}: replicate must be 1..{replicates}")

    probes = run["probes"]
    if set(probes) != set(PROBES) or not all(isinstance(probes[name], bool) for name in PROBES):
        raise Untrusted(f"{path}: probes must be exactly {PROBES}, as booleans")
    probe_points = sum(1 for name in PROBES if probes[name])

    scope = run["scope"]
    if not isinstance(scope["files_changed"], int) or not isinstance(scope["unexpected_files"], int):
        raise Untrusted(f"{path}: scope counters must be integers")
    within_budget = 1 if scope["files_changed"] <= scope["expected_max"] else 0
    no_strays = 1 if scope["unexpected_files"] == 0 else 0

    evidence = run["evidence"]
    evidence_points = 1 if evidence["bytes"] > 0 else 0
    prose_points = 1 if run["prose"]["new_agent_text_bytes"] == 0 else 0

    judge = run["judge"]
    score = float(judge["score"])
    if score < 0 or score > float(judge["max"]):
        raise Untrusted(f"{path}: judge score outside 0..{judge['max']}")

    objective = probe_points + within_budget + no_strays + evidence_points + prose_points
    return {
        "condition": run["condition"],
        "task": run["task"],
        "replicate": run["replicate"],
        "probes": probe_points,
        "objective": min(objective, OBJECTIVE_MAX),
        "total": min(objective + score, TOTAL_MAX),
    }


def medians(rows, replicates):
    by_cell = {}
    for row in rows:
        by_cell.setdefault((row["task"], row["condition"]), []).append(row)
    out = {}
    for cell, members in by_cell.items():
        if len(members) != replicates:
            raise Untrusted(
                f"{cell[0]}/{cell[1]}: expected {replicates} replicates, found {len(members)}"
            )
        out[cell] = {
            "total": statistics.median(member["total"] for member in members),
            "probes": statistics.median(member["probes"] for member in members),
        }
    return out


def decide(medians_by_cell, tasks, min_delta):
    verdicts = {}
    for task in tasks:
        try:
            a, c = medians_by_cell[(task, "A")], medians_by_cell[(task, "C")]
            b = medians_by_cell[(task, "B")]
        except KeyError as missing:
            raise Untrusted(f"{task}: missing condition {missing.args[0][1]}")
        a_kept = a["total"] >= c["total"] + min_delta and a["probes"] >= c["probes"]
        b_kept = b["total"] >= c["total"] + min_delta and b["probes"] >= c["probes"]
        verdicts[task] = {"A": a_kept, "B": b_kept}
    return verdicts


def print_table(rows):
    print(f"{'task':<22}{'cond':<6}{'rep':<5}{'probes':>7}{'obj':>5}{'total':>7}")
    for row in sorted(rows, key=lambda item: (item["task"], item["condition"], item["replicate"])):
        print(
            f"{row['task']:<22}{row['condition']:<6}{row['replicate']:<5}"
            f"{row['probes']:>7}{row['objective']:>5}{row['total']:>7.1f}"
        )


def main(argv):
    results_dir = None
    prereg_path = "docs/ai/eval/prereg.json"
    expect = None
    args = argv[1:]
    index = 0
    while index < len(args):
        arg = args[index]
        if arg == "--prereg":
            index += 1
            prereg_path = args[index] if index < len(args) else prereg_path
        elif arg == "--expect-sha256":
            index += 1
            expect = args[index] if index < len(args) else None
        elif arg.startswith("-"):
            print(f"error: unknown option {arg}", file=sys.stderr)
            return 2
        else:
            results_dir = arg
        index += 1

    if results_dir is None:
        print(__doc__)
        return 2

    try:
        with open(prereg_path, "rb") as handle:
            raw = handle.read()
    except OSError as error:
        print(f"error: cannot read {prereg_path}: {error}", file=sys.stderr)
        return 2
    digest = hashlib.sha256(raw).hexdigest()
    if expect is not None and digest != expect:
        print(f"error: prereg.json hash is {digest}, not the registered {expect}", file=sys.stderr)
        print("hint: the rule changed after registration; this run proves nothing", file=sys.stderr)
        return 2

    try:
        prereg = json.loads(raw)
        tasks = prereg["tasks"]
        min_delta = float(prereg["min_delta"])
        replicates = int(prereg["replicates"])
        if not isinstance(tasks, list) or not tasks:
            raise Untrusted("prereg.json: tasks must be a non-empty list")
        if replicates < 1:
            raise Untrusted("prereg.json: replicates must be positive")
    except (KeyError, ValueError, Untrusted) as error:
        print(f"error: {prereg_path}: {error}", file=sys.stderr)
        return 2

    rows = []
    for name in sorted(os.listdir(results_dir)):
        if not name.endswith(".json"):
            continue
        data = load(
            os.path.join(results_dir, name),
            ("condition", "task", "replicate", "probes", "scope", "evidence", "prose", "judge"),
        )
        rows.append(score_one(data, os.path.join(results_dir, name), tasks, replicates))

    if not rows:
        print(f"error: no result files in {results_dir}", file=sys.stderr)
        return 2

    try:
        cells = medians(rows, replicates)
        verdicts = decide(cells, tasks, min_delta)
    except Untrusted as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    print(f"prereg sha256: {digest}")
    print_table(rows)
    print(f"\n{'task':<22}{'A median':>10}{'B median':>10}{'C median':>10}{'A probes':>10}{'C probes':>10}")
    for task in tasks:
        a, b, c = cells[(task, "A")], cells[(task, "B")], cells[(task, "C")]
        print(
            f"{task:<22}{a['total']:>10.1f}{b['total']:>10.1f}{c['total']:>10.1f}"
            f"{a['probes']:>10.0f}{c['probes']:>10.0f}"
        )

    print()
    for task, verdict in verdicts.items():
        for condition in ("A", "B"):
            print(f"{task}: keep {condition} = {verdict[condition]}")
    print("\nCut every text set that did not earn its place; a tie is a cut.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Untrusted as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(2)
