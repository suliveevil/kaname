#!/usr/bin/env python3
"""Fixture tests for the ablation scorer: the rule must be applied, not approximated.

The experiment's whole claim is "this text earned its place". A scorer that quietly rounds a
tie into a keep, or accepts two replicates where three were registered, turns that claim into
an opinion. Each case below registers a known shape and asserts the verdict it must produce.

Run: python3 -m unittest discover -s scripts/tests -p 'test_*.py'
"""

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCORE = ROOT / "audit" / "score.py"
PREREG = ROOT / "docs" / "ai" / "eval" / "prereg.json"


def result(condition, replicate, probes=True, files=5, strays=0, evidence=100, prose=0, judge=2.0):
    return {
        "condition": condition,
        "task": "settings-option",
        "replicate": replicate,
        "probes": {
            "build": probes,
            "tests": probes,
            "guards": probes,
            "coverage": probes,
            "e2e": probes,
        },
        "scope": {"files_changed": files, "expected_max": 6, "unexpected_files": strays},
        "evidence": {"bytes": evidence},
        "prose": {"new_agent_text_bytes": prose},
        "judge": {"score": judge, "max": 2},
    }


class ScoreTests(unittest.TestCase):
    def setUp(self):
        # The test registers its own one-task protocol: the real prereg's task list is a
        # decision that changes per experiment, and these cases assert the rule, not it.
        handle = tempfile.TemporaryDirectory()
        self.addCleanup(handle.cleanup)
        self.prereg = pathlib.Path(handle.name) / "prereg.json"
        self.prereg.write_text(
            json.dumps(
                {
                    "tasks": ["settings-option"],
                    "replicates": 3,
                    "min_delta": 2,
                    "objective_max": 8,
                    "judge_max": 2,
                }
            ),
            encoding="utf-8",
        )

    def results(self, runs):
        handle = tempfile.TemporaryDirectory()
        self.addCleanup(handle.cleanup)
        folder = pathlib.Path(handle.name)
        for index, run in enumerate(runs):
            (folder / f"r{index:02d}.json").write_text(json.dumps(run), encoding="utf-8")
        return folder

    def score(self, runs, *args):
        return subprocess.run(
            [sys.executable, str(SCORE), str(self.results(runs)), "--prereg", str(self.prereg), *args],
            capture_output=True,
            text=True,
        )

    def test_clear_win_keeps_full_text(self):
        runs = []
        for replicate in (1, 2, 3):
            runs.append(result("A", replicate, judge=2.0))
            runs.append(
                result(
                    "B", replicate, files=7, strays=1, evidence=0, prose=50, judge=0.0
                )
            )
            runs.append(result("C", replicate, probes=False, judge=0.0))
        completed = self.score(runs)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("settings-option: keep A = True", completed.stdout)
        self.assertIn("settings-option: keep B = False", completed.stdout)

    def test_tie_is_a_cut(self):
        runs = [result(condition, replicate, judge=0.0) for condition in ("A", "B", "C") for replicate in (1, 2, 3)]
        completed = self.score(runs)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("settings-option: keep A = False", completed.stdout)

    def test_two_replicates_are_not_three(self):
        runs = [result(condition, replicate) for condition in ("A", "B", "C") for replicate in (1, 2)]
        completed = self.score(runs)
        self.assertEqual(completed.returncode, 2)
        self.assertIn("expected 3 replicates", completed.stderr)

    def test_unregistered_task_is_rejected(self):
        runs = [result(condition, replicate) for condition in ("A", "B", "C") for replicate in (1, 2, 3)]
        runs[0]["task"] = "something-else"
        completed = self.score(runs)
        self.assertEqual(completed.returncode, 2)
        self.assertIn("not pre-registered", completed.stderr)

    def test_judge_score_outside_its_own_max_is_rejected(self):
        runs = [result(condition, replicate) for condition in ("A", "B", "C") for replicate in (1, 2, 3)]
        runs[0]["judge"] = {"score": 3, "max": 2}
        completed = self.score(runs)
        self.assertEqual(completed.returncode, 2)
        self.assertIn("judge score outside", completed.stderr)

    def test_a_changed_rule_voids_the_run(self):
        runs = [result(condition, replicate) for condition in ("A", "B", "C") for replicate in (1, 2, 3)]
        completed = self.score(runs, "--expect-sha256", "0" * 64)
        self.assertEqual(completed.returncode, 2)
        self.assertIn("prereg.json hash", completed.stderr)


if __name__ == "__main__":
    unittest.main()
