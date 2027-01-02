<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# lm_math_float — Test plan

Status of the simulation-level verification for every module in the library.
The matrix below is the contract: every entry that says **PASS** must terminate
with `** Note: TEST PASSED: N ...` and any deviation aborts the run with
`severity failure`.

To re-run everything with GHDL:

```
python3 scripts/run_ghdl_tests.py
```

To re-run everything with Intel Questa FPGA Starter Edition (starts vsim in
`build/questasim` and exits non-zero unless every run passes):

```
python3 scripts/run_questa_tests.py
```

Each TB also has its own `run_tb_<name>.do` for focused debug.

## Matrix

| TB | Status | Checks | DUTs | Coverage summary |
|---|:---:|---:|:---:|---|
| `tb_lm_math_float_pkg`      | PASS | 212 | n/a | Direct package regression: the five rounding constants and the rounding mode validation of `lm_math_float_pkg`; the rounding decision `f_round_up` over every mode, sign, L, G, R and S against an independent truth table; the width limits and elaboration check functions on valid generics; sizing, bit, count and resize-right helpers of `lm_math_float_internal_pkg` on explicit `downto` vectors |
| `tb_lm_math_fi_mult`        | PASS | 14 | 2 (full + truncated) | Direct unsigned multiplier regression: zero/one/max/asymmetric operands, full product, right-aligned truncation, `g_pipe_stages=0` and `g_pipe_stages=2` |
| `tb_lm_math_int_div`        | PASS | 18 | 2 (chunk 1 + chunk 4) | Direct integer-divider regression: zero dividend, `<`, `=`, and `>` divisor ratios under the FPU in-contract ratio range, non-power-of-two divisors, non-even chunking |
| `tb_lm_math_fpu_sum`        | PASS | 268 | 2 (add + sub), 2 runs | Default (8/23), 184 checks: 18 normals × 4 (incl. add-side exact cancellation 1.0 + -1.0 and alignment-shift saturation 1e+30 + 1e-30), 10 special × 2 (every `error_o` bit on both signs: -inf-A on bit 2, -NaN-A on bit 0, -NaN-B on bit 1, -inf-B on bit 3 — all sign='1' — plus +inf + -inf where both inf flags fire), 7 denormal-arithmetic × 4 (incl. negative-denormal sign propagation), 8 leading-zero × 4 (cancellations to one ULP of a binade, the cancelling DUT bit-exact), 8 cancellation × 4 (exact sums of at least half the smallest normal, the cancelling DUT bit-exact), `dv_pre_o`→`dv_o` invariant. 3/7, 84 checks: special, leading-zero and cancellation vectors |
| `tb_lm_math_fpu_prod`       | PASS | 93 | 1 | 16 normals + 9 special (NaN/inf/0×inf) + 6 FTZ (subnormal product → ±0, incl. the denormal×normal cases that pin the s_delta-alignment fix) + 3 subnormal-input rescue (subnormal×normal → normal-magnitude product, pin the effective-biased-exp fix) + 17 exponent-range boundary, bit-exact (largest finite binade, rounding up to ±inf, true overflow, FTZ at pre-round biased exponent 0 incl. tininess before rounding, smallest normal kept), 7-bit `error_o` decoder |
| `tb_lm_math_fpu_div`        | PASS | 410 | 1, 5 runs | Default (8/23, `g_chunk_size` 4), 125 checks: 16 normals + 15 special (÷0, inf/0, NaN, over-range, all error_o bits 0/1/2/4/5 on both signs) + 9 denormal/boundary (denormal÷normal, normal÷denormal, denormal÷denormal, subnormal-magnitude result via proc_final's else branch on both signs, overflow→+inf, negative variants) + 2 promotion vectors (a quotient halfway between the largest subnormal and the smallest normal, both signs, bit-exact) + 9 exponent vectors (exactly representable quotients, bit-exact) + 14 range vectors (zero dividend → signed zero, overflow past the exponent range → flagged infinity, the smallest subnormal over a divisor at least `2^g_data_exp` exponents above it → signed zero, `dout` and `error_o` bit-exact) + 6 leading-zero vectors (power-of-two quotients with the smallest subnormal as an operand, bit-exact). 4/3, 56 checks: promotion, exponent, 11 range and 6 leading-zero vectors. Single-stage integer divider: 3/2 with `g_chunk_size` 4, 50 checks (promotion, 7 exponent, 10 range and 6 leading-zero vectors), and 8/23 with `g_chunk_size` 25, 125 checks (all phases). 3/9, 54 checks: promotion, exponent, 10 range and 6 leading-zero vectors, at a format where a subnormal's leading-zero count does not fit in `g_data_exp` bits |
| `tb_lm_math_fpu_div_rst`    | PASS |  8 | 1 | start-up: `dv_o = '0'` from time 0 with no reset (valid stages up to the `dv_o` tap); mid-stream rst pulse: sanity over-range + no `dv_o` from the in-flight vector across rst + clean recovery (clean vec after rst: `dv_o`, `error_o = "0000000"`, quotient); `dv_i` pulse during rst is ignored |
| `tb_lm_math_fpu_div2`       | PASS | 40 | 1, 2 runs | 2 runs of 20 checks: single (default) and double (11/52). Single run: 11 normals (incl. exact smallest-normal 2^-126 on the car=1 path) + real-derived +0.0 + 4 exponent-boundary + 3 denormal-magnitude (pin the proc_mant_result denormal fix; one negative variant locks down sign propagation on car=0) + 1 raw -0.0 bit pattern (sign preservation on zero). Double run: the same real values give 18 normal inputs and two signed zeros (+0.0 and the raw -0.0); no subnormal path |
| `tb_lm_math_fpu_sqrt`       | PASS | 88 | 1, 2 runs | 2 runs of 44 checks: double (default) and single (8/23). Double run: 16 normals incl. exponent boundaries (1e±100, 1e±300), identity 1.0 and small power-of-2 0.0625; the same 16 back-to-back; 12 special cases (±0, +∞, sNaN ±, qNaN ±, negative finite, smallest +denormal, largest +denormal, negative denormal). Single run: the same real values give 12 normals, two zeros (1e-300, 1e-100 → +0) and two infinities (1e+100, 1e+300 → +inf) in each of phases 1 and 2; the 12 special cases are bit patterns built for the format and are the same at both widths |
| `tb_lm_math_fpu_sqrt_rst`   | PASS |  5 | 1 | mid-stream rst pulse: sanity `sqrt(4)` + interrupted `sqrt(16)` + clean `sqrt(9)` proves the FSM lands back in `s_idle` and clears `s_q`/`s_r`/`s_x`/`s_error` |
| `tb_lm_math_fpu_mult_cmplx` | PASS | 88 | 2 (arch 0 + arch 1) | 10 normals × 2 (incl. pure-imaginary and high-mag integer-valued) + 7 special complex (NaN/inf in every operand position, both signs) + 9 denormal/boundary × 2 (FTZ propagated from prod on subnormal-magnitude components, overflow→inf [`error_o` only, no dout check], negative-denormal sign propagation through FTZ, all-four-denormal flush corner, end-to-end lock of the prod subnormal-input rescue) |
| `tb_lm_math_fix_to_fpu`     | PASS | 58 | 2 (signed + unsigned) | 29 codes × 2: corner patterns, full leading-zero ladder on BOTH DUTs (every LZ count from 0 to 17, where signed DUT counts on `abs(code)` and unsigned DUT counts on the raw pattern), alternating bit patterns; unsigned never produces sign='1' |
| `tb_lm_math_fpu_to_fix`     | PASS | 60 | 2 (Q3.13 signed + UQ3.13) | 14 in-range × 2 (±2 LSB, incl. ±2.0, ±3.99), 4 overflow exact match, 7 sub-LSB / denormal exact match (0.4·LSB and 0.6·LSB bracket the RTN decision), 4 overflow-path specials (+inf / -inf / +NaN / -NaN) and 1 sign-zero raw pattern (-0.0 driven as slv since VHDL `real` collapses it to +0.0) |
| `tb_lm_math_fpu_to_fpu`     | PASS | 100 | 3 (l2s + s2l + bit-exact l2s) | 10 l2s normals + 3 boundary + 6 s2l-denormal × 2 + 3 special, 10 s2l normals + 6 s2l-denormal (single denormal → double normal, exercises gen_small_to_large's shift-and-rebias + ±0 zero-detect leg), 31 bit-exact l2s rounding cases × 2 signs (guard bit, carry into the next binade and into ±inf, subnormal results) |
| `tb_lm_math_fpu_to_fpu_s2l` | PASS | 132 | 1 (generic-sized s2l), 3 runs | 3 runs of 44 checks: half → single (default), 4/6 → 5/20 (exponent subtraction wider than `g_dout_exp`) and 11/52 → 15/112 (`g_dout_mant` > 64). Each run: 22 bit-exact small-to-large cases × 2 signs: 4 normals, 14 subnormal cases across the leading-zero range (single bit and bit plus ones; 11 distinct inputs at half and at 4/6, 13 at 11/52, see the bench notes), signed zero, and the documented 1.x mapping of ±inf / NaN inputs to large finite values |
| `tb_lm_math_fpu_rounding`   | PASS | 3580 | 5 (one per mode), 3 runs | Integer reference independent of the DUT, latency from `f_lm_fpu_rounding_latency`. 8/23, 680 checks: matrix (every sign, L, G, R, S at the bias, 160), carry-out (all-ones fraction at car 1, the bias and the largest finite exponent, 240), subnormal (all-ones fraction promoting to the smallest normal, fraction 1, fraction 0 with only G, R or S, 240), both signed infinities (10), 6 hand-computed anchors (30). 11/52, 650 checks: the same blocks without the anchors. 3/2, 2250 checks: every input of the rounder's input contract (sign, car up to the largest finite exponent, fraction, G, R, S, and the two signed infinities) |
| `tb_lm_math_latency`        | PASS | 26 | 26 | Latency measured from the RTL: the nine cores with a latency function are checked against their `lm_math_float_pkg` functions and `lm_math_fpu_sqrt` against the README; `lm_math_fi_mult` and `lm_math_int_div` are not covered. Cases: sum ×2, prod ×4 (`g_pipe_stages` 2/3/5/8), div ×5 (incl. `g_chunk_size` 1 and > `g_data_mant`), div2, mult_cmplx ×4 (both architectures), fix_to_fpu ×2, to_fix ×3 (every branch), to_fpu ×2 (both branches), rounding, plus sqrt normal/special against the README values |
| **Total**                   | **PASS** | **5200** (17 TBs, 28 runs) | — | — |

The GHDL regression also runs `tb_lm_math_generic_checks` (not counted
above): one run with valid generics and 22 runs with invalid generics that
must stop elaboration with the core's message; see its section.

## How to read the table

* **Status** — `PASS` means the TB is self-checking and terminates with
  `TEST PASSED`. There are no smoke-only TBs left in the library.
* **Checks** — number of independent equality assertions, summed over
  the TB's runs. Every TB runs once with its default generics, except
  `tb_lm_math_fpu_to_fpu_s2l`, which also runs with two generic overrides
  (3 runs of 44 checks), `tb_lm_math_fpu_div`, which also runs in four
  non-default configurations (125 + 56 + 50 + 125 + 54 checks), and
  `tb_lm_math_fpu_div2`, `tb_lm_math_fpu_sqrt` and `tb_lm_math_fpu_sum`,
  which also run at one non-default format each (2 runs of 20, 2 runs of
  44, and 184 + 84 checks), and `tb_lm_math_fpu_rounding`, which also runs
  at 3/2 and 11/52 (680 + 2250 + 650 checks). The suite is 17 testbenches
  and 28 runs. Each
  assertion compares one DUT output (typically `dout_o`, `error_o`, or
  `dv_o`) against a value computed in the TB.
* **DUTs** — how many instances of the module are exercised in parallel.
  Multiple DUTs mean a generic variant is being swept (add vs sub, signed
  vs unsigned, arch 0 vs 1, etc.) with the same stimulus stream.

## Tolerances

* **±1 ULP** on the mantissa is the default reference (most TBs).
* **±2 ULP** for `mult_cmplx`, `fpu_to_fpu`, `fix_to_fpu` (longer
  rounding chain or format-resize loss). The bit-exact phase of
  `fpu_to_fpu` and `tb_lm_math_fpu_to_fpu_s2l` are exact (see their
  sections).
* **One-sided 1 ULP floor** for `fpu_sqrt`: the DUT truncates (computes
  `floor(sqrt(X))` on the scaled mantissa) while `ieee.float_pkg.sqrt`
  rounds to nearest, so the DUT result must equal the rounded reference
  or be one ULP below it. Results one ULP **above** the reference are
  rejected as bugs.
* **Exact** for `rounding` (5 DUTs vs. an integer reference and
  hand-computed anchors), for the
  promotion, exponent and range phases of `fpu_div`, and for the overflow paths of `fpu_to_fix`
  (exact legacy clamp values).
* **Exact** for the direct package, integer-multiplier, and integer-divider
  helper regressions.

## Per-TB notes

### `tb_lm_math_float_pkg`
Direct package regression, 212 checks:

* the five rounding constants (`C_LM_FLOAT_ROUND_EVEN` 101,
  `C_LM_FLOAT_CEIL` 102, `C_LM_FLOAT_TRUNC_ZERO` 103, `C_LM_FLOAT_FLOOR`
  104, `C_LM_FLOAT_ROUND_AWAY` 108);
* `f_lm_float_valid_round_mode`: true for the five modes, false for the
  1.x values 1 to 4, the `lm_math_fi` values 0 and 8, and 100, 105 and
  109; `f_lm_float_round_mode_values`: the exact text;
* `f_round_up` of `lm_math_float_internal_pkg`, the single rounding
  decision of the library: every mode, sign, L, G, R and S (160 checks)
  against a truth table written from the IEEE definitions (tie, above
  half, inexact, parity of L), not from the function;
* the width limit constants (exponent 3 to 30, mantissa at least 2) and
  the elaboration check functions on valid generics (an invalid value
  stops simulation; `tb_lm_math_generic_checks` covers those);
* the helpers of `lm_math_float_internal_pkg` (internal, not part of the
  API): `f_ceil_log2`, `f_div_ceil`, `f_max`, `f_all_ones`,
  `f_count_delta` and `f_resize_right`.

The test uses explicit `downto` vectors because the helpers are used by RTL
signals with descending ranges. Contract-violation assertions (empty vectors,
zero sizes, negative divider inputs) are not intentionally fired in the main
regression because they are expected to stop simulation.

### `tb_lm_math_fi_mult`
Direct helper regression for `lm_math_fi_mult`. Two DUTs run against the same
stimulus:

* full-width output with `g_pipe_stages = 0`;
* truncated output with `g_pipe_stages = 2`.

The 7 vectors cover zero, one, asymmetric operands, maximum product, and
right-aligned truncation. The invalid generic case `g_dout_w >
g_din_a_w + g_din_b_w` is guarded by an elaboration assertion and is not
included in the normal pass suite.

### `tb_lm_math_int_div`
Direct helper regression for `lm_math_int_div`. Two DUTs use the same
`g_data_w=5` / `g_quotient_size=6` shape with different chunk sizes:

* `g_chunk_size = 1`;
* `g_chunk_size = 4`, intentionally not an even divisor of the quotient
  width.

The 8 vectors cover zero dividend, dividend less than / equal to / greater
than divisor, non-power-of-two divisors, and the maximum in-contract ratio
below 2.0. Expected quotient is
`floor(dividend * 2^(g_quotient_size - 1) / divisor)`.

### `tb_lm_math_fpu_sum`
Dual-DUT: `uut_add` (`g_operation='1'`) + `uut_sub` (`g_operation='0'`)
share the same `a_i`/`b_i`. Five phases. The normal and denormal
phases use real-valued stimuli chosen for single precision and run only
at 8/23; the special, leading-zero and cancellation phases run at any
format. Besides the default run (8/23, 184 checks), the regression runs
the bench at 3/7 (84 checks: special, leading-zero and cancellation
phases), registered in
`scripts/run_ghdl_tests.py` (`GENERIC_RUNS`), `run_all.do` and
`run_tb_lm_math_fpu_sum.do`.

* 18 normals checked on both `dout` (±1 ULP vs. `ieee.float_pkg`)
  and `error_o = "0000"`. On top of the original 16-vec mix, the
  set adds:
  - vec 16: `1.0 + -1.0` — exact cancellation on the add DUT
    (sub gives 2.0). The previous set covered sub-side
    cancellation (vec 2: `-3.75 - -3.75 = 0`) but never made
    the add path land on zero.
  - vec 17: `1e+30 + 1e-30` — alignment-shift saturation. The
    two operands differ by ~199 exponent bits, so the smaller
    one shifts out entirely and the result equals the larger.
    Locks down the alignment shifter on a magnitude gap that
    the previous set did not approach.
* 10 special vectors with hard-coded expected `error_o`. `dout` is
  NOT checked — module header documents it as not IEEE-conformant
  when `error_o /= 0`, and consumers must read `error_o` first.
  - vec 0: +NaN-A (bit 0, sign='0')
  - vec 1: +NaN-B (bit 1, sign='0')
  - vec 2: +inf-A (bit 2, sign='0')
  - vec 3: +inf-B (bit 3, sign='0')
  - vec 4: +NaN + +inf (NaN-A | inf-B)
  - vec 5: `-inf + finite` — sign='1' on bit 2 (inf-A).
  - vec 6: `+inf + -inf` — both inputs are inf so both inf
    flags fire (`error_o = "1100"`). The IEEE result is NaN
    but the module flags INPUTS, not outputs.
  - vec 7: `-NaN + finite` — sign='1' on bit 0 (NaN-A).
  - vec 8: `finite + -NaN` — sign='1' on bit 1 (NaN-B).
  - vec 9: `finite + -inf` — sign='1' on bit 3 (inf-B).
    Vecs 5/7/8/9 together complete the "every `error_o` bit
    on both signs of the special input" coverage claim.
* 7 denormal vectors exercising every branch of the subnormal code
  path: denormal+denormal (stays denormal), denormal+denormal
  crossing into normal, denormal−denormal (zero result, exact),
  denormal−denormal (stays denormal), normal+denormal (absorbed),
  denormal+0, negative-denormal + negative-denormal (locks down
  sign propagation: add stays subnormal with sign='1', sub flips
  to opposite-sign subnormal). All checked ±1 ULP vs.
  `ieee.float_pkg` with `error_o = "0000"`.
* 8 leading-zero vectors, built from raw fields, for four binades e
  (1, 2, the bias and `2^g_data_exp - 4`): the largest value of binade
  e and the smallest value of binade e + 1, with opposite effective
  signs on one DUT. That DUT cancels to minus (even vectors, add DUT) or
  plus (odd vectors, sub DUT) one ULP of binade e, a subnormal when
  e <= `g_data_mant`; before normalization the sum has
  `g_data_mant + 2` leading zeros. The cancelling DUT is compared
  bit-exact (the result is exact, so the same in every rounding mode);
  the other DUT adds the magnitudes and is compared ±1 ULP vs.
  `ieee.float_pkg` when `g_data_mant >= 3` (float_pkg rejects narrower
  fractions; below that the check is skipped with a note and the vector
  counts 3 checks); `error_o = "0000"` on both. The phase runs when
  `g_data_exp >= 3` and `g_data_mant >= 2`. At 3/7 the shift count
  (`g_data_mant + 1 = 8`) does not fit in `g_data_exp` bits: before the
  fix for "lm_math_fpu_div: subnormal operands are wrong when
  g_data_mant > 2**g_data_exp" every vector failed on its cancelling
  DUT (for example `0FF + 500` gave `501`, about -0.5, instead of
  `401`, -2^-9).
* 8 cancellation vectors, built from raw fields: operands of opposite
  effective sign whose exact sum is a subnormal with its top fraction
  bit set, so the normalization shift equals the larger exponent.
  Vectors 0 to 4 are the single-precision reproductions of
  "lm_math_fpu_sum: a sum that cancels into the subnormal range is up to
  4 ULP off (00800000 + 80400000 gives 0)" written for any format
  (`00800000 + 80400000`, `00800000 + 80C00000`, `01000000 + 80C00000`,
  `00FFFFFF + 80800001`, `00000001 + 80800000`); vector 5 cancels from
  exponent 2 and vector 6 from exponent
  `min(g_data_mant, 2^g_data_exp - 2)`; vector 7 is a control whose
  result is below half the smallest normal. Even vectors cancel on the
  add DUT, odd ones on the sub DUT (B's sign flipped). The cancelling
  DUT is compared bit-exact (exact result, so the same in every rounding
  mode), the other ±1 ULP vs. `ieee.float_pkg` when `g_data_mant >= 3`
  (float_pkg rejects narrower fractions; below that the check is
  skipped with a note and the vector counts 3 checks), and
  `error_o = "0000"` on both. Same width condition as the leading-zero
  phase. Before the
  fix vectors 0 to 6 failed at 8/23, 3/7 and 4/3 (for example
  `00800000 + 80400000` gave `00000000` instead of `00400000`).

A continuous-time `proc_dv_pre_invariant` verifies the
`dv_pre_o` → `dv_o` pipeline relationship throughout; its counter
is separated from the main one to avoid the VHDL multi-driver issue.

### `tb_lm_math_fpu_prod`
Single DUT. Five phases. The checker counts mismatches in variables,
so a vector that fails both `dout` and `error_o` counts twice.

* 16 normals (full mantissa range), ±1 ULP vs. `ieee.float_pkg "*"`,
  per-vector `error_o` decode via the `f_expected_err` helper that
  mirrors `proc_errors` (7 bits).
* 9 special vectors hitting every `error_o` bit: `NaN×f`, `f×NaN`,
  `±inf×f`, `f×±inf`, `±inf×0`, `0×±inf`, `±inf×±inf`, `NaN×±inf`,
  `NaN×NaN`. `dout` is NOT checked — the module header documents it
  as not IEEE-conformant for these inputs.
* 6 FTZ vectors that exercise the documented flush-to-zero
  behavior of `proc_final_car_eval`: a subnormal product (input or
  computed) clamps the exponent and mantissa to 0 and the sign bit
  (`s_sign_a XOR s_sign_b`) passes through, so the output is `±0`
  with `error_o = "0000000"`. The six vectors all have positive
  operands so we compare against `+0` exactly; negative flushed
  products are covered by the boundary phase.
  Vectors 0–1 (denormal × normal and normal × denormal) are
  placed FIRST in the FTZ phase on purpose: the phase runs
  immediately after `NaN×NaN` (the last special vector), so vec 0
  is preceded by `NaN×NaN` (s_delta = 0) — the exact stimulus
  ordering that exposed the `s_delta`-alignment bug. The
  legacy registered `proc_delta_count` made `s_delta` lag
  `s_mult_out` by one cycle, so vec 0 used to inherit `NaN×NaN`'s
  `s_delta = 0`, skip the FTZ clamp, and emit a corrupted output.
  They now pass.
* 3 subnormal-input rescue vectors: a subnormal operand multiplied
  by a normal operand whose IEEE product lands BACK in the normal
  range (no FTZ). Compared against `ieee.float_pkg "*"` within
  ±1 ULP and `error_o = "0000000"`.
  - vec 0: `+1e-40 * +1e+30 = +1e-10` — A subnormal, sign='0'.
  - vec 1: `-1e-40 * +1e+30 = -1e-10` — A subnormal, sign='1';
    locks down sign propagation through the rescue path.
  - vec 2: `+1e+30 * +1e-40 = +1e-10` — B subnormal; locks down
    the symmetric (B-side) compensation in `proc_car_sum`.
  Before the fix the DUT produced half the correct value because the
  stored 0 biased exponent of a subnormal operand was used raw in
  `s_car_sum` instead of being promoted to the IEEE-effective
  value 1. This phase was added with the fix, after the bug was
  surfaced by extending `tb_lm_math_fpu_mult_cmplx`.
* 17 exponent-range boundary vectors, built from raw exponent and
  mantissa fields so they scale with `g_data_exp` / `g_data_mant`.
  The validity range that follows applies to the boundary phase only;
  the normal, FTZ and rescue phases use real-valued stimuli chosen for
  single precision and are not width-generic. The boundary phase is
  verified in simulation for every `g_data_exp` from 3 to 30 (double precision
  is 11), with `g_data_mant >= 2` (sampled from 2 to 52) and the bench
  default `g_round_mode = C_LM_FLOAT_ROUND_AWAY`. These are the
  widths the cores accept: outside them (exponent 2 or 31, mantissa 1)
  elaboration stops with the core's width check.
  Under `C_LM_FLOAT_FLOOR` or `C_LM_FLOAT_TRUNC_ZERO` vector 5 stays finite.
  `dout` is compared bit-exact (the ±1 ULP compare
  would accept `+inf` for the largest finite value, which is one
  bit-pattern step away) and `error_o` must be `"0000000"`.
  - vec 0–8, top of the range: `2^127`, `1.5·2^127`, a
    round-to-nearest result just below the largest finite value,
    `-2^127`, the largest finite value × 1.0 (all finite), a product
    that rounds up to `+inf`, and true overflows at `2^128`, just
    above it, and at `1.5·2^128` (non-zero fraction, so a result
    that is not forced to infinity would show up as a NaN pattern).
  - vec 9–13, flush: products whose biased exponent before rounding
    is 0 flush to signed zero (`±1.5·2^-127`, `(2-2^-23)·2^-127`,
    the subnormal-operand path, and `(2-2^-45)·2^-127`, which
    rounding would carry up to `2^-126`: tininess is decided before
    rounding).
  - vec 14–16, kept normal: `2^-126` from normal and from subnormal
    operands, and `1.5·2^-126`.
  Resolves "lm_math_fpu_prod: products in [2^127, 2^128) overflow to
  infinity" (vec 0–4 returned `±inf`) and "lm_math_fpu_prod: FTZ
  misses results with pre-round biased exponent 0" (vec 9–13 were
  not flushed).

### `tb_lm_math_fpu_div`
Seven phases on a single DUT. The first three use real-valued stimuli
chosen for single precision and run only at 8/23; the promotion,
exponent, range and leading-zero phases are built from raw exponent and
mantissa fields and run at any format. Besides the default run (8/23,
`g_chunk_size` 4, 125 checks), the regression runs the bench in four
more configurations,
registered in `scripts/run_ghdl_tests.py` (`GENERIC_RUNS`), `run_all.do`
and `run_tb_lm_math_fpu_div.do`:

* 4/3: promotion, exponent, range (vectors 0 to 10) and leading-zero
  phases, 56 checks;
* 3/2 with `g_chunk_size` 4: a single-stage integer divider
  (`g_chunk_size >= g_data_mant + 2`); promotion, exponent, range and
  leading-zero phases, without exponent vectors 7 and 8 and range
  vectors 10 to 13, 50 checks;
* 8/23 with `g_chunk_size` 25: a single-stage integer divider at single
  precision, every phase, 125 checks;
* 3/9: promotion, exponent, range (vectors 0 to 9) and leading-zero
  phases, 54 checks, at a format where a subnormal's leading-zero count
  (up to `g_data_mant - 1 = 8`) does not fit in `g_data_exp` bits.

The two single-stage runs pin the fix for "lm_math_fpu_div: s_car_res
has two drivers when the integer divider latency is one": before it they
failed 6 / 18 and 36 / 85 (1.0 / 1.0 gave `02` at 3/2 and `00400000` at
8/23).

* 16 normals (`error_o = "0000000"`), `dout` vs `ieee.float_pkg "/"`
  within ±1 ULP.
* 15 special vectors covering every `error_o` bit AND every
  individual bit on both signs of the special input. `dout` is
  not IEEE-conformant for these (the data path doesn't detect
  specials), so only `error_o` is checked.
  - vec 0..9: original sign='0' coverage of bits 0..6
    (NaN-A, NaN-B, +inf/fin, fin/+inf, +inf/+inf, fin/+0,
    +0/fin, NaN/NaN, +inf/+0, huge/tiny overflow). Bit 6 is set with
    vec 5 and 14 (fin / 0) and vec 8 (+inf / +0): the raw exponent
    difference is past the largest exponent. Up to 1.x the exponent
    subtraction wrapped for vec 8 and bit 6 stayed clear.
  - vec 10: `fin / -inf` — bit 0 with sign='1'.
  - vec 11: `-NaN / fin` — bit 1 with sign='1'.
  - vec 12: `fin / -NaN` — bit 2 with sign='1'.
  - vec 13: `-inf / fin` — bit 4 with sign='1'.
  - vec 14: `fin / -0` — bit 5 with sign='1' (driven as a raw
    bit pattern via `f_neg_zero` because VHDL `real` collapses
    `-0.0` to `+0.0`; `proc_errors` decodes both +0 and -0
    identically, so bit 6 fires alongside bit 5 same as vec 5).
  Bit 3 (`inf/inf`) is excluded from the sign='1' sweep because
  both inputs are inf and "sign" does not pick a single operand.
* 9 denormal / exponent-boundary vectors:
  - `1e-40 / 2.0` — denormal dividend / normal divisor → denormal
    result;
  - `2.0 / 1e-40` — normal / denormal → overflow to +inf (bit 6);
  - `1e-40 / 1e-40` — denormal / denormal → result ~ 1.0,
    compared against `float_pkg "/"` within ±1 ULP like the
    other in-range vectors;
  - `1e-20 / 1e+20` — normal / normal where the quotient lands in
    the subnormal range; exercises `proc_final`'s `else` branch
    (`shift_right(s_int_res_d, -s_car_res)`) with sign='0';
  - `1e+30 / 1e-10` — overflow to +inf (bit 6);
  - `-1.0 / 2.0`, `1.0 / -2.0`, `-1e-40 / 2.0` — sign-propagation
    sanity through the full data path;
  - `-1e-20 / 1e+20` — exercises `proc_final`'s `else` branch
    with sign='1', complement to vec 3. Result `-1e-40` is
    compared against `float_pkg "/"` within ±1 ULP.

  All in-range denormal vectors pass against `float_pkg "/"`
  within ±1 ULP with `error_o` matching the per-vector expected
  pattern. For the two over-range cases `dout` is documented as
  not IEEE-conformant and is not checked.
* 2 promotion vectors: dividend `1 - 2^-(M+1)` (biased exponent
  `bias - 1`, mantissa all ones) with both signs, divisor
  `2^(bias - 1)` (biased exponent `2 * bias - 1`), where M is
  `g_data_mant`. The quotient `(1 - 2^-(M+1)) * 2^(1 - bias)` lies
  exactly halfway between the largest subnormal and the smallest normal,
  so the rounder carries from the subnormal range into the exponent.
  `dout` is compared bit-exact against the value `g_round_mode` gives
  (the smallest normal for `ROUND_AWAY`, for `CEIL` on the positive
  vector and for `FLOOR` on the negative one, the largest subnormal
  otherwise), and
  `error_o` must be `"0000000"`. Operands: `3F7FFFFF / 7E800000` and
  `BF7FFFFF / 7E800000` at single precision, `37 / 68` and `B7 / 68` at
  4/3. They pin the fix for "lm_math_fpu_rounding: a subnormal that
  rounds up to the smallest normal gets a wrong mantissa" (before it,
  `00C00000` and `0C`: the mantissa's top bit was set).
* 9 exponent vectors, built from raw fields, with exactly representable
  quotients, so `dout` is compared bit-exact in every rounding mode and
  `error_o` must be `"0000000"`: 1.0 / 1.0, 2.0 / 1.0, 1.0 / 2.0,
  -3.0 / 1.5, largest normal / 1.0, smallest normal / 1.0, smallest
  normal / 2.0 (an exact subnormal), 1.125 / 1.5 = 0.75 and 2.25 / 0.75
  = 3.0. The last two take the integer-quotient MSB = 0 branch of
  `proc_pre_final` and need `g_data_mant >= 3`; they are skipped below
  that. The phase needs `g_data_exp >= 3` and `g_data_mant >= 2`, the
  minimum widths the cores accept: at exponent width 2, 0.5 and 0.75
  would be subnormal, and at mantissa width 1, 1.5 and 3.0 would not be
  representable. The bench keeps the guard and its note.
* 14 range vectors, built from raw fields, `dout` and `error_o`
  compared bit-exact; vectors 0 to 9 give the same result in every
  rounding mode. Vectors 0 to 5 have a zero dividend and a finite nonzero divisor and
  expect a signed zero with `error_o = "0000000"`: +0 and -0 over the
  smallest subnormal, +0 over minus the smallest normal, +0 and -0
  over the largest normal (with signs), and +0 / 1.0. Vectors 6 to 9
  overflow the exponent range and expect a signed infinity with
  `error_o = "1000000"`: the largest finite binade (both signs, and
  over minus the smallest subnormal) and 1.0 over the smallest
  subnormal. They pin the fix for "lm_math_fpu_div: wrong results for
  subnormal divisors (0 / tiny gives nonzero, huge / smallest subnormal
  gives zero)": before it, 8 of the 10 failed at 8/23 and 4/3 (for
  example `00000000 / 00000001` gave `3E000000`, `7F000000 / 00000001`
  gave `00000000` without bit 6, and `00000000 / 7F7FFFFF` gave
  `7F800000` with bit 6), and 2 failed at 3/2. Vectors 5 and 9 are
  controls that already passed. Vectors 10 to 13 divide the smallest
  subnormal by a divisor whose exponent is `2^g_data_exp` (vector 10,
  a control), `2^g_data_exp + 1` (vectors 11 and 13, the latter with a
  negative dividend) or more (vector 12, the largest finite binade)
  above the dividend's normalized exponent, and expect a signed zero
  with `error_o = "0000000"`. At 8/23 they are `00000001 / 75000000`,
  `00000001 / 75800000`, `00000001 / 7F000000` and
  `80000001 / 75800000`. Before the fix the exponent difference wrapped
  around and vectors 11 to 13 gave a flagged infinity (`7F800000` or
  `FF800000` with bit 6); vector 10 already passed. The signed zero is
  the correctly rounded result except in the mode that rounds the
  quotient's magnitude up (`C_LM_FLOAT_CEIL` for vectors 10 to 12,
  `C_LM_FLOAT_FLOOR` for vector 13): there it is the smallest
  subnormal, the core has no sticky bit before 2.0.0 M5 and gives zero,
  and the bench skips the `dout` compare (`error_o` is still checked).
  Vector 10 needs `g_data_mant >= 3`, vectors 11 to 13 need
  `g_data_mant >= 4` (below that no finite divisor is far enough: at
  4/3 the largest exponent difference is exactly `-2^4`, vector 10),
  and all four need `g_data_mant <= 2^(g_data_exp - 1)` (above that the
  divisor is too small for the quotient to fall below half the smallest
  subnormal); they are skipped otherwise. Same width condition as the
  exponent phase.
