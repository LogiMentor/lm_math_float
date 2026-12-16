#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Tests of run_synth_reports.py and run_questa_tests.py with fake tools.

No vendor tool or license is needed. Run: python3 scripts/test_tool_scripts.py
Temporary files go to a folder under build/ that is removed at the end.
"""

from __future__ import annotations

import contextlib
import csv
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True  # keep scripts/ free of __pycache__
sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_questa_tests as questa  # noqa: E402
import run_synth_reports as synth  # noqa: E402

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
TIMING = {
    "vivado": ("timing.rpt", "Slack : 1.000\nWNS(ns): 1.000\n"),
    "quartus": (f"{TOP}.sta.rpt", "Fmax 123.45 MHz\n"),
    "diamond": (
        f"impl1/{TOP}_impl1.twr",
        "meets requirements by 1.000ns\n111.111MHz is the maximum frequency\n",
    ),
    "libero": (
        f"project/designer/{TOP}/{TOP}_max_timing_multi_corner.xml",
        "<cell>clk_i</cell><cell>10.000</cell><cell>100.000</cell><cell>1.000</cell>",
    ),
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
        launcher.write_text(f'@"{sys.executable}" "{body}"\n', encoding="utf-8")
    else:
        launcher = folder / name
        launcher.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{body}"\n', encoding="utf-8")
        launcher.chmod(0o755)
    return launcher


class ToolScriptTest(unittest.TestCase):
    def setUp(self) -> None:
        build = synth.ROOT / "build"
        build.mkdir(exist_ok=True)
        folder = tempfile.TemporaryDirectory(prefix="script_tests_", dir=build)
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)


class OldReports(ToolScriptTest):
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
        return result.returncode, rows[0], work_dir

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
                code = (
                    "import sys\nfrom pathlib import Path\nsys.dont_write_bytecode = True\n"
                    f"sys.path.insert(0, {str(Path(__file__).resolve().parent)!r})\n"
                    "import test_tool_scripts as tests\n"
                    f"tests.write_reports(Path.cwd(), {tool!r}, luts=222)\n"
                )
                launcher = fake_tool(self.folder, f"writer_{tool}", code)
                returncode, row, _work_dir = self.run_synth(tool, launcher, "--keep-build")
                self.assertEqual((row["status"], row["lut"]), ("pass", "222"))
                self.assertNotEqual(row["fmax_mhz"], "")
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


class GenericToolSelection(ToolScriptTest):
    def test_unverified_tool_stops_even_when_not_installed(self) -> None:
        installed = fake_tool(self.folder, "silent", "raise SystemExit(0)\n")
        empty = self.folder / "empty"
        empty.mkdir()
        output = self.folder / "out"
        for tools, found, named in (
            ("vivado,diamond", False, "diamond"),
            ("vivado,diamond", True, "diamond"),
            ("vivado,libero", False, "libero"),
            ("vivado,libero", True, "libero"),
            ("auto", False, "diamond, libero"),
        ):
            with self.subTest(tools=tools, found=found):
                command = [sys.executable, str(Path(synth.__file__)), "--tools", tools]
                command += ["--vivado", str(installed), "--quartus-dir", str(empty)]
                for tool in ("diamond", "libero"):
                    command += [TOOL_OPTIONS[tool], str(installed)] if found else [f"--{tool}-dir", str(empty)]
                command += ["--module", TOP, "--generic", "g_din_exp=5", "--output-dir", str(output)]
                result = subprocess.run(
                    command, stdin=subprocess.DEVNULL, capture_output=True, text=True, check=False
                )
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertIn(f"--generic is not yet verified for {named};", result.stderr)
                self.assertFalse(output.exists(), "a tool run was prepared")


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
    ) -> tuple[int, str]:
        """Run the script on a fake vsim.

        `extra` gives lines to print before the TEST PASSED of a run, and
        `library` the lines of the library compilation before the first run.
        """
        lines = list(library or vcom_lines("lm_math_float_pkg.vhd"))
        for label in labels:
            lines += [f"== Running {label}", *(extra or {}).get(label, vcom_lines(label.split()[0] + ".vhd"))]
            lines.append("# ** Failure: TEST FAILED" if label == failing else "# ** Note: TEST PASSED: 1 checks")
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

    def test_bare_word_error_is_not_a_failure(self) -> None:
        runs = questa.expected_runs()
        normal = [
            "# ** Note: (vsim-12126) Error and warning message counts have been restored: Errors=0, Warnings=1.",
            "# ** Note: the error flag is set as expected; no fatal error",
            "# ** Warning: relative error below the limit",
        ]
        returncode, output = self.run_questa(runs, extra={runs[0]: normal})
        self.assertEqual(returncode, 0, output)


if __name__ == "__main__":
    unittest.main()
