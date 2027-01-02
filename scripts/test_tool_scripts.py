#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Tests of run_synth_reports.py, run_questa_tests.py and run_ghdl_tests.py with fake tools.

No vendor tool or license is needed. Run, with unclosed files as errors:
python3 -W error::ResourceWarning -X dev scripts/test_tool_scripts.py
Temporary files go to a folder under build/ that is removed at the end.
"""

from __future__ import annotations

import contextlib
import csv
import gc
import io
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import warnings
from collections.abc import Iterator
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True  # keep scripts/ free of __pycache__
sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_ghdl_tests as ghdl  # noqa: E402
import run_questa_tests as questa  # noqa: E402
import run_synth_reports as synth  # noqa: E402
import tool_process  # noqa: E402

TOP = "lm_math_fpu_to_fpu"
TOOL_OPTIONS = {
    "vivado": "--vivado",
    "quartus": "--quartus-sh",
    "diamond": "--diamondc",
    "libero": "--libero",
}

# Reports per tool: path in the tool's work directory and text. {n} is the
# LUT count, so that an old report and a new one can be told apart.
UTILIZATION = {
    "vivado": (
        "utilization.rpt",
        "| Slice LUTs* | {n} |\n| Slice Registers | 2 |\n| DSPs | 3 |\n| Block RAM Tile | 4 |\n",
    ),
    "quartus": (
        f"{TOP}.fit.summary",
        "Logic utilization (in ALMs) : {n} / 32,070\nTotal registers : 2\n"
        "Total DSP Blocks : 3 / 87\nTotal block memory bits : 4 / 4,065,280\n",
    ),
    "diamond": (
        f"impl1/{TOP}_impl1.mrp",
        "   Number of LUT4s:  {n} out of 24288\n   Number of registers:  2 out of 24879\n"
        "   MULT18X18D  3\n   Number of block RAMs:  4 out of 56\n",
    ),
    "libero": (
        f"project/designer/{TOP}/{TOP}_compile_netlist_resources.rpt",
        "| 4LUT | {n} |\n| DFF | 2 |\n| Math | 3 |\n| LSRAM | 4 |\n| uSRAM | 0 |\n",
    ),
}


def vivado_timing(wns: str, period: str = "10.000") -> str:
    """The parts of a Vivado timing summary report that hold the setup result."""
    return (
        "| Design Timing Summary\n| ---------------------\n\n"
        "    WNS(ns)      TNS(ns)  TNS Failing Endpoints     WPWS(ns)     TPWS(ns)  \n"
        "    -------      -------  ---------------------     --------     --------  \n"
        f"     {wns}        0.000                      0        0.020        0.000  \n\n\n"
        "| Clock Summary\n| -------------\n\n"
        "Clock  Waveform(ns)       Period(ns)      Frequency(MHz)\n"
        "-----  ------------       ----------      --------------\n"
        f"clk_i  {{0.000 5.000}}      {period}          100.000         \n\n"
    )


def quartus_table(title: str, columns: tuple[str, ...], *rows: tuple[str, ...]) -> str:
    if not rows:
        return f"---\n; {title} ;\n---\nNo paths to report.\n\n\n"
    lines = ["+---+", f"; {title}   ;", "+---+", "; " + " ; ".join(columns) + " ;", "+---+"]
    return "\n".join(lines + ["; " + " ; ".join(row) + " ;" for row in rows] + ["+---+", "", "", ""])


def quartus_timing(*corners: tuple[str, str, str, str]) -> str:
    """A Quartus .sta.rpt. Corner: name, setup slack, Fmax, restricted Fmax ("" for no Fmax table).

    The hold, recovery, removal and pulse width slacks are all smaller than
    any setup slack used in these tests.
    """
    slack = ("Clock", "Slack", "End Point TNS")
    text = "; Table of Contents ;\n" + "".join(f" 1. {corner[0]} Model Setup Summary\n" for corner in corners)
    for name, setup, fmax, restricted in corners:
        if fmax:
            row = (f"{fmax} MHz", f"{restricted} MHz", "clk_i", "")
            text += quartus_table(f"{name} Model Fmax Summary", ("Fmax", "Restricted Fmax", "Clock Name", "Note"), row)
        text += quartus_table(f"{name} Model Setup Summary", slack, *([("clk_i", setup, "0.000")] if setup else []))
        for check in ("Hold", "Recovery", "Removal", "Minimum Pulse Width"):
            text += quartus_table(f"{name} Model {check} Summary", slack, ("clk_i", "-99.000", "0.000"))
    return text


TIMING = {
    "vivado": ("timing.rpt", vivado_timing("1.000")),
    "quartus": (f"{TOP}.sta.rpt", quartus_timing(("Slow 1100mV 85C", "1.900", "123.45", "123.45"))),
    "diamond": (
        f"impl1/{TOP}_impl1.twr",
        "meets requirements by 1.000ns\n111.111MHz is the maximum frequency\n",
    ),
    "libero": (
        f"project/designer/{TOP}/{TOP}_max_timing_multi_corner.xml",
        "<cell>clk_i</cell><cell>10.000</cell><cell>100.000</cell><cell>1.000</cell>",
    ),
}
# Fmax and WNS columns expected from TIMING.
TIMING_RESULT = {
    "vivado": ("111.11", "1.00"),
    "quartus": ("123.45", "1.90"),
    "diamond": ("111.11", "1.00"),
    "libero": ("111.11", "1.00"),
}


def write_reports(work_dir: Path, tool: str, luts: int) -> None:
    for name, text in (UTILIZATION[tool], TIMING[tool]):
        path = work_dir / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text.replace("{n}", str(luts)), encoding="utf-8")


def fake_tool(folder: Path, name: str, code: str) -> Path:
    """An executable that runs the Python text `code` in the folder it is started in."""
    body = folder / f"{name}_body.py"
    body.write_text(code, encoding="utf-8")
    if os.name == "nt":
        launcher = folder / f"{name}.bat"
        launcher.write_text(f'@"{sys.executable}" "{body}" %*\n', encoding="utf-8")
    else:
        launcher = folder / name
        launcher.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{body}" "$@"\n', encoding="utf-8")
        launcher.chmod(0o755)
    return launcher


def writer_code(tool: str, luts: int, timing: str | None = None) -> str:
    """Body of a fake tool that writes its reports; `timing` replaces the timing report's text."""
    return (
        "import sys\nfrom pathlib import Path\nsys.dont_write_bytecode = True\n"
        f"sys.path.insert(0, {str(Path(__file__).resolve().parent)!r})\n"
        "import test_tool_scripts as tests\n"
        f"tests.write_reports(Path.cwd(), {tool!r}, luts={luts})\n"
        + (f"Path({TIMING[tool][0]!r}).write_text({timing!r}, encoding='utf-8')\n" if timing is not None else "")
    )


