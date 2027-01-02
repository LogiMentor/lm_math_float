<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Changelog

All notable changes to `lm_math_float` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Work towards 2.0.0, a breaking release. `docs/MIGRATING_TO_2.md` lists the
changes a 1.x design needs.

### Removed

- **Breaking.** `lm_math_fpu_prod`: the `g_mult_vs_logic` generic. 1.x
  accepted only `'1'`.
- **Breaking.** `lm_math_fpu_sqrt`: the `g_acknowledge_todo` generic. It had
  no effect.
- **Breaking.** `lm_math_fpu_div2`: the `g_chunk_size` generic. It had no
  effect.
- **Breaking.** `lm_math_float_pkg`: `f_int_to_sl`, `f_divide_by_two`,
  `f_count_kernel`, `f_bump_left` and `f_bump_right`. No core used them.

### Changed

- **Breaking.** Rounding modes: the 1.x constants `C_LM_ROUND_NEAREST`,
  `C_LM_ROUND_INF`, `C_LM_ROUND_NEGINF` and `C_LM_ROUND_ZERO` are removed.
  `lm_math_float_pkg` defines `C_LM_FLOAT_ROUND_EVEN` (101, new),
  `C_LM_FLOAT_ROUND_AWAY` (108), `C_LM_FLOAT_CEIL` (102),
  `C_LM_FLOAT_FLOOR` (104) and `C_LM_FLOAT_TRUNC_ZERO` (103); the last four
  give the results of the 1.x modes in the same order (the README and
  `docs/MIGRATING_TO_2.md` map the names). No 2.0 name is shared with
  `lm_math_fi`.
- **Breaking.** `g_round_mode` has no default on any core (`lm_math_fpu_rounding`,
  `_sum`, `_prod`, `_div`, `_div2`, `_mult_cmplx`; 1.x defaulted to
  `C_LM_ROUND_NEAREST`). Any value other than the five constants, including
  the 1.x values 1 to 4, stops elaboration with `severity failure` and a
  message that names them. `lm_math_fpu_sum`, `_prod`, `_div` and
  `_mult_cmplx` also stop on `C_LM_FLOAT_ROUND_EVEN` until they compute the
  sticky bit; `lm_math_fpu_div2` checks the value and still truncates.
- **Breaking.** `lm_math_fpu_rounding`: new `sticky_i` input (no default),
  the OR of the dropped bits below the round bit; tie it to `'0'` for the
  1.x results. Five modes, the decision taken by one function shared by
  the library. Latency unchanged (2). Its ports are final for 2.x; the
  README documents its input contract, including how a producer encodes an
  overflow before rounding. `lm_math_fpu_sum`, `_prod` and `_div` tie
  `sticky_i` to `'0'`, so their results in the four 1.x modes are
  bit-identical to 1.x: Vivado and Quartus netlists of the rounder, sum,
  prod and div in each of the four modes, and of div2 and mult_cmplx in
  `ROUND_AWAY`, are identical up to net and instance names, and the
  rounder, sum, prod, div and div2 give the same outputs in simulation
  (every input at 4/3, and at 3/2 for the rounder; random vectors at single
  precision). `CEIL` and `FLOOR` still ignore dropped bits below the round
  bit there.
- **Breaking.** Every floating-point width generic (`g_data_*`,
  `g_din_*`, `g_dout_*`) is checked at elaboration: exponent width 3 to 30,
  mantissa width at least 2, else `severity failure` with the core, the
  generic and its value. Fixed-point widths and `lm_math_fi_mult` /
  `lm_math_int_div` are not bound.
- `scripts/run_synth_reports.py`: generics without a default get a value
  from `SYNTH_DEFAULT_GENERICS` (`g_round_mode=108`, `C_LM_FLOAT_ROUND_AWAY`,
  on the six round-mode cores), which `--generic` overrides; a generic that
  gets no value stops the run before any tool starts; the summaries list
  the generics per row; Diamond's LSE flow refuses those cores; Vivado runs
  `synth_design -assert`, so the cores' elaboration checks stop it.
