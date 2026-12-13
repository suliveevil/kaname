#!/usr/bin/env python3
"""Ablation harness: measure context payload per text condition and run automated probes.

PROTOCOL (pre-registered before any run)
----------------------------------------
Prune rule: drop a larger text set unless its median judge score beats the smaller set by
>= 2 points on a 0-10 rubric, across >= 3 fresh isolated replicates per condition. Automated
probes must pass in every condition; a probe failure fails that condition outright.

Conditions differ ONLY in the prose under test; the code tree is identical:
  A full     : every tracked/on-disk markdown in the tree.
  B domain   : root instruction + docs/ + README/CHANGELOG (no repowiki, deliverables, drafts,
                local session memory/specs).
  C minimal  : slimmed root instruction only, zero extra docs.

IMPORTANT LIMITATION
--------------------
The automated probes (`swift test`, the scripts/ guards) read code, not prose. They cannot
measure the prose's effect on agent decisions; that part requires an isolated fresh-agent
runner and a separate blinded judge model, neither of which is available in this environment.
This harness records payload size and probe results only. Judge scores are left null and must
NOT be filled in after the fact.
"""

import csv
import json
import os
import subprocess
import sys

ROOT = (sys.argv[1] if len(sys.argv) > 1 else ".").rstrip("/")
INV = os.path.join(ROOT, "audit", "inventory.tsv")

PROBES = [
    ("swift test", ["swift", "test", "--disable-sandbox"]),
    ("try? allowlist", ["python3", "scripts/check_try_optional.py", "."]),
    ("code metrics", ["python3", "scripts/code-metrics.py", ".", "--check"]),
    ("pure layering", ["python3", "scripts/check_pure_layering.py", ".", "--check"]),
    ("status freshness", ["python3", "scripts/check_status_freshness.py", "."]),
    ("pure UI imports", ["python3", "scripts/check_pure_ui_imports.py", "."]),
    ("print allowlist", ["python3", "scripts/check_print_logging.py", "."]),
    ("doc pairs", ["python3", "scripts/check_doc_pairs.py", "."]),
    ("concurrency settings", ["python3", "scripts/check_concurrency_settings.py", "."]),
]

# Approximate mixed zh/en token estimate: ~3.5 bytes/token.
BYTES_PER_TOKEN = 3.5


def load_rows():
    with open(INV, encoding="utf-8") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def condition_rows(rows, condition):
    if condition == "A":
        return rows
    if condition == "B":
        keep = {"root-instruction", "docs-dev", "docs-user", "readme-changelog"}
        return [r for r in rows if r["group"] in keep]
    if condition == "C":
        return [r for r in rows if r["group"] == "root-instruction"]
    raise ValueError(condition)


def run_probes():
    results = []
    for name, cmd in PROBES:
        proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
        results.append({"probe": name, "exit": proc.returncode, "passed": proc.returncode == 0})
    return results


def main():
    rows = load_rows()
    probes = run_probes()
    scorecard = {"pre_registered_rule": (
        "Drop a larger text set unless its median judge score beats the smaller set by >= 2 "
        "points (0-10 rubric) across >= 3 fresh isolated replicates per condition; probes must "
        "pass in every condition."
    ), "probes_shared_code_tree": probes, "conditions": []}

    for condition in ("A", "B", "C"):
        subset = condition_rows(rows, condition)
        bytes_total = sum(int(r["bytes"]) for r in subset)
        scorecard["conditions"].append({
            "condition": condition,
            "files": len(subset),
            "bytes": bytes_total,
            "approx_tokens": round(bytes_total / BYTES_PER_TOKEN),
            "judge_median": None,  # not executable here; do not fabricate
            "judge_note": "no isolated runner / separate blinded judge available in this environment",
        })

    out = os.path.join(ROOT, "audit", "scorecard.json")
    with open(out, "w", encoding="utf-8") as handle:
        json.dump(scorecard, handle, indent=2, ensure_ascii=False)

    print(json.dumps(scorecard, indent=2, ensure_ascii=False))
    failed = [p["probe"] for p in probes if not p["passed"]]
    print("\nprobes failed: " + (", ".join(failed) if failed else "none"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