class ToolScriptTest(unittest.TestCase):
    def setUp(self) -> None:
        # An error raised while an object is deleted (an unclosed file, with
        # -W error::ResourceWarning) does not fail a test by itself.
        ignored: list[str] = []
        hook = mock.patch.object(sys, "unraisablehook", lambda args: ignored.append(repr(args.exc_value)))
        hook.start()
        self.addCleanup(hook.stop)
        self.addCleanup(lambda: (gc.collect(), self.assertEqual(ignored, [])))
        build = synth.ROOT / "build"
        build.mkdir(exist_ok=True)
        folder = tempfile.TemporaryDirectory(prefix="script_tests_", dir=build)
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)


class SynthTest(ToolScriptTest):
    """Runs run_synth_reports.py on a fake tool, for one module."""

    def run_synth(self, tool: str, launcher: Path, *options: str) -> tuple[int, dict[str, str], Path]:
        output = self.folder / f"out_{tool}"
        work_dir = synth.tool_work_dir(output, tool, TOP)
        write_reports(work_dir, tool, luts=111)
        # The old reports alone would give a complete row.
        self.assertEqual(synth.parse_utilization(tool, work_dir)["lut"], "111")
        self.assertEqual(
            set(synth.UTIL_REPORTS[tool][1]) - set(synth.parse_utilization(tool, work_dir)), set()
        )
        result = subprocess.run(
            [
                sys.executable,
                str(Path(synth.__file__)),
                *("--tools", tool, TOOL_OPTIONS[tool], str(launcher)),
                *("--module", TOP, "--output-dir", str(output), *options),
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        with (output / "synthesis_summary.csv").open(encoding="utf-8", newline="") as handle:
            rows = list(csv.DictReader(handle))
        self.assertEqual(len(rows), 1, result.stdout)
        self.stdout = result.stdout
        return result.returncode, rows[0], work_dir


class OldReports(SynthTest):
    def test_tool_that_writes_nothing_never_passes(self) -> None:
        launcher = fake_tool(self.folder, "silent", "raise SystemExit(0)\n")
        for tool in TOOL_OPTIONS:
            for options in (("--keep-build",), ()):
                with self.subTest(tool=tool, options=options):
                    returncode, row, _work_dir = self.run_synth(tool, launcher, *options)
                    self.assertEqual(row["status"], "fail(no report)")
                    self.assertEqual(returncode, 1)
                    for column in ("fmax_mhz", "wns_ns", "lut", "reg", "dsp", "ram"):
                        self.assertEqual(row[column], "", column)

    def test_new_report_is_read_with_keep_build(self) -> None:
        for tool in TOOL_OPTIONS:
            with self.subTest(tool=tool):
                launcher = fake_tool(self.folder, f"writer_{tool}", writer_code(tool, luts=222))
                returncode, row, _work_dir = self.run_synth(tool, launcher, "--keep-build")
                self.assertEqual((row["status"], row["lut"]), ("pass", "222"))
                self.assertEqual((row["fmax_mhz"], row["wns_ns"]), TIMING_RESULT[tool])
                self.assertEqual(returncode, 0)

    def test_other_files_are_kept(self) -> None:
        launcher = fake_tool(self.folder, "silent", "raise SystemExit(0)\n")
        output = self.folder / "out_vivado"
        other_module = synth.tool_work_dir(output, "vivado", "lm_math_fpu_prod")
        write_reports(other_module, "vivado", luts=111)
        note = synth.tool_work_dir(output, "vivado", TOP) / "note.txt"
        note.parent.mkdir(parents=True)
        note.write_text("keep\n", encoding="utf-8")
        self.run_synth("vivado", launcher, "--keep-build")
        self.assertTrue(note.is_file())
        self.assertTrue((other_module / UTILIZATION["vivado"][0]).is_file())


class Timing(SynthTest):
    def run_with_timing(self, tool: str, timing: str, extra: str = "") -> tuple[int, dict[str, str]]:
        launcher = fake_tool(self.folder, f"timing_{tool}", writer_code(tool, 222, timing) + extra)
        returncode, row, _work_dir = self.run_synth(tool, launcher)
        return returncode, row

    def test_quartus_worst_corner(self) -> None:
        # The worst setup slack is in the second corner, the worst Fmax in the
        # third one, where only the restricted value is the smallest.
        timing = quartus_timing(
            ("Slow 1100mV 85C", "4.089", "169.18", "169.18"),
            ("Slow 1100mV 0C", "3.955", "166.00", "166.00"),
            ("Slow 1100mV -40C", "4.000", "168.00", "165.43"),
            ("Fast 1100mV 0C", "6.741", "", ""),
        )
        # Quartus also writes the slacks to a summary, first corner first.
        summary = "Type  : Slow 1100mV 85C Model Setup 'clk_i'\nSlack : 4.089\nTNS   : 0.000\n"
        extra = f"Path({TOP + '.sta.summary'!r}).write_text({summary!r}, encoding='utf-8')\n"
        returncode, row = self.run_with_timing("quartus", timing, extra)
        self.assertEqual((row["status"], row["fmax_mhz"], row["wns_ns"]), ("pass", "165.43", "3.96"))
        self.assertEqual(returncode, 0)

    def test_quartus_worst_setup_in_a_fast_corner_and_negative(self) -> None:
        timing = quartus_timing(
            ("Slow 1100mV 85C", "0.100", "101.01", "101.01"), ("Fast 1100mV 0C", "-0.250", "", "")
        )
        _returncode, row = self.run_with_timing("quartus", timing)
        self.assertEqual((row["fmax_mhz"], row["wns_ns"]), ("101.01", "-0.25"))

    def test_row_without_setup_timing_fails(self) -> None:
        no_setup = quartus_timing(("Slow 1100mV 85C", "", "", ""), ("Fast 1100mV 0C", "", "", ""))
        for tool, timing in (("quartus", no_setup), ("vivado", vivado_timing("   NA"))):
            with self.subTest(tool=tool):
                returncode, row = self.run_with_timing(tool, timing)
                self.assertEqual((row["status"], row["fmax_mhz"], row["wns_ns"]), ("fail(no timing)", "", ""))
                self.assertEqual(returncode, 1)

    def test_only_the_named_report_is_read(self) -> None:
        noise = "\n".join(
            ["Fmax 999 MHz", "slack : 77.000", "WNS(ns): 77.000", "LM_SYNTH_METRIC WNS_NS=77.000"]
        )
        extra = (
            f"noise = {noise!r}\nprint(noise)\n"
            "for name in ('aaa.rpt', 'zzz.log', 'other.sta.rpt', 'sub/timing.rpt'):\n"
            "    Path(name).parent.mkdir(exist_ok=True)\n"
            "    Path(name).write_text(noise, encoding='utf-8')\n"
        )
        for tool in TOOL_OPTIONS:
            with self.subTest(tool=tool):
                _returncode, row = self.run_with_timing(tool, TIMING[tool][1], extra)
                self.assertEqual((row["status"], row["fmax_mhz"], row["wns_ns"]), ("pass", *TIMING_RESULT[tool]))

    def test_vivado_negative_slack_and_period_from_the_report(self) -> None:
        _returncode, row = self.run_with_timing("vivado", vivado_timing("-1.000", period="4.000"))
        self.assertEqual((row["fmax_mhz"], row["wns_ns"]), ("200.00", "-1.00"))


class LogFiles(SynthTest):
    # A tool that writes its own log in the folder it runs in, or at -log, as
    # Vivado does, and other lines on stdout at the same time.
    LOGGING_TOOL = (
        "import sys\n"
        "name = sys.argv[sys.argv.index('-log') + 1] if '-log' in sys.argv else 'vivado.log'\n"
        "with open(name, 'w', encoding='utf-8') as log:\n"
        "    for number in range(200):\n"
        "        print(f'tool log line {number}', file=log, flush=True)\n"
        "        print(f'stdout line {number}', flush=True)\n"
    )

    def test_tool_log_and_captured_output_are_separate(self) -> None:
        for tool in TOOL_OPTIONS:
            with self.subTest(tool=tool):
                code = self.LOGGING_TOOL.replace("vivado.log", f"{tool}.log")
                _returncode, _row, work_dir = self.run_synth(tool, fake_tool(self.folder, f"log_{tool}", code))
                tool_log = (work_dir / f"{tool}.log").read_text(encoding="utf-8").splitlines()
                self.assertEqual(tool_log, [f"tool log line {number}" for number in range(200)])
                captured = (work_dir / f"{tool}_stdout.log").read_text(encoding="utf-8").splitlines()
                self.assertEqual(captured[1:], [f"stdout line {number}" for number in range(200)])

    def test_vivado_log_and_journal_are_in_the_work_directory(self) -> None:
        launcher = fake_tool(self.folder, "arguments", "import sys\nprint('arguments', sys.argv[1:])\n")
        _returncode, _row, work_dir = self.run_synth("vivado", launcher)
        for option, name in (("-log", "vivado.log"), ("-journal", "vivado.jou")):
            self.assertIn(f"{option!r}, {str(work_dir / name)!r}", self.stdout)

    def test_failure_message_names_the_right_file(self) -> None:
        tool_error = self.LOGGING_TOOL + "raise SystemExit(3)\n"
        sleeper = self.LOGGING_TOOL + "import time\ntime.sleep(60)\n"
        for name, code, status, last_line, log_name in (
            ("error", tool_error, "fail(3)", "tool log line 199", "vivado.log"),
            ("silent", "raise SystemExit(3)\n", "fail(3)", "", "vivado_stdout.log"),
            ("sleeper", sleeper, "fail(timeout)", "error: timeout: still running after 3 s", "vivado_stdout.log"),
        ):
            with self.subTest(case=name):
                launcher = fake_tool(self.folder, name, code)
                _returncode, row, work_dir = self.run_synth("vivado", launcher, "--timeout", "3", "--keep-build")
                self.assertEqual(row["status"], status)
                failure = self.stdout[self.stdout.index("FAILED vivado") :]
                self.assertIn(f"  log: {work_dir / log_name}\n", failure)
                self.assertIn(f"  | {last_line}" if last_line else "  | + ", failure)


class ToolOutputStream(ToolScriptTest):
    """run_tool closes the tool's output, however the run ends."""

    def check_closed(self, code: str, timeout_s: float = 60, interrupt: bool = False) -> tool_process.ToolRun | None:
        started: list[subprocess.Popen[str]] = []

        class RecordedPopen(subprocess.Popen):  # type: ignore[type-arg]
            def __init__(self, command: list[str], *args: object, **kwargs: object) -> None:
                super().__init__(command, *args, **kwargs)  # type: ignore[arg-type]
                if command[0] == launcher:
                    started.append(self)

            def wait(self, timeout: float | None = None) -> int:
                if interrupt and self in started and not self.interrupted:
                    self.interrupted = True
                    raise KeyboardInterrupt
                return super().wait(timeout)

            interrupted = False

        launcher = str(fake_tool(self.folder, "tool", code))
        run = None
        with (
            warnings.catch_warnings(record=True) as caught,
            mock.patch.object(subprocess, "Popen", RecordedPopen),
            contextlib.redirect_stdout(io.StringIO()),
            self.assertRaises(KeyboardInterrupt) if interrupt else contextlib.nullcontext(),
        ):
            warnings.simplefilter("always")
            run = tool_process.run_tool([launcher], self.folder, self.folder / "out.log", timeout_s)
        self.assertEqual(len(started), 1)
        self.assertTrue(started[0].stdout is not None and started[0].stdout.closed, "stdout is still open")
        self.assertIsNotNone(started[0].returncode, "the process was not waited for")
        self.assertEqual([str(item.message) for item in caught if item.category is ResourceWarning], [])
        return run

    def test_normal_exit(self) -> None:
        self.assertEqual(self.check_closed("print('done')\n"), tool_process.ToolRun(0))

    def test_timeout_with_a_child_process(self) -> None:
        code = (
            "import subprocess, sys, time\n"
            "subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'])\ntime.sleep(60)\n"
        )
        self.assertEqual(self.check_closed(code, timeout_s=2), tool_process.ToolRun(None, "timeout"))

    def test_exception(self) -> None:
        self.check_closed("import time\ntime.sleep(60)\n", interrupt=True)

    def test_reader_start_failure(self) -> None:
        no_thread = RuntimeError("can't start new thread")
        self.check_start_failure("no_reader", no_thread)
        self.check_start_failure("reader_running", KeyboardInterrupt(), reader_runs=True)
        if os.name != "nt":  # without taskkill, Windows cannot kill the child process
            self.check_start_failure("no_reader_no_ps", no_thread, ps_runs=False)

    @staticmethod
    def resource_warnings(caught: list[warnings.WarningMessage]) -> list[str]:
        """The ResourceWarnings in `caught`, with those of objects that are no longer used.

        What was left open gives its warning when it is deleted. The first
        pass deletes the process; its warning, and on POSIX a list in
        subprocess, keep its stdout until the second pass.
        """
        messages: list[str] = []
        for _pass in range(2):
            gc.collect()
            messages += [str(item.message) for item in caught if item.category is ResourceWarning]
            caught.clear()
            (getattr(subprocess, "_active", None) or []).clear()
        return messages

    def check_start_failure(
        self, name: str, error: BaseException, reader_runs: bool = False, ps_runs: bool = True
    ) -> None:
        """Make Thread.start raise `error` once the tool and its child process run."""
        folder = self.folder / name
        folder.mkdir()
        # Each process appends to its own file for about 10 s, which shows on
        # every platform whether it is still running.
        beats = [folder / "tool.beat", folder / "child.beat"]
        beat = (
            "import sys, time\n"
            "for _ in range(200):\n"
            "    with open(sys.argv[-1], 'a', encoding='utf-8') as file:\n"
            "        file.write('x')\n"
            "    time.sleep(0.05)\n"
        )
        code = (
            "import subprocess, sys\n"
            f"subprocess.Popen([sys.executable, '-c', {beat!r}, {str(beats[1])!r}])\n"
            f"sys.argv.append({str(beats[0])!r})\n{beat}"
        )
        launcher = str(fake_tool(folder, "tool", code))
        started: list[subprocess.Popen[str]] = []
        readers: list[threading.Thread] = []
        real_popen, real_start = subprocess.Popen, threading.Thread.start

        def recorded_popen(command: list[str], *args: object, **kwargs: object) -> subprocess.Popen[str]:
            proc = real_popen(command, *args, **kwargs)  # type: ignore[call-overload]
            if command[0] == launcher:
                started.append(proc)
            return proc

        def failing_start(thread: threading.Thread) -> None:
            limit = time.monotonic() + 30
            while not all(path.exists() for path in beats) and time.monotonic() < limit:
                time.sleep(0.05)
            if reader_runs:
                real_start(thread)
                readers.append(thread)
            raise error

        no_process = mock.patch.object(subprocess, "run", side_effect=BlockingIOError("no new process"))
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            with (
                mock.patch.object(subprocess, "Popen", recorded_popen),
                mock.patch.object(threading.Thread, "start", failing_start),
                contextlib.nullcontext() if ps_runs else no_process,
                contextlib.redirect_stdout(io.StringIO()),
                contextlib.redirect_stderr(io.StringIO()),
                self.assertRaises(type(error)) as raised,
            ):
                tool_process.run_tool([launcher], folder, folder / "out.log", 60)
            sizes = [path.stat().st_size for path in beats]
            time.sleep(0.5)
            running = [path.stem for path, size in zip(beats, sizes) if path.stat().st_size != size]
            self.assertEqual(len(started), 1)
            waited_for = started[0].returncode is not None
            closed = started[0].stdout is not None and started[0].stdout.closed
            started.clear()
            for reader in readers:
                reader.join(30)  # a reader that still runs would give its warnings in a later test
            messages = self.resource_warnings(caught)
        with self.subTest(case=name, check="the exception propagates"):
            self.assertIs(raised.exception, error)
        with self.subTest(case=name, check="no process is left"):
            self.assertEqual(running, [])
        with self.subTest(case=name, check="the tool was waited for"):
            self.assertTrue(waited_for)
        with self.subTest(case=name, check="stdout is closed"):
            self.assertTrue(closed)
        with self.subTest(case=name, check="no ResourceWarning"):
            self.assertEqual(messages, [])

    # The branches of kill_process_tree to test: that of this platform, and
    # that of Windows, which works everywhere when taskkill is not started.
    WINDOWS_BRANCH = sorted({os.name == "nt", True})
    SLEEPER = (sys.executable, "-c", "import time; time.sleep(8)")

    @contextlib.contextmanager
    def no_kill_command(self, windows: bool) -> Iterator[list[subprocess.Popen[str]]]:
        """taskkill and ps cannot be started. Gives the list of the started tools."""
        started: list[subprocess.Popen[str]] = []
        real_popen = subprocess.Popen

        def recorded_popen(*args: object, **kwargs: object) -> subprocess.Popen[str]:
            started.append(real_popen(*args, **kwargs))  # type: ignore[call-overload]
            return started[-1]

        with (
            mock.patch.object(tool_process, "is_windows", return_value=windows),
            mock.patch.object(subprocess, "Popen", recorded_popen),
            mock.patch.object(subprocess, "run", side_effect=FileNotFoundError("no such command")),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            yield started

    def test_failed_cleanup_keeps_the_original_exception(self) -> None:
        for windows in self.WINDOWS_BRANCH:
            error = RuntimeError("can't start new thread")
            denied = PermissionError("access denied")
            stderr = io.StringIO()
            raised: BaseException | None = None
            real_wait = subprocess.Popen.wait
            with (
                mock.patch.object(subprocess.Popen, "kill", side_effect=denied),
                mock.patch.object(subprocess.Popen, "wait", autospec=True, side_effect=real_wait) as wait,
                mock.patch.object(os, "killpg", side_effect=denied, create=True),
                mock.patch.object(threading.Thread, "start", side_effect=error),
                mock.patch.object(tool_process, "OUTPUT_GRACE_S", 0.5),
                contextlib.redirect_stderr(stderr),
                self.no_kill_command(windows) as started,
            ):
                try:
                    tool_process.run_tool(list(self.SLEEPER), self.folder, self.folder / "out.log", 60)
                except Exception as exc:
                    raised = exc.with_traceback(None)
            (proc,) = started
            assert proc.stdout is not None
            closed = proc.stdout.closed
            waits = wait.call_args_list
            proc.kill()
            proc.wait()
            proc.stdout.close()
            with self.subTest(windows=windows, check="the original exception propagates"):
                self.assertIs(raised, error)
            with self.subTest(windows=windows, check="stdout is closed"):
                self.assertTrue(closed)
            with self.subTest(windows=windows, check="a bounded wait was attempted"):
                self.assertEqual(waits, [mock.call(proc, 0.5)])
            with self.subTest(windows=windows, check="the failures are reported"):
                self.assertIn("PermissionError('access denied')", stderr.getvalue())
                self.assertIn("TimeoutExpired", stderr.getvalue())

    def test_timeout_without_the_kill_command(self) -> None:
        for windows in self.WINDOWS_BRANCH:
            log_file = self.folder / "out.log"
            with warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                with contextlib.redirect_stderr(io.StringIO()), self.no_kill_command(windows) as started:
                    run = tool_process.run_tool(list(self.SLEEPER), self.folder, log_file, 1)
                reaped = [proc.returncode is not None for proc in started]
                started.clear()
                messages = self.resource_warnings(caught)
            with self.subTest(windows=windows, check="result"):
                self.assertEqual(run, tool_process.ToolRun(None, "timeout"))
            with self.subTest(windows=windows, check="the process is reaped"):
                self.assertEqual(reaped, [True])
            with self.subTest(windows=windows, check="no ResourceWarning"):
                self.assertEqual(messages, [])
            with self.subTest(windows=windows, check="the message names the fallback"):
                killed = "launched process was killed (taskkill" if windows else "tool's process group was killed (ps"
                self.assertIn(f"after 1 s; only the {killed} failed)", log_file.read_text(encoding="utf-8"))


class TimeoutOption(ToolScriptTest):
    """--timeout, and its environment variable, in both scripts."""

    def run_script(self, script: str, value: str, from_environment: bool) -> tuple[int, str, bool]:
        """Exit code, output, and whether the tool was started."""
        started = self.folder / "started"
        started.unlink(missing_ok=True)
        launcher = str(fake_tool(self.folder, "tool", f"open({str(started)!r}, 'w').close()\n"))
        if script == "synth":
            variable = "LM_SYNTH_TIMEOUT"
            command = [sys.executable, str(Path(synth.__file__)), "--tools", "vivado", "--vivado", launcher]
            command += ["--module", TOP, "--output-dir", str(self.folder / "out")]
        else:
            variable = "LM_QUESTA_TIMEOUT"
            code = (
                "import sys\nfrom pathlib import Path\nsys.dont_write_bytecode = True\n"
                f"sys.path.insert(0, {str(Path(__file__).resolve().parent)!r})\n"
                "import run_questa_tests as questa\n"
                f"questa.BUILD = Path({str(self.folder / 'questasim')!r})\nraise SystemExit(questa.main())\n"
            )
            command = [sys.executable, "-c", code, "--vsim", launcher]
        environment = {name: text for name, text in os.environ.items() if name != variable}
        if from_environment:
            environment[variable] = value
        else:
            command.append(f"--timeout={value}")
        result = subprocess.run(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=environment,
            text=True,
            check=False,
        )
        return result.returncode, result.stdout, started.exists()

    def test_only_finite_values_from_zero_are_accepted(self) -> None:
        for script in ("synth", "questa"):
            for from_environment in (False, True):
                for value in ("nan", "inf", "-inf", "-1"):
                    with self.subTest(script=script, value=value, from_environment=from_environment):
                        returncode, output, started = self.run_script(script, value, from_environment)
                        self.assertEqual((returncode, started), (2, False), output)
                        self.assertIn("argument --timeout: must be a finite number of seconds", output)
                        self.assertIn(f"not '{value}'", output)
                for value in ("0", "120"):
                    with self.subTest(script=script, value=value, from_environment=from_environment):
                        returncode, output, started = self.run_script(script, value, from_environment)
                        self.assertTrue(started, output)
                        self.assertNotEqual(returncode, 2, output)
                        self.assertNotIn("error: timeout", output)


class WindowsLaunchers(ToolScriptTest):
    """An explicit tool path on Windows, where an extensionless file cannot be started."""

    def setUp(self) -> None:
        super().setUp()
        windows = mock.patch.object(synth, "HOST_PLATFORM", "windows")
        windows.start()
        self.addCleanup(windows.stop)

    def touch(self, name: str) -> Path:
        path = synth.abs_path(self.folder / name)
        path.parent.mkdir(exist_ok=True)
        path.touch()
        return path

    def test_launcher_next_to_the_explicit_path_is_found(self) -> None:
        for suffix in (".exe", ".bat", ".cmd"):
            for extensionless_exists in (False, True):
                with self.subTest(suffix=suffix, extensionless_exists=extensionless_exists):
                    folder = f"{suffix[1:]}_{extensionless_exists}"
                    launcher = self.touch(f"{folder}/vivado{suffix}")
                    if extensionless_exists:
                        self.touch(f"{folder}/vivado")
                    explicit = str(launcher.with_suffix(""))
                    self.assertEqual(synth.resolve_tool("vivado", explicit, ""), str(launcher))
                    self.assertEqual(synth.resolve_tool("vivado", str(launcher), ""), str(launcher))

    def test_no_launcher_is_a_clear_error(self) -> None:
        for name in ("missing/vivado", "shell_script/vivado"):
            with self.subTest(name=name):
                path = synth.abs_path(self.folder / name)
                if name.startswith("shell_script"):
                    self.touch(name)
                message = ""
                try:
                    synth.resolve_tool("vivado", str(path), "")
                except synth.ToolPathError as exc:
                    message = str(exc)
                self.assertIn(str(path), message)
                self.assertIn(".exe, .bat, .cmd", message)


def generic_lines(tool: str, work_dir: Path) -> list[str]:
    """The lines of the generated files that pass generics to the tool."""
    if tool == "diamond":
        text = (work_dir / "run_diamond.tcl").read_text(encoding="utf-8")
        return [line for line in text.splitlines() if "HDL_PARAM" in line]
    if tool == "libero":
        text = (work_dir / "run_libero.tcl").read_text(encoding="utf-8")
        lines = [line for line in text.splitlines() if line.startswith("configure_tool")]
        options = work_dir / "synplify_generics.tcl"
        return lines + (options.read_text(encoding="utf-8").splitlines() if options.exists() else [])
    raise ValueError(tool)


class GenericsOnDiamondAndLibero(SynthTest):
    """--generic on Diamond (Synplify flow) and Libero."""

    TOOLS = ("diamond", "libero")

    def libero_configure(self, work_dir: Path) -> str:
        options_file = synth.tcl_path(work_dir / "synplify_generics.tcl")
        return f"configure_tool -name {{SYNTHESIZE}} -params {{SYNPLIFY_TCL_FILE:{options_file}}}"

    def test_generics_reach_the_synthesis_options(self) -> None:
        started = "import sys\nPath('started.txt').write_text(repr(sys.argv[1:]), encoding='utf-8')\n"
        for tool in self.TOOLS:
            with self.subTest(tool=tool):
                launcher = fake_tool(self.folder, f"writer_{tool}", writer_code(tool, luts=222) + started)
                options = ("--generic", "g_din_exp=11", "--generic", "G_DIN_MANT=+52")
                returncode, row, work_dir = self.run_synth(tool, launcher, *options)
                self.assertEqual((returncode, row["status"], row["lut"]), (0, "pass", "222"), self.stdout)
                self.assertEqual(row["generics"], "g_din_exp=11;g_din_mant=52")
                self.assertTrue((work_dir / "started.txt").is_file())
                expected = {
                    "diamond": ["prj_impl option HDL_PARAM {g_din_exp=11 g_din_mant=52}"],
                    "libero": [
                        self.libero_configure(work_dir),
                        "set_option -hdl_param -set g_din_exp {11}",
                        "set_option -hdl_param -set g_din_mant {52}",
                    ],
                }[tool]
                self.assertEqual(generic_lines(tool, work_dir), expected)

    def test_generics_are_set_before_synthesis(self) -> None:
        generics = [synth.Generic("g_din_exp", "11", "integer")]
        for tool, setting, synthesis in (
            ("diamond", "prj_project new ", "prj_impl option HDL_PARAM "),
            ("diamond", "prj_impl option HDL_PARAM ", "prj_run Synthesis "),
            ("libero", "new_project ", "configure_tool "),
            ("libero", "configure_tool ", "run_tool -name {SYNTHESIZE}"),
        ):
            with self.subTest(tool=tool, setting=setting):
                script = synth.SCRIPT_WRITERS[tool](TOP, self.folder / tool, 10.0, generics)
                lines = script.read_text(encoding="utf-8").splitlines()
                first = [index for index, line in enumerate(lines) if line.startswith(setting)]
                second = [index for index, line in enumerate(lines) if line.startswith(synthesis)]
                self.assertEqual((len(first), len(second)), (1, 1), lines)
                self.assertLess(first[0], second[0], lines)

    def test_std_logic_and_boolean_are_vhdl_literals(self) -> None:
        generics = [
            synth.Generic("g_is_signed", "'0'", "std_logic"),
            synth.Generic("g_flag", "true", "boolean"),
            synth.Generic("g_other", "false", "boolean"),
            synth.Generic("g_width", "-3", "integer"),
        ]
        for tool in self.TOOLS:
            with self.subTest(tool=tool):
                work_dir = self.folder / tool
                synth.SCRIPT_WRITERS[tool](TOP, work_dir, 10.0, generics)
                expected = {
                    "diamond": ["prj_impl option HDL_PARAM {g_is_signed='0' g_flag=true g_other=false g_width=-3}"],
                    "libero": [
                        self.libero_configure(work_dir),
                        "set_option -hdl_param -set g_is_signed {'0'}",
                        "set_option -hdl_param -set g_flag {true}",
                        "set_option -hdl_param -set g_other {false}",
                        "set_option -hdl_param -set g_width {-3}",
                    ],
                }[tool]
                self.assertEqual(generic_lines(tool, work_dir), expected)

    def test_no_generic_adds_nothing(self) -> None:
        for tool in self.TOOLS:
            with self.subTest(tool=tool):
                work_dir = self.folder / tool
                script = synth.SCRIPT_WRITERS[tool](TOP, work_dir, 10.0, []).read_text(encoding="utf-8")
                self.assertEqual(generic_lines(tool, work_dir), [])
                self.assertNotIn("hdl_param", script.lower())
                self.assertFalse((work_dir / "synplify_generics.tcl").exists())

    def test_lse_setting_does_not_stop_libero(self) -> None:
        launcher = fake_tool(self.folder, "writer_libero", writer_code("libero", luts=222))
        with mock.patch.dict(os.environ, {"LM_SYNTH_DIAMOND_SYNTH": "lse"}):
            returncode, row, _work_dir = self.run_synth("libero", launcher, "--generic", "g_din_exp=11")
        self.assertEqual((returncode, row["status"]), (0, "pass"), self.stdout)


class GenericRejection(ToolScriptTest):
    """A --generic that cannot be applied stops the run before any tool starts."""

    def run_rejected(self, tools: str, *options: str, environment: dict[str, str] | None = None) -> str:
        """Run with a fake tool for each of `tools`; give stderr."""
        started = self.folder / "started"
        launcher = fake_tool(self.folder, "tool", f"open({str(started)!r}, 'w').close()\n")
        output = self.folder / "out"
        command = [sys.executable, str(Path(synth.__file__)), "--tools", tools]
        for tool in tools.split(","):
            command += [TOOL_OPTIONS[tool], str(launcher)]
        command += ["--module", TOP, "--output-dir", str(output), *options]
        result = subprocess.run(
            command,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            env={**os.environ, **(environment or {})},
            check=False,
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertFalse(started.exists(), "a tool was started")
        self.assertFalse(output.exists(), "a tool run was prepared")
        return result.stderr

    def test_bad_name_literal_or_value(self) -> None:
        for generic, message in (
            ("g_nope=1", f"{TOP} has no generic named g_nope"),
            ("g_din_exp=1.5", "unsupported literal"),
            ("g_din_exp=x", "unsupported literal"),
            ('g_din_exp="8"', "unsupported literal"),
            ("g_din_exp=true", "give an integer literal"),
            ("g_din_exp='1'", "give an integer literal"),
            ("g_din_exp=-1", "-1 is out of range"),
            ("g_din_exp", "expected NAME=VALUE"),
            ("1x=3", "invalid generic name"),
        ):
            for tools in ("diamond", "libero", "diamond,libero"):
                with self.subTest(generic=generic, tools=tools):
                    self.assertIn(message, self.run_rejected(tools, "--generic", generic))

    def test_same_generic_twice(self) -> None:
        for tools in ("diamond", "libero"):
            with self.subTest(tools=tools):
                stderr = self.run_rejected(tools, "--generic", "g_din_exp=11", "--generic", "G_DIN_EXP=12")
                self.assertIn("--generic g_din_exp is given more than once", stderr)

    def test_unsupported_type(self) -> None:
        # No entity has such a generic: the check is called directly.
        for gtype in ("string", "std_logic_vector(3 downto 0)", "real", "unsigned"):
            with self.subTest(gtype=gtype):
                with self.assertRaisesRegex(ValueError, "supports integer, natural, positive, std_logic and boolean"):
                    synth.check_generic_type(TOP, synth.parse_generic_literal("g_x", "1"), gtype)

    def test_std_logic_and_boolean_type_checks(self) -> None:
        for gtype, literal, message in (
            ("std_logic", "1", "give '0' or '1'"),
            ("std_logic", "true", "give '0' or '1'"),
            ("boolean", "'1'", "give true or false"),
            ("boolean", "1", "give true or false"),
        ):
            with self.subTest(gtype=gtype, literal=literal):
                with self.assertRaisesRegex(ValueError, re.escape(message)):
                    synth.check_generic_type(TOP, synth.parse_generic_literal("g_x", literal), gtype)

    def test_diamond_with_lse(self) -> None:
        for synthesis in ("lse", "LSE"):
            with self.subTest(synthesis=synthesis):
                stderr = self.run_rejected(
                    "diamond,libero", "--generic", "g_din_exp=11", environment={"LM_SYNTH_DIAMOND_SYNTH": synthesis}
                )
                self.assertIn(f"--generic on Diamond needs the Synplify flow, not {synthesis}", stderr)


def vhdl_integer_constants(*paths: Path) -> dict[str, int]:
    """Integer constants of VHDL packages, with a constant that names another one resolved."""
    raw: dict[str, str] = {}
    for path in paths:
        text = synth.strip_vhdl_comments(path.read_text(encoding="utf-8"))
        for name, value in re.findall(r"\bconstant\s+(\w+)\s*:\s*integer\s*:=\s*(\w+)\s*;", text, re.IGNORECASE):
            raw[name.upper()] = value
    values: dict[str, int] = {}
    for name in raw:
        value, seen = raw[name], {name}
        while not re.fullmatch(r"[0-9]+", value):
            if value.upper() in seen or value.upper() not in raw:
                break
            seen.add(value.upper())
            value = raw[value.upper()]
        if re.fullmatch(r"[0-9]+", value):
            values[name] = int(value)
    return values


class DefaultGenerics(ToolScriptTest):
    """SYNTH_DEFAULT_GENERICS: the values for generics without a default."""

    # The constant each table entry stands for. A core that starts to support
    # C_LM_FLOAT_ROUND_EVEN switches its entry here and in the table.
    EXPECTED = {
        "lm_math_fpu_rounding": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
        "lm_math_fpu_sum": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
        "lm_math_fpu_prod": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
        "lm_math_fpu_div": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
        "lm_math_fpu_div2": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
        "lm_math_fpu_mult_cmplx": {"g_round_mode": "C_LM_FLOAT_ROUND_AWAY"},
    }

    def run_script(self, *options: str, environment: dict[str, str] | None = None) -> tuple[subprocess.CompletedProcess[str], Path, Path]:
        started = self.folder / "started"
        launcher = fake_tool(self.folder, "tool", f"open({str(started)!r}, 'w').close()\n")
        output = self.folder / "out"
        result = subprocess.run(
            [sys.executable, str(Path(synth.__file__)), *options, "--output-dir", str(output)]
            + [item for tool in ("vivado", "quartus", "diamond", "libero") for item in (TOOL_OPTIONS[tool], str(launcher))],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            env={**os.environ, **(environment or {})},
            check=False,
        )
        return result, output, started

    def summary_generics(self, output: Path) -> dict[tuple[str, str], str]:
        with (output / "synthesis_summary.csv").open(encoding="utf-8", newline="") as handle:
            return {(row["tool"], row["module"]): row["generics"] for row in csv.DictReader(handle)}

    def test_table_matches_the_package_constants(self) -> None:
        constants = vhdl_integer_constants(
            synth.ROOT / "src" / "lm_math_float_internal_pkg.vhd", synth.ROOT / "src" / "lm_math_float_pkg.vhd"
        )
        modes = {name: value for name, value in constants.items() if name.startswith("C_LM_FLOAT_")}
        self.assertEqual(len(modes), 5, constants)
        self.assertEqual(
            {top: set(entries) for top, entries in synth.SYNTH_DEFAULT_GENERICS.items()},
            {top: set(entries) for top, entries in self.EXPECTED.items()},
        )
        for top, entries in self.EXPECTED.items():
            for name, constant in entries.items():
                with self.subTest(module=top, generic=name):
                    self.assertEqual(int(synth.SYNTH_DEFAULT_GENERICS[top][name]), modes[constant])

    def test_every_generic_without_a_default_gets_a_value(self) -> None:
        for top in synth.SYNTH_TOPS:
            with self.subTest(module=top):
                chosen = synth.module_generics([], [top])[top]
                names = {generic.name for generic in chosen}
                self.assertLessEqual(set(synth.generics_without_default(top)), names)
                self.assertEqual(names, set(synth.SYNTH_DEFAULT_GENERICS.get(top, {})))

    def test_round_mode_cores_have_no_default(self) -> None:
        for top in self.EXPECTED:
            with self.subTest(module=top):
                self.assertIn("g_round_mode", synth.generics_without_default(top))

    def test_table_per_module_and_override(self) -> None:
        result, output, started = self.run_script(
            "--tools", "vivado,quartus", "--emit-only", "--module", "lm_math_fpu_rounding,lm_math_fpu_sqrt"
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(started.exists())
        generics = self.summary_generics(output)
        for tool in ("vivado", "quartus"):
            self.assertEqual(generics[(tool, "lm_math_fpu_rounding")], "g_round_mode=108")
            self.assertEqual(generics[(tool, "lm_math_fpu_sqrt")], "")
        vivado = (synth.tool_work_dir(output, "vivado", "lm_math_fpu_rounding") / "run_vivado.tcl").read_text(encoding="utf-8")
        self.assertIn("-generic {g_round_mode=108}", vivado)
        sqrt = (synth.tool_work_dir(output, "vivado", "lm_math_fpu_sqrt") / "run_vivado.tcl").read_text(encoding="utf-8")
        self.assertNotIn("-generic", sqrt)

        result, output, _ = self.run_script(
            "--tools", "vivado", "--emit-only", "--module", "lm_math_fpu_rounding,lm_math_fpu_sum",
            "--generic", "g_round_mode=102",
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        generics = self.summary_generics(output)
        self.assertEqual(generics[("vivado", "lm_math_fpu_rounding")], "g_round_mode=102")
        self.assertEqual(generics[("vivado", "lm_math_fpu_sum")], "g_round_mode=102")
        self.assertIn("--generic: g_round_mode=102", (output / "synthesis_summary.md").read_text(encoding="utf-8"))

    def test_vivado_evaluates_assertions(self) -> None:
        script = synth.vivado_script("lm_math_fpu_sum", self.folder / "vivado", 10.0, []).read_text(encoding="utf-8")
        lines = [line for line in script.splitlines() if line.startswith("synth_design ")]
        self.assertEqual(len(lines), 1, script)
        self.assertIn(" -assert", lines[0])

    def test_missing_value_stops_the_run(self) -> None:
        with mock.patch.dict(synth.SYNTH_DEFAULT_GENERICS, clear=True):
            with self.assertRaisesRegex(ValueError, r"lm_math_fpu_sum: generic g_round_mode has no default and no value"):
                synth.module_generics([], ["lm_math_fpu_sqrt", "lm_math_fpu_sum"])
            override = [synth.parse_generic_literal("g_round_mode", "103")]
            self.assertEqual(synth.module_generics(override, ["lm_math_fpu_sum"])["lm_math_fpu_sum"], override)

    def test_table_entry_is_checked_against_the_entity(self) -> None:
        for entry, message in (({"g_nope": "1"}, "has no generic named g_nope"), ({"g_round_mode": "true"}, "give an integer literal")):
            with self.subTest(entry=entry):
                with mock.patch.dict(synth.SYNTH_DEFAULT_GENERICS, {"lm_math_fpu_sum": entry}):
                    with self.assertRaisesRegex(ValueError, message):
                        synth.module_generics([], ["lm_math_fpu_sum"])

    def test_diamond_lse_refuses_round_mode_cores_only(self) -> None:
        lse = {"LM_SYNTH_DIAMOND_SYNTH": "lse"}
        result, output, started = self.run_script("--tools", "diamond", "--module", "lm_math_fpu_sum", environment=lse)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("a generic without a default (SYNTH_DEFAULT_GENERICS) on Diamond needs the Synplify flow, not lse", result.stderr)
        self.assertIn("lm_math_fpu_sum: g_round_mode=108", result.stderr)
        self.assertFalse(started.exists())
        self.assertFalse(output.exists())
        result, output, _ = self.run_script("--tools", "diamond", "--emit-only", "--module", "lm_math_fpu_sqrt", environment=lse)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.summary_generics(output), {("diamond", "lm_math_fpu_sqrt"): ""})


def vcom_lines(name: str, error: str = "") -> list[str]:
    """What vcom prints for one file, as QuestaSim copies it to stdout."""
    lines = [f"# vcom -2008 -work work /some where/{name} ", "# ** Note: (vcom-220) 'modelsim.ini' is used."]
    if error:
        lines.append(f"# ** Error: /some where/{name}(12): {error}")
    lines.append(f"# Errors: {1 if error else 0}, Warnings: 0")
    if error:
        lines.append("# ** Error: /tools/questa/linux_x86_64/vcom failed.")
    return lines


class QuestaRuns(ToolScriptTest):
    def run_questa(
        self,
        labels: list[str],
        failing: str = "",
        extra: dict[str, list[str]] | None = None,
        library: list[str] | None = None,
        end: list[str] | None = None,
        prefixed: bool = False,
    ) -> tuple[int, str]:
        """Run the script on a fake vsim.

        `extra` gives lines to print before the TEST PASSED of a run,
        `library` the lines of the library compilation before the first run
        and `end` the lines after the last run. With `prefixed`, the lines
        that run_all.do prints with puts start with "# " too.
        """
        lines = list(library or vcom_lines("lm_math_float_pkg.vhd"))
        for label in labels:
            lines += [f"== Running {label}", *(extra or {}).get(label, vcom_lines(label.split()[0] + ".vhd"))]
            lines.append("# ** Failure: TEST FAILED" if label == failing else "# ** Note: TEST PASSED: 1 checks")
        lines += end or []
        if prefixed:
            lines = [line if line.startswith("#") else f"# {line}" for line in lines]
        launcher = fake_tool(self.folder, "vsim", f"print({chr(10).join(lines)!r})\n")
        stdout = io.StringIO()
        with (
            mock.patch.object(questa, "BUILD", self.folder / "questasim"),
            mock.patch.object(sys, "argv", ["run_questa_tests.py", "--vsim", str(launcher)]),
            contextlib.redirect_stdout(stdout),
        ):
            returncode = questa.main()
        return returncode, stdout.getvalue()

    def test_each_run_once_passes(self) -> None:
        returncode, output = self.run_questa(questa.expected_runs())
        self.assertEqual(returncode, 0, output)

    def test_failed_run_fails(self) -> None:
        runs = questa.expected_runs()
        returncode, output = self.run_questa(runs, failing=runs[0])
        self.assertEqual(returncode, 1, output)

    def test_duplicate_run_fails_and_is_named(self) -> None:
        runs = questa.expected_runs()
        for label in (runs[0], runs[-1]):  # a default run and a generic run
            with self.subTest(label=label):
                returncode, output = self.run_questa(runs + [label])
                self.assertEqual(returncode, 1, output)
                self.assertIn(f"  - {label}: run 2 times, expected once", output)

    def test_testbench_compile_error_fails_despite_test_passed(self) -> None:
        runs = questa.expected_runs()
        for label in (runs[0], runs[-1]):
            with self.subTest(label=label):
                name = label.split()[0] + ".vhd"
                returncode, output = self.run_questa(runs, extra={label: vcom_lines(name, "syntax error")})
                self.assertEqual(returncode, 1, output)
                self.assertIn(f"  - {name}: compilation failed: ** Error: ", output)
                self.assertIn(f"FAIL {label}: error reported: ** Error: ", output)

    def test_source_compile_error_fails_despite_test_passed(self) -> None:
        library = vcom_lines("lm_math_float_pkg.vhd") + vcom_lines("lm_math_fpu_sum.vhd", "syntax error")
        returncode, output = self.run_questa(questa.expected_runs(), library=library)
        self.assertEqual(returncode, 1, output)
        self.assertIn("  - lm_math_fpu_sum.vhd: compilation failed: ** Error: ", output)
        self.assertNotIn("lm_math_float_pkg.vhd: compilation failed", output)

    def test_error_or_fatal_during_simulation_fails(self) -> None:
        runs = questa.expected_runs()
        for message in ("# ** Error: value out of step", "# ** Fatal: (vsim-3421) Value is out of range."):
            with self.subTest(message=message):
                extra = {runs[0]: vcom_lines(runs[0] + ".vhd") + [message]}
                returncode, output = self.run_questa(runs, extra=extra)
                self.assertEqual(returncode, 1, output)
                self.assertIn(f"FAIL {runs[0]}: error reported: {message[2:]}", output)
                self.assertNotIn("compilation failed", output)

    def test_transcript_with_prefixed_markers(self) -> None:
        runs = questa.expected_runs()
        error = "** Error: value out of step"
        for end_marker in ("run_all.do: finished. Search the transcript", "run_all.do: stopped. x.vhd failed"):
            with self.subTest(case="pass", end_marker=end_marker):
                returncode, output = self.run_questa(runs, end=[end_marker], prefixed=True)
                self.assertEqual(returncode, 0, output)
                self.assertIn(f"{len(runs)} runs, {len(runs)} checks.", output)
            with self.subTest(case="error after the end marker", end_marker=end_marker):
                returncode, output = self.run_questa(runs, end=[end_marker, error], prefixed=True)
                self.assertEqual(returncode, 1, output)
                self.assertIn(f"  - error outside the test runs: {error}", output)
                self.assertNotIn("FAIL ", output)
        for message in (error, "** Fatal: (vsim-3421) Value is out of range."):
            for line in (message, f"# {message}"):
                for prefixed in (False, True):
                    with self.subTest(case="error before TEST PASSED", line=line, prefixed=prefixed):
                        returncode, output = self.run_questa(runs, extra={runs[0]: [line]}, prefixed=prefixed)
                        self.assertEqual(returncode, 1, output)
                        self.assertIn(f"FAIL {runs[0]}: error reported: {message}", output)
                        self.assertNotIn("not run", output)

    def test_do_files_find_compile_lib_from_their_own_path(self) -> None:
        # vsim looks for a relative name in its working directory first.
        do_files = sorted((synth.ROOT / "sim" / "questasim").glob("run_*.do"))
        self.assertEqual(len(do_files), 18)
        for path in do_files:
            with self.subTest(file=path.name):
                lines = path.read_text(encoding="utf-8").splitlines()
                calls = [line for line in lines if re.match(r"\s*(do|source)\s", line)]
                self.assertEqual(calls, ["do [file join [file dirname [status file]] compile_lib.do]"])

    def test_bare_word_error_is_not_a_failure(self) -> None:
        runs = questa.expected_runs()
        normal = [
            "# ** Note: (vsim-12126) Error and warning message counts have been restored: Errors=0, Warnings=1.",
            "# ** Note: the error flag is set as expected; no fatal error",
            "# ** Warning: relative error below the limit",
        ]
        returncode, output = self.run_questa(runs, extra={runs[0]: normal})
        self.assertEqual(returncode, 0, output)


class GhdlExpectedFailures(ToolScriptTest):
    """run_ghdl_tests.run_expected_failure: the elaboration-check runs."""

    def check(self, returncode: int, output: str) -> tuple[bool, str]:
        result = subprocess.CompletedProcess(["ghdl"], returncode, stdout=output)
        with mock.patch.object(ghdl, "run", return_value=result), contextlib.redirect_stdout(io.StringIO()):
            return ghdl.run_expected_failure("ghdl", ghdl.ELAB_CHECK_TB, "1us", ("g_core=2",), "the message")

    def test_failure_with_the_message_passes(self) -> None:
        self.assertEqual(self.check(1, "x.vhd:1:1:(assertion failure): core: the message.\n"), (True, "failed as expected"))

    def test_run_that_does_not_fail_fails(self) -> None:
        self.assertEqual(self.check(0, "the message\n"), (False, "elaboration did not fail"))

    def test_failure_without_the_message_fails(self) -> None:
        ok, reason = self.check(1, "error: overflow in exponentiation\n")
        self.assertFalse(ok)
        self.assertIn("message not found", reason)

    def test_test_passed_marker_fails(self) -> None:
        self.assertEqual(self.check(1, "the message\nTEST PASSED: 1 checks OK\n"), (False, "TEST PASSED marker found"))

    def test_runs_name_known_cores_and_generics(self) -> None:
        bench = (ghdl.ROOT / "sim" / f"{ghdl.ELAB_CHECK_TB}.vhd").read_text(encoding="utf-8").lower()
        labels = [label for label, _, _ in ghdl.ELAB_FAIL_RUNS]
        self.assertEqual(len(labels), len(set(labels)))
        for label, generics, expected in ghdl.ELAB_FAIL_RUNS:
            with self.subTest(run=label):
                self.assertTrue(expected)
                for generic in generics:
                    name, _, value = generic.partition("=")
                    self.assertRegex(bench, rf"\b{name}\s*:")
                    int(value)


if __name__ == "__main__":
    unittest.main()