- `tb_lm_math_fpu_rounding` is rewritten: five DUTs, latency from
  `f_lm_fpu_rounding_latency` (the 1.x bench assumed 1, the core has 2),
  an integer reference independent of the DUT, every sign, L, G, R and S,
  carry-out and subnormal blocks, hand-computed anchors; it also runs at
  3/2 (every input of the rounder's input contract, including both signed
  infinities) and 11/52. `tb_lm_math_float_pkg` checks the
  constants, the validation functions and the rounding decision. The GHDL
  regression runs the new `tb_lm_math_generic_checks`: every core with valid
  generics, and 22 runs with invalid generics that must stop with the
  core's message. The suite is now 17 testbenches, run as 28 simulations,
  with 5200 checks.
- **Breaking.** `f_ceil_log2`, `f_div_ceil`, `f_max`, `f_all_ones`,
  `f_count_delta` and `f_resize_right` move from `lm_math_float_pkg` to the
  new `lm_math_float_internal_pkg`, which is not part of the API and is
  analyzed before `lm_math_float_pkg`. A design can now use
  `lm_math_float_pkg` and lm_util's `lm_util_pkg` with `.all` together:
  `f_ceil_log2`, `f_div_ceil` and `f_max` no longer hide each other.
- Source and testbench comments, and `TESTPLAN.md`, no longer cite version
  numbers from before the public releases.
- The regression runs `tb_lm_math_fpu_div2` at double precision and
  `tb_lm_math_fpu_sqrt` at single precision as well as at their defaults.
  After the M1 cleanup of the "2.0.0 plan" the suite was 17 testbenches,
  run as 21 simulations, with 998 checks (for the current totals see the
  rounding entries under Changed).

The M1 cleanup (the M1 entries under Removed and Changed) leaves results,
latencies and synthesized netlists unchanged, and so do the rounding-mode
changes for the four 1.x modes. The fixes under Fixed change results.

### Added

- `lm_math_float_pkg`: `f_lm_float_valid_round_mode` and
  `f_lm_float_round_mode_values`, to check a rounding mode and name the
  valid ones.
- `docs/MIGRATING_TO_2.md`: migration guide from 1.x to 2.0.
- `scripts/run_synth_reports.py`: `--generic` works on Diamond (Synplify
  flow, through the `HDL_PARAM` implementation option) and Libero (through a
  Synplify options file), as on Vivado and Quartus. With Diamond's LSE flow
  it stops before any tool starts. Scripts generated without `--generic` are
  unchanged.

### Fixed

- `lm_math_fpu_rounding`: a subnormal whose round-up carries into the
  hidden bit now gives the smallest normal (biased exponent 1, mantissa
  0). It gave 1.5 times that value: the exponent was right but the
  mantissa's top bit was set. `lm_math_fpu_div` was affected when a
  quotient rounds from the subnormal range up to the smallest normal; for
  example `3F7FFFFF / 7E800000` gave `00C00000` instead of `00800000`.
  `lm_math_fpu_sum`, `lm_math_fpu_prod` and `lm_math_fpu_mult_cmplx` never
  reach this case. Resolves "lm_math_fpu_rounding: a subnormal that rounds
  up to the smallest normal gets a wrong mantissa". The regression also runs
  `tb_lm_math_fpu_div` at 4/3.
- `lm_math_fpu_div` with a single-stage integer divider (`g_chunk_size >=
  g_data_mant + 2`, for example 25 at single precision): two processes
  drove the result-exponent register, and the exponent bias was lost.
  Simulation gave wrong results (1.0 / 1.0 gave `00400000` at single
  precision with `g_chunk_size = 25`), and Vivado and Quartus stopped on the
  multiple drivers. The result now matches the multi-stage configurations
  for every operand pair. Latency, ports and the logic for two or more
  stages are unchanged. Resolves "lm_math_fpu_div: s_car_res has two drivers
  when the integer divider latency is one". The regression also runs
  `tb_lm_math_fpu_div` with a single-stage integer divider at 3/2 and at
  8/23.
