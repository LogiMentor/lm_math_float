<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Changelog

All notable changes to `lm_math_float` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `lm_math_float_pkg`: pure functions returning each core's latency as a
  function of its generics (`f_lm_fpu_sum_latency`, `f_lm_fpu_prod_latency`,
  `f_lm_fpu_div_latency`, `f_lm_fpu_div2_latency`,
  `f_lm_fpu_mult_cmplx_latency`, `f_lm_fpu_rounding_latency`,
  `f_lm_fix_to_fpu_latency`, `f_lm_fpu_to_fix_latency`,
  `f_lm_fpu_to_fpu_latency`). Additive; no existing declaration changes.
- `tb_lm_math_latency`: measures the latency of every core in the RTL: 23
  `dv_i`-driven DUTs, 2 `lm_math_fpu_sqrt` DUTs driven by a held
  `enable_i`, and `lm_math_fpu_rounding`. 26 checks: 24 against the package
  latency functions and 2 `lm_math_fpu_sqrt` checks against the
  README-documented values.
- README: per-module reset contract (reset port, polarity, and strategy for
  every module in `src/`).
- `scripts/run_synth_reports.py`: `--generic NAME=VALUE`, repeatable, takes
  a VHDL literal (integer, `std_logic` or boolean) and applies it to every
  selected module. Each override is checked against the entity declaration
  of every selected module before any tool runs, then translated for
  Vivado (`synth_design -generic`) and Quartus (`set_parameter`). Diamond
  and Libero stop with a "not yet verified" error when `--generic` is
  given, whether or not they are installed; `--tools auto` includes them, so
  `--generic` needs `--tools vivado,quartus`. Without `--generic` the
  generated Vivado and Quartus scripts are unchanged.
- `scripts/run_synth_reports.py`: the summary gains a `lut_unit` column
  (LUT6, ALM, LUT4 or 4LUT) and a `generics` column, and the markdown
  summary a `Generics:` line, so every result names its configuration.
- `scripts/run_questa_tests.py`: the gating QuestaSim / ModelSim run (local,
  not CI). It starts vsim in `build/questasim` with its transcript there,
  runs `sim/questasim/run_all.do`, and exits non-zero unless every run
  listed in `scripts/run_ghdl_tests.py` appears exactly once and passes.
  vsim is found from `--vsim`, `--questa-dir` or `PATH`; the license comes
  from the environment. Output lines are read with or without Questa's `#`
  prefix. A `** Error` or `** Fatal` line fails its run, even after `TEST
  PASSED`. A source or testbench that does not compile fails the regression
  and is named; `run_all.do` stops there instead of simulating an older
  compiled copy.
- `scripts/test_tool_scripts.py`: tests of the synthesis and QuestaSim
  scripts with fake tools (no vendor tool or license needed), also run in CI.

### Fixed

- `scripts/run_synth_reports.py`: the `lut` column of the summary was
  always empty (the Vivado pattern did not allow `Slice LUTs*`, and no
  pattern read Quartus ALMs). Utilization is now read from one named report
  per vendor: Vivado `utilization.rpt` (post-synthesis), Quartus
  `<module>.fit.summary` (post-fit), Diamond MAP report (post-map), Libero
  compile netlist resource report (post-compile). `reg`, `dsp` and `ram`
  come from the same reports.
- `scripts/run_synth_reports.py`, Diamond: the default device
  `LFE5U-25F-6CABGA381C` is not a valid part name; it is now
  `LFE5U-25F-6BG381C`. On Windows the script looks for `pnmainc`, Diamond's
  Tcl console there, instead of `diamondc`.
- `scripts/run_synth_reports.py`, Libero: `new_project` stopped with
  "directory exists already", because its location was the module directory
  that the script had created. The project is now created in `project/`
  under it. The imported SDC is now associated with synthesis,
  place-and-route and timing verification; before, Libero ignored it and
  the build had no clock constraint.
