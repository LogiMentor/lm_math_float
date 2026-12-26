#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor

"""Compile and run the self-checking VHDL testbenches with GHDL.

The sources in src/ must be VHDL-93: every file is first analyzed with
--std=93. The testbenches are VHDL-2008, so the regression itself compiles
everything with --std=08.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "ghdl"
BUILD_93 = ROOT / "build" / "ghdl93"

SRC_FILES = [
    "src/lm_math_float_internal_pkg.vhd",
    "src/lm_math_float_pkg.vhd",
    "src/lm_math_fi_mult.vhd",
    "src/lm_math_int_div.vhd",
    "src/lm_math_fpu_rounding.vhd",
    "src/lm_math_fpu_sum.vhd",
    "src/lm_math_fpu_prod.vhd",
    "src/lm_math_fpu_div.vhd",
    "src/lm_math_fpu_div2.vhd",
    "src/lm_math_fpu_sqrt.vhd",
    "src/lm_math_fix_to_fpu.vhd",
    "src/lm_math_fpu_to_fix.vhd",
    "src/lm_math_fpu_to_fpu.vhd",
    "src/lm_math_fpu_mult_cmplx.vhd",
]

TB_LIST = [
    "tb_lm_math_float_pkg",
    "tb_lm_math_fi_mult",
    "tb_lm_math_int_div",
    "tb_lm_math_fpu_rounding",
    "tb_lm_math_fpu_sum",
    "tb_lm_math_fpu_prod",
    "tb_lm_math_fpu_div",
    "tb_lm_math_fpu_div_rst",
    "tb_lm_math_fpu_div2",
    "tb_lm_math_fpu_sqrt",
    "tb_lm_math_fpu_sqrt_rst",
    "tb_lm_math_fpu_mult_cmplx",
    "tb_lm_math_fix_to_fpu",
    "tb_lm_math_fpu_to_fix",
    "tb_lm_math_fpu_to_fpu",
    "tb_lm_math_fpu_to_fpu_s2l",
    "tb_lm_math_latency",
]

# Extra runs of a testbench with generic overrides (GHDL -g), after the
# default runs above. Each entry is (testbench, label, generics).
GENERIC_RUNS = [
    # C_CAR_W > g_dout_exp in gen_small_to_large: the exponent subtraction
    # is wider than the output exponent field.
    (
        "tb_lm_math_fpu_to_fpu_s2l",
        "4/6 -> 5/20",
        ("g_sx_din_exp=4", "g_sx_din_mant=6", "g_sx_dout_exp=5", "g_sx_dout_mant=20"),
    ),
    # g_dout_mant > 64: double to quad.
    (
        "tb_lm_math_fpu_to_fpu_s2l",
        "11/52 -> 15/112",
        ("g_sx_din_exp=11", "g_sx_din_mant=52", "g_sx_dout_exp=15", "g_sx_dout_mant=112"),
    ),
    # lm_math_fpu_div2 at double precision (its default is single).
    (
        "tb_lm_math_fpu_div2",
        "11/52",
        ("g_data_exp=11", "g_data_mant=52"),
    ),
    # lm_math_fpu_sqrt at single precision (its default is double).
    (
        "tb_lm_math_fpu_sqrt",
        "8/23",
        ("g_data_exp=8", "g_data_mant=23"),
    ),
    # lm_math_fpu_div at 4/3: only the width-generic phases run (a quotient
    # that rounds from the subnormal range to the smallest normal, and exact
    # quotients that check the result exponent).
    (
        "tb_lm_math_fpu_div",
        "4/3",
        ("g_data_exp=4", "g_data_mant=3"),
    ),
    # lm_math_fpu_div with a single-stage integer divider
    # (g_chunk_size >= g_data_mant + 2), at 3/2 and at single precision.
    (
        "tb_lm_math_fpu_div",
        "3/2, g_chunk_size=4",
        ("g_data_exp=3", "g_data_mant=2", "g_chunk_size=4"),
    ),
    (
        "tb_lm_math_fpu_div",
        "8/23, g_chunk_size=25",
        ("g_chunk_size=25",),
    ),
    # lm_math_fpu_div at 3/9: the leading-zero count of a subnormal (up to
    # g_data_mant - 1 = 8) does not fit in g_data_exp bits.
    (
        "tb_lm_math_fpu_div",
        "3/9",
        ("g_data_exp=3", "g_data_mant=9"),
    ),
    # lm_math_fpu_sum at 3/7: after a cancellation the leading-zero count
    # minus one (up to g_data_mant + 1 = 8) does not fit in g_data_exp bits.
    (
        "tb_lm_math_fpu_sum",
        "3/7",
        ("g_data_exp=3", "g_data_mant=7"),
    ),
    # lm_math_fpu_rounding at 3/2: every input (car, fraction, G, R, S and
    # sign) in all five modes.
    (
        "tb_lm_math_fpu_rounding",
        "3/2",
        ("g_din_exp=3", "g_din_mant=2"),
    ),
    # lm_math_fpu_rounding at double precision: the integer reference beyond
    # 30 mantissa bits.
    (
        "tb_lm_math_fpu_rounding",
        "11/52",
        ("g_din_exp=11", "g_din_mant=52"),
    ),
]

# Elaboration checks of the core generics (GHDL only). The bench runs once
# with valid generics and must pass; each entry of ELAB_FAIL_RUNS must stop
# elaboration with a message that contains the given text. g_core selects
# the core (see the bench header).
ELAB_CHECK_TB = "tb_lm_math_generic_checks"
_MODE = "is not a rounding mode"
_EVEN = "C_LM_FLOAT_ROUND_EVEN is not supported by this core yet"
_EXP = "is out of range; a floating-point exponent width must be 3 to 30"
_MANT = "is out of range; a floating-point mantissa width must be at least 2"
ELAB_FAIL_RUNS = [
    # 1.x literals and lm_math_fi values passed as g_round_mode
    ("rounding, mode 4", ("g_core=1", "g_round_mode=4"), f"lm_math_fpu_rounding: g_round_mode = 4 {_MODE}"),
    ("sum, mode 1", ("g_core=2", "g_round_mode=1"), f"lm_math_fpu_sum: g_round_mode = 1 {_MODE}"),
    ("prod, mode 3", ("g_core=3", "g_round_mode=3"), f"lm_math_fpu_prod: g_round_mode = 3 {_MODE}"),
    ("div, mode 2", ("g_core=4", "g_round_mode=2"), f"lm_math_fpu_div: g_round_mode = 2 {_MODE}"),
    ("div2, mode 8", ("g_core=5", "g_round_mode=8"), f"lm_math_fpu_div2: g_round_mode = 8 {_MODE}"),
    ("mult_cmplx, mode 0", ("g_core=6", "g_round_mode=0"), f"lm_math_fpu_mult_cmplx: g_round_mode = 0 {_MODE}"),
    # C_LM_FLOAT_ROUND_EVEN on the cores that do not support it yet
    ("sum, ROUND_EVEN", ("g_core=2", "g_round_mode=101"), f"lm_math_fpu_sum: {_EVEN}"),
    ("prod, ROUND_EVEN", ("g_core=3", "g_round_mode=101"), f"lm_math_fpu_prod: {_EVEN}"),
    ("div, ROUND_EVEN", ("g_core=4", "g_round_mode=101"), f"lm_math_fpu_div: {_EVEN}"),
    ("div2, ROUND_EVEN", ("g_core=5", "g_round_mode=101"), f"lm_math_fpu_div2: {_EVEN}"),
    ("mult_cmplx, ROUND_EVEN", ("g_core=6", "g_round_mode=101"), f"lm_math_fpu_mult_cmplx: {_EVEN}"),
    # width limits: exponent 2 and 31, mantissa 1, on every floating-point core
    ("rounding, exponent 31", ("g_core=1", "g_exp=31"), f"lm_math_fpu_rounding: g_din_exp = 31 {_EXP}"),
    ("sum, exponent 2", ("g_core=2", "g_exp=2"), f"lm_math_fpu_sum: g_data_exp = 2 {_EXP}"),
    ("prod, mantissa 1", ("g_core=3", "g_mant=1"), f"lm_math_fpu_prod: g_data_mant = 1 {_MANT}"),
    ("div, exponent 31", ("g_core=4", "g_exp=31"), f"lm_math_fpu_div: g_data_exp = 31 {_EXP}"),
    ("div2, exponent 2", ("g_core=5", "g_exp=2"), f"lm_math_fpu_div2: g_data_exp = 2 {_EXP}"),
    ("mult_cmplx, mantissa 1", ("g_core=6", "g_mant=1"), f"lm_math_fpu_mult_cmplx: g_data_mant = 1 {_MANT}"),
    ("sqrt, exponent 31", ("g_core=7", "g_exp=31"), f"lm_math_fpu_sqrt: g_data_exp = 31 {_EXP}"),
    ("fix_to_fpu, exponent 2", ("g_core=8", "g_exp=2"), f"lm_math_fix_to_fpu: g_dout_exp = 2 {_EXP}"),
    ("to_fix, mantissa 1", ("g_core=9", "g_mant=1"), f"lm_math_fpu_to_fix: g_din_mant = 1 {_MANT}"),
    ("to_fpu, input exponent 2", ("g_core=10", "g_exp=2"), f"lm_math_fpu_to_fpu: g_din_exp = 2 {_EXP}"),
    ("to_fpu, output exponent 31", ("g_core=10", "g_exp2=31"), f"lm_math_fpu_to_fpu: g_dout_exp = 31 {_EXP}"),
]


def run(cmd: list[str], cwd: Path = BUILD) -> subprocess.CompletedProcess[str]:
    printable = " ".join(cmd)
    print(f"+ {printable}", flush=True)
    result = subprocess.run(
        cmd,
        cwd=cwd,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    if result.stdout:
        sys.stdout.write(result.stdout)
        sys.stdout.flush()
    return result


def unlisted_sources() -> list[str]:
    """Return the VHDL files under src/ that SRC_FILES does not list."""
    found = {
        path.relative_to(ROOT).as_posix()
        for path in (ROOT / "src").rglob("*")
        if path.suffix.lower() in {".vhd", ".vhdl"}
    }
    return sorted(found - set(SRC_FILES))


def check_vhdl93(ghdl: str) -> list[tuple[str, str]]:
    """Analyze every source as strict VHDL-93 and return all the failures.

    The check does not stop at the first rejected file, so files that fail
    only because they depend on a rejected one are listed as well.
    """
    BUILD_93.mkdir(parents=True, exist_ok=True)
    failed: list[tuple[str, str]] = []
    for src in SRC_FILES:
        result = run(
            [
                ghdl,
                "-a",
                "--std=93",
                "--work=lm_math_float_lib",
                f"--workdir={BUILD_93}",
                str(ROOT / src),
            ],
            cwd=BUILD_93,
        )
        if result.returncode != 0:
            failed.append((src, "VHDL-93 analysis failed"))
    return failed


def print_failures(failed: list[tuple[str, str]]) -> None:
    print("GHDL regression failed:")
    for name, reason in failed:
        print(f"  - {name}: {reason}")


def analyze_sources(ghdl: str) -> tuple[bool, str]:
    BUILD.mkdir(parents=True, exist_ok=True)
    for src in SRC_FILES:
        result = run(
            [
                ghdl,
                "-a",
                "--std=08",
                "--work=lm_math_float_lib",
                f"--workdir={BUILD}",
                str(ROOT / src),
            ]
        )
        if result.returncode != 0:
            return False, f"source analysis failed: {src}"
    return True, "source analysis passed"


def run_testbench(
    ghdl: str, tb: str, stop_time: str, generics: tuple[str, ...] = ()
) -> tuple[bool, str]:
    tb_file = ROOT / "sim" / f"{tb}.vhd"
    result = run(
        [
            ghdl,
            "-a",
            "--std=08",
            f"--workdir={BUILD}",
            f"-P{BUILD}",
            str(tb_file),
        ]
    )
    if result.returncode != 0:
        return False, "testbench analysis failed"

    result = run([ghdl, "-e", "--std=08", f"--workdir={BUILD}", f"-P{BUILD}", tb])
    if result.returncode != 0:
        return False, "testbench elaboration failed"

    result = run(
        [
            ghdl,
            "-r",
            "--std=08",
            f"--workdir={BUILD}",
            f"-P{BUILD}",
            tb,
            *(f"-g{generic}" for generic in generics),
            "--assert-level=error",
            f"--stop-time={stop_time}",
        ]
    )
    output = result.stdout or ""
    ok = result.returncode == 0 and "TEST PASSED" in output and "TEST FAILED" not in output
    if not ok and result.returncode != 0:
        return False, "simulation failed"
    if "TEST PASSED" not in output:
        return False, "missing TEST PASSED marker"
    if "TEST FAILED" in output:
        return False, "TEST FAILED marker found"
    return True, "passed"


def run_expected_failure(
    ghdl: str, tb: str, stop_time: str, generics: tuple[str, ...], expected: str
) -> tuple[bool, str]:
    """Run an elaborated testbench that must stop with a message containing expected."""
    result = run(
        [
            ghdl,
            "-r",
            "--std=08",
            f"--workdir={BUILD}",
            f"-P{BUILD}",
            tb,
            *(f"-g{generic}" for generic in generics),
            "--assert-level=error",
            f"--stop-time={stop_time}",
        ]
    )
    output = result.stdout or ""
    if result.returncode == 0:
        return False, "elaboration did not fail"
    if "TEST PASSED" in output:
        return False, "TEST PASSED marker found"
    if expected not in output:
        return False, f"message not found: {expected}"
    return True, "failed as expected"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default="ghdl", help="GHDL executable")
    parser.add_argument(
        "--stop-time",
        default="200us",
        help="Simulation stop time used because TBs end with a passive wait",
    )
    parser.add_argument(
        "--keep-build",
        action="store_true",
        help="Keep build/ghdl and build/ghdl93 instead of starting from clean work libraries",
    )
    args = parser.parse_args()

    if shutil.which(args.ghdl) is None:
        print(f"error: '{args.ghdl}' was not found on PATH", file=sys.stderr)
        return 127

    for build_dir in (BUILD, BUILD_93):
        if build_dir.exists() and not args.keep_build:
            shutil.rmtree(build_dir)

    # A failure here does not stop the run: the VHDL-2008 regression below
    # still executes, and the exit code reports both.
    unlisted = unlisted_sources()
    failed = [(src, "not listed in SRC_FILES") for src in unlisted]

    print("=" * 72)
    print("Checking src/ as VHDL-93")
    print("=" * 72)
    rejected = check_vhdl93(args.ghdl)
    failed.extend(rejected)
    status = (
        f"VHDL-93 check {'failed' if rejected or unlisted else 'passed'}: "
        f"{len(SRC_FILES) - len(rejected)} of {len(SRC_FILES)} source files analyzed"
    )
    if unlisted:
        status += f"; not listed in SRC_FILES: {', '.join(unlisted)}"
    print(status)

    ok, reason = analyze_sources(args.ghdl)
    if not ok:
        failed.append(("src/", reason))
        print_failures(failed)
        return 1

    for tb in TB_LIST:
        print("=" * 72)
        print(f"Running {tb}")
        print("=" * 72)
        ok, reason = run_testbench(args.ghdl, tb, args.stop_time)
        if not ok:
            failed.append((tb, reason))

    for tb, label, generics in GENERIC_RUNS:
        name = f"{tb} [{label}]"
        print("=" * 72)
        print(f"Running {name}")
        print("=" * 72)
        ok, reason = run_testbench(args.ghdl, tb, args.stop_time, generics)
        if not ok:
            failed.append((name, reason))

    print("=" * 72)
    print(f"Running {ELAB_CHECK_TB} (valid generics)")
    print("=" * 72)
    ok, reason = run_testbench(args.ghdl, ELAB_CHECK_TB, args.stop_time)
    if not ok:
        failed.append((ELAB_CHECK_TB, reason))
    else:
        for label, generics, expected in ELAB_FAIL_RUNS:
            name = f"{ELAB_CHECK_TB} [{label}]"
            print("=" * 72)
            print(f"Running {name} (expected to fail)")
            print("=" * 72)
            ok, reason = run_expected_failure(args.ghdl, ELAB_CHECK_TB, args.stop_time, generics, expected)
            if not ok:
                failed.append((name, reason))

    if failed:
        print_failures(failed)
        return 1

    print(
        f"GHDL regression passed: {len(TB_LIST)} testbenches, "
        f"{len(TB_LIST) + len(GENERIC_RUNS)} runs; generic checks: "
        f"1 run with valid generics, {len(ELAB_FAIL_RUNS)} expected elaboration failures."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