* 6 leading-zero vectors, built from raw fields, all powers of two with
  `dout` and `error_o` compared bit-exact (exact quotients, so the same
  in every rounding mode): the smallest subnormal over itself (1.0),
  over twice itself (0.5), over the largest power-of-two subnormal and
  over the smallest normal (both signs), and the largest power-of-two
  subnormal over the smallest subnormal (`2^(g_data_mant - 1)`, with
  the over-range flag and an infinity when that is above the largest
  finite binade). The smallest subnormal has the largest leading-zero
  count, `g_data_mant - 1`. They pin the fix for "lm_math_fpu_div:
  subnormal operands are wrong when g_data_mant > 2**g_data_exp": before
  it, at 3/9, vectors 1 to 5 failed (for example `0001 / 0002` gave
  `0E04` with the over-range flag instead of `0400`, and `0001 / 0100`
  gave `0404` instead of `0008`), and so did range vectors 6 to 9.
  Vector 0 is a control. Same width condition as the exponent phase.

The DUT's `error_o` bits 0–5 come from a reset-aware pipeline;
bit 6 (over-range) also has rst behavior (the original shift
register was un-reset and could leave stale data after `rst_n_i`).

### `tb_lm_math_fpu_div2`
Three paths in `proc_mant_result` depending on the input class:

* Normal input (car > 1) — exponent decremented by 1, mantissa
  passed through unchanged.
* Smallest normal (car = 1) — output lands in the denormal range,
  the implicit '1' becomes the explicit MSB of the output mantissa,
  car_out = 0.
* Denormal input (car = 0) — exponent stays at 0, mantissa is
  shifted right by one in the bit field; smallest denormal
  truncates to ±0 (sign preserved).

Coverage breakdown of the default single-precision run (20 checks):

* 11 normals and the real-derived `+0.0` (vec 0 to 11), including the exact smallest
  single-precision normal `2.0**(-126)` — that input produces a
  denormal output via the `car = 1` branch, a path that the
  previous set never hit (`2.35e-38 ≈ 2^-125` sits at car=2, one
  bit above).
* 4 exponent-boundary normals (2.35e-38, 8.5e+37, 2.0, 4.0).
* 3 denormal-magnitude vectors. Vec 16 (`2.0e-40`) and vec 17
  (`5.0e-40`) pin the `proc_mant_result` denormal fix to the `car = 0`
  branch. Vec 18
  (`-2.0e-40`) locks down sign propagation on the same branch.
* 1 raw `-0.0` bit pattern driven via `f_neg_zero` (VHDL `real`
  does not preserve a distinct -0, so `to_float(-0.0)` collapses
  to +0). The DUT must produce the same `-0` bit pattern
  exactly — sign-bit passthrough.

