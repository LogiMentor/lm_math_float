<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Regression Coverage

This matrix maps every public source module to a self-checking regression.
The suite is intended to cover every documented module contract and edge-case
class, not every possible input bit pattern. It has 17 testbenches, run
as 28 simulations (`tb_lm_math_fpu_div` in five configurations,
`tb_lm_math_fpu_to_fpu_s2l` and `tb_lm_math_fpu_rounding` at three formats,
`tb_lm_math_fpu_div2`, `tb_lm_math_fpu_sqrt` and `tb_lm_math_fpu_sum` at
two), with 5200 checks; `TESTPLAN.md` gives the count per testbench. The
GHDL regression also runs `tb_lm_math_generic_checks`, which elaborates
every core with valid generics and expects 22 runs with invalid generics to
stop with the core's message.

| Source module | Direct regression | Additional exercised through | Covered classes |
|---|---|---|---|
| `lm_math_float_pkg` | `tb_lm_math_float_pkg`, `tb_lm_math_latency` | rounding constants used by `lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div`, `lm_math_fpu_div2`, `lm_math_fpu_mult_cmplx` and `lm_math_fpu_rounding`; also imported, without use, by `lm_math_fix_to_fpu`, `lm_math_fpu_to_fix` and `lm_math_fpu_to_fpu`; not imported by `lm_math_fi_mult`, `lm_math_int_div` or `lm_math_fpu_sqrt`. No core calls the latency functions. | The five rounding constants, rounding mode validation (`f_lm_float_valid_round_mode`, `f_lm_float_round_mode_values`), per-core latency functions checked against the measured RTL latency. |
| `lm_math_float_internal_pkg` (internal) | `tb_lm_math_float_pkg` | `lm_math_fpu_sum`, `lm_math_fpu_prod`, `lm_math_fpu_div`, `lm_math_int_div`, `lm_math_fix_to_fpu`, `lm_math_fpu_to_fpu`; `lm_math_fpu_mult_cmplx` through `lm_math_fpu_prod` | Rounding decision `f_round_up` over every mode, sign, L, G, R and S; width limits and elaboration checks (valid generics in `tb_lm_math_float_pkg`, invalid ones in `tb_lm_math_generic_checks`); sizing helpers, bit helper, count helper, resize-right behavior on explicit `downto` vectors. |
| `lm_math_fi_mult` | `tb_lm_math_fi_mult` | `lm_math_fpu_prod`, `lm_math_fpu_mult_cmplx` | Zero/one/max/asymmetric operands, full product, right-aligned truncation, `g_pipe_stages=0` and `g_pipe_stages=2`. |
| `lm_math_int_div` | `tb_lm_math_int_div` | `lm_math_fpu_div` | Zero dividend, dividend less/equal/greater than divisor, non-power-of-two divisors, non-even chunking, chunk sizes 1 and 4. |
| `lm_math_fpu_rounding` | `tb_lm_math_fpu_rounding` | sum/product/division paths | Five rounding modes against an integer reference: every sign, L, G, R and `sticky_i` at the bias, carry into the next binade and from the largest finite value to infinity, subnormal rounding up to the smallest normal and staying subnormal, both signed infinities, hand-computed anchors; every input of the rounder's input contract at 3/2 (NaN encodings and infinities with G, R or S set are out of contract); also at 11/52; latency from `f_lm_fpu_rounding_latency`. |
| `lm_math_fpu_sum` | `tb_lm_math_fpu_sum` | `lm_math_fpu_mult_cmplx` | Add/subtract, normal vectors, exact cancellation, alignment saturation, special-input error bits, denormal arithmetic, `dv_pre_o` invariant. |
| `lm_math_fpu_prod` | `tb_lm_math_fpu_prod` | `lm_math_fpu_mult_cmplx` | Normal product, special-input error bits, FTZ products, subnormal-input normal-result rescue cases, bit-exact exponent-range boundaries (largest finite binade, overflow, FTZ boundary). |
| `lm_math_fpu_div` | `tb_lm_math_fpu_div`, `tb_lm_math_fpu_div_rst` | none | Normal division, special-input error bits, divide-by-zero, over-range, denormal/boundary paths, quotient rounding from the subnormal range up to the smallest normal (bit-exact, also at 4/3), exact quotients that check the result exponent, a zero dividend over subnormal to largest divisors and overflow past the exponent range (bit-exact, with `error_o`), single-stage integer divider (3/2 with `g_chunk_size` 4, 8/23 with 25), valid-pipeline start-up and reset clearing, clean recovery after mid-stream reset. |
| `lm_math_fpu_div2` | `tb_lm_math_fpu_div2` | none | Normal divide-by-two, exponent boundaries, denormal-magnitude cases, negative denormal sign propagation, raw negative zero pattern. Also run at double precision, where all inputs are normals or signed zeros (no subnormal path). |
| `lm_math_fpu_sqrt` | `tb_lm_math_fpu_sqrt`, `tb_lm_math_fpu_sqrt_rst` | none | Normal square root, back-to-back operation, zero/infinity/NaN/negative/denormal special cases, mid-stream reset recovery. Also run at single precision, where the 1e±100 and 1e±300 inputs become +0 or +inf. |
| `lm_math_fpu_mult_cmplx` | `tb_lm_math_fpu_mult_cmplx` | none | 3- and 4-multiplier architectures, normal complex products, special operands in every component position, denormal/boundary behavior. |
| `lm_math_fix_to_fpu` | `tb_lm_math_fix_to_fpu` | none | Signed and unsigned fixed input, corner patterns, leading-zero ladder, alternating patterns, unsigned sign invariant. |
| `lm_math_fpu_to_fix` | `tb_lm_math_fpu_to_fix` | none | Signed and unsigned fixed output, in-range values, overflow clamps, sub-LSB rounding bracket, special overflow paths, raw negative zero. |
| `lm_math_fpu_to_fpu` | `tb_lm_math_fpu_to_fpu`, `tb_lm_math_fpu_to_fpu_s2l` | none | Large-to-small and small-to-large resize, mid-range normals, boundaries, special l2s bit patterns, s2l denormal normalization, bit-exact large-to-small rounding: guard bit, carry into the next binade and into ±inf, subnormal-result rounding and carry to the smallest normal. Bit-exact small-to-large conversion sized by testbench generics, run at half to single, 4/6 to 5/20 (exponent subtraction wider than `g_dout_exp`) and 11/52 to 15/112 (`g_dout_mant` > 64): normals, subnormal normalization across the leading-zero range (11 to 13 distinct subnormal inputs per format), signed zero, documented ±inf / NaN mapping. |

## What "All Cases" Means Here

The pass suite covers every documented behavior class in the module headers
and `TESTPLAN.md`: normal paths, selected special encodings, boundary values,
documented subnormal behavior, reset behavior where reset exists, and generic
variants that the library exposes as supported.

It is not exhaustive over the full input space. In particular, the suite does
not intentionally run:

* invalid generic configurations that are expected to fail elaboration;
* helper-function contract violations that are expected to raise
  `severity failure`;
* all possible NaN payloads or every possible mantissa/exponent bit pattern;
* synthesis, timing, CDC, or formal equivalence checks.

Those are separate verification jobs. The current regression is a
self-checking simulation regression for the documented public contract.
