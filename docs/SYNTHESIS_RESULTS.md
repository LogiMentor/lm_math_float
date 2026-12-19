<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Synthesis Results

This page publishes the synthesis and timing results of the `lm_math_float`
1.1.0 release campaign: the 12 synthesizable tops in `src/` built with their
default generics on four FPGA vendors, with a 10 ns clock target (100 MHz)
on `clk_i`. They were produced with `scripts/run_synth_reports.py`, one tool
per run, on Linux, except four Fmax values corrected by hand (see the
notes under the results table). See `docs/USER_GUIDE.md` for how to
reproduce them and for the report each column is read from.

The figures describe one build of each top on one device with one tool
version. They are not guarantees and are not comparable across vendors,
devices or tool versions: figures from different tool versions are not
comparable, even on the same device, and logic is counted in different
units on each vendor.

## Tools and Targets

| Tool | Version | Device | Synthesis engine | Flow | Clock target |
|---|---|---|---|---|---|
| AMD Vivado | 2024.1 | Artix-7 `xc7a35tcsg324-1` | Vivado synthesis (out of context) | synthesis, place and route | 10 ns |
| Intel Quartus Prime Lite | 25.1std.0 | Cyclone V `5CSEMA5F31C6` | Quartus Analysis & Synthesis | full compile (fit) | 10 ns |
| Lattice Diamond | 3.14.0.75.2 | ECP5 `LFE5U-25F-6BG381C` | Synplify Pro V-2023.09L-2 | synthesis, map, place and route | 10 ns |
| Microchip Libero SoC | 2026.1.0.17 | PolarFire `MPF100T`, `FCG484`, speed `-1` | Synplify Pro Y-2026.03M | synthesis, place and route, timing verification | 10 ns |

Timing (Fmax and WNS) is post-place-and-route on every tool; WNS is the
worst setup slack against the 10 ns target. Quartus timing is the worst of
its four operating corners, and its Fmax the lowest restricted Fmax of the
slow corners. Utilization is post-synthesis on Vivado, post-fit on Quartus,
post-map on Diamond and post-compile on Libero.

## What the Timing Figures Cover

- Timing covers register-to-register paths on the single 10 ns clock
  `clk_i`. No input or output delays are constrained, so paths from input
  ports and to output ports are not timed.
- The Libero figures are post-layout, the worst of the three SmartTime
  operating corners. The dividers (`lm_math_int_div`, `lm_math_fpu_div`)
  are faster on PolarFire because each iteration maps to a single
  subtractor on the carry chain, whose carry-out is the compare result;
  this was checked on the critical path, and Synplify retiming is off.
- Quartus RAM bits in `lm_math_fi_mult`, `lm_math_fpu_sum`,
  `lm_math_fpu_prod`, `lm_math_fpu_div` and `lm_math_fpu_mult_cmplx` come
  from delay lines mapped into block memory (`altshift_taps` inference),
  which Quartus does by default.
- Diamond `lm_math_fi_mult` Fmax of 200 MHz is the clock pin pulse width
  limit, not a logic path.

## Timing Closure at 10 ns

A top closes timing when its WNS is 0 or more. All 48 builds completed.

| Core | Vivado | Quartus | Diamond | Libero |
|---|---|---|---|---|
| `lm_math_fi_mult` | yes | yes | yes | yes |
| `lm_math_int_div` | **no** (WNS -6.84 ns) | **no** (WNS -6.40 ns) | **no** (WNS -5.98 ns) | yes |
| `lm_math_fpu_rounding` | yes | yes | yes | yes |
| `lm_math_fpu_sum` | yes | yes | yes | yes |
| `lm_math_fpu_prod` | yes | **no** (WNS -0.86 ns) | **no** (WNS -2.53 ns) | yes |
| `lm_math_fpu_div` | **no** (WNS -6.86 ns) | **no** (WNS -5.95 ns) | **no** (WNS -5.68 ns) | yes |
| `lm_math_fpu_div2` | yes | yes | yes | yes |
| `lm_math_fpu_sqrt` | yes | yes | **no** (WNS -3.17 ns) | yes |
| `lm_math_fix_to_fpu` | yes | yes | yes | yes |
| `lm_math_fpu_to_fix` | yes | yes | yes | yes |
| `lm_math_fpu_to_fpu` | yes | yes | yes | yes |
| `lm_math_fpu_mult_cmplx` | yes | **no** (WNS -0.11 ns) | **no** (WNS -3.82 ns) | yes |

Tops that do not close timing at 10 ns with their default generics:

