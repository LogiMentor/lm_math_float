#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Run a vendor tool so that it cannot hang the calling script.

Shared by scripts/run_synth_reports.py and scripts/run_questa_tests.py. The
tool runs with stdin closed and a time limit. When the limit expires (for
example because the tool waits on a modal error dialog) its whole process
tree is killed; see kill_process_tree for what happens without taskkill or ps.
"""

from __future__ import annotations

import argparse
import contextlib
import math
import os
import platform
import signal
import subprocess
import sys
import threading
import time
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path

# Time given to the tool's output to end once the tool itself has exited or
# has been killed. A process left behind by the tool can keep it open.
OUTPUT_GRACE_S = 10.0


@dataclass(frozen=True)
class ToolRun:
    """Outcome of one tool run: an exit code, or the reason there is none."""

    returncode: int | None
    error: str = ""  # "", "timeout" or "not started"

    @property
    def ok(self) -> bool:
        return self.returncode == 0

    @property
    def reason(self) -> str:
        return self.error or str(self.returncode)


def timeout_seconds(text: str) -> float:
    """argparse type of --timeout. Waiting for nan or inf seconds would never end."""
    try:
        value = float(text)
    except ValueError:
        value = math.nan
    if not math.isfinite(value) or value < 0:
        raise argparse.ArgumentTypeError(
            f"must be a finite number of seconds, 0 or more (0 for no limit), not {text!r}"
        )
    return value


def is_windows() -> bool:
    return platform.system().lower().startswith("win")


def process_tree(root: int) -> set[int]:
    """Live POSIX processes in the session led by `root`, and all their descendants.

    The session also covers processes whose parent has exited; the parent
    links also cover processes that moved to a session of their own.
    """
    result = subprocess.run(
        ["ps", "-A", "-o", "pid=,ppid=,sess=,stat="],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    rows: list[tuple[int, int, str]] = []
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) == 4 and not parts[3].startswith("Z"):
            rows.append((int(parts[0]), int(parts[1]), parts[2]))
    tree = {pid for pid, _parent, session in rows if pid == root or session == str(root)}
    grown = True
    while grown:
        children = {pid for pid, parent, _session in rows if parent in tree} - tree
        tree |= children
        grown = bool(children)
    return tree


@contextlib.contextmanager
def reported(step: str) -> Iterator[None]:
    """Report a failure of a cleanup step on stderr instead of raising it."""
    try:
        yield
    except Exception as exc:
        with contextlib.suppress(OSError, ValueError):
            print(f"warning: cleanup: {step} failed: {exc!r}", file=sys.stderr, flush=True)


def kill_process_tree(proc: subprocess.Popen[str]) -> str:
    """Kill `proc` and every process it started, and wait for `proc`.

    A step that fails is reported and does not stop the next one. Returns a
    text that says what was killed: without taskkill or ps it is not the
    whole tree.
    """
    killed = "the process tree was killed"
    tree_killed = False
    if is_windows():
        with reported("taskkill"):
            result = subprocess.run(
                ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            tree_killed = result.returncode == 0 or proc.poll() is not None
        if not tree_killed:
            killed = "only the launched process was killed (taskkill failed); its child processes may still run"
    else:
        with reported("ps"):
            for _attempt in range(10):  # again for processes started in the meantime
                tree = process_tree(proc.pid)
                for pid in tree:
                    try:
                        os.kill(pid, signal.SIGKILL)
                    except (ProcessLookupError, PermissionError):
                        pass
                proc.poll()
                if not tree:
                    break
                time.sleep(0.2)
            tree_killed = proc.poll() is not None
        if not tree_killed:  # for example at the process limit, where ps cannot start
            killed = "only the tool's process group was killed (ps failed); other child processes may still run"
            with reported("killpg"), contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)
    if proc.poll() is None:
        with reported("kill"):
            proc.kill()
    with reported("wait"):
        proc.wait(OUTPUT_GRACE_S)
        return killed
    return "the tool could not be killed and may still run"


def copy_output(proc: subprocess.Popen[str], log_file: Path, stdout_taken: threading.Lock) -> None:
    """Body of the reader thread: copy the tool's output to stdout and `log_file`.

    Whoever acquires `stdout_taken` closes `proc.stdout`: this thread once it
    runs, or run_tool if the thread never got that far. Closing it from
    another thread would block while a read is in progress.
    """
    assert proc.stdout is not None
    if not stdout_taken.acquire(blocking=False):
        return
    with proc.stdout, log_file.open("a", encoding="utf-8", newline="\n") as log:
        for line in proc.stdout:
            sys.stdout.write(line)
            log.write(line)
            log.flush()


def run_tool(command: list[str], cwd: Path, log_file: Path, timeout_s: float) -> ToolRun:
    """Run `command`, copying its output to stdout and `log_file`.

    `timeout_s` is the limit in seconds; 0 means no limit. The tool runs in
    its own session, so an interrupted script kills the tool itself.
    """

    def note(text: str) -> None:
        print(text, flush=True)
        with log_file.open("a", encoding="utf-8", newline="\n") as log:
            log.write(text + "\n")

    log_file.write_text("", encoding="utf-8")
    note("+ " + " ".join(command))
    try:
        proc = subprocess.Popen(
            command,
            cwd=cwd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            start_new_session=not is_windows(),
        )
    except OSError as exc:
        note(f"error: the tool could not be started: {exc}")
        return ToolRun(None, "not started")

    stdout_taken = threading.Lock()  # see copy_output; never released
    killed = ""  # what was killed at the time limit
    try:
        reader = threading.Thread(target=copy_output, args=(proc, log_file, stdout_taken), daemon=True)
        reader.start()
        try:
            proc.wait(timeout=timeout_s or None)
        except subprocess.TimeoutExpired:
            killed = kill_process_tree(proc)
        reader.join(OUTPUT_GRACE_S)
        if reader.is_alive():
            kill_process_tree(proc)
            reader.join(OUTPUT_GRACE_S)
    except BaseException:
        kill_process_tree(proc)
        if stdout_taken.acquire(blocking=False):  # the reader did not start
            with reported("closing stdout"):
                assert proc.stdout is not None
                proc.stdout.close()
        else:
            reader.join(OUTPUT_GRACE_S)
        raise
    sys.stdout.flush()
    if killed:
        note(f"error: timeout: still running after {timeout_s:g} s; {killed}")
        return ToolRun(None, "timeout")
    return ToolRun(proc.returncode)


def exit_on_termination() -> None:
    """Turn SIGTERM and SIGHUP into SystemExit, so that run_tool kills its tool."""

    def handler(signum: int, _frame: object) -> None:
        raise SystemExit(128 + signum)

    for name in ("SIGTERM", "SIGHUP"):
        signum = getattr(signal, name, None)
        if signum is not None and signal.getsignal(signum) == signal.SIG_DFL:
            signal.signal(signum, handler)


def log_tail(log_file: Path, lines: int) -> list[str]:
    """The last non-empty `lines` lines of a log file."""
    try:
        text = log_file.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    return [line.rstrip() for line in text.splitlines() if line.strip()][-lines:]
