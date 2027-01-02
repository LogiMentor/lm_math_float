<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# lm_math_float

`lm_math_float` is a self-contained VHDL library of floating-point
arithmetic primitives with parametric exponent and mantissa widths. The
library uses a compact custom encoding compatible with the field convention
used by `ieee.float_pkg`:

```text
[ sign(1) | exponent(g_data_exp) | mantissa(g_data_mant) ]
```

The synthesizable sources in `src/` are VHDL-93, the standard most widely
supported by synthesis tools, and also compile as VHDL-2008. The testbenches
in `sim/` are VHDL-2008. The GHDL regression checks both, locally and in CI.

All synthesizable sources compile into `lm_math_float_lib`. Verification
testbenches compile into `work` and are self-checking: each bench reports
`TEST PASSED` on success and raises `severity failure` on mismatch.

## Repository Layout

```text
src/
  lm_math_float_internal_pkg.vhd  helper functions of the cores (internal, not API)
  lm_math_float_pkg.vhd           rounding constants and latency functions
  lm_math_fi_mult.vhd             pipelined unsigned integer multiplier
  lm_math_int_div.vhd             pipelined unsigned integer divider
  lm_math_fpu_rounding.vhd        rounding block
  lm_math_fpu_sum.vhd             floating-point add/subtract
  lm_math_fpu_prod.vhd            floating-point product
  lm_math_fpu_div.vhd             floating-point division
  lm_math_fpu_div2.vhd            divide by two
  lm_math_fpu_sqrt.vhd            square root
  lm_math_fpu_mult_cmplx.vhd      complex product
  lm_math_fix_to_fpu.vhd          fixed-point to float conversion
  lm_math_fpu_to_fix.vhd          float to fixed-point conversion
  lm_math_fpu_to_fpu.vhd          float format resize

sim/
  tb_lm_math_*.vhd                self-checking VHDL testbenches
  questasim/                      Questa scripts

scripts/
  run_ghdl_tests.py               GHDL compile-and-run regression
  run_questa_tests.py             Questa regression
  run_synth_reports.py            local FPGA synthesis/timing summaries
  tool_process.py                 runs a vendor tool with a time limit
  test_tool_scripts.py            tests of the Questa and synthesis scripts
  check_repo_hygiene.py           repository hygiene checks

docs/
  USER_GUIDE.md                   integration and verification guide
  REGRESSION_COVERAGE.md          module-to-test coverage matrix
  VERIFICATION.md                 verification scope and known limits
  SYNTHESIS_RESULTS.md            synthesis and timing results of the release
  MIGRATING_TO_2.md               changes needed to move from 1.x to 2.0

CHANGELOG.md                      public release history
```

## Modules

Latency is the number of rising clock edges from the edge that accepts the
input to the edge that produces the result, inclusive. For a fixed valid
pipeline, this equals the register depth.

For `lm_math_fpu_sqrt`, the acceptance edge samples `enable_i = '1'` while
idle and the completion edge asserts `done_o`. `lm_math_fpu_rounding` has
no handshake and samples its inputs on each rising edge.

| Module | Operation | Latency | Notes |
|---|---|---:|---|
| `lm_math_fpu_sum` | `a + b` or `a - b` | 10 clocks | Select operation with `g_operation`. |
| `lm_math_fpu_prod` | `a * b` | `g_pipe_stages + 6` | Subnormal results flush to signed zero. |
| `lm_math_fpu_div` | `a / b` | `ceil((g_data_mant + 2) / g_chunk_size) + 7` | Has `rst_n_i`. 14 clocks with the default generics. |
| `lm_math_fpu_div2` | `a / 2` | 2 clocks | Truncating divide-by-two helper. |
| `lm_math_fpu_sqrt` | `sqrt(a)` | `g_data_mant + 2` (normal input), 1 clock (special input) | FSM-driven, one active input at a time. Special inputs: zero, infinity, NaN, negative, subnormal. |
| `lm_math_fpu_mult_cmplx` | complex product | `g_pipe_stages + 16` (`g_architecture = '1'`), `g_pipe_stages + 26` (`g_architecture = '0'`) | Supports 3- and 4-multiplier structures. |
| `lm_math_fpu_rounding` | post-normalization rounding | 2 clocks | Five rounding modes; `sticky_i` carries the dropped bits below the round bit. |
| `lm_math_fix_to_fpu` | fixed to float | 4 clocks | Signed or unsigned fixed input. |
| `lm_math_fpu_to_fix` | float to fixed | 4 or 5 clocks | Signed or unsigned fixed output. |
| `lm_math_fpu_to_fpu` | float resize | 2 or 3 clocks | Supports grow/grow or shrink/shrink only. |

