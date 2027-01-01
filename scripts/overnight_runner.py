#!/usr/bin/env python3
"""Run queued overnight tasks in isolated worktrees and write a morning report."""
from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Callable
from zoneinfo import ZoneInfo

SCRIPTS = Path(__file__).resolve().parent
ROOT = SCRIPTS.parent
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))

import check  # noqa: E402

BEIJING = ZoneInfo("Asia/Shanghai")
PROTECTED_BRANCHES = {"develop", "main"}
DEFAULTS = {
    "max_tasks": 4,
    "max_tokens_per_task": 600_000,
    "max_tokens_per_night": 2_000_000,
    "max_retries": 3,
    "max_consecutive_same_error": 2,
    "max_minutes_per_task": 45,
    "cutoff_time": "08:00",
    "base_branch": "develop",
}
TOKEN_PATTERNS = (
    re.compile(r'"tokens"\s*:\s*(\d+)'),
    re.compile(r"\btokens_used\s*[:=]\s*(\d+)", re.I),
    re.compile(r"\btotal_tokens\s*[:=]\s*(\d+)", re.I),
    re.compile(r"\btokens\s*[:=]\s*(\d+)", re.I),
)


class OvernightError(Exception):
    """Raised when the overnight runner must stop."""


@dataclass
class TaskResult:
    task_id: str
    branch: str
    verdict: str
    retries: int
    evidence: str
    detail: str
    tokens: int = 0
    errors: list[str] = field(default_factory=list)
    sensitive: bool = False


def beijing_now(now: datetime | None = None) -> datetime:
    if now is None:
        return datetime.now(BEIJING)
    if now.tzinfo is None:
        return now.replace(tzinfo=BEIJING)
    return now.astimezone(BEIJING)


def parse_cutoff(value: str) -> tuple[int, int]:
    hour, minute = value.split(":", 1)
    return int(hour), int(minute)


def next_cutoff(now: datetime, cutoff_time: str) -> datetime:
    local = beijing_now(now)
    hour, minute = parse_cutoff(cutoff_time)
    today = local.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if local < today:
        return today
    return today + timedelta(days=1)


def load_queue(path: Path) -> dict:
    data = json.loads(path.read_text())
    if not isinstance(data, dict):
        raise OvernightError("queue file must be a JSON object")
    queue = dict(DEFAULTS)
    queue.update({key: data[key] for key in DEFAULTS if key in data})
    tasks = data.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise OvernightError("queue file must contain a non-empty tasks array")
    queue["tasks"] = tasks
    return queue


def task_paths(task: dict) -> list[str]:
    paths = task.get("paths") or task.get("declared_paths") or []
    return [str(path) for path in paths]


def task_is_apple(task: dict) -> bool:
    platform = str(task.get("platform") or "").lower()
    if platform in {"apple", "macos", "ios"}:
        return True
    return any(path.startswith("apps/apple/") for path in task_paths(task))


def declared_sensitive(task: dict) -> bool:
    if task.get("sensitive") is True:
        return True
    return any(check.is_sensitive_path(path) for path in task_paths(task))


def parse_tokens(output: str) -> int | None:
    for pattern in TOKEN_PATTERNS:
        match = pattern.search(output)
        if match:
            return int(match.group(1))
    return None


def estimate_tokens(elapsed_seconds: float, queue: dict) -> int:
    minutes = max(elapsed_seconds / 60.0, 0.01)
    budget_minutes = max(int(queue["max_minutes_per_task"]), 1)
    rate = int(queue["max_tokens_per_task"]) / budget_minutes
    return int(minutes * rate)


