<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# User Guide

This guide explains how to integrate, simulate, and verify `lm_math_float`
in an FPGA-oriented VHDL project.

## Floating-Point Format

Every floating-point data port uses:

```text
[ sign | exponent | mantissa ]
```

The total width is:

```text
1 + g_data_exp + g_data_mant
```

For IEEE single-precision-like datapaths use `g_data_exp = 8` and
`g_data_mant = 23`. For double-precision-like datapaths use
`g_data_exp = 11` and `g_data_mant = 52`, subject to the resource and
latency impact of the selected module.

Every floating-point width generic (`g_data_*`, `g_din_*`, `g_dout_*`) is
checked at elaboration: an exponent width must be 3 to 30 and a mantissa
width at least 2. Outside these limits elaboration stops with
`severity failure`, before any width is computed, with a message such as
`lm_math_fpu_sum: g_data_exp = 2 is out of range; a floating-point exponent
width must be 3 to 30.` Fixed-point widths (`g_fix_*`) and the widths of
`lm_math_fi_mult` and `lm_math_int_div` are not bound by these limits.

> [!WARNING]
> **Vivado ignores VHDL assertions unless synthesis runs with `-assert`.**
> These width checks and the rounding-mode check below are assertions. In
> your own Vivado project, enable `-assert`: `synth_design -assert` in a
> non-project Tcl flow, or in project mode the synthesis option `-assert`
> (Tcl: `set_property STEPS.SYNTH_DESIGN.ARGS.ASSERT true [get_runs synth_1]`).
> Without it, an invalid width or `g_round_mode` synthesizes without any
> message (an invalid mode, such as a 1.x literal, then truncates); with it, Vivado stops with `[Synth 8-63] RTL assertion` and the
> core's message. `scripts/run_synth_reports.py` already passes `-assert`
> (see "Local FPGA Synthesis Reports").

## Rounding Mode

Every core with a `g_round_mode` generic (`lm_math_fpu_rounding`,
`lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div`, `lm_math_fpu_div2`,
`lm_math_fpu_mult_cmplx`) needs it in the generic map: it has no default.
Pass one of the `C_LM_FLOAT_*` constants of `lm_math_float_pkg` (see the
README "Rounding Modes" table), never a literal. Any other value stops
elaboration with `severity failure`:

```text
lm_math_fpu_sum: g_round_mode = 1 is not a rounding mode; use
C_LM_FLOAT_ROUND_EVEN (101), C_LM_FLOAT_ROUND_AWAY (108), C_LM_FLOAT_CEIL
(102), C_LM_FLOAT_FLOOR (104) or C_LM_FLOAT_TRUNC_ZERO (103) from
lm_math_float_pkg.
```

`C_LM_FLOAT_ROUND_AWAY` gives the 1.x default results. In this release only
`lm_math_fpu_rounding` supports `C_LM_FLOAT_ROUND_EVEN`; the other cores
stop elaboration on it with a message that lists the four modes they
support. `lm_math_fpu_div2` accepts `C_LM_FLOAT_ROUND_AWAY`,
`C_LM_FLOAT_CEIL`, `C_LM_FLOAT_FLOOR` and `C_LM_FLOAT_TRUNC_ZERO` but
truncates in every mode, as in 1.x; it rejects `C_LM_FLOAT_ROUND_EVEN`
until it rounds (milestone M6 of the issue "2.0.0 plan"), because no core
accepts a mode before it implements it. Integrators who
pass a mode through their own generics can check it with
`f_lm_float_valid_round_mode` and report `f_lm_float_round_mode_values`.

A design that instantiates `lm_math_fpu_rounding` directly connects the new
`sticky_i` input: the OR of every bit dropped below the round bit, or
`'0'` for the 1.x results. The README section "`lm_math_fpu_rounding` input
contract" gives the encoding of infinities and of an overflow before
rounding.

## Handshake Convention

Most modules use a simple valid pipeline:

```text
dv_i = '1' on an input clock edge
dv_o = '1' on the matching output clock edge
```

The data and error outputs are meaningful when `dv_o = '1'`. Modules without
an explicit reset rely on initialized pipeline-valid registers so `dv_o`
starts at `'0'` in simulation and on FPGA flows that preserve register
initialization.

