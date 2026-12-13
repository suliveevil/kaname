#!/usr/bin/env python3
"""Fixture tests for the source guards: each guard must fail on the drift it names.

A guard that only ever passes is indistinguishable from no guard. Every case below builds
a throwaway git repo, applies exactly one change to a known-good shape, and asserts the
specific rule code the guard is supposed to emit — so a guard that silently stopped
checking cannot keep the suite green.

Run: python3 -m unittest discover -s scripts/tests -p 'test_*.py'
"""

import datetime as dt
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = pathlib.Path(__file__).resolve().parents[1]
BUDGET = SCRIPTS / "check_text_budget.py"
DECISIONS = SCRIPTS / "check_decisions.py"
FRESHNESS = SCRIPTS / "check_status_freshness.py"
UPDATE_STATUS = SCRIPTS / "update_status.py"


def run(script, repo, *args):
    return subprocess.run(
        [sys.executable, str(script), str(repo), *args],
        capture_output=True,
        text=True,
    )


class RepoCase(unittest.TestCase):
    """A temp git repo whose index is exactly the files passed in."""

    def repo(self, files):
        handle = tempfile.TemporaryDirectory()
        self.addCleanup(handle.cleanup)
        root = pathlib.Path(handle.name)
        subprocess.run(["git", "init", "-q", str(root)], check=True)
        for rel, content in files.items():
            path = root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
        subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
        return root

    def assertRules(self, result, *codes):
        output = result.stdout + result.stderr
        for code in codes:
            self.assertIn(code, output)
        self.assertEqual(result.returncode, 1, output)


class TextBudgetTests(RepoCase):
    FILES = {
        "AGENTS.md": "instructions\n",
        "scripts/.keep": "",
        "docs/en/ARCH.md": "architecture\n",
        "docs/en/FAQ.md": "user facing, not agent context\n",
        "docs/en/releases/v1.md": "release notes\n",
        "README.md": "readme\n",
    }

    def fresh(self):
        root = self.repo(self.FILES)
        run(BUDGET, root, "--update")
        return root

    def test_counts_only_agent_scopes(self):
        root = self.fresh()
        result = run(BUDGET, root, "--explain")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("AGENTS.md", result.stdout)
        self.assertIn("docs/en/ARCH.md", result.stdout)
        self.assertNotIn("FAQ.md", result.stdout)
        self.assertNotIn("releases", result.stdout)
        self.assertNotIn("README.md", result.stdout)

    def test_within_budget_passes(self):
        root = self.fresh()
        result = run(BUDGET, root)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_growth_fails_and_names_the_scope(self):
        root = self.fresh()
        (root / "docs/en/ARCH.md").write_text("architecture\n" * 2, encoding="utf-8")
        subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
        result = run(BUDGET, root)
        self.assertRules(result, "agent-doc text is")
        self.assertIn("over its", result.stdout)

    def test_missing_baseline_cannot_pass(self):
        root = self.repo(self.FILES)
        result = run(BUDGET, root)
        self.assertEqual(result.returncode, 2)

    def test_missing_instruction_scope_cannot_pass(self):
        root = self.repo({"docs/en/ARCH.md": "x\n", "scripts/.keep": ""})
        run(BUDGET, root, "--update")
        result = run(BUDGET, root)
        self.assertEqual(result.returncode, 2)
        self.assertIn("instruction", result.stderr)

    def test_update_writes_both_scopes(self):
        root = self.fresh()
        payload = json.loads((root / "scripts/text-budget.json").read_text())
        self.assertEqual(set(payload), {"instruction", "agent-doc"})
        self.assertEqual(payload["instruction"], len("instructions\n".encode()))


DECISION_README = """---
status: verified
slices: [01-first, 02-second]
---
# Sample
"""

SLICE_ONE = """---
status: done
verify: swift test --filter FirstTests
evidence: evidence/01-first.txt
---
# First slice
"""

SLICE_TWO = """---
status: done
verify: python3 scripts/check_decisions.py .
evidence: https://example.com/run/2
---
# Second slice
"""