- `scripts/run_synth_reports.py`, Diamond and Libero: the top is now given
  with its library (`lm_math_float_lib`). Neither tool finds it otherwise,
  because the sources are not in `work`. Fmax and WNS now come from the
  place-and-route timing report of each tool; before, Fmax was empty and
  the Diamond WNS was read from a router table.
- `scripts/run_synth_reports.py` and `scripts/run_questa_tests.py`: a tool
  that fails to start or never exits (for example one that waits on an
  error dialog) no longer hangs the script. Every tool runs with stdin
  closed and a time limit (`--timeout`, default 3600 s); when it expires,
  the whole process tree is killed and the row is recorded as
  `fail(timeout)`. On Windows, if `taskkill` cannot start, only the launched
  process is killed and its child processes may survive. The synthesis
  script then continues with the next run, and at the end prints the last
  log lines and the log path of every failed row. A tool that exits with
  code 0 without a utilization report (Vivado does this when a system
  library is missing) was recorded as `pass`; it is now `fail(no report)`.
  With `--keep-build` the old reports of a module are deleted before its
  tool starts, so they cannot stand in for missing ones.
- `scripts/run_synth_reports.py` and `scripts/run_questa_tests.py`:
  `--timeout`, `LM_SYNTH_TIMEOUT` and `LM_QUESTA_TIMEOUT` reject `nan` and
  `inf`, which removed the time limit. 0 still means no limit.
- `scripts/run_synth_reports.py`, Quartus: Fmax and WNS were those of the
  first operating corner in the reports, not of the worst one. They are now
  the lowest restricted Fmax and the lowest setup slack over all corners in
  `<module>.sta.rpt`.
- `scripts/run_synth_reports.py`: Vivado and Quartus timing was searched in
  all logs and reports together, so an unrelated line could give the result.
  Each vendor's timing now comes from one named report, and a row without a
  setup timing result is `fail(no timing)`.
- `scripts/run_synth_reports.py`: the captured output of Vivado went to
  `vivado.log`, the file Vivado itself writes. Captured output now goes to
  `<tool>_stdout.log`, and Vivado gets explicit `-log` and `-journal` paths.
- `scripts/tool_process.py`: the tool's output stream is now closed on every
  path, including a timeout, an exception or an output reader thread that
  cannot start. In the last case the tool is also killed. A cleanup step that
  fails is reported on stderr; it does not skip the other steps or replace
  the original exception. Child processes that survive on Windows (see
  above) can keep the stream open until they end.
- `scripts/run_synth_reports.py`: on Windows, `--vivado-dir` picked
  Vivado's extensionless `bin/vivado` shell script, which Windows cannot
  start. Only `.bat`, `.exe` and `.cmd` launchers are used on Windows now,
  for every tool. An explicit path without extension finds the launcher next
  to it even when no file has the extensionless name; with no launcher there,
  the script stops with an error that names the path. The install-directory
  search also covers Diamond's `bin/lin64` and Libero's `Designer/bin` and
  `Libero/bin`.
- `sim/questasim/compile_lib.do` located the repository from `[info
  script]`, which under QuestaSim names the tool's own startup script, not
  the `.do` file, so every Questa script looked for sources in a fixed
  folder outside the repository and created its build folder there. It now
  uses `status file`, the path of the running `.do` file, so the scripts
  work from a fresh checkout and any start folder, and it moves the
  transcript under `build/questasim`. The other scripts run the
  `compile_lib.do` next to them, never one in the start folder. Resolves
  "sim/questasim: compile_lib.do resolves the repository root from the wrong
  path, so the Questa scripts cannot run from a checkout".