### Latency Functions

`lm_math_float_pkg` exposes each fixed latency above as a pure function of
the core generics, so integrators can size alignment delays without copying
numbers. Pass the same values used to instantiate the core. The
`tb_lm_math_latency` testbench checks every function against the latency
measured on the RTL.

| Module | Function |
|---|---|
| `lm_math_fpu_sum` | `f_lm_fpu_sum_latency` |
| `lm_math_fpu_prod` | `f_lm_fpu_prod_latency(g_pipe_stages)` |
| `lm_math_fpu_div` | `f_lm_fpu_div_latency(g_data_mant, g_chunk_size)` |
| `lm_math_fpu_div2` | `f_lm_fpu_div2_latency` |
| `lm_math_fpu_mult_cmplx` | `f_lm_fpu_mult_cmplx_latency(g_architecture, g_pipe_stages)` |
| `lm_math_fpu_rounding` | `f_lm_fpu_rounding_latency` |
| `lm_math_fix_to_fpu` | `f_lm_fix_to_fpu_latency` |
| `lm_math_fpu_to_fix` | `f_lm_fpu_to_fix_latency(g_din_mant, g_fix_bpoint)` |
| `lm_math_fpu_to_fpu` | `f_lm_fpu_to_fpu_latency(g_din_exp, g_din_mant, g_dout_exp, g_dout_mant)` |

`lm_math_fpu_sqrt` has no latency function because its latency depends on the
input; use `done_o`.

### Reset

The only reset ports are the synchronous, active-low `rst_n_i` inputs on
`lm_math_fpu_div` and `lm_math_fpu_sqrt`. Start-up behavior for resetless modules
varies by module, as shown below. Where a module relies on register initial
values, the target flow must preserve them. See
[`docs/VERIFICATION.md`](docs/VERIFICATION.md) for flow requirements.

| Module | Reset port | Strategy |
|---|---|---|
| `lm_math_fpu_sum` | none | Valid, error, and alignment delay lines initialized to `'0'`. |
| `lm_math_fpu_prod` | none | Valid, error, sign, and exponent delay lines initialized to `'0'`. |
| `lm_math_fpu_div` | `rst_n_i`, synchronous, active-low | Clears the valid pipeline, the error pipelines, and the exponent and mantissa registers feeding the rounder, so an operation in flight when reset is asserted does not produce `dv_o`. A `dv_i` pulse asserted while `rst_n_i = '0'` is ignored. The valid pipeline is also initialized to `'0'`, so `dv_o` starts at `'0'` without a reset. |
| `lm_math_fpu_div2` | none | Valid delay line initialized to `'0'`. |
| `lm_math_fpu_sqrt` | `rst_n_i`, synchronous, active-low | Returns the FSM to idle and clears the iteration counter, radicand, partial root, remainder, result register, and error flag. The FSM state is also initialized, so `done_o` starts at `'0'` without a reset. |
| `lm_math_fpu_mult_cmplx` | none | Inherits the strategy of its internal `lm_math_fpu_prod` and `lm_math_fpu_sum` instances; operand-alignment delay lines initialized to `'0'`. |
| `lm_math_fpu_rounding` | none | No handshake or register initial values. The enclosing core masks the rounder's start-up state when callers honor the core's handshake. |
| `lm_math_fix_to_fpu` | none | Valid and sign delay lines initialized to `'0'`. |
| `lm_math_fpu_to_fix` | none | Valid and sign delay lines initialized to `'0'` in every generate branch. |
| `lm_math_fpu_to_fpu` | none | Valid registers initialized to `'0'` in every generate branch. |
| `lm_math_fi_mult` | none | No handshake; product pipeline initialized to zero. |
| `lm_math_int_div` | none | Data and valid pipelines initialized to zero. |