class DecisionTests(RepoCase):
    BASE = {
        "docs/ai/decisions/sample/README.md": DECISION_README,
        "docs/ai/decisions/sample/01-first.md": SLICE_ONE,
        "docs/ai/decisions/sample/02-second.md": SLICE_TWO,
        "docs/ai/decisions/sample/evidence/01-first.txt": "ok\n",
    }

    def check(self, overrides=None, remove=()):
        files = dict(self.BASE)
        files.update(overrides or {})
        for rel in remove:
            files.pop(rel, None)
        return run(DECISIONS, self.repo(files))

    def test_valid_baseline_passes(self):
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_unknown_key_is_not_ignored(self):
        readme = DECISION_README.replace("status: verified\n", "state: verified\nstatus: verified\n")
        self.assertRules(self.check({"docs/ai/decisions/sample/README.md": readme}), "D2")

    def test_declared_slices_must_match_the_directory(self):
        readme = DECISION_README.replace("[01-first, 02-second]", "[01-first]")
        self.assertRules(self.check({"docs/ai/decisions/sample/README.md": readme}), "D5")

    def test_numbering_gap_fails(self):
        renamed = dict(self.BASE)
        renamed["docs/ai/decisions/sample/03-second.md"] = renamed.pop(
            "docs/ai/decisions/sample/02-second.md"
        )
        readme = DECISION_README.replace("[01-first, 02-second]", "[01-first, 03-second]")
        renamed["docs/ai/decisions/sample/README.md"] = readme
        self.assertRules(
            self.check(renamed, remove=("docs/ai/decisions/sample/02-second.md",)), "D5"
        )

    def test_approved_slice_without_verify_fails(self):
        slice_one = SLICE_ONE.replace("verify: swift test --filter FirstTests\n", "")
        self.assertRules(self.check({"docs/ai/decisions/sample/01-first.md": slice_one}), "D6")

    def test_verify_must_be_a_real_runner(self):
        slice_one = SLICE_ONE.replace("swift test --filter FirstTests", "manual check")
        self.assertRules(self.check({"docs/ai/decisions/sample/01-first.md": slice_one}), "D6")

    def test_done_without_existing_evidence_fails(self):
        self.assertRules(
            self.check(remove=("docs/ai/decisions/sample/evidence/01-first.txt",)), "D7"
        )

    def test_verified_with_pending_slice_fails(self):
        slice_two = SLICE_TWO.replace("status: done", "status: pending")
        self.assertRules(self.check({"docs/ai/decisions/sample/02-second.md": slice_two}), "D8")

    def test_proposed_may_be_empty(self):
        readme = "---\nstatus: proposed\nslices: []\n---\n# Idea\n"
        result = self.check({"docs/ai/decisions/sample/README.md": readme}, remove=[
            "docs/ai/decisions/sample/01-first.md",
            "docs/ai/decisions/sample/02-second.md",
            "docs/ai/decisions/sample/evidence/01-first.txt",
        ])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_bad_directory_name_fails(self):
        files = {
            rel.replace("decisions/sample/", "decisions/Bad_Slug/"): content
            for rel, content in self.BASE.items()
        }
        self.assertRules(self.check(files, remove=tuple(self.BASE)), "D9")

    def test_template_directory_is_skipped(self):
        files = dict(self.BASE)
        files["docs/ai/decisions/_template/README.md"] = "not front matter\n"
        result = self.check(files)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


