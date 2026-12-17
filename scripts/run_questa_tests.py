#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Run the QuestaSim regression (sim/questasim/run_all.do) as a gating check.

vsim starts in build/questasim with its transcript at
build/questasim/transcript, so every build product stays under build/. The
expected runs are the testbenches and generic runs listed in
scripts/run_ghdl_tests.py; the script exits non-zero unless each of them, and
nothing else, runs exactly once and ends with TEST PASSED, no TEST FAILED and
no "** Error" or "** Fatal" line. A source or testbench that fails to compile
fails the regression and is named first.

The license is taken from the environment as set up for the QuestaSim
edition in use (for example SALT_LICENSE_SERVER or LM_LICENSE_FILE).
"""

from __future__ import annotations

import argparse
import os
import platform
import re
import shutil
import sys
from pathlib import Path

sys.dont_write_bytecode = True  # keep scripts/ free of __pycache__
sys.path.insert(0, str(Path(__file__).resolve().parent))
from run_ghdl_tests import GENERIC_RUNS, TB_LIST  # noqa: E402
from tool_process import exit_on_termination, run_tool  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "questasim"
RUN_ALL = ROOT / "sim" / "questasim" / "run_all.do"

# Folders searched under --questa-dir, in order.
QUESTA_SUBDIRS = (
    "",
    "bin",
    "win64",
    "win32",
    "linux_x86_64",
    "linux",
    "questasim/bin",
    "questasim/win64",
    "questasim/linux_x86_64",
    "questa_fse/bin",
    "questa_fse/win64",
    "questa_fse/linux_x86_64",
)

LICENSE_VARIABLES = ("SALT_LICENSE_SERVER", "LM_LICENSE_FILE", "MGLS_LICENSE_FILE")

# Lines printed by puts have no "# " prefix in the output of vsim -c, but the
# prefix of other transcript lines is accepted. The end, pass and error
# markers are searched anywhere in a line.
RUN_MARKER = re.compile(r"^(?:#\s*)?== Running (.+?)\s*$")
END_MARKERS = ("run_all.do: finished", "run_all.do: stopped")
# Questa's own markers. The bare word "error" also appears in normal output
# ("Errors: 0", "Error and warning message counts have been restored").
ERROR_MARKER = re.compile(r"\*\* (?:Error|Fatal)\b")
# The command line vcom prints before it compiles a file, and the tool's line
# after a vcom that failed.
VCOM_COMMAND = re.compile(r"^(?:#\s*)?vcom\s.*?([^\s/\\{}\"]+\.vhdl?)\b", re.IGNORECASE)
VCOM_SUMMARY = re.compile(r"^(?:#\s*)?Errors: [0-9]+, Warnings: [0-9]+")
VCOM_FAILED = re.compile(r"\bvcom(?:\.exe)? failed\b", re.IGNORECASE)
PASSED = re.compile(r"TEST PASSED: ([0-9]+)")


def host_is_windows() -> bool:
    return platform.system().lower().startswith("win")


def vsim_names() -> tuple[str, ...]:
    # Windows cannot start an extensionless launcher.
    return ("vsim.exe",) if host_is_windows() else ("vsim",)


def resolve_vsim(vsim: str, questa_dir: str) -> Path | None:
    # Symbolic links are kept: on Linux bin/vsim links to a launcher shared by
    # all the tools, which starts the one named by the path it is called with.
    if vsim:
        path = Path(vsim)
        if path.is_file():
            return path.absolute()
        found = shutil.which(vsim)
        return Path(found) if found else None
    if questa_dir:
        root = Path(questa_dir)
        for subdir in QUESTA_SUBDIRS:
            for name in vsim_names():
                candidate = root / subdir / name if subdir else root / name
                if candidate.is_file():
                    return candidate.absolute()
        return None
    for name in vsim_names():
        found = shutil.which(name)
        if found:
            return Path(found)
    return None


def expected_runs() -> list[str]:
    """Run labels as run_all.do prints them after '== Running '."""
    runs = list(TB_LIST)
    for tb, _label, generics in GENERIC_RUNS:
        runs.append(" ".join([tb, *(f"-g{generic}" for generic in generics)]))
    return runs


def split_runs(output: str) -> tuple[list[str], dict[str, list[list[str]]]]:
    """Return the text before the first run, and by label the lines of each occurrence."""
    preamble: list[str] = []
    runs: dict[str, list[list[str]]] = {}
    current: list[str] | None = None
    for line in output.splitlines():
        match = RUN_MARKER.match(line.strip())
        if match:
            label = " ".join(match.group(1).split())
            current = []
            runs.setdefault(label, []).append(current)
            continue
        if any(end_marker in line for end_marker in END_MARKERS):
            current = None
            continue
        if current is None:
            preamble.append(line)
        else:
            current.append(line)
    return preamble, runs


def error_lines(lines: list[str]) -> list[str]:
    return [line.strip().lstrip("# ") for line in lines if ERROR_MARKER.search(line)]


def compile_failures(output: str) -> dict[str, str]:
    """First error line of every file that failed to compile, by file name."""
    failures: dict[str, str] = {}
    unit = ""  # last file given to vcom
    compiling = False
    for line in output.splitlines():
        command = VCOM_COMMAND.match(line.strip())
        if command:
            unit, compiling = command.group(1), True
        elif VCOM_SUMMARY.match(line.strip()):
            compiling = False
        elif ERROR_MARKER.search(line) and (compiling or VCOM_FAILED.search(line)):
            failures.setdefault(unit or "unknown file", line.strip().lstrip("# "))
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--questa-dir",
        default=os.environ.get("LM_QUESTA_DIR", ""),
        help="QuestaSim / ModelSim install or bin directory (default: LM_QUESTA_DIR, then PATH)",
    )
    parser.add_argument(
        "--vsim",
        default=os.environ.get("LM_QUESTA_VSIM", ""),
        help="vsim executable path or name; overrides --questa-dir (default: LM_QUESTA_VSIM)",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=float(os.environ.get("LM_QUESTA_TIMEOUT", "3600")),
        metavar="SECONDS",
        help="Limit for the whole vsim run; when it expires vsim is killed and the run fails. "
        "0 for no limit. Default: LM_QUESTA_TIMEOUT or 3600.",
    )
    parser.add_argument(
        "--keep-build",
        action="store_true",
        help="Keep build/questasim instead of starting from an empty folder",
    )
    args = parser.parse_args()
    if args.timeout < 0:
        parser.error("--timeout must be 0 or positive")

    vsim = resolve_vsim(args.vsim, args.questa_dir)
    if vsim is None:
        print("error: vsim was not found; use --questa-dir, --vsim or PATH", file=sys.stderr)
        return 127
    if not any(os.environ.get(name) for name in LICENSE_VARIABLES):
        print(
            "note: none of " + ", ".join(LICENSE_VARIABLES) + " is set; vsim uses its own license defaults",
            flush=True,
        )

    if BUILD.exists() and not args.keep_build:
        shutil.rmtree(BUILD)
    BUILD.mkdir(parents=True, exist_ok=True)

    command = [
        str(vsim),
        "-c",
        "-l",
        (BUILD / "transcript").as_posix(),
        "-do",
        f"do {{{RUN_ALL.as_posix()}}}",
        "-do",
        "quit -f",
    ]
    exit_on_termination()
    log_file = BUILD / "vsim_stdout.log"
    run = run_tool(command, BUILD, log_file, args.timeout)
    output = log_file.read_text(encoding="utf-8", errors="replace")

    preamble, runs = split_runs(output)
    expected = expected_runs()
    failed = [f"{unit}: compilation failed: {line}" for unit, line in compile_failures(output).items()]
    compile_failed = bool(failed)
    checks = 0
    print("=" * 72)
    for label in expected:
        bodies = runs.get(label, [])
        if not bodies:
            failed.append(f"{label}: not run")
            continue
        if len(bodies) > 1:
            reason = f"run {len(bodies)} times, expected once"
            failed.append(f"{label}: {reason}")
            print(f"FAIL {label}: {reason}")
            continue
        text = "\n".join(bodies[0])
        passed = PASSED.search(text)
        errors = error_lines(bodies[0])
        if passed and "TEST FAILED" not in text and not errors:
            checks += int(passed.group(1))
            print(f"PASS {label}: {passed.group(1)} checks")
        else:
            if "TEST FAILED" in text:
                reason = "TEST FAILED marker found"
            elif errors:
                reason = f"error reported: {errors[0]}"
            else:
                reason = "missing TEST PASSED marker"
            failed.append(f"{label}: {reason}")
            print(f"FAIL {label}: {reason}")
    for label in runs:
        if label not in expected:
            failed.append(f"{label}: not listed in scripts/run_ghdl_tests.py")
    if error_lines(preamble) and not compile_failed:
        failed.append(f"error outside the test runs: {error_lines(preamble)[0]}")
    if run.error:
        failed.append(f"vsim: {run.error}")
    elif not run.ok:
        failed.append(f"vsim exited with code {run.returncode}")

    if failed:
        print("QuestaSim regression failed:")
        for item in failed:
            print(f"  - {item}")
        print(f"log: {log_file}")
        return 1
    print(f"QuestaSim regression passed: {len(TB_LIST)} testbenches, {len(expected)} runs, {checks} checks.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