## Rounding Modes

`lm_math_float_pkg` defines one constant per rounding mode. Pass a constant
to `g_round_mode`, never its value:

| Constant | Value | Behavior | 1.x constant with the same results |
|---|---:|---|---|
| `C_LM_FLOAT_ROUND_EVEN` | 101 | round to nearest, ties to even (IEEE 754 roundTiesToEven) | none (new) |
| `C_LM_FLOAT_ROUND_AWAY` | 108 | round to nearest, ties away from zero (roundTiesToAway) | `C_LM_ROUND_NEAREST` |
| `C_LM_FLOAT_CEIL` | 102 | round toward positive infinity (roundTowardPositive) | `C_LM_ROUND_INF` |
| `C_LM_FLOAT_FLOOR` | 104 | round toward negative infinity (roundTowardNegative) | `C_LM_ROUND_NEGINF` |
| `C_LM_FLOAT_TRUNC_ZERO` | 103 | truncate, round toward zero (roundTowardZero) | `C_LM_ROUND_ZERO` |

`g_round_mode` has no default on any core. Any value other than these five,
including the 1.x values 1 to 4, stops elaboration with `severity failure`
and a message that names the five constants.
`f_lm_float_valid_round_mode(mode)` and `f_lm_float_round_mode_values` give
the same check and list to integrators. `docs/MIGRATING_TO_2.md` maps the
1.x names.

Support per core in this release:

| Core | Modes |
|---|---|
| `lm_math_fpu_rounding` | all five |
| `lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div`, `lm_math_fpu_mult_cmplx` | `ROUND_AWAY`, `CEIL`, `FLOOR`, `TRUNC_ZERO`; `ROUND_EVEN` stops elaboration until the core computes the sticky bit |
| `lm_math_fpu_div2` | accepts `ROUND_AWAY`, `CEIL`, `FLOOR` and `TRUNC_ZERO` but truncates in every mode; `ROUND_EVEN` stops elaboration until the core rounds (milestone M6 of the issue "2.0.0 plan") |

Known limit: `lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div` and
`lm_math_fpu_mult_cmplx` tie the rounder's `sticky_i` to `'0'`, so `CEIL`
and `FLOOR` ignore dropped bits below the round bit, as in 1.x.
`lm_math_fpu_div2` ignores `g_round_mode` and truncates, as in 1.x; no
core accepts `ROUND_EVEN` before it implements it.

### `lm_math_fpu_rounding` input contract

`sign_i`, `car_i` (biased exponent, 0 for a subnormal) and `mantissa_i`
(fraction, guard bit G, round bit R) describe the value before rounding;
`sticky_i` is the OR of every dropped bit below R. Tie `sticky_i` to `'0'`
for the 1.x results. `car_i` is at most `2**g_din_exp - 2`. An infinity
comes with `car_i` all ones, a zero fraction and G = R = `sticky_i` = `'0'`,
and rounds to itself; any other input with `car_i` all ones (a NaN
encoding, or an infinity with G, R or `sticky_i` set) is out of contract
and its output is not specified. A
producer that overflows before rounding feeds `car_i = 2**g_din_exp - 2`,
an all-ones fraction and G = R = `sticky_i` = `'1'`: the result is
infinity exactly in the modes that round the magnitude up, the largest
finite value in the others. The rounder's ports do not change after this
release.