- `lm_math_fpu_to_fpu`, small-to-large direction: the leading-zero count
  `s_shift` and the exponent subtraction are now sized from the generics.
  `s_shift` was a fixed 7 bits wide, so simulation stopped on a bound check
  unless `g_dout_mant` was 33 to 64 and `g_dout_exp` at least 7: half to
  single (`5/10 -> 8/23`) and double to quad (`11/52 -> 15/112`) could not
  run, and Vivado synthesis of half to single failed with a width
  mismatch. Results for the
  formats that worked before are unchanged (single to double is
  bit-identical on 204,700 vectors), and latency is unchanged. Resolves
  "lm_math_fpu_to_fpu: small-to-large fails a bound check unless
  g_dout_mant is 33 to 64 and g_dout_exp is at least 7". The module header
  now also states that `g_dout_exp` must be at most 30 (`C_MAX_CAR_OUT` is
  a VHDL integer). New testbench `tb_lm_math_fpu_to_fpu_s2l`: a bit-exact
  small-to-large bench sized by testbench generics (default half to
  single), 22 cases in both signs (44 checks per run); on the previous RTL
  it stops at the start of simulation with the bound-check failure. The
  regression runs it at three formats: the default, 4/6 -> 5/20 (exponent
  subtraction wider than `g_dout_exp`) and 11/52 -> 15/112
  (`g_dout_mant` > 64). `scripts/run_ghdl_tests.py` gains `GENERIC_RUNS`,
  a list of extra testbench runs with generic overrides; the other
  benches run as before. The suite is now 17 testbenches in 19 runs with
  950 checks.
- `lm_math_fpu_to_fpu`, large-to-small direction: rounding now reads the
  guard bit (the first dropped mantissa bit) instead of the second one, and
  a round-up of an all-ones mantissa carries into the exponent instead of
  wrapping the mantissa to zero. A round-up from the largest finite exponent
  now gives `+-inf`. For example, double `(2 - 2^-23) + 2^-25` now gives
  `3FFFFFFF` (it gave `3F800000`, 1.0), and `(2 - 2^-23) + 2^-24` gives
  `40000000` (it gave `3FFFFFFF`). Subnormal results are rounded with the
  bit at their own position (it was always the bit for a shift of 0), the
  largest subnormal rounds up to the smallest normal (it wrapped to `+-0`),
  and half the smallest subnormal rounds up to it (it was flushed). The
  module rounds to nearest, ties away from zero, as before; latency is
  unchanged. Resolves "lm_math_fpu_to_fpu: large-to-small rounding reads
  the wrong bit and wraps the mantissa". `tb_lm_math_fpu_to_fpu` gains a
  bit-exact phase on a third DUT sized by testbench generics: 31 cases in
  both signs (62 checks), 44 of which fail on the previous RTL. The suite
  is now 16 testbenches with 818 checks.
