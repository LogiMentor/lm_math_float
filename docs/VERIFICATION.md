<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Verification

This document summarizes the verification scope, quality gates, and known
integration limits for `lm_math_float`.

## Regression Suite

The repository includes 17 self-checking VHDL testbenches, run as 28
simulations (`tb_lm_math_fpu_div` runs in five configurations,
`tb_lm_math_fpu_to_fpu_s2l` and `tb_lm_math_fpu_rounding` at three formats,
`tb_lm_math_fpu_div2`, `tb_lm_math_fpu_sqrt` and `tb_lm_math_fpu_sum` at
two), with 5200 documented checks. The testbenches are expected to print `TEST PASSED` and to stop with
`severity failure` on mismatches.

The regression covers:

- package helper functions, the rounding constants and the rounding
  decision;
- the five rounding modes of `lm_math_fpu_rounding`, every input of its
  input contract at 3/2 (both signed infinities included);
- elaboration checks (GHDL only): every core with valid generics, and 22
  runs with an invalid rounding mode or width that must stop with the
  core's message;
- unsigned multiplier and integer divider helper blocks;
- normal add, subtract, multiply, divide, square root, and conversion cases;
- selected NaN, infinity, zero, and raw `-0.0` encodings;
- subnormal and flush-to-zero behavior where documented by each module;
- complex-product architectures;
- mid-stream reset behavior for modules that expose `rst_n_i`;
- latency, measured from the RTL: the nine cores with a latency function
  are checked against their functions and `lm_math_fpu_sqrt` against the
  README; `lm_math_fi_mult` and `lm_math_int_div` are not covered. The
  bench runs 23 `dv_i`-driven DUTs, 2 `lm_math_fpu_sqrt` DUTs driven by a
  held `enable_i`, and `lm_math_fpu_rounding`, with 26 checks: 24 against
  the package latency functions and 2 `lm_math_fpu_sqrt` checks against
  the README-documented values.

Detailed per-test coverage and tolerances are in `TESTPLAN.md`. The
module-to-test matrix is in `docs/REGRESSION_COVERAGE.md`.

## Tooling

The supported simulators are GHDL, which is the gating simulator used in CI,
and the free Questa editions that FPGA vendors provide, with Intel Questa FPGA
Starter Edition as the reference.

The primary open-source regression entry point is:

```sh
python3 scripts/run_ghdl_tests.py
```

The runner first analyzes every file in `src/` as VHDL-93 (`--std=93`), the
standard the synthesizable sources must meet, and fails the run if one is
rejected or is missing from its source list. It then compiles everything as
VHDL-2008: it analyzes sources, analyzes and elaborates each testbench, runs the
simulation, and reports a failed testbench instead of surfacing a Python
traceback when a GHDL phase fails.

Questa scripts are also provided under `sim/questasim/`. The full run is:

```sh
python3 scripts/run_questa_tests.py
```

It starts vsim in `build/questasim`, runs `sim/questasim/run_all.do`, and
exits non-zero unless every run listed in `scripts/run_ghdl_tests.py`
passes. It is a local check, not part of CI.

The table below shows the 1.1.0 results (19 runs, 950 checks). It is
updated at the 2.0.0 release.

| Questa edition | Version | Installed with | Host | Result |
|---|---|---|---|---|
| Intel Questa FPGA Starter Edition (reference) | 2025.2 | Quartus 25.1std | Linux | 17 testbenches, 19 runs, 950 checks, all pass |
| Intel Questa FPGA Starter Edition (reference) | 2023.3 | Quartus Prime Lite 23.1std | Windows | 17 testbenches, 19 runs, 950 checks, all pass |
| Questa Lattice OEM Edition (also tested) | 2024.2 | Lattice Diamond 3.14 | Linux | 17 testbenches, 19 runs, 950 checks, all pass |
| QuestaSim Pro Microchip Edition (also tested) | 2025.3 | Microchip Libero SoC 2026.1 | Linux | 17 testbenches, 19 runs, 950 checks, all pass |

The Starter Edition is installed with Quartus (Lite or Standard) and needs a
free license from Intel's self-service licensing center. See the Questa
section of `docs/USER_GUIDE.md` for the setup.

Local FPGA synthesis and timing summaries can be collected with:

```sh
python3 scripts/run_synth_reports.py --tools auto
```

This runner is not part of CI because FPGA vendor tools, target devices, and
licenses are workstation-specific. It writes raw reports plus summary tables
under `build/synth`. The results of the release campaign, with the tool
versions and devices used, are in `docs/SYNTHESIS_RESULTS.md`.

With Diamond and Synplify Pro, the synthesis log of the arithmetic modules
has many `BN161: Net ... has multiple drivers` warnings, from about 20 to
several hundred per module (`lm_math_fi_mult`, whose product maps to DSP
blocks, has one). They name intermediate adder and comparator nets
created by the Lattice mapper, not signals of the VHDL sources, and point to
the entity declaration. They were investigated: the final netlists of
`lm_math_fpu_to_fpu`, `lm_math_fpu_sum` and `lm_math_int_div` have no net
with more than one driver, and the Microchip mapper (Synplify Pro in Libero)
reports none for any module. They are expected. The runner does
not suppress them, so that a real one stays visible.

All generated simulator and implementation outputs are expected under
`build/`. The hygiene check fails when known output files or tool work
directories appear elsewhere in the repository.

## Continuous Checks

The CI workflow runs two jobs:

- repository hygiene checks for license metadata, SPDX headers, forbidden
  local path markers, generated output placement, branch names, and commit
  messages;
- the VHDL-93 check of `src/` and the full GHDL self-checking regression
  (`scripts/run_ghdl_tests.py`), then the script tests
  (`scripts/test_tool_scripts.py`), followed by the same output
  placement check on the post-regression workspace.

The same hygiene script is available locally:

```sh
python3 scripts/check_repo_hygiene.py
python3 scripts/check_repo_hygiene.py --all-refs
```

## Known Limits

The library should not be marketed as a fully IEEE-754 compliant
implementation. It uses a compact field layout compatible with the convention
used by `ieee.float_pkg`, but special-input data outputs and subnormal behavior
are intentionally per-module contracts. Consumers must check `error_o` before
using `dout_o` for flagged inputs.

Several modules rely on initialized pipeline-valid registers instead of an
explicit reset input. This is appropriate for FPGA flows that preserve register
initial values, but ASIC flows or flows that require reset on every register
may need wrappers or local reset extensions.

`C_LM_FLOAT_ROUND_EVEN` is supported only by `lm_math_fpu_rounding` in this
release; `lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div` and
`lm_math_fpu_mult_cmplx` tie the rounder's `sticky_i` to `'0'`, so their
`CEIL` and `FLOOR` ignore dropped bits below the round bit (as in 1.x), and
`lm_math_fpu_div2` truncates whatever the mode. Floating-point formats are
limited to exponent widths 3 to 30 and mantissa widths of at least 2.

Simulator startup logs may include numeric_std metavalue warnings before valid
pipeline data is consumed. The self-checking benches gate comparisons with the
documented valid signals.