## Format Limits

Every floating-point width generic (`g_data_exp` / `g_data_mant`,
`g_din_exp` / `g_din_mant`, `g_dout_exp` / `g_dout_mant`) is checked at
elaboration: an exponent width must be 3 to 30 and a mantissa width at
least 2, or elaboration stops with `severity failure` and a message that
names the core, the generic and its value. Fixed-point widths (`g_fix_*`)
and the widths of `lm_math_fi_mult` and `lm_math_int_div` are not bound by
these limits.

> [!WARNING]
> **Vivado ignores VHDL assertions unless synthesis runs with `-assert`.**
> The width checks above and the rounding-mode check are assertions, so in
> your own Vivado project an invalid width or `g_round_mode` synthesizes
> without any message (an invalid mode, such as a 1.x literal, then
> truncates) unless you enable it: `synth_design -assert` in a
> non-project Tcl flow, or in project mode the synthesis option `-assert`
> (Tcl: `set_property STEPS.SYNTH_DESIGN.ARGS.ASSERT true [get_runs synth_1]`).
> With it, Vivado stops with `[Synth 8-63] RTL assertion` and the core's
> message. The library's `scripts/run_synth_reports.py` already passes
> `-assert`.

## Quick Start

Add `src/*.vhd` to your simulator or synthesis project in this order:

1. `lm_math_float_internal_pkg.vhd`
2. `lm_math_float_pkg.vhd`
3. `lm_math_fi_mult.vhd`
4. `lm_math_int_div.vhd`
5. `lm_math_fpu_rounding.vhd`
6. arithmetic cores and converters

A single-precision adder, rounding to nearest with ties away from zero (the
1.x results):

```vhdl
library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

u_sum : entity lm_math_float_lib.lm_math_fpu_sum
  generic map (
    g_data_exp   => 8,
    g_data_mant  => 23,
    g_round_mode => C_LM_FLOAT_ROUND_AWAY,
    g_operation  => 1)                    -- 1: a + b, 0: a - b
  port map (
    clk_i    => clk,
    dv_i     => a_b_valid,
    din_a_i  => a,
    din_b_i  => b,
    dout_o   => sum,
    dv_pre_o => open,
    dv_o     => sum_valid,
    error_o  => sum_error);
```

The supported simulators are GHDL, which is the gating simulator used in CI,
and the free Questa editions that FPGA vendors provide, with Intel Questa FPGA
Starter Edition as the reference.

For simulation with GHDL:

```sh
python3 scripts/run_ghdl_tests.py
```

For simulation with Intel Questa FPGA Starter Edition:

```sh
python3 scripts/run_questa_tests.py
python3 scripts/run_questa_tests.py --questa-dir /path/to/questa_fse
```

The Questa runner starts vsim in `build/questasim`, runs
`sim/questasim/run_all.do`, and exits non-zero unless every run listed in
`scripts/run_ghdl_tests.py` passes without a Questa `** Error` or `** Fatal`
line and every file compiles. The Starter Edition is installed with Quartus
(Lite or Standard) and needs a free license from Intel's self-service
licensing center, set through the license environment variable of the release
in use (see [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)). The Questa editions
that come with Lattice Diamond and Microchip Libero are also tested. The
tested versions are in [`docs/VERIFICATION.md`](docs/VERIFICATION.md).

The GHDL script, the Questa runner and the GitHub Actions workflow all
require every testbench run to emit `TEST PASSED`. A VHDL `severity failure`, a missing pass marker, or a
reported `TEST FAILED` marks the run as failed.

For local FPGA synthesis and timing summaries:

```sh
python3 scripts/run_synth_reports.py --list-tools
python3 scripts/run_synth_reports.py --tools auto
python3 scripts/run_synth_reports.py --module lm_math_fpu_to_fpu \
    --generic g_din_exp=5 --generic g_din_mant=10 --generic g_dout_exp=8 --generic g_dout_mant=23
```