- `lm_math_fpu_div`, zero dividend and exponent range. A zero dividend over
  a finite nonzero divisor now gives a signed zero with `error_o` all-zero
  in every case. Before, at single precision, a divisor below `2^-25` gave
  a nonzero power of two (for example `00000000 / 00000001` gave
  `3E000000`) and a divisor of `2^106` or more gave `+-inf` with the
  over-range flag (bit 6). The exponent difference no longer wraps around,
  which changes results in both directions when the operand exponents
  differ by more than the signed exponent arithmetic holds
  (`2^g_data_exp`, 256 at single precision):
  - Positive overflow: a quotient from about `2^255` up now gets the
    over-range flag like any other overflow, instead of zero without a flag
    (for example `7F000000 / 00000001` gave `00000000` and now gives
    `7F800000` with bit 6).
  - Negative wrap: a nonzero dividend far below a huge finite divisor
    (exponent difference below `-256`) now gives a signed zero with
    `error_o` all-zero, instead of a flagged infinity (for example
    `00000001 / 75800000` and `00000001 / 7F000000` gave `7F800000` with
    bit 6 and now give `00000000`; `00000001 / 75000000`, difference
    `-256`, was already correct).

  For the special input classes (`error_o` bits 0 to 5), those bits are
  unchanged. Bit 6 and the quotient, documented as computed from the raw
  fields, now follow the exponent difference without wrap-around, so bit 6
  can be set or cleared: `+inf / +0` now sets it alongside bit 4 (`10`
  becomes `50`), as finite / 0 already did, and `00000000 / 7F800000` no
  longer sets it (`41` becomes `01`). Latency and ports are unchanged.
  Resolves "lm_math_fpu_div: wrong results for subnormal divisors (0 / tiny
  gives nonzero, huge / smallest subnormal gives zero)".
  `tb_lm_math_fpu_div` has a new range phase.
- `lm_math_fpu_div` and `lm_math_fpu_sum` at formats with a wide mantissa
  and a narrow exponent: the leading-zero count of a significand was kept in
  `g_data_exp` bits and truncated.
  - `lm_math_fpu_div`, when `g_data_mant > 2**g_data_exp` (for example 3/9,
    4/17, 5/33): a subnormal operand with a large leading-zero count was not
    normalized and the result exponent was wrong, with `error_o` all-zero or
    a wrong over-range flag. At 3/9, `0001 / 0100` gave `0404` instead of
    `0008`, `0001 / 0002` gave `0E04` with bit 6 instead of `0400`, and
    `0C00 / 0001` gave `0000` instead of the flagged infinity `0E00`.
  - `lm_math_fpu_sum`, when `g_data_mant + 1 >= 2**g_data_exp` (for example
    3/7, 4/15, 5/31): a cancellation into the subnormal range came out as a
    normal number near the operands. At 3/7, `0FF + 500` gave `501` (about
    -0.5) instead of `401` (-2^-9). `lm_math_fpu_mult_cmplx` was affected
    through its sum instances.

  The count is now `f_max(g_data_exp, f_ceil_log2(...))` bits wide, sized
  for the largest count of the core's significand (zero included), and the
  values derived from it are sized to match. Where that already fitted in
  `g_data_exp` bits, including all the usual formats (8/23, 11/52, 5/10,
  8/7, 15/112), the logic is unchanged. Where only the count of a zero
  significand or a zero sum did not fit, results are unchanged except on
  special inputs, whose quotient and `error_o` bit 6 are documented as
  computed from the raw fields: in `lm_math_fpu_div` at
  `g_data_mant = 2**g_data_exp - 1` or `2**g_data_exp` (for example 3/7 and
  4/15) a finite division by zero keeps bit 5 set; bit 6 can additionally
  be set, depending on the raw exponent calculation, and the raw quotient
  can change with unchanged flags (at 3/7, `080 / 000` goes from `20` to
  `60`, and `001 / 000` stays `20` with the quotient `010` becoming
  `300`). In `lm_math_fpu_sum` at the affected formats
  the raw `dout` of an infinity against a finite operand with nearly the
  same raw fields changes too: at 3/7, `37F + 780` (largest finite + -inf)
  gave `780`, which is -inf only by chance, and now gives `420`, with
  `error_o = 8` both times. `dout` is a raw-field value whenever `error_o`
  is nonzero and must not be used then. Latency and ports are unchanged. Resolves "lm_math_fpu_div:
  subnormal operands are wrong when g_data_mant > 2**g_data_exp".
  `tb_lm_math_fpu_div` and `tb_lm_math_fpu_sum` have a new leading-zero
  phase, and the regression runs them at 3/9 and 3/7.
