<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright 2026 Logimentor -->

# Migrating from 1.x to 2.0

2.0.0 is a breaking release. This guide lists what a design written for
1.x has to change. It grows with each change merged for 2.0.0; until
2.0.0 is released it describes the state of `main`, not a release.

Every change below shows up as an analysis (compile) or elaboration
error, never as a silent change of results, unless a section says
otherwise.

## Removed generics

Delete the association from the generic map. None of these generics had
any effect in 1.x.

| Core | Removed generic | 1.x behaviour |
|---|---|---|
| `lm_math_fpu_prod` | `g_mult_vs_logic` | Only `'1'` was accepted; any other value stopped elaboration. |
| `lm_math_fpu_sqrt` | `g_acknowledge_todo` | No effect. |
| `lm_math_fpu_div2` | `g_chunk_size` | No effect. |

A named association to a removed generic is an analysis error that names
the generic.

`lm_math_fpu_div2` with a positional generic map: `g_round_mode` moves
from position 4 to position 3. A positional map with four values no
longer analyzes. A positional map with three values would bind the old
`g_chunk_size` value to `g_round_mode`; use named association.

## Package functions

`lm_math_float_pkg` now holds only the rounding constants and the
`f_lm_*_latency` functions.

These functions are removed. No core used them, and there is no
replacement; copy them from 1.1.0 if a design needs them:

- `f_int_to_sl`
- `f_divide_by_two`
- `f_count_kernel`
- `f_bump_left`
- `f_bump_right`

These functions moved to `lm_math_float_internal_pkg`, which the cores
use and which is not part of the API (it may change in any release):

- `f_ceil_log2`
- `f_div_ceil`
- `f_max`
- `f_all_ones`
- `f_count_delta`
- `f_resize_right`

A design that called them through `lm_math_float_pkg` gets an analysis
error naming the function. Use the design's own helpers, or those of
another package such as lm_util's `lm_util_pkg`, whose `f_ceil_log2`,
`f_div_ceil` and `f_max` give the same results for the inputs the cores
use. Do not use `lm_math_float_internal_pkg`.

A design that uses both `lm_math_float_pkg` and `lm_util_pkg` with
`.all` can now call `f_ceil_log2`, `f_div_ceil` and `f_max` without
qualified names: in 1.x the two declarations hid each other.

## Changed results

These fixes change results where 1.x was wrong. They need no change to a
design, but golden vectors recorded with 1.x differ.