`lm_math_fpu_sqrt` uses a different handshake: it accepts an input on the edge
that samples `enable_i = '1'` while idle and flags the result with `done_o`.
For repeated operations, the FSM must sample `enable_i = '0'` on a rising edge
while in the done state (`done_o = '1'`): that edge returns it to idle and
`done_o` drops. While `enable_i` stays `'1'`, the FSM holds the result with
`done_o = '1'`, and the next operation is accepted only on a later edge that
samples `enable_i = '1'` while idle. `lm_math_fpu_rounding` and
`lm_math_fi_mult` have no handshake. See the latency convention in the README
"Modules" section.

`lm_math_fpu_div` and `lm_math_fpu_sqrt` expose `rst_n_i` because they contain
state that must be explicitly cleared during operation.

## Error Outputs and Special Encodings

Several modules expose an `error_o` port. The exact bit layout is documented
in each module header and exercised by the matching testbench.

Important rule for users: when a module documents `dout_o` as not
IEEE-conformant for flagged special inputs, downstream logic must check
`error_o` before consuming `dout_o`.

The library intentionally documents per-module behavior rather than claiming
full IEEE-754 compliance across every special case. This keeps the RTL small
and makes unsupported cases visible at the interface.

## Subnormal Behavior

Subnormal handling is module-specific:

| Module | Behavior |
|---|---|
| `lm_math_fpu_sum` | Handles subnormal arithmetic in the data path. |
| `lm_math_fpu_div2` | Handles denormal input to denormal output for covered cases. |
| `lm_math_fpu_div` | Includes tested denormal and boundary division cases. |
| `lm_math_fpu_prod` | Flushes products below the smallest normal to signed zero, deciding tininess before rounding, while selected subnormal-input normal-result cases are supported. |
| `lm_math_fpu_sqrt` | Positive denormal input returns `+0` and flags `error_o`. |
| `lm_math_fpu_to_fpu` | Large to small: results below the smallest normal are rounded to the nearest subnormal, ties away from zero; values below half the smallest subnormal give signed zero, and the largest subnormal can round up to the smallest normal. A subnormal input is processed as if it had an implicit 1, which still gives the correct signed zero for every standard format pair. Small to large: a denormal input is normalized into a normal output. Let `C_DELTA_BIAS = 2**(g_dout_exp - 1) - 2**(g_din_exp - 1)`. A denormal input whose mantissa field has `C_DELTA_BIAS` or more leading zeros would need a subnormal output, and the result is wrong in one of two ways. With exactly `C_DELTA_BIAS` leading zeros the exponent becomes 0 and the normalization drops the leading mantissa bit, giving a wrong value (for example 5/49 -> 7/60, where the smallest subnormal input gives +-0). With more than `C_DELTA_BIAS` leading zeros the exponent wraps (for example 5/50 -> 7/60, where the smallest subnormal input gives +-inf). This is possible only when `g_din_mant > C_DELTA_BIAS`, that is `g_din_mant > 2**(g_dout_exp - 1) - 2**(g_din_exp - 1)`. Single to double (`C_DELTA_BIAS` 896, 23-bit input mantissa) is not affected. See the module header. |
| converters and composite modules | Behavior is documented in the module and testbench headers. |

Use the module header plus `TESTPLAN.md` as the contract for edge cases.

## Compile Order

Use this order for both simulation and synthesis:

```text
lm_math_float_internal_pkg.vhd
lm_math_float_pkg.vhd
lm_math_fi_mult.vhd
lm_math_int_div.vhd
lm_math_fpu_rounding.vhd
lm_math_fpu_sum.vhd
lm_math_fpu_prod.vhd
lm_math_fpu_div.vhd
lm_math_fpu_div2.vhd
lm_math_fpu_sqrt.vhd
lm_math_fix_to_fpu.vhd
lm_math_fpu_to_fix.vhd
lm_math_fpu_to_fpu.vhd
lm_math_fpu_mult_cmplx.vhd
```

Analyze all of these files into `lm_math_float_lib`. They are VHDL-93 and also
compile as VHDL-2008, so either tool setting works. The testbenches in `sim/`
use `ieee.float_pkg` and must be analyzed as VHDL-2008, together with a
VHDL-2008 build of the library.

## GHDL Regression

Run:

```sh
python3 scripts/run_ghdl_tests.py
```

The script:

1. Creates `build/ghdl93` and `build/ghdl`.
2. Checks that every VHDL file in `src/` is in its source list.
3. Analyzes every source as VHDL-93 (`--std=93`) in `build/ghdl93`.
4. Analyzes all sources as VHDL-2008 into `lm_math_float_lib` in `build/ghdl`.
5. Analyzes, elaborates, and runs every testbench as VHDL-2008.
6. Requires a `TEST PASSED` marker from every bench.
7. Runs `tb_lm_math_generic_checks`: once with valid generics (every core
   elaborates), then once per entry of `ELAB_FAIL_RUNS` with invalid
   generics. Each of those runs passes only if the simulation fails,
   prints no `TEST PASSED`, and its output contains the core's message.

A source that is missing from the list or is not valid VHDL-93 fails the run
(exit code 1). The VHDL-2008 regression still runs, so one run reports both
results.

Useful options:

```sh
python3 scripts/run_ghdl_tests.py --stop-time 500us
python3 scripts/run_ghdl_tests.py --ghdl /path/to/ghdl
python3 scripts/run_ghdl_tests.py --keep-build
```

The testbenches finish with a passive `wait`, so the runner uses a stop time
and checks the pass marker in the simulator output.

All GHDL work files, elaboration outputs, and temporary executables are kept
under `build/ghdl` and `build/ghdl93`, which are ignored by git. The
repository root should remain free of generated simulator files after a normal
regression run.

The regression matrix covers every public source module directly. See
[`REGRESSION_COVERAGE.md`](REGRESSION_COVERAGE.md) for the module-to-test
mapping and the non-exhaustive edge cases that remain outside the pass suite.

## Questa Regression

Besides GHDL, the supported simulators are the free Questa editions that FPGA
vendors provide. The reference is Intel Questa FPGA Starter Edition:

1. Install it with Quartus (Lite or Standard). It goes in the `questa_fse`
   folder of the Quartus installation. Version 2025.2 calls itself "Questa
   Altera Starter FPGA Edition".
2. Get its license file from Intel's self-service licensing center. The
   license is free but tied to one machine (its network card), so each
   machine needs its own license file.
3. Set the license environment variable to that file, in the shell that
   starts Python (the runner passes its environment to vsim). The variable to
   use can depend on the release: check the licensing guide of the release in
   use.

These two setups ran the full suite:

| Starter Edition | Host | License variable set |
|---|---|---|
| 2025.2 (Quartus 25.1std) | Linux | `SALT_LICENSE_SERVER` only |
| 2023.3 (Quartus Prime Lite 23.1std) | Windows | `LM_LICENSE_FILE` only, as a user environment variable, with a machine-specific license file |

The release notes of version 2025.2 say that `LM_LICENSE_FILE` and
`MGLS_LICENSE_FILE` are deprecated from version 2025.1, in favor of
`SALT_LICENSE_SERVER`.

Also tested: Questa Lattice OEM Edition 2024.2, in the `questasim` folder of
Lattice Diamond 3.14, and QuestaSim Pro Microchip Edition 2025.3, in the
`QuestaSim_Pro` folder of Microchip Libero SoC 2026.1. Give that folder to
`--questa-dir`. In the tested setup, a floating license served by a license
server, both ran with `SALT_LICENSE_SERVER` set to that server, and the
Microchip edition did not start with only `LM_LICENSE_FILE` set to it.

Run the full suite, as a local check (GHDL is the gating simulator). On
Linux:

```sh
python3 scripts/run_questa_tests.py
python3 scripts/run_questa_tests.py --questa-dir /path/to/questa_fse
```

On Windows, where `python3` is often missing, use `python`:

```sh
python scripts/run_questa_tests.py --questa-dir C:/intelFPGA_lite/23.1std/questa_fse
```

If the license is not valid, vsim stops before any bench runs, with a message
such as `Unable to checkout 'intelqsimstarter' license`, and the runner
reports every run as not run and exits with code 1.

`scripts/run_questa_tests.py` creates `build/questasim`, starts vsim there
with `-l build/questasim/transcript`, runs `sim/questasim/run_all.do`, and
counts `TEST PASSED` / `TEST FAILED` per run. It exits non-zero unless every
run listed in `scripts/run_ghdl_tests.py` (`TB_LIST` and `GENERIC_RUNS`)
passes, appears exactly once, and no other run appears. vsim is found from
`--vsim`, then `--questa-dir` (the install or `bin` directory; also
`LM_QUESTA_DIR`), then `PATH`. The license is taken from the environment; the
script never sets it. vsim runs with stdin closed and is killed after
`--timeout` seconds (default 3600; also `LM_QUESTA_TIMEOUT`), which fails the
run.