- `lm_math_fpu_sum`: a cancellation whose exact result is a subnormal with
  its top fraction bit set (at least half the smallest normal) now gives
  that subnormal, bit-exact in every rounding mode. The normalization
  shifted the sum one place too far and dropped its leading bit, so the
  result was up to `2^(g_data_mant - 1)` ULP too small in magnitude, with
  `error_o` all-zero. For example at single precision `00800000 + 80400000`
  gave `00000000` instead of `00400000`, and `00FFFFFF + 80800001` gave
  `007FFFFC` instead of `007FFFFE`. Smaller subnormal results were already
  correct. At 4/3 this changes 264 of the 65536 operand pairs in each
  rounding mode and operation, at 3/7 72820 of 4194304.
  `lm_math_fpu_mult_cmplx` is affected through its sum instances. Where
  `2**g_data_exp - 1 <= g_data_mant + 1` (for example 3/6, 3/7), some
  pairs with an infinite or NaN operand (`error_o` nonzero) also get a
  different raw `dout`; `error_o` never changes. Per mode and operation,
  4 pairs change at 3/6, all an infinity against a finite operand
  (`1BF + 3C0`: `200` becomes `220`, `error_o = 8`). At 3/7 520 pairs
  change: 8 infinity against finite (`37D + 780`: `440` becomes `460`,
  `error_o = 8`), 4 NaN against finite (`37F + 781`: `440` becomes `460`,
  `error_o = 2`), 4 NaN against infinity (`380 + 781`: `400` becomes
  `440`, `error_o = 6`) and 504 NaN against NaN (`381 + 782`: `400`
  becomes `440`, `error_o = 3`). The raw outputs of
  `lm_math_fpu_mult_cmplx` change in the same way at 3/7 (3/6 was not
  checked), with an infinite or NaN operand or when an internal result
  overflows.
  `dout` is a raw value whenever `error_o` is nonzero and must not be
  used then. The
  normalization shift is now registered one stage earlier, so the core
  has one shifter instead of two (at 8/23 about 16% fewer LUTs with
  Vivado and ALMs with Quartus). Latency and ports are unchanged.
  Resolves "lm_math_fpu_sum: a sum that cancels
  into the subnormal range is up to 4 ULP off (00800000 + 80400000 gives
  0)". `tb_lm_math_fpu_sum` has a new cancellation phase; after this fix
  the suite was 17 testbenches, run as 26 simulations, with 1509 checks
  (for the current totals see the rounding entries under Changed).

## [1.1.0] - 2026-12-19

This release adds the latency functions to the package API and collects the
fixes made since 1.0.0. Ports, generics and latencies of the cores are
unchanged. Some results change where 1.0.0 was wrong (see Fixed).

### Added

- `lm_math_float_pkg`: nine pure functions that return the latency of a
  core from the generics it was instantiated with: `f_lm_fpu_sum_latency`,
  `f_lm_fpu_prod_latency`, `f_lm_fpu_div_latency`, `f_lm_fpu_div2_latency`,
  `f_lm_fpu_mult_cmplx_latency`, `f_lm_fpu_rounding_latency`,
  `f_lm_fix_to_fpu_latency`, `f_lm_fpu_to_fix_latency` and
  `f_lm_fpu_to_fpu_latency`. Use them to size alignment delays instead of
  copying numbers. No existing declaration changes. `lm_math_fpu_sqrt` has
  none, because its latency depends on the input; use `done_o`. The two
  integer helpers, `lm_math_fi_mult` and `lm_math_int_div`, have none
  either.
- New testbenches: `tb_lm_math_latency` measures on the RTL the latency of
  the nine cores that have a package function and checks it against that
  function. It also checks `lm_math_fpu_sqrt` against the README values; it
  does not cover `lm_math_fi_mult` or `lm_math_int_div`.
  `tb_lm_math_fpu_to_fpu_s2l` checks small-to-large conversion bit-exactly
  at three formats. The suite is now 17 testbenches, run as 19 simulations,
  with 950 documented checks (1.0.0: 15 testbenches, 693 checks).