- Vivado: `lm_math_int_div` (WNS -6.84 ns), `lm_math_fpu_div` (-6.86 ns).
- Quartus: `lm_math_int_div` (-6.40 ns), `lm_math_fpu_prod` (-0.86 ns),
  `lm_math_fpu_div` (-5.95 ns), `lm_math_fpu_mult_cmplx` (-0.11 ns).
- Diamond: `lm_math_int_div` (-5.98 ns), `lm_math_fpu_prod` (-2.53 ns),
  `lm_math_fpu_div` (-5.68 ns), `lm_math_fpu_sqrt` (-3.17 ns),
  `lm_math_fpu_mult_cmplx` (-3.82 ns).
- Libero: none.

`lm_math_fpu_div` instantiates `lm_math_int_div`, and
`lm_math_fpu_mult_cmplx` instantiates `lm_math_fpu_prod`. Configurations
other than the default generics were not built in this campaign.

## Results

Status `pass` means the build completed and every report was read. The
Logic column carries its unit: LUT6 (Vivado), ALM (Quartus), LUT4 (Diamond),
4LUT (Libero). RAM is Block RAM tiles on Vivado, block memory bits on
Quartus (shift registers mapped to memory), block RAMs on Diamond and
LSRAM plus uSRAM blocks on Libero.