class StatusFreshnessTests(unittest.TestCase):
    """A release commit has to name its own tag; every other commit keeps the loose bounds."""

    def repo(self, head):
        handle = tempfile.TemporaryDirectory()
        self.addCleanup(handle.cleanup)
        root = pathlib.Path(handle.name)
        today = dt.date.today().isoformat()
        (root / "docs/zh-CN").mkdir(parents=True)
        (root / "docs/en").mkdir(parents=True)
        (root / "docs/zh-CN/STATUS.md").write_text(
            f"截至 **{today}**（Asia/Shanghai）。\n\n- 代码 HEAD：`{head}`。\n", encoding="utf-8"
        )
        (root / "docs/en/STATUS.md").write_text(
            f"As of **{today}** (Asia/Shanghai).\n\n- Code HEAD: `{head}`.\n", encoding="utf-8"
        )
        self.git(root, "init", "-q")
        self.git(root, "add", "-A")
        self.commit(root, "release")
        return root

    @staticmethod
    def git(root, *args):
        subprocess.run(
            [
                "git",
                "-C",
                str(root),
                "-c",
                "user.name=fixture",
                "-c",
                "user.email=fixture@example.com",
                *args,
            ],
            check=True,
            capture_output=True,
            text=True,
        )

    def commit(self, root, message):
        self.git(root, "commit", "-q", "--allow-empty", "-m", message)

    def test_recording_the_newest_tag_passes(self):
        root = self.repo("v2.3.7")
        self.git(root, "tag", "v2.3.7")
        result = run(FRESHNESS, root)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_newer_tag_in_this_history_fails(self):
        root = self.repo("v2.3.7")
        self.git(root, "tag", "v2.3.7")
        self.commit(root, "next release")
        self.git(root, "tag", "v2.3.8")
        result = run(FRESHNESS, root)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("v2.3.8 is tagged in this history", result.stdout + result.stderr)

    def test_a_newer_tag_on_another_branch_does_not_fail(self):
        root = self.repo("v2.3.7")
        self.git(root, "tag", "v2.3.7")
        self.git(root, "checkout", "-q", "-b", "side")
        self.commit(root, "side release")
        self.git(root, "tag", "v2.3.8")
        self.git(root, "checkout", "-q", "-")
        result = run(FRESHNESS, root)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_a_recorded_hash_is_not_measured_against_tags(self):
        root = self.repo("HEADHASH")
        head = subprocess.run(
            ["git", "-C", str(root), "rev-parse", "HEAD"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip()
        for language, line in (
            ("zh-CN", f"- 代码 HEAD：`{head}`。"),
            ("en", f"- Code HEAD: `{head}`."),
        ):
            path = root / f"docs/{language}/STATUS.md"
            path.write_text(
                path.read_text(encoding="utf-8").replace("`HEADHASH`", f"`{head}`"),
                encoding="utf-8",
            )
        self.git(root, "add", "-A")
        self.commit(root, "record the hash")
        self.git(root, "tag", "v2.3.8")
        result = run(FRESHNESS, root)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


class UpdateStatusTests(unittest.TestCase):
    """The script must refuse to move a date whose verification table nobody re-ran."""

    def repo(self):
        handle = tempfile.TemporaryDirectory()
        self.addCleanup(handle.cleanup)
        root = pathlib.Path(handle.name)
        (root / "docs/zh-CN").mkdir(parents=True)
        (root / "docs/en").mkdir(parents=True)
        (root / "Kaname.xcodeproj").mkdir()
        (root / "Kaname.xcodeproj/project.pbxproj").write_text(
            "MARKETING_VERSION = 2.3.8;\nCURRENT_PROJECT_VERSION = 238;\n", encoding="utf-8"
        )
        (root / "docs/zh-CN/STATUS.md").write_text(
            "截至 **2026-12-05**（Asia/Shanghai）。\n\n"
            "- 代码 HEAD：`v2.3.7`。\n"
            "- Xcode 工程版本 **2.3.7 (build 237)**。\n\n"
            "以下结果来自 2026-12-05 在 `v2.3.7` 的工作树上实际运行的检查。\n",
            encoding="utf-8",
        )
        (root / "docs/en/STATUS.md").write_text(
            "As of **2026-12-05** (Asia/Shanghai).\n\n"
            "- Code HEAD: `v2.3.7`.\n"
            "- The Xcode project version is **2.3.7 (build 237)**.\n\n"
            "These results come from checks actually run on the `v2.3.7` working tree on "
            "2026-12-05.\n",
            encoding="utf-8",
        )
        return root

    def test_without_verified_it_writes_nothing(self):
        root = self.repo()
        before = (root / "docs/en/STATUS.md").read_text(encoding="utf-8")
        result = run(UPDATE_STATUS, root, "--tag", "v2.3.8")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual((root / "docs/en/STATUS.md").read_text(encoding="utf-8"), before)

    def test_verified_rewrites_the_four_facts_in_both_languages(self):
        root = self.repo()
        result = run(UPDATE_STATUS, root, "--tag", "v2.3.8", "--date", "2026-12-08", "--verified")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for relative in ("docs/zh-CN/STATUS.md", "docs/en/STATUS.md"):
            text = (root / relative).read_text(encoding="utf-8")
            self.assertIn("2026-12-08", text)
            self.assertIn("`v2.3.8`", text)
            self.assertIn("2.3.8 (build 238)", text)
            self.assertNotIn("v2.3.7", text)

    def test_a_tag_the_project_does_not_carry_is_refused(self):
        root = self.repo()
        result = run(UPDATE_STATUS, root, "--tag", "v2.4.0", "--verified")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("MARKETING_VERSION", result.stdout + result.stderr)

    def test_a_reworded_file_fails_instead_of_being_skipped(self):
        root = self.repo()
        path = root / "docs/en/STATUS.md"
        path.write_text(
            path.read_text(encoding="utf-8").replace("Code HEAD:", "HEAD commit:"),
            encoding="utf-8",
        )
        result = run(UPDATE_STATUS, root, "--tag", "v2.3.8", "--verified")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("'head' pattern 0 times", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