- `scripts/run_questa_tests.py`: runs the full Questa regression and exits
  non-zero unless every expected run passes once, with no `** Error` or
  `** Fatal` line and no compile error. It is a local check, not part of CI.
- `scripts/run_synth_reports.py`: `--generic NAME=VALUE` builds a core with
  non-default generics (Vivado and Quartus only). The summary gains a
  `lut_unit` column (LUT6, ALM, LUT4 or 4LUT) and a `generics` column, so
  every result names its configuration.
- `scripts/test_tool_scripts.py`: tests of the Questa and synthesis scripts
  with fake tools. They need no vendor tool or license and run in CI.

### Changed

- The synthesizable sources in `src/` are now strict VHDL-93, the standard
  most widely supported by synthesis tools, and still compile as VHDL-2008.
  The testbenches stay VHDL-2008. Behavior, ports, generics and latency are
  unchanged. Resolves "lm_math_fi_mult: else-generate requires VHDL-2008, so
  VHDL-93 synthesis flows reject the library".
- The GHDL regression, and therefore CI, also analyzes every file in `src/`
  as VHDL-93 and fails if one is rejected or missing from the source list.
- The supported simulators are GHDL (the CI simulator) and the free Questa
  editions supplied by FPGA vendors, with Intel Questa FPGA Starter Edition
  as the reference.
- `lm_math_fpu_to_fpu`: signals used by one generate branch only are now
  declared in that branch, so Synplify no longer reports them in the other
  one. No functional change. Resolves "lm_math_fpu_to_fpu: Synplify reports
  multiple drivers and an undriven signal in the large-to-small path".

### Fixed

- `lm_math_fpu_div`: the valid pipeline is now initialized to `'0'` and
  cleared by `rst_n_i`. `dv_o` is low from start-up without a reset, an
  operation in flight when reset is asserted no longer produces `dv_o`, and
  a `dv_i` pulse during reset is ignored. Resolves "lm_math_fpu_div: valid
  pipeline has no initial value and is not cleared by rst_n_i".
- `lm_math_fpu_prod`: products in the largest finite binade
  (`[2^127, 2^128)` in single precision) were forced to `+-inf` with
  `error_o` clear; they now reach the rounder, which may still round them up
  to `+-inf`. Resolves "lm_math_fpu_prod: products in [2^127, 2^128)
  overflow to infinity".
- `lm_math_fpu_prod`: a product whose biased exponent before rounding is 0
  is now flushed to signed zero, as documented, instead of giving a wrong
  subnormal bit pattern. Tininess is decided before rounding. Resolves
  "lm_math_fpu_prod: FTZ misses results with pre-round biased exponent 0".
- `lm_math_fpu_to_fpu`, large-to-small: rounding now reads the guard bit,
  and a round-up of an all-ones mantissa carries into the exponent (and to
  `+-inf` from the largest finite exponent) instead of wrapping the
  mantissa to zero. Subnormal results are rounded at their own bit position.
  The module still rounds to nearest, ties away from zero. Resolves
  "lm_math_fpu_to_fpu: large-to-small rounding reads the wrong bit and wraps
  the mantissa".
- `lm_math_fpu_to_fpu`, small-to-large: the leading-zero count and the
  exponent subtraction are now sized from the generics. Before, simulation
  stopped on a bound check unless `g_dout_mant` was 33 to 64 and
  `g_dout_exp` at least 7, so half to single and double to quad did not
  work. Results for formats that worked before are unchanged. Resolves
  "lm_math_fpu_to_fpu: small-to-large fails a bound check unless g_dout_mant
  is 33 to 64 and g_dout_exp is at least 7".
- `scripts/run_synth_reports.py` now gives reliable results on all four
  vendors:
  - the `lut` column is filled, and utilization, Fmax and WNS each come
    from one named report per vendor (see `docs/USER_GUIDE.md`); Quartus
    timing is the worst operating corner, not the first one;
  - Diamond uses a valid default device and, on Windows, its `pnmainc`
    console; Libero creates its project and applies the clock constraint;
    both find the top in `lm_math_float_lib`;
  - a build without a utilization report or a setup timing result is a
    failure (`fail(no report)`, `fail(no timing)`), never a pass;
  - every tool runs with a time limit (`--timeout`, default 3600 s), so a
    tool that hangs or waits on a dialog no longer blocks the script;
  - on Windows only `.bat`, `.exe` and `.cmd` launchers are started.