The synthesis runner is intentionally not part of CI. It uses configured
Vivado, Quartus, Diamond, and Libero installation directories or executable
paths, generates vendor scripts under `build/synth`, and writes
`synthesis_summary.md` plus `synthesis_summary.csv` with Fmax and utilization
data when the vendor reports provide those fields, the unit of the `lut`
column, and the generic values each result was built with. A generic without
a default gets the script's value (`g_round_mode=108`,
`C_LM_FLOAT_ROUND_AWAY`, on the six cores that have it), so the default
campaign stays comparable with 1.1.0. `--generic` overrides a generic with a
VHDL literal on all four vendors; see `docs/USER_GUIDE.md`. Edit the configuration
block at the top of the script for local tool directories, operating system,
clock period, and target devices.

The synthesis and timing results of the 1.1.0 release on Vivado, Quartus,
Diamond, and Libero at a 10 ns clock target, including the cores that do not
close timing there, are in
[`docs/SYNTHESIS_RESULTS.md`](docs/SYNTHESIS_RESULTS.md).

All local generated outputs are expected under `build/`. The repository
hygiene check fails if known simulator or FPGA tool outputs appear in the
repository root or under source/script/documentation directories.

## Verification Status

The suite contains 17 self-checking testbenches, run as 28 simulations
(`tb_lm_math_fpu_div` runs in five configurations, `tb_lm_math_fpu_to_fpu_s2l`
and `tb_lm_math_fpu_rounding` at three formats, `tb_lm_math_fpu_div2`,
`tb_lm_math_fpu_sqrt` and `tb_lm_math_fpu_sum` at two), with 5200 documented
checks. The GHDL regression also elaborates every core with valid generics
and expects 22 runs with invalid generics (a 1.x rounding value,
`C_LM_FLOAT_ROUND_EVEN` on a core that does not support it yet, exponent
widths 2 and 31, mantissa width 1) to stop with the core's message.
Coverage includes direct helper regressions, normal arithmetic, selected IEEE
special encodings, subnormal and flush-to-zero behavior, conversion
boundaries, complex-product architectures, mid-stream reset tests for the
modules that expose `rst_n_i`, and a latency regression that measures the
latency on the RTL. It checks the nine cores with a latency function
against their functions and `lm_math_fpu_sqrt` against the README; it does
not cover `lm_math_fi_mult` and `lm_math_int_div`. It runs 23
`dv_i`-driven DUTs, 2 `lm_math_fpu_sqrt` DUTs driven by a held `enable_i`,
and `lm_math_fpu_rounding`, with 26 checks: 24 against the package latency
functions and 2 `lm_math_fpu_sqrt` checks against the README-documented
values.

Detailed per-test coverage, tolerances, and known gaps are in
[`TESTPLAN.md`](TESTPLAN.md). The module-to-test matrix is in
[`docs/REGRESSION_COVERAGE.md`](docs/REGRESSION_COVERAGE.md). Integration
details are in [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md). Verification
scope and known limits are summarized in
[`docs/VERIFICATION.md`](docs/VERIFICATION.md).

## Repository Hygiene

Install the optional pre-commit hook with:

```sh
pre-commit install --hook-type pre-commit --hook-type commit-msg --hook-type pre-push
```

The hook runs:

```sh
python3 scripts/check_repo_hygiene.py
```

It checks tracked files for Apache-2.0 headers on source/script files,
expected license metadata, forbidden local-tool path components, common
private development-tool markers, generated output placement, the current
branch name, and commit messages. To run the stricter all-ref check used by CI:

```sh
python3 scripts/check_repo_hygiene.py --all-refs
```

## License

Apache License 2.0. See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

## Support and Services

For customization, integration support, verification extensions, or related
FPGA design services, visit [LogiMentor](https://www.logimentor.com).