Does **not** cover NaN / inf — the module has no special-case
path for those.

The legacy `car = 0` code did `shift_left(s_mant_den, 1)` which
dropped the implicit '1' and made the output equal to the INPUT
rather than input/2; the fix replaces it with a right-shift on the
denormal mantissa.

The regression also runs the bench at double precision (11/52),
registered in `scripts/run_ghdl_tests.py` (`GENERIC_RUNS`), `run_all.do`
and `run_tb_lm_math_fpu_div2.do`. The stimulus is the same list of real
values, so at double precision the three denormal-magnitude vectors and
the single-precision boundary values are ordinary normals: that run sees
18 normal inputs and two signed zeros (`+0.0` and the raw `-0.0`) and
checks no subnormal path.

### `tb_lm_math_fpu_sqrt`
Comprehensive. Three phases:

* Phase 1: 16 positive normals with reset between every vector.
  Mix of perfect squares, irrational sqrts, and exponent boundaries
  (close to the small-denormal and large-finite edges), plus the
  identity 1.0 and a small power-of-2 0.0625 to round out the
  exponent ladder. Compared against `ieee.float_pkg.sqrt` with
  the one-sided 1 ULP floor tolerance (DUT may equal or be one ULP
  below the rounded reference; one ULP above is rejected as a bug).