- `sim/questasim`: the scripts now find the repository from the running
  `.do` file, so they work from any checkout and start folder, and keep
  their outputs under `build/questasim`. Resolves "sim/questasim:
  compile_lib.do resolves the repository root from the wrong path, so the
  Questa scripts cannot run from a checkout".

### Documentation

- README: module latencies corrected to match the RTL (`lm_math_fpu_prod`
  is `g_pipe_stages + 6`; `lm_math_fpu_div`, `lm_math_fpu_div2`,
  `lm_math_fpu_sqrt` and `lm_math_fpu_mult_cmplx` were also off), with a
  stated latency convention, and a reset contract for every module.
- The headers of the nine cores with a latency function point to the
  latency convention and to that function, and the `lm_math_fpu_sqrt`
  header states its input-dependent latency, correcting headers that were
  off by one clock.
- `lm_math_fpu_to_fpu`: the header documents its known limits (see Known
  issues) and that `g_dout_exp` must be at most 30.
- `docs/USER_GUIDE.md`: Questa setup for the free vendor editions, synthesis
  timeouts and failure statuses, generic overrides, the report each column
  comes from, and Linux notes for Diamond.
- `docs/VERIFICATION.md`: tested Questa editions and versions, and the
  expected Synplify `BN161` warnings with Diamond.
- `docs/SYNTHESIS_RESULTS.md`: synthesis and timing results of all 12 cores
  on four vendors at a 10 ns clock target for this release.

### Known issues

- "lm_math_fpu_to_fpu: small-to-large wraps the exponent when a subnormal
  input needs a subnormal output". Planned for 2.0.0.
- "Tool scripts: fallback cleanup, launcher search order and Quartus
  discovery". Script follow-ups; none affects the RTL or the regression
  results.
- The Fmax computed by `scripts/run_synth_reports.py` for Vivado and Libero
  does not include the minimum period of clock buffers and DSP blocks
  reported by the tool, so it is overstated when that minimum period is
  longer than the critical logic path. The published 1.1.0 table in
  `docs/SYNTHESIS_RESULTS.md` is corrected by hand.

## [1.0.0] - 2026

Initial public release of the self-contained VHDL-2008 floating-point
arithmetic library.

### Added

- Parametric floating-point cores in `lm_math_float_lib` (configurable
  exponent and mantissa widths):
  - `lm_math_fpu_sum` - add / subtract
  - `lm_math_fpu_prod` - product
  - `lm_math_fpu_div` - division
  - `lm_math_fpu_div2` - divide by two
  - `lm_math_fpu_sqrt` - square root
  - `lm_math_fpu_mult_cmplx` - complex product (3- and 4-multiplier structures)
  - `lm_math_fpu_rounding` - post-normalization rounding (four modes)
  - `lm_math_fix_to_fpu` / `lm_math_fpu_to_fix` - fixed/float conversion
  - `lm_math_fpu_to_fpu` - float format resize
  - `lm_math_fi_mult` - pipelined unsigned integer multiplier
  - `lm_math_int_div` - pipelined unsigned integer divider
  - `lm_math_float_pkg` - constants and helper functions
- 15 self-checking testbenches (693 documented checks) validating each
  core against an `ieee.float_pkg` golden reference, including normal
  arithmetic, IEEE special encodings, subnormal / flush-to-zero
  behavior, conversion boundaries, and mid-stream reset.
- GHDL regression runner (`scripts/run_ghdl_tests.py`) and QuestaSim /
  ModelSim scripts (`sim/questasim/`).
- GitHub Actions CI: public-content sanity checks and the GHDL
  self-checking regression.
- Documentation: `README.md`, `docs/USER_GUIDE.md`,
  `docs/REGRESSION_COVERAGE.md`, `docs/VERIFICATION.md`, and `TESTPLAN.md`.
- Apache-2.0 license with SPDX headers across all source and script files.

[Unreleased]: https://github.com/logimentor/lm_math_float/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/logimentor/lm_math_float/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/logimentor/lm_math_float/releases/tag/v1.0.0