| Tool | Core | Status | Fmax (MHz) | WNS (ns) | Timing at 10 ns | Logic | Registers | DSP | RAM |
|---|---|---|---:|---:|---|---:|---:|---:|---:|
| Vivado | `lm_math_fi_mult` | pass | 464.25 \* | 8.04 | met | 0 LUT6 | 17 | 2 | 0 |
| Vivado | `lm_math_int_div` | pass | 59.39 | -6.84 | **not met** | 1045 LUT6 | 325 | 0 | 0 |
| Vivado | `lm_math_fpu_rounding` | pass | 232.34 | 5.70 | met | 29 LUT6 | 66 | 0 | 0 |
| Vivado | `lm_math_fpu_sum` | pass | 164.15 | 3.91 | met | 557 LUT6 | 419 | 0 | 0 |
| Vivado | `lm_math_fpu_prod` | pass | 103.61 | 0.35 | met | 450 LUT6 | 347 | 2 | 0 |
| Vivado | `lm_math_fpu_div` | pass | 59.33 | -6.86 | **not met** | 1450 LUT6 | 700 | 0 | 0 |
| Vivado | `lm_math_fpu_div2` | pass | 294.64 | 6.61 | met | 20 LUT6 | 66 | 0 | 0 |
| Vivado | `lm_math_fpu_sqrt` | pass | 115.47 | 1.34 | met | 315 LUT6 | 233 | 0 | 0 |
| Vivado | `lm_math_fix_to_fpu` | pass | 168.10 | 4.05 | met | 110 LUT6 | 100 | 0 | 0 |
| Vivado | `lm_math_fpu_to_fix` | pass | 221.09 | 5.48 | met | 125 LUT6 | 118 | 0 | 0 |
| Vivado | `lm_math_fpu_to_fpu` | pass | 161.50 | 3.81 | met | 96 LUT6 | 119 | 0 | 0 |
| Vivado | `lm_math_fpu_mult_cmplx` | pass | 102.30 | 0.23 | met | 2713 LUT6 | 1813 | 8 | 0 |
| Quartus | `lm_math_fi_mult` | pass | 296.38 | 6.63 | met | 4 ALM | 5 | 1 | 144 |
| Quartus | `lm_math_int_div` | pass | 60.99 | -6.40 | **not met** | 1395 ALM | 516 | 0 | 0 |
| Quartus | `lm_math_fpu_rounding` | pass | 237.19 | 5.78 | met | 34 ALM | 66 | 0 | 0 |
| Quartus | `lm_math_fpu_sum` | pass | 145.45 | 3.12 | met | 485 ALM | 455 | 0 | 140 |
| Quartus | `lm_math_fpu_prod` | pass | 92.11 | -0.86 | **not met** | 407 ALM | 417 | 1 | 261 |
| Quartus | `lm_math_fpu_div` | pass | 62.71 | -5.95 | **not met** | 1679 ALM | 1016 | 0 | 75 |
| Quartus | `lm_math_fpu_div2` | pass | 259.54 | 6.15 | met | 26 ALM | 66 | 0 | 0 |
| Quartus | `lm_math_fpu_sqrt` | pass | 130.29 | 2.33 | met | 196 ALM | 234 | 0 | 0 |
| Quartus | `lm_math_fix_to_fpu` | pass | 287.52 | 6.52 | met | 59 ALM | 98 | 0 | 0 |
| Quartus | `lm_math_fpu_to_fix` | pass | 221.14 | 5.48 | met | 109 ALM | 129 | 0 | 0 |
| Quartus | `lm_math_fpu_to_fpu` | pass | 166.44 | 3.99 | met | 93 ALM | 125 | 0 | 0 |
| Quartus | `lm_math_fpu_mult_cmplx` | pass | 98.92 | -0.11 | **not met** | 2398 ALM | 2449 | 4 | 436 |
| Diamond | `lm_math_fi_mult` | pass | 200.00 | 5.00 | met | 0 LUT4 | 162 | 4 | 0 |
| Diamond | `lm_math_int_div` | pass | 62.58 | -5.98 | **not met** | 2060 LUT4 | 453 | 0 | 0 |
| Diamond | `lm_math_fpu_rounding` | pass | 152.49 | 3.44 | met | 46 LUT4 | 66 | 0 | 0 |
| Diamond | `lm_math_fpu_sum` | pass | 115.09 | 1.31 | met | 1014 LUT4 | 616 | 0 | 0 |
| Diamond | `lm_math_fpu_prod` | pass | 79.81 | -2.53 | **not met** | 600 LUT4 | 644 | 4 | 0 |
| Diamond | `lm_math_fpu_div` | pass | 63.76 | -5.68 | **not met** | 2877 LUT4 | 825 | 0 | 0 |
| Diamond | `lm_math_fpu_div2` | pass | 158.55 | 3.69 | met | 37 LUT4 | 66 | 0 | 0 |
| Diamond | `lm_math_fpu_sqrt` | pass | 75.90 | -3.17 | **not met** | 607 LUT4 | 238 | 0 | 0 |
| Diamond | `lm_math_fix_to_fpu` | pass | 138.29 | 2.77 | met | 143 LUT4 | 99 | 0 | 0 |
| Diamond | `lm_math_fpu_to_fix` | pass | 150.10 | 3.34 | met | 216 LUT4 | 110 | 0 | 0 |
| Diamond | `lm_math_fpu_to_fpu` | pass | 109.00 | 0.83 | met | 221 LUT4 | 121 | 0 | 0 |
| Diamond | `lm_math_fpu_mult_cmplx` | pass | 72.34 | -3.82 | **not met** | 4227 LUT4 | 3025 | 16 | 0 |
| Libero | `lm_math_fi_mult` | pass | 464.90 \* | 7.89 | met | 144 4LUT | 257 | 4 | 0 |
| Libero | `lm_math_int_div` | pass | 170.13 | 4.12 | met | 1816 4LUT | 404 | 0 | 0 |
| Libero | `lm_math_fpu_rounding` | pass | 500.00 \* | 8.55 | met | 45 4LUT | 66 | 0 | 0 |
| Libero | `lm_math_fpu_sum` | pass | 311.04 | 6.79 | met | 1010 4LUT | 540 | 0 | 0 |
| Libero | `lm_math_fpu_prod` | pass | 164.83 | 3.93 | met | 784 4LUT | 739 | 4 | 0 |
| Libero | `lm_math_fpu_div` | pass | 164.02 | 3.90 | met | 2634 4LUT | 901 | 0 | 0 |
| Libero | `lm_math_fpu_div2` | pass | 500.00 \* | 8.64 | met | 36 4LUT | 66 | 0 | 0 |
| Libero | `lm_math_fpu_sqrt` | pass | 232.67 | 5.70 | met | 409 4LUT | 233 | 0 | 0 |
| Libero | `lm_math_fix_to_fpu` | pass | 493.58 | 7.97 | met | 141 4LUT | 98 | 0 | 0 |
| Libero | `lm_math_fpu_to_fix` | pass | 423.55 | 7.64 | met | 256 4LUT | 123 | 0 | 0 |
| Libero | `lm_math_fpu_to_fpu` | pass | 282.49 | 6.46 | met | 230 4LUT | 121 | 0 | 0 |
| Libero | `lm_math_fpu_mult_cmplx` | pass | 176.62 | 4.34 | met | 5144 4LUT | 3029 | 16 | 0 |

\* Fmax corrected by hand. For these four rows Fmax is limited by the
minimum period of a clock buffer or DSP block reported by the vendor tool
(Libero SmartTime per-corner frequency; Vivado pulse width table), not by
a logic path. The generated summary computes `1 / (period - WNS)`, which
does not include that limit; it gave 509.16 (Vivado `lm_math_fi_mult`),
474.16 (Libero `lm_math_fi_mult`), 688.23 (Libero `lm_math_fpu_rounding`)
and 737.46 MHz (Libero `lm_math_fpu_div2`). WNS and the timing closure
status of these rows are unchanged.

Notes:

- Vivado builds out of context, so the I/O buffers are not counted;
  Quartus, Diamond and Libero place the top with its ports on device pins,
  and Diamond packs some port registers into the I/O cells; its Registers
  column includes them.