* Phase 2: same 16 vectors back-to-back without resets. Exercises
  the FSM's `s_done → s_idle` transition on `enable_i = '0'`.
* Phase 3: 12 special bit-pattern cases:
  - `+0` → `+0`, no error;
  - `-0` → `+0`, no error (sign cleared);
  - `+inf` → `+inf`, no error;
  - `-inf` → canonical NaN, error;
  - `+sNaN` / `-sNaN` passthrough (mantissa MSB=0 + distinctive
    LSB) — sign and full payload preserved;
  - `+qNaN` / `-qNaN` passthrough (mantissa MSB=1 + distinctive
    LSB) — verifies that the NaN detection accepts the quiet
    convention too, not only the signaling pattern;
  - negative finite (-4.0) → canonical NaN, error;
  - smallest positive denormal (mantissa = LSB only) → `+0`, error;
  - largest positive denormal (mantissa all-ones) → `+0`, error
    (verifies that the denormal-detection branch fires on any
    positive denormal mantissa, not just the LSB-only case);
  - negative denormal → canonical NaN, error (verifies that the
    negative-non-zero branch fires before the positive-denormal
    branch).

The DUT implements digit-by-digit binary sqrt; reference for
phases 1-2 is `ieee.float_pkg.sqrt`. Special-case outputs (phase
3) are exact bit-pattern comparisons.

The regression runs the bench twice: at its default double precision
(11/52) and at single precision (8/23), registered in
`scripts/run_ghdl_tests.py` (`GENERIC_RUNS`), `run_all.do` and
`run_tb_lm_math_fpu_sqrt.do`. Both runs make the same 44 checks, but the
stimulus is a list of real values: at single precision `1e-300` and
`1e-100` convert to `+0` and `1e+100` and `1e+300` to `+inf`, so those
four phase 1 and phase 2 inputs take the special-input path in that run;
the other inputs are normals at both formats.

### `tb_lm_math_fpu_mult_cmplx`
Dual-arch: `uut_arch1` (`g_architecture='1'`, 4 multipliers + 2 adders,
straightforward `ac-bd, ad+bc`) and `uut_arch0` (`g_architecture='0'`,
3 multipliers + 5 adders, Gauss/Karatsuba) get the same complex
inputs. Three phases on each DUT:

* 10 normals checked on both components (±2 ULP vs.
  `ieee.float_pkg`) and `error_o = "00"`. On top of the original
  8-vec mix, the set adds a pure-imaginary pair (a = 0 + 1j,
  b = 0 + 1j → -1 + 0j; exercises the path where two of the four
  internal products are zero) and an integer-valued high-magnitude
  vector (a = 10 + 20j, b = 30 + 40j → -500 + 1000j; exact in
  float32 on both arches' intermediate sums).
* 7 special bit-pattern vectors (NaN / +-inf in one of the four
  input components) with `error_o /= "00"`. The 4-vec original set
  only covered the (a_re, a_im, {b_re + b_im}) operand positions
  with sign='0' specials. The 3 new vectors close the gaps: vec 4
  isolates +inf in b_im, vec 5 puts -inf in a_re (first sign='1'
  special, exercises the negative-sign special-detection path),
  and vec 6 isolates +NaN in b_re.
* 9 denormal / boundary vectors:
  - denormal A * normal B and normal A * denormal B with
    subnormal-magnitude result;
  - normal A * normal B that underflows to subnormal;
  - both components denormal;
  - negative signed variant;
  - overflow case (`1e30 * 1e30`; the IEEE/reference result is
    `+inf`, but the module documents `dout` as not
    IEEE-conformant when `error_o /= "00"`, so the TB only
    asserts `error_o = "10"` and does not check the data outputs
    in this case);
  - negative-denormal × small-normal with subnormal-magnitude
    product (`-1e-40 * 2.0 = -2e-40` → FTZ to -0). Locks down
    sign propagation through prod's FTZ on negative subnormal
    products. arch=1 and arch=0 legitimately differ on the
    `v_re` sign-zero (arch=1: -0 from `-0 - +0`; arch=0: +0 from
    `-0 - (-0)`); both are IEEE-correct and `f_check_component`
    compares the per-arch sign;
  - all-four-denormal (`1e-40` in every component). Every
    internal product flushes to +0 on both arches; result is
    exactly `(+0, +0)`. Closes the "everything flushes" corner
    that the previous denormal set did not cover;
  - negative-subnormal-input × large-normal-input with the
    product BACK in the normal range (`-1e-40 × 1e+30 = -1e-10`).
    End-to-end lock of the prod fix (`proc_car_sum`
    promoting the stored 0 biased exp of a subnormal operand to
    its effective value 1). Both arches give `(-1e-10, +0)`:
    arch=0's `v_im` benefits from exact cancellation
    (`f + h = -1e-10 + 1e-10 = +0`); arch=1's `v_im` comes from
    the inner FTZ products (`-0 + +0 = +0`). This vector locks the
    cmplx-side behavior end-to-end for the prod-side subnormal-input
    exponent fix.

  The reference for each in-range vector is built by applying
  `lm_math_fpu_prod`'s FTZ rule at each `lm_math_fpu_prod`
  instance output (flush when the exact product is below the
  smallest normal, decided on the product rounded toward zero, i.e.
  tininess before rounding), then doing the downstream sums via
  `float_pkg`. The set of internal products differs per
  architecture, so the TB uses two separate reference paths:

  - **arch=1 (4-mult)**: FTZ at `ac`, `bd`, `ad`, `bc`; then
    `re = ac - bd`, `im = ad + bc`.
  - **arch=0 (3-mult Gauss/Karatsuba)**: precompute the three
    intermediate sums `c = b_re + b_im`, `d = a_im + a_re`,
    `e = a_im - a_re` in full subnormal arithmetic; then FTZ at
    the three products `f = a_re * c`, `g = b_im * d`,
    `h = b_re * e`; then `re = f - g`, `im = f + h`.

  This mirrors what `mult_cmplx` actually computes in each
  architecture: prod is FTZ on subnormal-magnitude internal
  products, the downstream sums operate on the flushed terms, and
  cancellation of two normal-magnitude products can legitimately
  produce a non-zero subnormal final component (which the DUT
  must then emit, not flush again). The per-component check:
  - expects FTZ (zero magnitude with the reference's sign) when
    the (post-FTZ) reference component is zero-magnitude;
  - compares within ±2 ULP otherwise.
  Documented in the `mult_cmplx` header.

Per-DUT counters merged at end-of-sim.

### `tb_lm_math_fix_to_fpu`
Dual-DUT: signed (`g_is_signed='1'`) and unsigned. 29 codes × 2
comparisons spanning:

* corner codes — max-positive (`0x1FFFF`), min-signed-negative
  (`0x20000`), min+1 (`0x20001`), all-ones (`0x3FFFF`, encoded
  as `-1`), all-zeros (`0x00000`), `0x3FFFE` (`-2` / unsigned
  near-max);
* the full leading-zero ladder on BOTH DUTs — at least one code
  per LZ count from 0 to 17. `proc_count_delta`'s input differs
  between the two DUTs: the signed DUT sees `abs(fix_in_i)`
  (post-two's-complement), the unsigned DUT sees the raw
  pattern. The C_FIX list is constructed so that, between
  positives and negatives, every LZ count is hit on BOTH paths
  (e.g. LZ=16 on signed via `-2` (abs `0x00002`) and on unsigned
  via the new positive `2` (raw `0x00002`));
* two alternating-bit patterns (`0x15555` and `0x2AAAA`) that
  stress the sign+absolute-value path with non-trivial mantissa
  content.

Explicit invariant: the unsigned DUT must never output
`sign='1'`, even when the fixed-point input has its MSB set
(locked down by the round-2 `s_sign_in <= '0' when g_is_signed = '0'` fix).

### `tb_lm_math_fpu_to_fix`
Dual-DUT Q3.13 signed and unsigned. Five phases:

* 14 in-range vectors (±2 LSB on the fixed code). On top of the
  original 10-vector mix, the set adds ±2.0 (exact powers of two,
  exp_unbiased = 1 shift amount that the original set did not
  hit) and ±3.99 (just-inside the signed-DUT range, |x| < 4.0,
  max-representable signed is 2^2·(1 - 2^-13) ≈ 3.9999).

  The sign-zero corner (-0.0) is intentionally NOT in this group:
  VHDL `real` arithmetic does not preserve a distinct negative
  zero, so a real literal `-0.0` collapses to `+0.0` on
  `to_float()` and would duplicate the existing `0.0` vector
  without exercising the sign='1', magnitude=0 path. The
  dedicated -0.0 check is driven later as a raw IEEE-754 bit
  pattern (sign=1, exp=0, mant=0) via `f_negzero`; both DUTs must
  produce 0x0000 (signed must not negate magnitude 0 into -1;
  unsigned must drop the sign).
* 4 overflow vectors (exact match against the legacy clamp
  constants: `0xFFFF` for positive overflow, `0x0001` for negative
  signed overflow after the 2's-complement negate; documented in
  the TB).
* 7 sub-LSB / denormal vectors (exact match): positive denormal
  (1e-40), negative denormal (-1e-40), another denormal example
  (5e-39; not the maximum subnormal, which is ~1.175e-38),
  very small normal (1e-30, below the LSB), `0.4·LSB` (just below
  the half-LSB RTN threshold, rounds DOWN to 0), `0.6·LSB` (just
  above the half-LSB threshold, rounds UP to 0x0001), and 1.0e-4
  which for the default Q3.13 generics is between 0.5 and 1.0 LSB
  and rounds UP to 0x0001. The 0.4/0.6·LSB pair brackets the
  round-to-nearest decision boundary without relying on a specific
  tie-breaking convention. The DUT path is
  `shift_right(s_num_aux, s_exp)` with `s_exp = C_BIAS - s_car`,
  which shifts denormals out by ~bias positions and yields 0.
* 4 special bit-patterns (`+inf`, `-inf`, `+NaN`, `-NaN`) which all
  funnel into the overflow path. The sign bit of the input drives
  the clamp-then-negate path on the signed DUT, so +inf / +NaN
  give 0xFFFF and -inf / -NaN give 0x0001; the unsigned DUT
  always gives 0xFFFF.
* 1 -0.0 raw bit pattern. This goes through the regular data
  path (not the overflow path -- the input exponent is 0, well
  below the overflow threshold) and both DUTs must produce
  0x0000.

Known coverage gap (deliberately not exercised here): the band
|x| in [2^(g_fix_length-g_fix_bpoint-1), 2^(g_fix_length-g_fix_bpoint))
— e.g. [4.0, 8.0) for default Q3.13. The DUT's overflow detector
trips at `exp_unbiased >= g_fix_length-g_fix_bpoint`, but the
signed fixed format saturates one bit earlier, so values in this
band would expose a latent wrap-around on the signed DUT. Out of
scope for a pure-coverage PR; tracked separately.

### `tb_lm_math_fpu_to_fpu`
Dual-direction: `uut_l2s` (large→small: 11/52 → 8/23) and `uut_s2l`
(small→large: 8/23 → 11/52), plus a third DUT, `uut_bx`, for the
bit-exact large-to-small phase described at the end of this section.
Four phases per direction:

* 10 mid-range normals on both DUTs (±2 ULP vs `float_pkg.resize()`).
* 3 boundary vectors (1e+300, 1e-300, -1e+300) — only the l2s
  direction is checked here; s2l skips them because they can't be
  encoded as single in the first place.
* 6 s2l-denormal vectors covering single-precision denormals
  (1e-40, -1e-40, 5e-39, smallest denormal 2^-149), `+0`
  (exercises the zero-detect leg), and min normal single
  (2^-126, boundary case where car=1 so the denormal-
  normalization branch is NOT engaged). Each is checked on both
  DUTs: s2l uses `gen_small_to_large`'s shift-and-rebias path
  to turn the input denormal into a double-precision normal,
  l2s round-trips the double-encoded copy back down. Both
  compared against `float_pkg.resize()` within ±2 ULP.
* 3 special bit-patterns (+inf, -inf, +NaN) — only the l2s
  direction is checked (the legacy s2l path adds C_DELTA_BIAS
  to s_car_in without detecting all-ones, so a single +inf is
  rewritten as a large finite normal instead of producing a
  double +inf; documented limitation).

The s2l direction uncovered the pipeline alignment fix
(`s_car_in_d1` register + explicit zero-detect leg in
`gen_small_to_large`).

Bit-exact large-to-small phase (`uut_bx`, 62 checks). The DUT is sized
by the testbench generics `g_bx_din_exp`, `g_bx_din_mant`,
`g_bx_dout_exp` and `g_bx_dout_mant` (default 11/52 → 8/23). 31 cases,
each with sign 0 and sign 1, are built from raw fields: the input
exponent, the kept mantissa bits, the guard bit (the first dropped bit)
and the dropped bits below it. The expected output is built from fields
for round to nearest, ties away from zero, and `dout` is compared
bit-exact. The ±2 ULP compare of the other phases cannot tell a wrong
rounding direction from a right one, nor the largest finite value from
+inf, and `float_pkg.resize()` rounds ties to even, so it is not the
reference here.

* 7 mid-exponent guard-bit cases: exact, halfway, just below and just
  above halfway, the second dropped bit alone, the kept LSB alone and
  with a guard.
* 6 mid-exponent carry cases: all-ones kept bits with a guard (halfway
  and above, carry into the next binade) and without one (below
  halfway, second dropped bit alone, exact), and one below all-ones with
  a guard (no carry).
* 5 largest-finite-exponent cases: max finite exact and just below
  halfway, halfway and above (carry into ±inf), and one below all-ones
  with a guard.
* 2 finite inputs whose exponent is above the output range: they
  overflow to ±inf, also with all-ones kept bits and a guard, so a
  carry added there is caught.
* 3 smallest-normal-exponent cases: halfway, carry, below halfway.
* 8 subnormal results, at shifts 0, 1, `g_dout_mant - 1`, `g_dout_mant`
  and `g_dout_mant + 1`: the guard bit at the result's own position,
  the largest subnormal rounding up to the smallest normal, half the
  smallest subnormal rounding up to it, and a smaller value giving ±0.

44 of the 62 checks fail on the RTL before the fix of "lm_math_fpu_to_fpu:
large-to-small rounding reads the wrong bit and wraps the mantissa".

Validity range of this phase; outside it an assert stops the run at the
start of simulation (time 0): `2 <=
g_bx_dout_exp <= 30`, `g_bx_dout_exp < g_bx_din_exp <= 31`,
`g_bx_dout_mant >= 2`, `g_bx_din_mant >= g_bx_dout_mant + 2`, and
`2**(g_bx_din_exp - 1) - 2**(g_bx_dout_exp - 1) >= g_bx_dout_mant + 2`.
The phase passes in simulation at 2000 sampled
formats inside that range, not at every combination: `g_bx_dout_exp`
from 2 to 11 with `g_bx_din_exp` up to 30, `g_bx_dout_mant` 2, 3, 4,
10, 23 and 52 with `g_bx_din_mant` from `g_bx_dout_mant + 2` to
`g_bx_dout_mant + 29` and 52 / 60, plus 31/60 → 8/23, 31/60 → 30/23,
30/60 → 29/40, 30/62 → 25/23, 20/60 → 19/50, 16/80 → 15/64 and
15/112 → 11/52. The limits come from the following:

* at `g_bx_dout_mant = 1` two expected-value formulas no longer hold (the
  kept LSB plus a guard, and a guard at shift 0);
* the last condition gives every subnormal-result case a normal input;
* at `g_bx_din_exp = 32`, `2**(g_din_exp - 1)` in the module overflows
  the VHDL integer range, and at `g_bx_dout_exp = 31` so does
  `C_MAX_CAR_OUT`.

The two above-range inputs (cases 18 and 19) are finite: their exponent,
`2**(g_bx_din_exp - 1) + 2**(g_bx_dout_exp - 1) - 1`, is below the
all-ones input exponent whenever `g_bx_din_exp > g_bx_dout_exp`, so they
test overflow of the output format, not infinity or NaN inputs.

### `tb_lm_math_fpu_to_fpu_s2l`
Bit-exact small-to-large bench, separate from `tb_lm_math_fpu_to_fpu` so
that a failure in one direction cannot hide the other direction's checks.
One DUT, `uut_sx`, is sized by the testbench generics `g_sx_din_exp`,
`g_sx_din_mant`, `g_sx_dout_exp` and `g_sx_dout_mant` (default half →
single, 5/10 → 8/23). Small to large is exact, so every input is built
from raw fields, the expected output is built from fields too, and
`dout` is compared bit-exact. 22 cases, each with sign 0 and sign 1
(44 checks):

* 4 normals: smallest normal, mid exponent (the input bias) with only
  the mantissa LSB set and with an all-ones mantissa, largest finite.
* 14 subnormal inputs at leading-zero counts 0, 1,
  `(g_sx_din_mant - 1) / 2`, `2**(N - 1) - 1`, `2**(N - 1)`,
  `g_sx_din_mant - 2` and `g_sx_din_mant - 1`, with
  `N = f_ceil_log2(g_sx_din_mant)`, each as a single 1 bit and as a 1
  bit followed by all ones. The two `2**(N - 1)` counts sit where the
  top bit of the count changes. The 14 cases are not all distinct: at
  `g_sx_din_mant - 1` the two patterns are the same, and where
  `2**(N - 1) = g_sx_din_mant - 2` (mantissa 6 or 10) those two counts
  coincide, so the half → single and 4/6 → 5/20 runs feed 11 distinct
  subnormal inputs and the 11/52 → 15/112 run 13. A subnormal input with `lz` leading
  zeros gives the output exponent `C_DELTA_BIAS - lz` and the bits
  below its leading 1, left-aligned.
* Signed zero: the sign is preserved.
* 3 all-ones input exponents (±inf, a quiet NaN, a NaN with only the
  mantissa LSB set), pinned bit-exact to the documented 1.x mapping:
  the exponent is shifted by `C_DELTA_BIAS` and the output is a large
  finite value, with the mantissa passed through.

The regression runs the bench three times (132 checks), registered in
`scripts/run_ghdl_tests.py` (`GENERIC_RUNS`), `run_all.do` and
`run_tb_lm_math_fpu_to_fpu_s2l.do`:

* half → single, 5/10 → 8/23 (the default generics);
* 4/6 → 5/20: `f_ceil_log2(g_dout_mant) + 1 = 6` is wider than
  `g_dout_exp = 5`, so the exponent subtraction in `gen_small_to_large`
  runs in `C_CAR_W = 6` bits and is resized to 5. The default format
  does not reach that case;
* double → quad, 11/52 → 15/112: `g_dout_mant` > 64.

On the RTL before the fix of "lm_math_fpu_to_fpu: small-to-large fails a
bound check unless g_dout_mant is 33 to 64 and g_dout_exp is at least 7"
all three runs stop at the start of simulation (time 0) with a
bound-check failure at the `s_shift` assignment, before any check runs;
at single → double, a format that worked before, the bench passes 44/44
on both RTLs. With only the exponent subtraction reverted to
`s_car_test_1 - s_shift`, the 4/6 → 5/20 run stops with a bound-check
failure at that assignment while the other two pass, so that run is the
one that guards the subtraction width. With only `s_shift` reverted to a
fixed 7 bits, all three runs stop at the `s_shift` assignment.

Validity range: `g_sx_din_exp >= 3`,
`g_sx_din_exp < g_sx_dout_exp <= 30`,
`2 <= g_sx_din_mant < g_sx_dout_mant`, and
`g_sx_din_mant <= C_DELTA_BIAS`, where
`C_DELTA_BIAS = 2**(g_sx_dout_exp - 1) - 2**(g_sx_din_exp - 1)`. The
exponent limits 3 to 30 and the mantissa minimum 2 are the width limits
that every core checks at elaboration. Outside the range the run stops in
one of four ways:

* at elaboration with the module's width message, when an exponent width
  is below 3 or above 30 or a mantissa width is below 2 (for example
  2/2 → 5/10, 5/10 → 31/23 or 5/1 → 7/6: `lm_math_fpu_to_fpu: g_din_exp =
  2 is out of range; ...`). An exponent width of 31 stops at this check,
  before the module's `C_MAX_CAR_OUT` could overflow the integer range;
* at elaboration with a bound-check failure in the bench, when
  `C_DELTA_BIAS` would be negative (`g_sx_dout_exp < g_sx_din_exp`, for
  example 5/10 → 4/23, because the bench constant `C_D` is a natural);
* at time 0 with the module's `C_SHAPE_OK` diagnostic, for shapes that
  elaborate but are not small-to-large (for example 5/10 → 8/10 or
  5/10 → 5/23); GHDL reports that assert before the bench's own;
* at time 0 with the bench's diagnostic, for small-to-large shapes that
  pass the width limits but not the last condition (for example
  5/50 → 7/60).

The last condition keeps every subnormal input inside the normal output
range, away from the known limit tracked as "lm_math_fpu_to_fpu:
small-to-large wraps the exponent when a subnormal input needs a
subnormal output".

The bench passes in simulation on a sampled grid inside that range, not
at every combination: `g_sx_din_exp` from 3 to 11 with `g_sx_dout_exp`
up to 30, `g_sx_din_mant` 2, 3, 4, 10, 23, 31, 32, 33 and 52 with
`g_sx_dout_mant` from `g_sx_din_mant + 1` up to 112, plus 15/112 →
20/120, 20/60 → 30/100 and 29/52 → 30/60. This is the 1.x sweep of 4092
formats without its points at input exponent width 2 (among them 2/2 →
30/3), which the cores no longer accept.

### `tb_lm_math_fpu_rounding`
Five DUTs in parallel, one per rounding mode (`C_LM_FLOAT_ROUND_EVEN`,
`C_LM_FLOAT_ROUND_AWAY`, `C_LM_FLOAT_CEIL`, `C_LM_FLOAT_FLOOR`,
`C_LM_FLOAT_TRUNC_ZERO`), all driven with the same `(sign, car,
fraction & G & R, sticky)` input on every cycle. Three runs: 8/23 (680
checks), 3/2 (2250) and 11/52 (650).

Timing: a scoreboard of depth `f_lm_fpu_rounding_latency`. An input
driven at a falling edge is checked at the falling edge that many cycles
later, so a latency that differs from the package function fails every
check. (The 1.x bench assumed a latency of 1 while the core has 2.)

Reference: `f_ref`, an integer model written independently of the DUT
and of `f_round_up`. It classifies the dropped part (G, R, S) as zero,
below half, a tie or above half, decides the round-up from the mode, the
sign and the parity of the kept magnitude, and adds it to the magnitude
`car & fraction` as one unsigned number. The IEEE encoding is monotonic,
so the carry into the next binade, the subnormal-to-normal step and the
step from the largest finite value to infinity need no special case.

Blocks at a format with `g_din_exp + g_din_mant > 7`:

* matrix: car = bias, fraction = L (0 or 1), every sign, G, R and S:
  32 inputs, 160 checks. It covers ties with even and odd L, S alone, and
  every directed-mode case;
* carry-out: all-ones fraction at car = 1, at the bias and at
  `2**g_din_exp - 2` (the largest finite exponent: a round-up gives
  infinity, the other modes the largest finite value), every sign, G, R
  and S: 48 inputs, 240 checks;
* subnormal (car = 0): all-ones fraction (a round-up promotes it to the
  smallest normal: the case of "lm_math_fpu_rounding: a subnormal that
  rounds up to the smallest normal gets a wrong mantissa"), fraction 1,
  and fraction 0 with only G, R or S set (`CEIL` / `FLOOR` give the
  smallest subnormal), every sign, G, R and S: 48 inputs, 240 checks;
* infinity: `car_i` all ones, zero fraction, G = R = S = `'0'`, both
  signs (it rounds to itself in every mode): 2 inputs, 10 checks;
* anchors, at 8/23 only: 6 inputs with hand-computed expected patterns,
  30 checks, which also check `f_ref`.

At `g_din_exp + g_din_mant <= 7` the bench drives every input of the
rounder's input contract instead: every car up to `2**g_din_exp - 2`,
every fraction, G, R, S and sign, and the two signed infinities (at 3/2:
450 inputs, 2250 checks).

Not tested, because it is outside the rounder's input contract: every
other input with `car_i` all ones, that is a NaN encoding (nonzero
fraction) or an infinity with G, R or S set (a round-up from there is
undefined).

Red on the 1.x rounder (through an adapter that maps the modes and drops
`sticky_i`): 22 of 680 checks fail at 8/23, 84 of 2250 at 3/2, 20 of 650 at
11/52. They are CEIL and FLOOR with only S set (the 1.x rounder has no
sticky input) and ROUND_EVEN ties with even L (the 1.x rounder has no
ties-to-even mode). Mutations of the 2.0.0 rounder that the bench catches
at every run: ROUND_EVEN without L, `sticky_i` tied to `'0'`, G read from
R, the CEIL sign swapped, ties to odd, R dropped from the directed modes,
the carry-out branch removed, the subnormal promotion fix reverted, and a
latency function off by one.

### `tb_lm_math_generic_checks`
Elaboration checks of the core generics, GHDL only (Questa is not
scripted for runs that must fail). `g_core` selects the core: 0 elaborates
all ten cores that have a floating-point format or a rounding mode
(`lm_math_fpu_rounding`, `_sum`, `_prod`, `_div`, `_div2`, `_mult_cmplx`,
`_sqrt`, `lm_math_fix_to_fpu`, `lm_math_fpu_to_fix`, `_to_fpu`) with valid
generics and reports `TEST PASSED: 10 checks OK`; 1 to 10 elaborate one
core with the format and mode given by the bench generics.

`ELAB_FAIL_RUNS` in `scripts/run_ghdl_tests.py` lists 22 runs that must
fail. Each passes only if the simulation exits non-zero, prints no
`TEST PASSED`, and its output contains the expected part of the core's
message:

* a value that is not a rounding mode, on each of the six cores with
  `g_round_mode`: the 1.x values 1 to 4, and 8 and 0 (`lm_math_fi`
  values);
* `C_LM_FLOAT_ROUND_EVEN` on the five cores that do not support it yet;
* an exponent width of 2 or 31 and a mantissa width of 1, spread over the
  ten cores (input and output format of `lm_math_fpu_to_fpu`). Exponent
  width 31 stops at the width check, before `2**31` overflows.

### `tb_lm_math_fpu_div_rst`
Start-up state and mid-stream `rst_n_i` pulse on `lm_math_fpu_div`. Four
phases, 8 checks:

* Phase 0 — start-up. Holds `rst_n_i = '1'` and `dv_i = '0'` from
  time 0 for the module latency plus 2 clocks, then applies the initial
  5-cycle reset. `dv_o` must read `'0'` at time 0 and after every edge
  of that window. `dv_o` is the `s_dv(C_INTDIV_LATENCY + 7)` tap, so the
  reset-free part observes the initial value of the valid stages up to
  that tap; later stages do not reach `dv_o` and are not observed.
* Phase A — sanity. Drives an over-range pair (`1.0e30 / 1.0e-10`)
  and waits the full latency, confirming `error_o(6) = '1'` arrives
  at `dv_o` time. Proves the over-range detection works in normal
  operation.
* Phase B — rst test. Drives the same over-range pair, asserts
  `rst_n_i = '0'` for 5 cycles BEFORE its `dv_o` and its bit-6 `'1'`
  reach the output, then holds `dv_i = '0'` for twice the latency.
  `dv_o` must read `'0'` from the first edge that samples
  `rst_n_i = '0'` to the end of that window: the in-flight valid bit
  is cleared, not delivered. It then drives a clean `2.0 / 1.0`
  and waits the latency. Verifies `dv_o = '1'` with
  `error_o = "0000000"` and `quotient_o ≈ 2.0` within 1 ULP. This
  shows clean recovery after reset. It does not show that the
  `s_error` / `s_error_x` / `proc_final` reset branches clear stale
  state: the `error_o` and `quotient_o` seen at a vector's `dv_o` are
  computed from that vector's own operands, so these checks also pass
  with those branches removed.
* Phase C — `dv_i` during rst. Pulses `dv_i = '1'` for one clock
  while `rst_n_i = '0'`, releases reset, and holds `dv_i = '0'` for
  twice the latency. `dv_o` must read `'0'` throughout: a `dv_i` pulse
  sampled during reset is ignored.

### `tb_lm_math_fpu_sqrt_rst`
Mid-stream `rst_n_i` pulse on `lm_math_fpu_sqrt`. Two phases:

* Phase A — sanity. `sqrt(4.0) = 2.0` within 1 ULP.
* Phase B — rst test. Starts `sqrt(16.0)`, waits 5 cycles so the
  FSM is in `s_busy` with non-zero `s_q`/`s_r`/`s_x`, then pulses
  `rst_n_i = '0'` for 5 cycles. After rst, drops `enable_i` to
  guarantee the FSM is in `s_idle`, then issues `sqrt(9.0)`. Verifies
  `done_o = '1'` arrives within `2 * (K+1)` cycles and that
  `dout_o ≈ 3.0` within 1 ULP with `error_o = '0'`. Without the
  rst handling, the FSM would resume from a stale `s_busy` and
  either hang or produce a corrupted dout.

### `tb_lm_math_latency`
Latency regression for the `f_lm_*_latency` functions of
`lm_math_float_pkg`. Latency follows the README convention: the number of
rising clock edges from the edge that accepts the input to the edge that
produces the result, inclusive.

* Handshake cores: after a 100-cycle warm-up with `dv_i = '0'`, one
  single-cycle `dv_i` pulse is applied to the 23 `dv_i`-driven DUTs at
  once; on the same edge `enable_i` rises and is held for the 2
  `lm_math_fpu_sqrt` DUTs. Each DUT's latency is the first edge after which
  `dv_o` (`done_o` for sqrt) reads `'1'`. For the 23 `dv_i`-driven DUTs it
  must equal the package function evaluated with the DUT's generics. A DUT
  that never asserts `dv_o` (`done_o`) within 120 edges fails.
* `lm_math_fpu_rounding` (no handshake): the inputs switch between two
  settled vectors that differ in sign, exponent and mantissa; the latency is
  the first edge after which `dout_o` equals the settled output of the new
  vector.
* `lm_math_fpu_sqrt` has no package function (input-dependent latency); the
  two sqrt checks pin the README values, `g_data_mant + 2` for a normal input
  and 1 for a special input.

26 checks: 24 against the package latency functions and 2
`lm_math_fpu_sqrt` checks against the README-documented values.

Changing a core's pipeline depth without updating its function in
`lm_math_float_pkg` makes this bench fail.

## Modules without `rst_n_i`

Only `lm_math_fpu_div` and `lm_math_fpu_sqrt` expose a reset port.
The other modules rely on signal initialization at elaboration and
on `dv_i = '0'` to drain their pipelines naturally. Adding rst to
them is a possible future enhancement but is not yet scoped.

## Coverage gaps

These are known not-tested behaviors. They are not bugs; they are
intentional limits of the current sim plan.

* Mid-stream rst is now covered for `div` and `sqrt`. `prod`, `sum`,
  `mult_cmplx`, `rounding`, the format converters, and `div2` have
  no reset port, so this remains untested for those modules.
* The `lm_math_fpu_div` valid pipeline (`s_dv`) is initialized and
  cleared by `rst_n_i`; `tb_lm_math_fpu_div_rst` checks that `dv_o`
  stays `'0'` through start-up and across reset. The divider's
  data-path registers that `rst_n_i` does not clear are qualified by
  its external `dv_o`: `quotient_o` and `error_o` are meaningful only
  while `dv_o = '1'`. Data-path shift registers elsewhere in the
  library do NOT have rst either. Adding data-path rst is a scope
  decision, not currently planned.
* Denormal arithmetic in `sum` is now covered (6 vectors crossing
  every branch of the subnormal code path). `prod` and `div`
  remain untested for denormal inputs; their behavior is undefined
  per their module headers.
* Multi-clock-domain behavior: the library is single-clock by design.
  No CDC checks are run.
* Synthesis-time warnings (latches, multi-drivers in elaborated
  netlists) are not part of the TB suite — they belong to the
  synthesis flow.