- `lm_math_fpu_to_fpu`: the module header now documents two known limits
  that stay in this release: a subnormal input in the large-to-small
  direction is processed as if it had an implicit 1 (the result is still
  correct for every standard format pair), and the small-to-large
  direction wraps the exponent when a subnormal input needs a subnormal
  output ("lm_math_fpu_to_fpu: small-to-large wraps the exponent when a
  subnormal input needs a subnormal output").
- `lm_math_fpu_prod`: products in the largest finite binade
  (`[2^127, 2^128)` in single precision) now reach the rounder. They used to
  be forced to `+-inf`, with `error_o` clear. The rounder may still round
  such a product up to `+-inf`, for example a product just below `2^128`
  under round to nearest. Products of `2^128` or more before rounding still
  give `+-inf`. Resolves
  "lm_math_fpu_prod: products in [2^127, 2^128) overflow to infinity".
- `lm_math_fpu_prod`: a product whose biased exponent before rounding is 0
  (`[2^-127, 2^-126)` in single precision) is now flushed to signed zero,
  as documented. It used to be emitted as a subnormal bit pattern with a
  wrong value. Tininess is decided before rounding, so a product just below
  the smallest normal is flushed even when rounding would carry it up to
  the smallest normal; the module header now states this rule. Resolves
  "lm_math_fpu_prod: FTZ misses results with pre-round biased exponent 0".
  `tb_lm_math_fpu_prod` gains 17 bit-exact boundary vectors (34 checks);
  10 of them fail on the previous RTL. `tb_lm_math_fpu_mult_cmplx` now
  models the internal products' flush with the same before-rounding rule.
  The suite is now 16 testbenches with 756 checks.
- `lm_math_fpu_div`: the valid pipeline is now initialized to `'0'` and
  cleared by `rst_n_i`. `dv_o` is `'0'` from start-up without a reset, an
  operation in flight when reset is asserted no longer produces `dv_o`, and
  a `dv_i` pulse asserted while `rst_n_i = '0'` is ignored. Holding
  `dv_i = '0'` and ignoring `dv_o` for the module latency after start-up or
  reset release is no longer needed. Latency and arithmetic are unchanged.
  Resolves "lm_math_fpu_div: valid pipeline has no initial value and is not
  cleared by rst_n_i". `tb_lm_math_fpu_div_rst` gains 3 checks covering
  start-up, reset with an operation in flight, and `dv_i` during reset; the
  suite is now 16 testbenches with 722 checks.
- README: the `lm_math_fpu_prod` latency is `g_pipe_stages + 6` (as defined
  by `C_PIPE_LATENCY` in the RTL), not `g_pipe_stages + 8`.
- Clarify the README latency convention. Latency is the number of rising
  clock edges from the edge that accepts the input to the edge that produces
  the result, inclusive. For a fixed valid pipeline, this equals the register
  depth.
- Correct the README module table to match the RTL. `lm_math_fpu_div` is
  exactly `ceil((g_data_mant + 2) / g_chunk_size) + 7`, `lm_math_fpu_div2` is
  2 clocks, `lm_math_fpu_sqrt` completes special inputs in 1 clock, and
  `lm_math_fpu_mult_cmplx` is `g_pipe_stages + 16` or `g_pipe_stages + 26`
  depending on `g_architecture`.
- Source header comments: each core header now references the library
  latency convention and its `lm_math_float_pkg` latency function;
  `lm_math_fpu_sqrt` instead documents why it has none (its latency depends
  on the input). This corrects headers that counted one edge fewer than the convention
  (`lm_math_fix_to_fpu` stated 3 instead of 4; `lm_math_fpu_to_fix` and
  `lm_math_fpu_to_fpu` were also off by one) and the approximate figures in
  `lm_math_fpu_div` and `lm_math_fpu_sqrt`. Comment-only; no RTL change.

### Changed

- The synthesizable sources in `src/` are now VHDL-93, the standard most
  widely supported by synthesis tools, and still compile as VHDL-2008. The
  testbenches in `sim/` stay VHDL-2008. Two constructs changed, with no
  change in behavior, ports, generics or latency: the `else generate` in
  `lm_math_fi_mult` is now a second if-generate with the complementary
  condition (a flow that reads the sources as VHDL-93 stopped there), and
  two generate ranges in `lm_math_fpu_div` end at `'high - 1` instead of
  `'length - 2`, which strict VHDL-93 does not allow as a bound. Resolves
  "lm_math_fi_mult: else-generate requires VHDL-2008, so VHDL-93 synthesis
  flows reject the library".
- `scripts/run_ghdl_tests.py`, and so CI, also analyzes every file in `src/`
  with `--std=93` (in `build/ghdl93`) and fails if a file is rejected or is
  missing from `SRC_FILES`. The VHDL-2008 regression is unchanged and runs
  even when this check fails.
- The documented and tested Questa editions are now the free vendor editions,
  with Intel Questa FPGA Starter Edition as the reference.
- `lm_math_fpu_to_fpu`: the signals used by only one generate branch are
  declared in that branch, so Synplify no longer reports them as undriven
  in the other one; no functional change. Resolves "lm_math_fpu_to_fpu:
  Synplify reports multiple drivers and an undriven signal in the
  large-to-small path".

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

[1.0.0]: https://github.com/logimentor/lm_math_float/releases/tag/v1.0.0