A run also fails when its output has a `** Error` or `** Fatal` line, even if
it ends with `TEST PASSED`. If a source or a testbench does not compile,
`run_all.do` stops there, so no bench runs on an older compiled copy, and the
script fails and names the file first.

Run one bench by hand, from `build/questasim` (create it first):

```sh
cd build/questasim
vsim -c -do ../../sim/questasim/run_tb_lm_math_fpu_sum.do -do "quit -f"
```

`compile_lib.do` finds the repository from the path of the running `.do`
file (Questa's `status file`), so the scripts work from any folder.
Libraries, `modelsim.ini`, waveform files and the transcript go under
`build/questasim`. vsim writes the first lines of its transcript in the
folder it starts in, which is why manual runs start in `build/questasim`.

## Local FPGA Synthesis Reports

The repository includes a local synthesis/timing runner for workstation use:

```sh
python3 scripts/run_synth_reports.py --list-tools
python3 scripts/run_synth_reports.py --tools auto
```

The script supports Vivado, Quartus, Diamond, and Libero when their command
line tools are installed on the local machine. The intended setup is to point
the script at the vendor installation directories, then run the selected
tools. It generates one vendor script per module and writes:

```text
build/synth/synthesis_summary.md
build/synth/synthesis_summary.csv
build/synth/<tool>/<module>/
```

Edit the configuration block at the top of
`scripts/run_synth_reports.py` before collecting release numbers. The key
settings are:

| Setting | Purpose |
|---|---|
| `HOST_PLATFORM` | `auto`, `windows`, or `linux`. |
| `CLOCK_PERIOD_NS` | Clock constraint used for the generated builds. |
| `TOOL_INSTALL_DIRS` | Vendor install directory or `bin` directory per tool. |
| `TOOL_EXECUTABLES` | Executable name or absolute path when the default name is not right. |
| `TOOL_TIMEOUT_S` | Limit in seconds for one tool run (default 3600, 0 for no limit). |
| `VIVADO_PART` | Xilinx part for Vivado runs. |
| `QUARTUS_FAMILY`, `QUARTUS_DEVICE` | Intel target for Quartus runs. |
| `DIAMOND_DEVICE`, `DIAMOND_SYNTH` | Lattice target and synthesis engine. |
| `LIBERO_*` | Microchip family, die, package, and speed grade. |

The target and engine settings can also be set without editing the file,
through environment variables with an `LM_SYNTH_` prefix:
`LM_SYNTH_VIVADO_PART`, `LM_SYNTH_QUARTUS_FAMILY`,
`LM_SYNTH_QUARTUS_DEVICE`, `LM_SYNTH_DIAMOND_DEVICE`,
`LM_SYNTH_DIAMOND_SYNTH`, `LM_SYNTH_LIBERO_FAMILY`, `LM_SYNTH_LIBERO_DIE`,
`LM_SYNTH_LIBERO_PACKAGE` and `LM_SYNTH_LIBERO_SPEED`.

The directory settings can also be supplied without editing the file:

```sh
python3 scripts/run_synth_reports.py --vivado-dir /opt/Xilinx/Vivado/2024.2
python3 scripts/run_synth_reports.py --quartus-dir C:/intelFPGA_lite/23.1std/quartus
python3 scripts/run_synth_reports.py --diamond-dir C:/lscc/diamond/3.13
python3 scripts/run_synth_reports.py --libero-dir C:/Microchip/Libero_SoC_v2024.2
```

Equivalent environment variables are `LM_SYNTH_VIVADO_DIR`,
`LM_SYNTH_QUARTUS_DIR`, `LM_SYNTH_DIAMOND_DIR`, and `LM_SYNTH_LIBERO_DIR`.

On Windows the script only starts launchers with a `.bat`, `.exe` or `.cmd`
extension: with `--vivado-dir` it picks `bin/vivado.bat`, not the
extensionless `bin/vivado` shell script, which Windows cannot start. An
explicit extensionless path is replaced by a `.bat` / `.exe` / `.cmd` file
next to it, or stops with an error when there is none. Diamond's Tcl console
is `pnmainc.exe` on Windows (for example `bin/nt64/pnmainc.exe`) and
`diamondc` on Linux; the script looks for the one that matches the host.

### Timeouts and failures

Every tool runs with stdin closed and a time limit per run (one module on one
tool): `--timeout SECONDS`, or `LM_SYNTH_TIMEOUT`, default 3600. This covers a
tool that waits on an error dialog, which would otherwise block the script.
When the limit expires, the tool and every process it started are killed, the
row is recorded as `fail(timeout)`, and the next run starts. A tool that
cannot be started is recorded as `fail(not started)`, a tool that exits with
code 0 without a complete utilization report as `fail(no report)`, one
without a setup timing result as `fail(no timing)`, and any other failure as
`fail(<exit code>)`.

Killing every process needs `taskkill` on Windows and `ps` on Linux. If
`taskkill` cannot start, only the launched process is killed: its child
processes may survive, and keep the tool's output open until they end. If `ps`
cannot start, only the tool's process group is killed. The timeout message in
the captured output says which of these happened.

The script captures what each tool prints in `<tool>_stdout.log`, in the
module's directory. Vivado also writes its own `vivado.log` and `vivado.jou`
there. At the end, the script prints the last lines of the log and the log
path for every failed row, and exits with code 1 if there is one. The log is
`vivado.log` for an error in Vivado, if it wrote one, and the captured output
in every other case.

`--keep-build` keeps the build directories of earlier runs. The old reports of
a module that runs again are still deleted before its tool starts, so a row
never shows the numbers of a previous run. Both summaries
(`synthesis_summary.csv` and `synthesis_summary.md`) are written again with
only the modules and tools of the current run: rows of earlier runs are not
kept. Copy the summaries, or use another `--output-dir`, to keep them.

`scripts/test_tool_scripts.py` checks these rules, and those of the Questa
runner, with fake tools. It needs no vendor tool and no license.

### Generic overrides

`--generic NAME=VALUE` overrides a generic of the synthesized top. It may be
repeated, applies to every module selected with `--module`, and takes a VHDL
literal.

A generic without a default needs a value for a module to elaborate as a top
level. The script's `SYNTH_DEFAULT_GENERICS` table supplies one per module:
`g_round_mode=108` (`C_LM_FLOAT_ROUND_AWAY`, the 1.x results, so campaigns
stay comparable with 1.1.0) for `lm_math_fpu_rounding`, `lm_math_fpu_sum`,
`lm_math_fpu_prod`, `lm_math_fpu_div`, `lm_math_fpu_div2` and
`lm_math_fpu_mult_cmplx`. A core's entry changes to `C_LM_FLOAT_ROUND_EVEN`
(101) in the release that makes the core support it. `--generic` replaces a
table entry; because every `--generic` must exist on every selected module,
select only those six modules to override `g_round_mode`, for example
`--module lm_math_fpu_sum --generic g_round_mode=102`. A generic without a
default that neither the table nor `--generic` supplies stops the run before
any tool starts. Vivado runs `synth_design` with `-assert`, so a core's
elaboration check (an invalid rounding mode or width) stops Vivado as it
stops the other tools; without `-assert` Vivado skips VHDL assertions (see
the warning under "Floating-Point Format"). Before any tool runs, the script checks each override against the
entity declaration of every selected module and stops on a name that is not
declared or a literal that does not fit the declared type:

| Declared type | Literal | Vivado (`synth_design -generic`) | Quartus (`set_parameter`) | Diamond (`HDL_PARAM`) and Libero (`set_option -hdl_param`) |
|---|---|---|---|---|
| `integer`, `natural`, `positive` (and ranges) | `8` | `NAME=8` | `8` | `8` |
| `std_logic` | `'0'`, `'1'` | `NAME=1'b0`, `NAME=1'b1` | `'0'`, `'1'` | `'0'`, `'1'` |
| `boolean` | `true`, `false` | `NAME=1'b1`, `NAME=1'b0` | `true`, `false` | `true`, `false` |

Other types are rejected. `--generic` works on all four vendors:

- Diamond: the generated project sets the implementation option
  `HDL_PARAM` (the "HDL Parameters" row of the implementation properties) to
  a Tcl list of `NAME=VALUE`; Diamond's Synplify flow passes each element to
  Synplify Pro as `set_option -hdl_param -set NAME {VALUE}`. In the tested
  Diamond 3.14 LSE flow, several integer overrides, including `10`, `23` and
  `52`, were interpreted as strings and failed elaboration. Generic values,
  from `--generic` or from `SYNTH_DEFAULT_GENERICS`, therefore require the
  Synplify flow (`LM_SYNTH_DIAMOND_SYNTH=synplify`, the default): with
  `LM_SYNTH_DIAMOND_SYNTH=lse` the script stops before any tool starts when
  a selected module is built with generics, which includes the six
  rounding-mode cores.
- Libero: the script writes `synplify_generics.tcl` in the module's work
  directory, one `set_option -hdl_param -set NAME {VALUE}` per override, and
  points the `SYNPLIFY_TCL_FILE` parameter of the `SYNTHESIZE` tool at it.

Synplify reports each override in its log (`*.srr`) as `Setting default value
for generic NAME to VALUE`, and stops on a VHDL `assert ... severity failure`
that the new values trip, so a rejected configuration is a failed row. Large
formats can need more I/Os than the default Diamond device has (197 on the
`LFE5U-25F-6BG381C`; `lm_math_fpu_sum` at 11/52 needs 200): set
`LM_SYNTH_DIAMOND_DEVICE` to a larger package, for example
`LFE5U-85F-6BG756C`. Quote `std_logic` literals for the shell, for example
`--generic "g_is_signed='0'"`. The summary records the generics: a
`--generic:` line with the overrides, and per row the generics that row was
built with (`--generic` and the table): a `Generics` column in
`synthesis_summary.md` and a `generics` column (`NAME=VALUE;NAME=VALUE`,
empty when every generic keeps its default) in `synthesis_summary.csv`. Use a separate `--output-dir` per configuration so
results are not overwritten.

### Utilization columns

Each vendor's utilization comes from one report, at the stage below. The
`lut_unit` column names the unit of the `lut` column.

| Tool | Report (under `build/synth/<tool>/<module>/`) | Stage | `lut` (`lut_unit`) | `reg` | `dsp` | `ram` |
|---|---|---|---|---|---|---|
| Vivado | `utilization.rpt` | post-synthesis | `Slice LUTs` (LUT6) | `Slice Registers` | `DSPs` | `Block RAM Tile` |
| Quartus | `<module>.fit.summary` | post-fit | `Logic utilization (in ALMs)` (ALM) | `Total registers` | `Total DSP Blocks` | `Total block memory bits` |
| Diamond | MAP report (`*.mrp`) | post-map | `Number of LUT4s` (LUT4) | `Number of registers` | `MULT18X18D` | `Number of block RAMs` |
| Libero | `*_compile_netlist_resources.rpt` | post-compile, before placement | `4LUT` (4LUT) | `DFF` | `Math` | `LSRAM` + `uSRAM` |

Useful commands:

```sh
python3 scripts/run_synth_reports.py --emit-only --tools vivado,quartus
python3 scripts/run_synth_reports.py --module lm_math_fpu_prod
python3 scripts/run_synth_reports.py --clock-period 5.0
python3 scripts/run_synth_reports.py --vivado-dir /path/to/Vivado/2024.2
python3 scripts/run_synth_reports.py --tools vivado,quartus --module lm_math_fpu_prod \
    --generic g_pipe_stages=3 --output-dir build/synth_prod_pipe3
```

Fmax and WNS (worst setup slack) of each vendor come from one report, never
from a log:

| Tool | Report | WNS | Fmax |
|---|---|---|---|
| Vivado | `timing.rpt` | WNS of the Design Timing Summary (all corners) | `1 / (period - WNS)`, with the `clk_i` period of the same report |
| Quartus | `<module>.sta.rpt` | lowest `Setup Summary` slack of all operating corners | lowest `Restricted Fmax` of all operating corners |
| Diamond | TRACE report (`*.twr`), setup section | first (worst) entry of the `clk_i` frequency preference | maximum frequency of that preference |
| Libero | `*_max_timing_multi_corner.xml` | worst slack of `clk_i` | `1 / (period - WNS)`, with the period of the same row |

Hold, recovery and removal results are not used. Pulse width tables are not
used either, but two values include such limits: the Quartus restricted Fmax
(minimum period and pulse width of the device) and the Diamond preference
(minimum pulse width of the clock pad). Quartus gives an Fmax for the slow
corners only.

Utilization is read from the reports in the table in "Utilization columns";
report formats can change across tool versions, so keep the raw
reports under `build/synth/<tool>/<module>/` with any published result.

### Linux notes

- **One environment per tool.** Vendor setup scripts overwrite each other's
  variables, `LM_LICENSE_FILE` in particular, so the last one sourced wins and
  the other tools lose their license. Run each tool in its own subshell that
  sources only its own setup script, with one `--output-dir` per tool:

  ```sh
  ( source /path/to/vivado-setup.sh
    python3 scripts/run_synth_reports.py --tools vivado \
        --output-dir build/synth_vivado )
  ( source /path/to/diamond-setup.sh
    python3 scripts/run_synth_reports.py --tools diamond \
        --diamond-dir /path/to/diamond/3.14 --output-dir build/synth_diamond )
  ```

- **Vivado on a recent distribution.** Vivado can need system libraries that
  the distribution no longer provides. With Vivado 2024.1 the log then says
  `libtinfo.so.5: cannot open shared object file`, and Vivado still exits with
  code 0. The install directory has a copy of these libraries; put it on the
  library path in the Vivado subshell only:

  ```sh
  export LD_LIBRARY_PATH="/path/to/Vivado/lib/lnx64.o/Rhel/9${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  ```

- **Diamond and libstdc++.** Preload the system `libstdc++` for Diamond and its
  bundled Synplify: their bundled copies are older than the version that recent
  system libraries require. Without the preload, synthesis stops with messages
  such as ``version `GLIBCXX_3.4.30' not found``. Set it in the Diamond
  subshell only, after the setup script. The path depends on the distribution:

  ```sh
  export LD_PRELOAD="/lib/x86_64-linux-gnu/libstdc++.so.6${LD_PRELOAD:+:$LD_PRELOAD}"
  ```

Generated outputs are allowed only under `build/`. The repository hygiene
check fails on known simulator, synthesis, implementation, log, waveform, and
object files found in the repository root or normal source/script/doc trees.

## CI

The GitHub Actions workflow runs two jobs:

| Job | Purpose |
|---|---|
| `repo-hygiene` | Verifies license/header/content/history/output hygiene. |
| `ghdl-regression` | Installs GHDL, checks that `src/` is VHDL-93, runs all self-checking benches and the script tests, then checks that generated files stayed under `build/`. |

The CI is intentionally simulator-open-source-first. The Questa scripts are
for local runs with the free Intel Questa FPGA Starter Edition.

## Integration Checklist

Before using a module in production logic:

1. Pick the exponent and mantissa width (exponent 3 to 30, mantissa at
   least 2).
2. Confirm the module supports that shape through its generic assertions.
   Give `g_round_mode` a `C_LM_FLOAT_*` constant on every core that has it.
   In Vivado, synthesize with `-assert` (`synth_design -assert`, or
   `STEPS.SYNTH_DESIGN.ARGS.ASSERT` on the synthesis run); otherwise Vivado
   skips these assertions.
3. Budget the module latency as defined by the latency convention in the
   README "Modules" section. The cores in the README "Latency Functions"
   table have a matching `f_lm_*_latency` function in `lm_math_float_pkg`.
   `lm_math_fi_mult`, `lm_math_int_div` and `lm_math_fpu_sqrt` have none;
   the `lm_math_fpu_sqrt` latency depends on the input, so wait for
   `done_o`.
4. For modules with a handshake, gate output consumption with the module's
   valid output (`dv_o`, or `done_o` for `lm_math_fpu_sqrt`). Modules with no
   handshake (`lm_math_fpu_rounding`, `lm_math_fi_mult`) have no valid output
   to gate on.
5. Gate special-input behavior with `error_o` when present.
6. Decide whether the documented subnormal behavior is acceptable.
7. Run the matching testbench after any local modification.

## Public Release Checklist

Before publishing from a local working copy:

1. Run `python3 scripts/check_repo_hygiene.py`.
2. Run `python3 scripts/check_repo_hygiene.py --all-refs` on the public
   mirror or a clone that only contains refs intended for publication.
3. Install local hooks with
   `pre-commit install --hook-type pre-commit --hook-type commit-msg --hook-type pre-push`.
4. Run `python3 scripts/run_ghdl_tests.py` on a machine with GHDL.
5. Run `python3 scripts/run_questa_tests.py` with Intel Questa FPGA Starter
   Edition.
6. Publish only the reviewed public branch. Do not push local archive,
   experiment, or mirror refs to the public repository.