def git(repo: Path, *args: str, check_ok: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(
        ["git", *args],
        cwd=repo,
        capture_output=True,
        text=True,
    )
    if check_ok and result.returncode:
        raise OvernightError(
            f"git {' '.join(args)} failed: {result.stderr.strip() or result.stdout.strip()}"
        )
    return result


def current_branch(repo: Path) -> str:
    return git(repo, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()


def assert_not_protected(branch: str, action: str) -> None:
    if branch in PROTECTED_BRANCHES:
        raise OvernightError(f"refusing to {action} protected branch {branch}")


def changed_paths(worktree: Path, base: str) -> set[str]:
    result = git(worktree, "diff", "--name-only", "--no-renames", base, check_ok=False)
    names = {line.strip() for line in result.stdout.splitlines() if line.strip()}
    untracked = git(
        worktree, "ls-files", "--others", "--exclude-standard", check_ok=False
    )
    names.update(line.strip() for line in untracked.stdout.splitlines() if line.strip())
    return names


def sensitive_hits(paths: set[str]) -> list[str]:
    return sorted(path for path in paths if check.is_sensitive_path(path))


def run_sensitive_check(worktree: Path, base: str) -> tuple[int, str]:
    checker = worktree / "scripts" / "check.py"
    if not checker.is_file():
        checker = SCRIPTS / "check.py"
    result = subprocess.run(
        [sys.executable, str(checker), "--sensitive", "--base", base],
        cwd=worktree,
        capture_output=True,
        text=True,
    )
    output = (result.stdout or "") + (result.stderr or "")
    return result.returncode, output


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def render_morning_report(
    *,
    started: datetime,
    ended: datetime,
    queue: dict,
    results: list[TaskResult],
    tokens_used: int,
    stopped_before_cutoff: bool,
    maintenance: list[str],
) -> str:
    planned = min(len(queue["tasks"]), int(queue["max_tasks"]))
    completed = sum(1 for item in results if item.verdict == "Pass")
    lines = [
        "# 晨报",
        "",
        "夜间运行结束后由主管填写。人类先看 Needs Human，再看失败任务。",
        "",
        "## 概要",
        "",
        f"- 日期（北京时间）：{ended.strftime('%Y-%m-%d')}",
        f"- 开始 / 结束：{started.strftime('%H:%M')} / {ended.strftime('%H:%M')}",
        f"- 完成任务数 / 计划任务数：{completed} / {planned}",
        f"- 消耗 token（估计）：{tokens_used}",
        f"- 是否在 08:00 前停止：{'是' if stopped_before_cutoff else '否'}",
        "",
        "## 任务结果",
        "",
        "| 任务 | 分支 | 验收结论 | 重试次数 | 证据目录 | 说明 |",
        "|------|------|----------|----------|----------|------|",
    ]
    if results:
        for item in results:
            lines.append(
                f"| {item.task_id} | {item.branch} | {item.verdict} | "
                f"{item.retries} | {item.evidence} | {item.detail} |"
            )
    else:
        lines.append("|      |      |          |          |          |      |")
    lines.extend(
        [
            "",
            "验收结论只填 Pass、Rework、Needs Human，或未完成。",
            "",
            "## 证据",
            "",
        ]
    )
    passed = [item for item in results if item.verdict == "Pass"]
    if passed:
        for item in passed:
            lines.extend(
                [
                    f"- {item.task_id}：`python3 scripts/check.py --base develop` 见 "
                    f"`{item.evidence}`",
                    f"- 其他关键命令与退出码：见 `{item.evidence}`",
                    "- UI 改动的录屏路径（如有）：无",
                    "- PR 链接（如已开，目标分支 `develop`，未合并）：未开",
                    "",
                ]
            )
    else:
        lines.extend(
            [
                "每项 Pass 任务列出：",
                "",
                "- `python3 scripts/check.py --base develop` 的退出码",
                "- 其他关键命令与退出码",
                "- UI 改动的录屏路径（如有）",
                "- PR 链接（如已开，目标分支 `develop`，未合并）",
                "",
            ]
        )
    needs_human = [item for item in results if item.verdict in {"Needs Human", "等待确认"}]
    lines.extend(["## Needs Human", ""])
    if needs_human:
        for item in needs_human:
            lines.extend(
                [
                    f"- 事项：{item.task_id}",
                    f"- 原因（审批门禁、证据不足、标准需裁定）：{item.detail}",
                    f"- 建议人类先看的路径或日志：{item.evidence}",
                    "",
                ]
            )
    else:
        lines.extend(
            [
                "- 事项：",
                "- 原因（审批门禁、证据不足、标准需裁定）：",
                "- 建议人类先看的路径或日志：",
                "",
            ]
        )
    same_error = [
        item.task_id
        for item in results
        if any("连续相同错误" in error for error in item.errors)
        or "连续相同错误" in item.detail
    ]
    budget = [
        item.task_id
        for item in results
        if "预算" in item.detail or "重试" in item.detail
    ]
    cutoff = [item.task_id for item in results if "截止" in item.detail]
    lines.extend(
        [
            "## 失败与停止",
            "",
            f"- 连续相同错误：{', '.join(same_error) if same_error else '无'}",
            f"- 超出预算或重试上限：{', '.join(budget) if budget else '无'}",
            f"- 到达截止时间仍未完成：{', '.join(cutoff) if cutoff else '无'}",
            "",
            "## 维护跟进",
            "",
            f"- 本轮新出现的失败：{'; '.join(maintenance) if maintenance else '无'}",
            "- 第二次出现、需要固化的失败：对照 docs/agents/lessons.md",
            "- 已写入 lessons.md 的条目：见维护摘要",
            "",
            "## 维护 Agent 摘要",
            "",
        ]
    )
    if maintenance:
        lines.append("下列重复失败应写入 `docs/agents/lessons.md`：")
        lines.append("")
        for entry in maintenance:
            lines.append(f"- {entry}")
    else:
        lines.append("本轮没有需要固化的重复失败。")
    lines.append("")
    return "\n".join(lines)


class OvernightRunner:
    def __init__(
        self,
        repo: Path,
        queue: dict,
        *,
        dry_run: bool = False,
        skip_preflight: bool = False,
        runner_cmd: str | None = None,
        now_fn: Callable[[], datetime] | None = None,
        preflight_cmd: list[str] | None = None,
        worktree_root: Path | None = None,
    ):
        self.repo = repo
        self.queue = queue
        self.dry_run = dry_run
        self.skip_preflight = skip_preflight
        self.runner_cmd = runner_cmd
        self.now_fn = now_fn or (lambda: datetime.now(BEIJING))
        self.preflight_cmd = preflight_cmd or [
            "bash",
            str(SCRIPTS / "overnight_preflight.sh"),
        ]
        self.worktree_root = worktree_root or (repo / ".agent-runs" / "worktrees")
        self.tokens_used = 0
        self.apple_busy = False
        self.apple_runs = 0
        self.results: list[TaskResult] = []
        self.failure_counts: dict[str, int] = {}
        self.night_cutoff: datetime | None = None

    def now(self) -> datetime:
        return beijing_now(self.now_fn())

    def run_preflight(self) -> None:
        if self.skip_preflight:
            return
        result = subprocess.run(
            self.preflight_cmd,
            cwd=self.repo,
            capture_output=True,
            text=True,
        )
        log_dir = self.repo / ".agent-runs"
        write_text(log_dir / "overnight-preflight.log", (result.stdout or "") + (result.stderr or ""))
        if result.returncode:
            raise OvernightError("overnight preflight failed; refusing to start")

    def ensure_base(self) -> str:
        base = str(self.queue["base_branch"])
        probe = git(self.repo, "rev-parse", "--verify", "--quiet", base, check_ok=False)
        if probe.returncode:
            probe = git(
                self.repo, "rev-parse", "--verify", "--quiet", f"origin/{base}", check_ok=False
            )
        if probe.returncode:
            raise OvernightError(f"base branch {base} is not available")
        return probe.stdout.strip()

    def prepare_worktree(self, task_id: str, base_sha: str) -> tuple[Path, str]:
        branch = f"agent/{task_id}"
        assert_not_protected(branch, "create")
        path = self.worktree_root / task_id
        if path.exists():
            git(self.repo, "worktree", "remove", "--force", str(path), check_ok=False)
        if path.exists():
            raise OvernightError(f"could not replace worktree {path}")
        existing = git(
            self.repo, "rev-parse", "--verify", "--quiet", branch, check_ok=False
        )
        self.worktree_root.mkdir(parents=True, exist_ok=True)
        if existing.returncode == 0:
            git(self.repo, "worktree", "add", str(path), branch)
        else:
            git(self.repo, "worktree", "add", "-b", branch, str(path), base_sha)
        head = current_branch(path)
        if head != branch:
            raise OvernightError(f"worktree HEAD is {head}, expected {branch}")
        return path, branch

    def invoke_runner(self, task: dict, worktree: Path, log_dir: Path) -> tuple[int, str, int]:
        prompt_file = log_dir / "prompt.txt"
        write_text(prompt_file, str(task.get("prompt") or task.get("title") or task["id"]))
        if self.dry_run:
            output = "dry-run: runner command skipped\n"
            write_text(log_dir / "runner.log", output)
            return 0, output, 0
        if not self.runner_cmd:
            raise OvernightError("missing --runner-cmd; pass a command or use --dry-run")
        mapping = {
            "task_id": task["id"],
            "worktree": str(worktree),
            "prompt_file": str(prompt_file),
            "log_dir": str(log_dir),
        }
        command = [
            part.format(**mapping) for part in shlex.split(self.runner_cmd)
        ]
        started = time.monotonic()
        timeout = int(self.queue["max_minutes_per_task"]) * 60
        try:
            result = subprocess.run(
                command,
                cwd=worktree,
                capture_output=True,
                text=True,
                timeout=timeout,
            )
            output = (result.stdout or "") + (result.stderr or "")
            code = result.returncode
        except subprocess.TimeoutExpired as exc:
            output = ((exc.stdout or "") + (exc.stderr or "") + "\ntimeout\n")
            code = 124
        elapsed = time.monotonic() - started
        write_text(log_dir / "runner.log", output)
        tokens = parse_tokens(output)
        if tokens is None:
            tokens = estimate_tokens(elapsed, self.queue)
        return code, output, tokens

    def halt_sensitive(self, task: dict, branch: str, evidence: str, detail: str) -> TaskResult:
        return TaskResult(
            task_id=str(task["id"]),
            branch=branch,
            verdict="等待确认",
            retries=0,
            evidence=evidence,
            detail=detail,
            sensitive=True,
        )

    def run_task(self, task: dict, base_sha: str) -> TaskResult:
        task_id = str(task["id"])
        evidence = f".agent-runs/{task_id}"
        log_dir = self.repo / ".agent-runs" / task_id
        log_dir.mkdir(parents=True, exist_ok=True)
        branch = f"agent/{task_id}"

        if declared_sensitive(task):
            result = self.halt_sensitive(
                task, branch, evidence, "任务单声明了敏感路径，停止且不重试"
            )
            write_text(log_dir / "result.json", json.dumps(result.__dict__, ensure_ascii=False, indent=2))
            return result

        if self.dry_run:
            result = TaskResult(
                task_id=task_id,
                branch=branch,
                verdict="未完成",
                retries=0,
                evidence=evidence,
                detail="dry-run 未实际执行",
            )
            write_text(log_dir / "result.json", json.dumps(result.__dict__, ensure_ascii=False, indent=2))
            return result

        worktree, branch = self.prepare_worktree(task_id, base_sha)
        before_paths = set(task_paths(task))
        before_hits = sensitive_hits(before_paths | changed_paths(worktree, self.queue["base_branch"]))
        before_code, before_out = run_sensitive_check(worktree, str(self.queue["base_branch"]))
        write_text(log_dir / "sensitive-before.log", before_out)
        if before_hits or before_code:
            result = self.halt_sensitive(
                task,
                branch,
                evidence,
                "执行前敏感路径检查未通过，停止且不重试",
            )
            write_text(log_dir / "result.json", json.dumps(result.__dict__, ensure_ascii=False, indent=2))
            return result

        retries = 0
        last_error = ""
        consecutive = 0
        tokens = 0
        max_retries = int(self.queue["max_retries"])
        max_same = int(self.queue["max_consecutive_same_error"])
        errors: list[str] = []

        while True:
            code, output, used = self.invoke_runner(task, worktree, log_dir)
            tokens += used
            self.tokens_used += used
            after_paths = changed_paths(worktree, str(self.queue["base_branch"]))
            after_hits = sensitive_hits(after_paths)
            after_code, after_out = run_sensitive_check(worktree, str(self.queue["base_branch"]))
            write_text(log_dir / "sensitive-after.log", after_out)
            if after_hits or after_code:
                result = self.halt_sensitive(
                    task,
                    branch,
                    evidence,
                    "执行后触及敏感路径，停止且不重试",
                )
                result.tokens = tokens
                write_text(
                    log_dir / "result.json",
                    json.dumps(result.__dict__, ensure_ascii=False, indent=2),
                )
                return result
            if code == 0:
                result = TaskResult(
                    task_id=task_id,
                    branch=branch,
                    verdict="Pass",
                    retries=retries,
                    evidence=evidence,
                    detail="runner 退出码 0",
                    tokens=tokens,
                )
                write_text(
                    log_dir / "result.json",
                    json.dumps(result.__dict__, ensure_ascii=False, indent=2),
                )
                return result

            error = (output.strip().splitlines() or [f"exit {code}"])[-1][:200]
            errors.append(error)
            self.failure_counts[error] = self.failure_counts.get(error, 0) + 1
            if error == last_error:
                consecutive += 1
            else:
                consecutive = 1
                last_error = error
            if consecutive >= max_same:
                result = TaskResult(
                    task_id=task_id,
                    branch=branch,
                    verdict="Rework",
                    retries=retries,
                    evidence=evidence,
                    detail="连续相同错误，停止并保留分支与日志",
                    tokens=tokens,
                    errors=errors + ["连续相同错误"],
                )
                write_text(
                    log_dir / "result.json",
                    json.dumps(result.__dict__, ensure_ascii=False, indent=2),
                )
                return result
            if retries >= max_retries:
                result = TaskResult(
                    task_id=task_id,
                    branch=branch,
                    verdict="Rework",
                    retries=retries,
                    evidence=evidence,
                    detail="超出重试上限，停止并保留分支与日志",
                    tokens=tokens,
                    errors=errors,
                )
                write_text(
                    log_dir / "result.json",
                    json.dumps(result.__dict__, ensure_ascii=False, indent=2),
                )
                return result
            retries += 1

    def should_stop_launching(self) -> str | None:
        now = self.now()
        if self.night_cutoff and now >= self.night_cutoff:
            return "已过北京时间截止时间"
        hour, _minute = parse_cutoff(str(self.queue["cutoff_time"]))
        if hour <= now.hour < 18 and (self.night_cutoff is None or now >= self.night_cutoff):
            return "已过北京时间截止时间"
        if 8 <= now.hour < 18 and now.hour >= hour:
            return "已过北京时间截止时间"
        if self.tokens_used >= int(self.queue["max_tokens_per_night"]):
            return "夜间 token 预算已用尽"
        return None

    def run(self) -> int:
        started = self.now()
        self.night_cutoff = next_cutoff(started, str(self.queue["cutoff_time"]))
        if not self.dry_run and 8 <= started.hour < 18:
            raise OvernightError("daytime start is past the 08:00 Beijing cutoff")
        self.run_preflight()
        base_sha = self.ensure_base()
        max_tasks = int(self.queue["max_tasks"])
        launched = 0
        stop_reason = None
        pending = list(self.queue["tasks"])
        while pending:
            task = pending.pop(0)
            if launched >= max_tasks:
                stop_reason = "达到每晚任务上限"
                pending.insert(0, task)
                break
            stop_reason = None if self.dry_run else self.should_stop_launching()
            if stop_reason:
                pending.insert(0, task)
                break
            if task_is_apple(task):
                if self.apple_busy:
                    raise OvernightError("apps/apple tasks must run serially")
                self.apple_busy = True
                self.apple_runs += 1
            try:
                result = self.run_task(task, base_sha)
            finally:
                if task_is_apple(task):
                    self.apple_busy = False
            self.results.append(result)
            launched += 1
            if self.tokens_used >= int(self.queue["max_tokens_per_night"]):
                stop_reason = "夜间 token 预算已用尽"
                break
        if stop_reason:
            for task in pending:
                self.results.append(
                    TaskResult(
                        task_id=str(task["id"]),
                        branch=f"agent/{task['id']}",
                        verdict="未完成",
                        retries=0,
                        evidence=f".agent-runs/{task['id']}",
                        detail=stop_reason,
                    )
                )

        ended = self.now()
        hour, minute = parse_cutoff(str(self.queue["cutoff_time"]))
        cutoff_today = ended.replace(hour=hour, minute=minute, second=0, microsecond=0)
        stopped_before_cutoff = ended < cutoff_today or ended.hour >= 18
        maintenance = [
            f"{error} × {count}"
            for error, count in sorted(self.failure_counts.items())
            if count >= 2
        ]
        report = render_morning_report(
            started=started,
            ended=ended,
            queue=self.queue,
            results=self.results,
            tokens_used=self.tokens_used,
            stopped_before_cutoff=stopped_before_cutoff,
            maintenance=maintenance,
        )
        report_path = (
            self.repo / ".agent-runs" / f"morning-report-{ended.strftime('%Y%m%d')}.md"
        )
        write_text(report_path, report)
        print(f"morning report: {report_path}")
        if any(item.verdict != "Pass" for item in self.results) and not self.dry_run:
            return 1
        return 0


def parse_now(value: str | None) -> datetime | None:
    if not value:
        return None
    parsed = datetime.fromisoformat(value)
    return beijing_now(parsed)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--queue", type=Path, required=True)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--skip-preflight", action="store_true")
    parser.add_argument("--runner-cmd")
    parser.add_argument("--repo", type=Path, default=ROOT)
    parser.add_argument("--now", help="ISO-8601 clock override for tests")
    parser.add_argument("--worktree-root", type=Path)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    queue = load_queue(args.queue)
    now = parse_now(args.now)
    runner = OvernightRunner(
        args.repo.resolve(),
        queue,
        dry_run=args.dry_run,
        skip_preflight=args.skip_preflight,
        runner_cmd=args.runner_cmd,
        now_fn=(lambda: now) if now else None,
        worktree_root=args.worktree_root,
    )
    try:
        return runner.run()
    except OvernightError as exc:
        print(str(exc), file=sys.stderr)
        ended = runner.now()
        report = render_morning_report(
            started=ended,
            ended=ended,
            queue=queue,
            results=runner.results,
            tokens_used=runner.tokens_used,
            stopped_before_cutoff=True,
            maintenance=[str(exc)],
        )
        write_text(
            args.repo.resolve()
            / ".agent-runs"
            / f"morning-report-{ended.strftime('%Y%m%d')}.md",
            report,
        )
        return 1


if __name__ == "__main__":
    sys.exit(main())
