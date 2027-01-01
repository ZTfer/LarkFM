import json
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from overnight_runner import (
    DEFAULTS,
    OvernightError,
    OvernightRunner,
    declared_sensitive,
    load_queue,
    next_cutoff,
    parse_tokens,
    task_is_apple,
)

ROOT = Path(__file__).resolve().parents[1]
BEIJING = ZoneInfo("Asia/Shanghai")
EXAMPLE = ROOT / "docs/agents/templates/overnight-queue.example.json"


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def init_repo(root: Path) -> None:
    subprocess.run(["git", "init"], cwd=root, check=True, capture_output=True)
    subprocess.run(["git", "checkout", "-b", "develop"], cwd=root, check=True, capture_output=True)
    subprocess.run(["git", "config", "user.email", "overnight@example.test"], cwd=root, check=True)
    subprocess.run(["git", "config", "user.name", "Overnight"], cwd=root, check=True)
    write(root / "README.md", "overnight fixture\n")
    write(root / "scripts" / "check.py", (ROOT / "scripts" / "check.py").read_text())
    subprocess.run(["git", "add", "README.md", "scripts/check.py"], cwd=root, check=True)
    subprocess.run(["git", "commit", "-m", "init"], cwd=root, check=True, capture_output=True)


class OvernightRunnerTests(unittest.TestCase):
    def test_example_queue_defaults(self):
        queue = load_queue(EXAMPLE)
        for key, value in DEFAULTS.items():
            self.assertEqual(queue[key], value)
        self.assertEqual(len(queue["tasks"]), 2)
        self.assertFalse(declared_sensitive(queue["tasks"][0]))
        self.assertFalse(task_is_apple(queue["tasks"][0]))

    def test_parse_tokens(self):
        self.assertEqual(parse_tokens('{"tokens": 42}'), 42)
        self.assertEqual(parse_tokens("tokens_used=9"), 9)
        self.assertEqual(parse_tokens("tokens: 12"), 12)
        self.assertIsNone(parse_tokens("no usage"))

    def test_cutoff_rolls_to_next_morning(self):
        evening = datetime(2026, 12, 31, 23, 0, tzinfo=BEIJING)
        morning = datetime(2027, 1, 1, 7, 0, tzinfo=BEIJING)
        self.assertEqual(next_cutoff(evening, "08:00").isoformat(), "2027-01-01T08:00:00+08:00")
        self.assertEqual(next_cutoff(morning, "08:00").isoformat(), "2027-01-01T08:00:00+08:00")

    def test_sensitive_declaration(self):
        task = {
            "id": "auth",
            "paths": [
                "apps/apple/Packages/LarkFMInfrastructure/Sources/"
                "LarkFMInfrastructure/Persistence/SchemaV10.swift"
            ],
        }
        self.assertTrue(declared_sensitive(task))
        self.assertTrue(task_is_apple(task))

    def test_source_never_merges_or_pushes_protected_branches(self):
        source = (ROOT / "scripts" / "overnight_runner.py").read_text()
        self.assertNotIn("git merge", source)
        self.assertNotIn("push origin develop", source)
        self.assertNotIn("push origin main", source)
        self.assertIn("PROTECTED_BRANCHES", source)

    def _queue(self, root: Path, tasks, **overrides):
        payload = dict(DEFAULTS)
        payload.update(overrides)
        payload["tasks"] = tasks
        path = root / "queue.json"
        write(path, json.dumps(payload))
        return load_queue(path)

    def test_dry_run_writes_morning_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(
                root,
                [{"id": "docs-one", "platform": "docs", "paths": ["README.md"], "prompt": "noop"}],
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=True,
                skip_preflight=True,
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 0)
            report = root / ".agent-runs" / "morning-report-20261231.md"
            self.assertTrue(report.is_file())
            text = report.read_text()
            self.assertIn("# 晨报", text)
            self.assertIn("docs-one", text)
            self.assertIn("维护 Agent 摘要", text)

    def test_preflight_failure_refuses_to_start(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(root, [{"id": "docs-one", "paths": ["README.md"]}])
            runner = OvernightRunner(
                root,
                queue,
                dry_run=True,
                skip_preflight=False,
                preflight_cmd=[sys.executable, "-c", "raise SystemExit(3)"],
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            with self.assertRaises(OvernightError):
                runner.run()

    def test_sensitive_task_halts_without_retry(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(
                root,
                [{
                    "id": "schema-edit",
                    "platform": "apple",
                    "paths": [
                        "apps/apple/Packages/LarkFMInfrastructure/Sources/"
                        "LarkFMInfrastructure/Persistence/SchemaV10.swift"
                    ],
                    "prompt": "do not run",
                }],
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} -c \"raise SystemExit(9)\"",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 1)
            self.assertEqual(runner.results[0].verdict, "等待确认")
            self.assertEqual(runner.results[0].retries, 0)
            self.assertFalse((root / ".agent-runs" / "worktrees" / "schema-edit").exists())

    def test_runner_creates_worktree_and_retries_until_same_error_stops(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(
                root,
                [{"id": "docs-fail", "platform": "docs", "paths": ["README.md"], "prompt": "fail"}],
                max_retries=3,
                max_consecutive_same_error=2,
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} -c \"import sys; print('same-boom'); sys.exit(2)\"",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 1)
            result = runner.results[0]
            self.assertEqual(result.verdict, "Rework")
            self.assertIn("连续相同错误", result.detail)
            self.assertTrue((root / ".agent-runs" / "worktrees" / "docs-fail").is_dir())
            branch = subprocess.check_output(
                ["git", "rev-parse", "--abbrev-ref", "HEAD"],
                cwd=root / ".agent-runs" / "worktrees" / "docs-fail",
                text=True,
            ).strip()
            self.assertEqual(branch, "agent/docs-fail")
            self.assertEqual(
                subprocess.check_output(
                    ["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=root, text=True
                ).strip(),
                "develop",
            )

    def test_success_runner_marks_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(
                root,
                [{"id": "docs-ok", "platform": "docs", "paths": ["README.md"], "prompt": "ok"}],
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} -c \"print('tokens: 12')\"",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 0)
            self.assertEqual(runner.results[0].verdict, "Pass")
            self.assertEqual(runner.tokens_used, 12)

    def test_token_budget_stops_later_tasks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(
                root,
                [
                    {"id": "docs-a", "paths": ["README.md"], "prompt": "a"},
                    {"id": "docs-b", "paths": ["README.md"], "prompt": "b"},
                ],
                max_tokens_per_night=10,
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} -c \"print('tokens: 10')\"",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 1)
            self.assertEqual(runner.results[0].verdict, "Pass")
            self.assertEqual(runner.results[1].verdict, "未完成")
            self.assertIn("预算", runner.results[1].detail)

    def test_daytime_cutoff_refuses_start(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            queue = self._queue(root, [{"id": "docs-one", "paths": ["README.md"]}])
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} -c \"print('tokens: 1')\"",
                now_fn=lambda: datetime(2026, 12, 31, 9, 0, tzinfo=BEIJING),
            )
            with self.assertRaises(OvernightError):
                runner.run()

    def test_apple_tasks_are_serialized(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            marker = root / "apple-order.txt"
            script = root / "apple_runner.py"
            write(
                script,
                "from pathlib import Path\n"
                f"path = Path({str(marker)!r})\n"
                "path.write_text(path.read_text() + 'x' if path.exists() else 'x')\n"
                "print('tokens: 1')\n",
            )
            queue = self._queue(
                root,
                [
                    {"id": "apple-a", "platform": "apple", "paths": ["apps/apple/README.md"], "prompt": "a"},
                    {"id": "apple-b", "platform": "macos", "paths": ["apps/apple/README.md"], "prompt": "b"},
                ],
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} {script}",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 0)
            self.assertEqual(runner.apple_runs, 2)
            self.assertFalse(runner.apple_busy)
            self.assertEqual(marker.read_text(), "xx")

    def test_max_retries_stops_on_changing_errors(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            init_repo(root)
            counter = root / "count.txt"
            script = root / "flaky.py"
            write(
                script,
                "from pathlib import Path\n"
                "import sys\n"
                f"path = Path({str(counter)!r})\n"
                "n = int(path.read_text()) if path.exists() else 0\n"
                "path.write_text(str(n + 1))\n"
                "print(f'boom-{n}')\n"
                "sys.exit(1)\n",
            )
            queue = self._queue(
                root,
                [{"id": "docs-flaky", "paths": ["README.md"], "prompt": "x"}],
                max_retries=3,
                max_consecutive_same_error=2,
            )
            runner = OvernightRunner(
                root,
                queue,
                dry_run=False,
                skip_preflight=True,
                runner_cmd=f"{sys.executable} {script}",
                now_fn=lambda: datetime(2026, 12, 31, 23, 10, tzinfo=BEIJING),
            )
            self.assertEqual(runner.run(), 1)
            self.assertEqual(runner.results[0].verdict, "Rework")
            self.assertIn("重试上限", runner.results[0].detail)
            self.assertEqual(runner.results[0].retries, 3)


if __name__ == "__main__":
    unittest.main()