| Core | Inputs | 1.x result | 2.0 result |
|---|---|---|---|
| `lm_math_fpu_rounding` | A subnormal (`car_i = 0`) whose round-up carries into the hidden bit | 1.5 × the smallest normal (mantissa top bit set) | the smallest normal |
| `lm_math_fpu_div` | A quotient that rounds from the subnormal range up to the smallest normal, for example `3F7FFFFF / 7E800000` at single precision | `00C00000` | `00800000` |
| `lm_math_fpu_div` | Any operands with `g_chunk_size >= g_data_mant + 2` (single-stage integer divider), for example `3F800000 / 3F800000` with `g_chunk_size = 25` | wrong result exponent in simulation (`00400000`); Vivado and Quartus stop on multiple drivers | the same result as with a smaller `g_chunk_size` (`3F800000`) |
| `lm_math_fpu_div` | A zero dividend over a small finite divisor, for example `00000000 / 00000001` (single precision: any divisor below `2^-25`) | a nonzero power of two (`3E000000`), `error_o` all-zero | a signed zero (`00000000`), `error_o` all-zero |
| `lm_math_fpu_div` | A zero dividend over a large finite divisor, for example `00000000 / 7F000000` (single precision: any divisor from `2^106`) | `7F800000` with `error_o` bit 6 | a signed zero (`00000000`), `error_o` all-zero |
| `lm_math_fpu_div` | Positive overflow: a dividend exponent `2^g_data_exp` or more above the divisor's (256 at single precision, quotients from about `2^255`), for example `7F000000 / 00000001` | zero (`00000000`), `error_o` all-zero | the over-range flag, `error_o` bit 6, as for any overflow (`7F800000` here) |
| `lm_math_fpu_div` | Negative wrap: a nonzero dividend whose exponent is more than `2^g_data_exp` below a finite divisor's (single precision: a difference below `-256`), for example `00000001 / 75800000` or `00000001 / 7F000000` | `+-inf` (`7F800000`) with `error_o` bit 6 | a signed zero (`00000000`), `error_o` all-zero |
| `lm_math_fpu_div` | Special inputs (`error_o` bits 0 to 5 set) whose raw exponent difference wrapped around | bit 6 as the wrapped difference gave it, for example set for `00000000 / 7F800000` (`41`) and clear for `7F800000 / 00000000` (`10`) | bit 6 follows the difference without wrap-around, so it can be set or cleared (`01` and `50` here); bits 0 to 5 never change |
| `lm_math_fpu_div` | `g_data_mant > 2**g_data_exp` (for example 3/9, 4/17, 5/33): an operand that is a subnormal with a large leading-zero count, for example `0001 / 0100` at 3/9 | wrong exponent, with `error_o` all-zero or a wrong bit 6 (`0404`) | the correctly normalized result, within 1 ULP (`0008`) |
| `lm_math_fpu_div` | `g_data_mant = 2**g_data_exp - 1` or `2**g_data_exp` (for example 3/7, 4/15), where only the count of a zero significand did not fit: a finite dividend over zero | `error_o` bit 5, raw quotient | bit 5 still set; bit 6 can additionally be set, depending on the raw exponent calculation, and the raw quotient can change with unchanged flags. At 3/7, `080 / 000` goes from `20` to `60`, and `001 / 000` stays `20` with the quotient `010` becoming `300`. Bits 0 to 5 never change |
| `lm_math_fpu_sum` | `g_data_mant + 1 >= 2**g_data_exp` (for example 3/7, 4/15, 5/31): a cancellation into the subnormal range, for example `0FF + 500` at 3/7 | a normal number near the operands (`501`) | the subnormal result (`401`) |
| `lm_math_fpu_mult_cmplx` | The same formats as `lm_math_fpu_sum`: a real or imaginary part that cancels into the subnormal range | as `lm_math_fpu_sum` | as `lm_math_fpu_sum` |
| `lm_math_fpu_sum` | The same formats: an infinity against a finite operand with nearly the same raw fields (`error_o` bit 2 or 3 set), for example `37F + 780` (largest finite + -inf) at 3/7 | `780`, which is -inf only by chance | `420`; `error_o` unchanged (`8`). **`dout` is a raw-field value whenever `error_o` is nonzero and must not be used then**; canonical special outputs may come in a later minor |
| `lm_math_fpu_sum` | Any format: operands of opposite effective sign whose exact sum is a subnormal of at least half the smallest normal, for example `00800000 + 80400000` or `00FFFFFF + 80800001` at single precision | the leading bit dropped, up to `2^(g_data_mant - 1)` ULP too small in magnitude (`00000000`, `007FFFFC`); `error_o` all-zero | the exact subnormal (`00400000`, `007FFFFE`), in every rounding mode |
| `lm_math_fpu_mult_cmplx` | Any format: a real or imaginary part computed by an internal sum of that kind | as `lm_math_fpu_sum` | as `lm_math_fpu_sum` |
| `lm_math_fpu_sum` | `2**g_data_exp - 1 <= g_data_mant + 1` (for example 3/6, 3/7): some pairs with an infinite or NaN operand (`error_o` nonzero). Per mode and operation at 3/6: 4 pairs, all infinity against finite (`1BF + 3C0`). At 3/7: 520 pairs, of which 8 infinity against finite (`37D + 780`, `error_o = 8`), 4 NaN against finite (`37F + 781`, `error_o = 2`), 4 NaN against infinity (`380 + 781`, `error_o = 6`) and 504 NaN against NaN (`381 + 782`, `error_o = 3`) | a raw value (3/6: `200`; 3/7: `440`, `440`, `400`, `400` in the same order) | another raw value (3/6: `220`; 3/7: `460`, `460`, `440`, `440`); `error_o` never changes. As above, `dout` must not be used while `error_o` is nonzero |
| `lm_math_fpu_mult_cmplx` | The same formats: an infinite or NaN operand, or an internal result that overflows (`error_o` set), for example `2FD + i301` at 3/7 with three multipliers | a raw value | another raw value; `error_o` unchanged |

## Compile order

Analyze `lm_math_float_internal_pkg.vhd` first, before
`lm_math_float_pkg.vhd`. The full order is in the README ("Quick Start")
and in `docs/USER_GUIDE.md` ("Compile Order").
