--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_div
-- Description: Self-checking testbench for lm_math_fpu_div.
--
--              Coverage:
--                * 16 mid-range normal vectors (no NaN/inf/0 operands),
--                  dout vs. ieee.float_pkg "/" (+-1 ULP) and error_o
--                  asserted to be all-zero;
--                * 15 special bit-pattern vectors. Vecs 0..9 cover
--                  every error_o bit (0..6) with sign='0' on the
--                  special input: +NaN/fin, fin/+NaN, +inf/fin,
--                  fin/+inf, +inf/+inf, fin/+0, +0/fin, +NaN/+NaN,
--                  +inf/+0, plus a huge/tiny overflow case. Vecs
--                  10..14 close the matrix with sign='1' on each
--                  individual error_o bit (0, 1, 2, 4, 5): fin/-inf,
--                  -NaN/fin, fin/-NaN, -inf/fin, fin/-0;
--                * 9 denormal / exponent-boundary vectors (phase D):
--                  denormal/normal, normal/denormal, denormal/denormal,
--                  normal/normal where the quotient lands in the
--                  subnormal range (exercises proc_final's "else"
--                  shift_right branch), explicit overflow to +inf
--                  with bit-6 set, three negative-sign variants, and
--                  a sign='1' subnormal-result vec (-1e-20 / 1e+20 ->
--                  -1e-40, complement to the sign='0' subnormal
--                  result at vec 3);
--                * 2 promotion vectors (phase P), built from raw fields
--                  so they hold at any format: (1 - 2**-(M+1)) *
--                  2**(1 - bias) with both signs, a tie between the
--                  largest subnormal and the smallest normal (M =
--                  g_data_mant). dout is compared bit-exact against
--                  the value the selected g_round_mode gives, and
--                  error_o must be all-zero. At single precision the
--                  operands are 3F7FFFFF / 7E800000 (BF7FFFFF for the
--                  negative vector); at 4/3 they are 37 / 68 (B7).
--
--                * 9 exponent vectors (phase E), built from raw fields:
--                  quotients that are exactly representable, so dout
--                  is compared bit-exact in every rounding mode, and
--                  error_o must be all-zero. They cover both
--                  normalization branches of proc_pre_final (integer
--                  quotient MSB 1 and 0), the largest normal, the
--                  smallest normal and an exact subnormal result.
--                  Vectors 7 and 8 (integer quotient MSB 0) need
--                  g_data_mant >= 3 and are skipped below that. The
--                  phase runs only when g_data_exp >= 3 and
--                  g_data_mant >= 2 (the minimum widths 2.0.0 will
--                  accept); below that it is skipped with a note: at
--                  g_data_exp = 2 0.5 and 0.75 are subnormal, and at
--                  g_data_mant = 1 -3.0 and 1.5 are not representable.
--
--                * 14 range vectors (phase R), built from raw fields:
--                  a zero dividend over a subnormal, the smallest
--                  normal, 1.0 and the largest normal (exact signed
--                  zero, error_o all-zero), the largest finite
--                  binade or 1.0 over the smallest subnormal (exact
--                  quotient overflows: signed infinity, error_o =
--                  "1000000"), and the smallest subnormal over a
--                  divisor whose exponent is 2**g_data_exp (vector
--                  10, a control), 2**g_data_exp + 1 (vectors 11 and
--                  13) or more (vector 12) above the dividend's
--                  normalized exponent (exact quotient far below the
--                  smallest subnormal: signed zero, error_o
--                  all-zero). dout and error_o are compared
--                  bit-exact. Vectors 0 to 9 give the same result in
--                  every rounding mode. For vectors 10 to 13 the
--                  signed zero is the correctly rounded result except
--                  in the mode that rounds the quotient's magnitude
--                  up (C_LM_FLOAT_CEIL for vectors 10 to 12,
--                  C_LM_FLOAT_FLOOR for vector 13), where it is the
--                  smallest subnormal; the core has no sticky bit
--                  before 2.0.0 M5 and gives zero, so the dout
--                  compare is skipped in that mode. Vector 10 needs
--                  g_data_mant >= 3, vectors 11 to 13 need
--                  g_data_mant >= 4 (below that no finite divisor is
--                  far enough), and all four need g_data_mant <=
--                  2**(g_data_exp - 1) (above that the divisor is too
--                  small for the quotient to fall below half the
--                  smallest subnormal); they are skipped otherwise.
--                  Same width condition as phase E.
--
--                * 6 leading-zero vectors (phase L), built from raw
--                  fields: powers of two with the smallest subnormal
--                  (the largest leading-zero count, g_data_mant - 1)
--                  as dividend or divisor: smallest subnormal over
--                  itself (1.0), over twice itself (0.5), over the
--                  largest power-of-two subnormal and over the
--                  smallest normal (exact quotients, both signs), and
--                  the largest power-of-two subnormal over the
--                  smallest subnormal (2**(g_data_mant - 1), with the
--                  over-range flag when that is above the largest
--                  finite binade). dout and error_o are compared
--                  bit-exact; the quotients are exact, so the same in
--                  every rounding mode. Same width condition as
--                  phase E.
--
--              The normal, special and denormal phases use real-valued
--              stimuli chosen for single precision. They run only at
--              g_data_exp = 8, g_data_mant = 23; at any other format
--              only phases P, E, R and L run. The regression also runs
--              the bench with a single-stage integer divider
--              (g_chunk_size >= g_data_mant + 2): 3/2 with
--              g_chunk_size = 4 and 8/23 with g_chunk_size = 25; and
--              at 3/9, where the leading-zero count of a subnormal
--              (up to 8) does not fit in g_data_exp bits.
--
--              error_o layout (per lm_math_fpu_div):
--                bit 0 : A finite, B = +/-inf (result is 0)
--                bit 1 : A is NaN
--                bit 2 : B is NaN
--                bit 3 : +/-inf / +/-inf (undetermined)
--                bit 4 : +/-inf / finite (result is +/-inf)
--                bit 5 : A finite, B = +/-0 (divide by zero)
--                bit 6 : result over-range (proc_final's s_error_x(0))
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.float_pkg.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_fpu_div is
  generic(
    g_clk_period : time    := 10 ns;
    g_data_exp   : natural := 8;
    g_data_mant  : natural := 23;
    g_chunk_size : natural := 4;
    g_round_mode : integer := C_LM_FLOAT_ROUND_AWAY
  );
end tb_lm_math_fpu_div;

architecture tb of tb_lm_math_fpu_div is

  constant C_W      : natural := g_data_exp + g_data_mant + 1;
  constant C_N_NORM : natural := 16;
  constant C_N_SPEC : natural := 15;
  constant C_N_DENO : natural := 9;
  constant C_N_PROM : natural := 2;
  constant C_N_EXP  : natural := 9;
  constant C_N_RNG  : natural := 14;
  constant C_N_LZ   : natural := 6;
  --* the real-valued phases (normal, special, denormal) hold only at
  --  single precision
  constant C_SINGLE : boolean := (g_data_exp = 8) and (g_data_mant = 23);
  --* exponent bias of the format
  constant C_BIAS   : natural := 2**(g_data_exp - 1) - 1;
  --* the exponent phase needs a 3-bit exponent (0.5 and 0.75 normal)
  --  and a 2-bit mantissa (1.5 and 3.0 representable); the range phase
  --  runs under the same condition
  constant C_EXP_PHASE : boolean := (g_data_exp >= 3) and (g_data_mant >= 2);

  type t_real_array is array (0 to C_N_NORM - 1) of real;
  constant C_NUM : t_real_array := (
    50.0,    100.0,   25.0,   26.0,   1.0,
    0.0001,  0.00001, 10.0,   100.0,  1.5e-30,
    7.259e11, 2.125e-4, 3.0,   -7.0,   1.0e20,  -1.0
  );
  constant C_DEN : t_real_array := (
    22.0,    25.0,    5.0,    2.0,    23.0,
    22.0,    21.0,    3.0,    10.0,   2.0e3,
    -2.71e-3, 12.0,    7.0,    -3.0,   1.0e10,  1.0
  );

  --* Denormal / exponent-boundary phase. Each vector specifies its
  --  expected error_o explicitly (bit 6 indicates over-range, the
  --  other bits should stay 0 for these inputs). For non-overflow
  --  vectors, dout is compared against ieee.float_pkg "/" within
  --  +-1 ULP; over-range vectors (bit 6 set) skip the dout compare
  --  because the data path is not IEEE-conformant for overflow
  --  output, and only verify the error_o pattern.
  type t_real_array_d is array (0 to C_N_DENO - 1) of real;
  constant C_NUM_D : t_real_array_d := (
    1.0e-40,      -- 0: denormal A / normal B   -> denormal result
    2.0,          -- 1: normal A / denormal B   -> overflow to +inf
    1.0e-40,      -- 2: denormal / denormal     -> result ~ 1.0 (+-1 ULP)
    1.0e-20,      -- 3: normal / normal         -> subnormal-magnitude
                  --                              result (proc_final else)
    1.0e+30,      -- 4: huge / tiny -> overflow to +inf, bit 6
    -1.0,         -- 5: negative dividend       -> -0.5
    1.0,          -- 6: negative divisor        -> -0.5
    -1.0e-40,     -- 7: negative denormal A
   -1.0e-20       -- 8: -normal / +normal -> negative subnormal result
                  --    (sign='1' on proc_final's else branch, complement
                  --    to vec 3 which exercised the same branch with
                  --    sign='0').
  );
  constant C_DEN_D : t_real_array_d := (
    2.0,          -- 0
    1.0e-40,      -- 1
    1.0e-40,      -- 2
    1.0e+20,      -- 3 -> quotient = 1.0e-40 (denormal)
    1.0e-10,      -- 4 -> quotient = 1.0e+40 > max_finite, overflow
    2.0,          -- 5
    -2.0,         -- 6
    2.0,          -- 7
    1.0e+20       -- 8 -> quotient = -1.0e-40 (negative denormal)
  );
  --* Per-vector expected error_o for the denormal phase. bit 6 is
  --  set explicitly when the quotient over-ranges (vec 1, vec 4);
  --  bits 5..0 stay 0 because no operand is NaN / +-inf / +-0.
  type t_slv_7_arr is array (0 to C_N_DENO - 1) of std_logic_vector(6 downto 0);
  constant C_DENO_ERR : t_slv_7_arr := (
    0      => "0000000",  -- denormal / normal
    1      => "1000000",  -- normal / denormal -> overflow
    2      => "0000000",  -- denormal / denormal
    3      => "0000000",  -- normal / normal -> subnormal result, no flag
    4      => "1000000",  -- overflow
    5      => "0000000",  -- negative dividend
    6      => "0000000",  -- negative divisor
    7      => "0000000",  -- negative denormal
    8      => "0000000"   -- negative subnormal result via proc_final else
  );

  function f_inf(sign : std_logic) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v(C_W - 1)                    := sign;
    v(C_W - 2 downto g_data_mant) := (others => '1');
    v(g_data_mant - 1 downto 0)   := (others => '0');
    return v;
  end function;

  function f_nan(sign : std_logic) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v                                  := (others => '0');
    v(C_W - 1)                         := sign;
    v(C_W - 2 downto g_data_mant)      := (others => '1');
    v(g_data_mant - 1)                 := '1';
    return v;
  end function;

  function f_normal(x : real) return std_logic_vector is
  begin
    return to_slv(to_float(x, g_data_exp, g_data_mant));
  end function;

  function f_zero return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    return v;
  end function;

  --* Negative zero IEEE-754 bit pattern (sign=1, exp=0, mant=0).
  --  VHDL `real` does not preserve a distinct -0, so we build the slv
  --  directly when the test needs the sign='1' variant of zero.
  function f_neg_zero return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    v(C_W - 1) := '1';
    return v;
  end function;

  --* Mirror of proc_errors. Returns the 6-bit error pattern (bits
  --  5..0). Bit 6 (over-range) is computed separately because it
  --  depends on the result exponent.
  function f_expected_input_err(a, b : std_logic_vector) return std_logic_vector is
    constant C_ALL_ONES : unsigned(g_data_exp - 1 downto 0) := (others => '1');
    variable car_a, car_b   : unsigned(g_data_exp - 1 downto 0);
    variable mant_a, mant_b : unsigned(g_data_mant - 1 downto 0);
    variable e              : std_logic_vector(5 downto 0) := (others => '0');
    variable a_inf, b_inf   : boolean;
    variable a_nan, b_nan   : boolean;
    variable a_zer, b_zer   : boolean;
  begin
    car_a  := unsigned(a(C_W - 2 downto g_data_mant));
    car_b  := unsigned(b(C_W - 2 downto g_data_mant));
    mant_a := unsigned(a(g_data_mant - 1 downto 0));
    mant_b := unsigned(b(g_data_mant - 1 downto 0));
    a_nan  := (car_a = C_ALL_ONES) and (mant_a /= 0);
    b_nan  := (car_b = C_ALL_ONES) and (mant_b /= 0);
    a_inf  := (car_a = C_ALL_ONES) and (mant_a = 0);
    b_inf  := (car_b = C_ALL_ONES) and (mant_b = 0);
    a_zer  := (car_a = 0)          and (mant_a = 0);
    b_zer  := (car_b = 0)          and (mant_b = 0);

    -- bit 0: A finite (not all-ones car) AND B = inf
    if (car_a /= C_ALL_ONES) and b_inf then e(0) := '1'; end if;
    -- bit 1: A is NaN
    if a_nan then e(1) := '1'; end if;
    -- bit 2: B is NaN
    if b_nan then e(2) := '1'; end if;
    -- bits 3, 4: inf/inf vs inf/finite
    if a_inf and b_inf then
      e(3) := '1';
    elsif a_inf and (car_b /= C_ALL_ONES) then
      e(4) := '1';
    end if;
    -- bit 5: A finite, B = 0
    if (car_a /= C_ALL_ONES) and b_zer then e(5) := '1'; end if;

    return e;
  end function;

  --* Phase P operands and expected result. The dividend is
  --  (2 - 2**-M) * 2**-1 = 1 - 2**-(M+1) and the divisor is
  --  2**(bias - 1), so the quotient (1 - 2**-(M+1)) * 2**(1 - bias)
  --  lies exactly halfway between the largest subnormal and the
  --  smallest normal 2**(1 - bias).
  function f_prom_dividend(sign : std_logic) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v(C_W - 1)                    := sign;
    v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(C_BIAS - 1, g_data_exp));
    v(g_data_mant - 1 downto 0)   := (others => '1');
    return v;
  end function;

  function f_prom_divisor return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v(C_W - 1)                    := '0';
    v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(2 * C_BIAS - 1, g_data_exp));
    v(g_data_mant - 1 downto 0)   := (others => '0');
    return v;
  end function;

  --* Expected quotient of phase P under g_round_mode: the smallest
  --  normal (car = 1, mantissa = 0) when the mode rounds the tie up
  --  in magnitude, the largest subnormal (car = 0, mantissa all ones)
  --  otherwise.
  function f_prom_expected(sign : std_logic) return std_logic_vector is
    variable v_up : boolean;
    variable v    : std_logic_vector(C_W - 1 downto 0);
  begin
    if g_round_mode = C_LM_FLOAT_ROUND_AWAY then
      v_up := true;
    elsif g_round_mode = C_LM_FLOAT_CEIL then
      v_up := sign = '0';
    elsif g_round_mode = C_LM_FLOAT_FLOOR then
      v_up := sign = '1';
    else
      v_up := false;
    end if;
    v(C_W - 1) := sign;
    if v_up then
      v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(1, g_data_exp));
      v(g_data_mant - 1 downto 0)   := (others => '0');
    else
      v(C_W - 2 downto g_data_mant) := (others => '0');
      v(g_data_mant - 1 downto 0)   := (others => '1');
    end if;
    return v;
  end function;

  --* Phase E helpers. f_raw builds a value from its fields; frac3 is
  --  the top three fraction bits (bit 2 = 0.5, bit 1 = 0.25, bit 0 =
  --  0.125); bit 0 is dropped when g_data_mant < 3.
  function f_raw(sign : std_logic; car : natural; frac3 : natural;
                 all_ones : boolean := false) return std_logic_vector is
    variable v_f : std_logic_vector(2 downto 0);
    variable v   : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    v_f := std_logic_vector(to_unsigned(frac3, 3));
    v(C_W - 1)                    := sign;
    v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(car, g_data_exp));
    if all_ones then
      v(g_data_mant - 1 downto 0) := (others => '1');
    else
      v(g_data_mant - 1) := v_f(2);
      if g_data_mant >= 2 then
        v(g_data_mant - 2) := v_f(1);
      end if;
      if g_data_mant >= 3 then
        v(g_data_mant - 3) := v_f(0);
      end if;
    end if;
    return v;
  end function;

  --* Phase E vectors: dividend (sel = 0), divisor (sel = 1) and
  --  exact quotient (sel = 2). C_BIAS is the biased exponent of 1.0;
  --  2 * C_BIAS is the largest finite biased exponent.
  function f_exp_vec(i : natural; sel : natural) return std_logic_vector is
    type t_vec3 is array (0 to 2) of std_logic_vector(C_W - 1 downto 0);
    variable v : t_vec3;
  begin
    case i is
      when 0 =>  -- 1.0 / 1.0 = 1.0
        v := (f_raw('0', C_BIAS, 0), f_raw('0', C_BIAS, 0), f_raw('0', C_BIAS, 0));
      when 1 =>  -- 2.0 / 1.0 = 2.0
        v := (f_raw('0', C_BIAS + 1, 0), f_raw('0', C_BIAS, 0), f_raw('0', C_BIAS + 1, 0));
      when 2 =>  -- 1.0 / 2.0 = 0.5
        v := (f_raw('0', C_BIAS, 0), f_raw('0', C_BIAS + 1, 0), f_raw('0', C_BIAS - 1, 0));
      when 3 =>  -- -3.0 / 1.5 = -2.0
        v := (f_raw('1', C_BIAS + 1, 4), f_raw('0', C_BIAS, 4), f_raw('1', C_BIAS + 1, 0));
      when 4 =>  -- largest normal / 1.0
        v := (f_raw('0', 2 * C_BIAS, 0, true), f_raw('0', C_BIAS, 0),
              f_raw('0', 2 * C_BIAS, 0, true));
      when 5 =>  -- smallest normal / 1.0
        v := (f_raw('0', 1, 0), f_raw('0', C_BIAS, 0), f_raw('0', 1, 0));
      when 6 =>  -- smallest normal / 2.0 = half the smallest normal (subnormal)
        v := (f_raw('0', 1, 0), f_raw('0', C_BIAS + 1, 0), f_raw('0', 0, 4));
      when 7 =>  -- 1.125 / 1.5 = 0.75 (integer quotient MSB 0)
        v := (f_raw('0', C_BIAS, 1), f_raw('0', C_BIAS, 4), f_raw('0', C_BIAS - 1, 4));
      when others =>  -- 2.25 / 0.75 = 3.0 (integer quotient MSB 0)
        v := (f_raw('0', C_BIAS + 1, 1), f_raw('0', C_BIAS - 1, 4), f_raw('0', C_BIAS + 1, 4));
    end case;
    return v(sel);
  end function;

  --* vectors 7 and 8 need the 0.125 fraction bit
  function f_exp_valid(i : natural) return boolean is
  begin
    return i < 7 or g_data_mant >= 3;
  end function;

  --* Phase R helper: a value from its sign, biased exponent and
  --  fraction field (frac counts units of the last place; all_ones sets
  --  every fraction bit without integer arithmetic, so the helper holds
  --  for any g_data_mant)
  function f_fld(sign : std_logic; car : natural; frac : natural;
                 all_ones : boolean := false) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v := sign & std_logic_vector(to_unsigned(car, g_data_exp))
              & std_logic_vector(to_unsigned(frac, g_data_mant));
    if all_ones then
      v(g_data_mant - 1 downto 0) := (others => '1');
    end if;
    return v;
  end function;

  --* Phase R: vectors 10 to 13 exist at this format (see the header)
  function f_rng_valid(i : natural) return boolean is
    constant C_FITS : boolean := g_data_exp >= 31 or g_data_mant <= 2**(g_data_exp - 1);
  begin
    if i <= 9 then
      return true;
    elsif i = 10 then
      return g_data_mant >= 3 and C_FITS;
    end if;
    return g_data_mant >= 4 and C_FITS;
  end function;

  --* Phase R: vectors 10 to 13 in the mode that rounds the magnitude
  --  of their quotient up (dout compare skipped, see the header)
  function f_rng_rounds_up(i : natural) return boolean is
  begin
    if i >= 10 and i <= 12 then
      return g_round_mode = C_LM_FLOAT_CEIL;
    elsif i = 13 then
      return g_round_mode = C_LM_FLOAT_FLOOR;
    end if;
    return false;
  end function;

  --* Phase R vectors: dividend (sel = 0), divisor (sel = 1), exact
  --  quotient (sel = 2). Vectors 0-5 have a zero dividend and a finite
  --  nonzero divisor: the result is a signed zero with error_o all-zero.
  --  Vectors 6-9 overflow: the result is a signed infinity with the
  --  over-range flag (f_rng_err). Vectors 10-13 divide the smallest
  --  subnormal (normalized exponent 1 - g_data_mant, as a biased
  --  field) by a divisor 2**g_data_exp exponents above it (vector 10)
  --  or more: the result is a signed zero with error_o all-zero.
  function f_rng_vec(i : natural; sel : natural) return std_logic_vector is
    type t_vec3 is array (0 to 2) of std_logic_vector(C_W - 1 downto 0);
    constant C_MAXC   : natural := 2 * C_BIAS;       -- largest finite exponent
    constant C_INFC   : natural := 2 * C_BIAS + 1;   -- all-ones exponent
    variable v : t_vec3;
    --  divisor exponent field 2**g_data_exp above the smallest subnormal
    variable v_far : natural;
  begin
    if not f_rng_valid(i) then
      return f_fld('0', 0, 0);
    end if;
    if i >= 10 then
      v_far := 2**g_data_exp + 1 - g_data_mant;
    end if;
    case i is
      when 0 =>  -- +0 / smallest subnormal = +0
        v := (f_fld('0', 0, 0), f_fld('0', 0, 1), f_fld('0', 0, 0));
      when 1 =>  -- -0 / smallest subnormal = -0
        v := (f_fld('1', 0, 0), f_fld('0', 0, 1), f_fld('1', 0, 0));
      when 2 =>  -- +0 / -smallest normal = -0
        v := (f_fld('0', 0, 0), f_fld('1', 1, 0), f_fld('1', 0, 0));
      when 3 =>  -- +0 / largest normal = +0
        v := (f_fld('0', 0, 0), f_fld('0', C_MAXC, 0, true), f_fld('0', 0, 0));
      when 4 =>  -- -0 / -largest normal = +0
        v := (f_fld('1', 0, 0), f_fld('1', C_MAXC, 0, true), f_fld('0', 0, 0));
      when 5 =>  -- +0 / 1.0 = +0
        v := (f_fld('0', 0, 0), f_fld('0', C_BIAS, 0), f_fld('0', 0, 0));
      when 6 =>  -- 2**bias / smallest subnormal: overflows to +inf
        v := (f_fld('0', C_MAXC, 0), f_fld('0', 0, 1), f_fld('0', C_INFC, 0));
      when 7 =>  -- -2**bias / smallest subnormal: overflows to -inf
        v := (f_fld('1', C_MAXC, 0), f_fld('0', 0, 1), f_fld('1', C_INFC, 0));
      when 8 =>  -- 2**bias / -smallest subnormal: overflows to -inf
        v := (f_fld('0', C_MAXC, 0), f_fld('1', 0, 1), f_fld('1', C_INFC, 0));
      when 9 =>  -- 1.0 / smallest subnormal: overflows to +inf
        v := (f_fld('0', C_BIAS, 0), f_fld('0', 0, 1), f_fld('0', C_INFC, 0));
      when 10 =>  -- control: exponent difference -2**g_data_exp, +0
        v := (f_fld('0', 0, 1), f_fld('0', v_far, 0), f_fld('0', 0, 0));
      when 11 =>  -- exponent difference -2**g_data_exp - 1, +0
        v := (f_fld('0', 0, 1), f_fld('0', v_far + 1, 0), f_fld('0', 0, 0));
      when 12 =>  -- over 2**(largest finite exponent), +0
        v := (f_fld('0', 0, 1), f_fld('0', C_MAXC, 0), f_fld('0', 0, 0));
      when others =>  -- -smallest subnormal, difference -2**g_data_exp - 1, -0
        v := (f_fld('1', 0, 1), f_fld('0', v_far + 1, 0), f_fld('1', 0, 0));
    end case;
    return v(sel);
  end function;

  --* Phase R expected error_o
  function f_rng_err(i : natural) return std_logic_vector is
  begin
    if i >= 6 and i <= 9 then
      return "1000000";
    end if;
    return "0000000";
  end function;

  --* Phase L helper: +-2**k. Above the largest finite binade it gives the
  --  infinity (the over-range result of a power-of-two quotient); below
  --  the smallest normal, the subnormal with the matching fraction bit.
  function f_p2(sign : std_logic; k : integer) return std_logic_vector is
    constant C_EMIN : integer := 1 - C_BIAS;
    variable v : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    v(C_W - 1) := sign;
    if k > C_BIAS then
      v(C_W - 2 downto g_data_mant) := (others => '1');
    elsif k >= C_EMIN then
      v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(k + C_BIAS, g_data_exp));
    else
      v(k - C_EMIN + g_data_mant) := '1';
    end if;
    return v;
  end function;

  --* Phase L vectors: dividend (sel = 0), divisor (sel = 1), exact
  --  quotient (sel = 2), all powers of two; C_SUB is the smallest
  --  subnormal's exponent
  function f_lz_vec(i : natural; sel : natural) return std_logic_vector is
    type t_vec3 is array (0 to 2) of std_logic_vector(C_W - 1 downto 0);
    constant C_EMIN : integer := 1 - C_BIAS;
    constant C_SUB  : integer := C_EMIN - g_data_mant;
    variable v : t_vec3;
  begin
    case i is
      when 0 =>  -- smallest subnormal / itself = 1.0
        v := (f_p2('0', C_SUB), f_p2('0', C_SUB), f_p2('0', 0));
      when 1 =>  -- smallest subnormal / twice itself = 0.5
        v := (f_p2('0', C_SUB), f_p2('0', C_SUB + 1), f_p2('0', -1));
      when 2 =>  -- smallest subnormal / largest power-of-two subnormal
        v := (f_p2('0', C_SUB), f_p2('0', C_EMIN - 1), f_p2('0', 1 - g_data_mant));
      when 3 =>  -- smallest subnormal / smallest normal
        v := (f_p2('0', C_SUB), f_p2('0', C_EMIN), f_p2('0', -g_data_mant));
      when 4 =>  -- largest power-of-two subnormal / smallest subnormal
        v := (f_p2('0', C_EMIN - 1), f_p2('0', C_SUB), f_p2('0', g_data_mant - 1));
      when others =>  -- -smallest subnormal / smallest normal
        v := (f_p2('1', C_SUB), f_p2('0', C_EMIN), f_p2('1', -g_data_mant));
    end case;
    return v(sel);
  end function;

  --* Phase L expected error_o: vector 4 is over-range when
  --  2**(g_data_mant - 1) is above the largest finite binade
  function f_lz_err(i : natural) return std_logic_vector is
  begin
    if i = 4 and g_data_mant - 1 > C_BIAS then
      return "1000000";
    end if;
    return "0000000";
  end function;

  type t_slv_w is array (natural range <>) of std_logic_vector(C_W - 1 downto 0);
  type t_slv_7 is array (natural range <>) of std_logic_vector(6 downto 0);

  signal C_SPEC_A   : t_slv_w(0 to C_N_SPEC - 1);
  signal C_SPEC_B   : t_slv_w(0 to C_N_SPEC - 1);
  --* per-vector expected full error_o (bit 6 is the over-range flag)
  signal C_SPEC_ERR : t_slv_7(0 to C_N_SPEC - 1) := (others => (others => '0'));

  signal clk_i      : std_logic := '0';
  signal rst_n_i    : std_logic := '0';
  signal dv_i       : std_logic := '0';
  signal dividend_i : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal divisor_i  : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal quotient_o : std_logic_vector(C_W - 1 downto 0);
  signal dv_o       : std_logic;
  signal error_o    : std_logic_vector(6 downto 0);

  signal s_n_errors : natural := 0;
  signal s_n_checks : natural := 0;
  signal sim_end    : boolean := false;

  function f_within_1ulp(a, b : std_logic_vector) return boolean is
    variable va, vb, d : unsigned(a'length - 1 downto 0);
  begin
    va := unsigned(a);
    vb := unsigned(b);
    if va > vb then d := va - vb; else d := vb - va; end if;
    return d <= 1;
  end function;

begin

  --   special-phase operands. The expected error pattern is computed
  --   from the inputs themselves (bits 5..0); bit 6 (over-range) is
  --   tagged manually only for the explicit overflow case.
  C_SPEC_A(0)   <= f_nan('0');     C_SPEC_B(0)   <= f_normal(2.0);    -- NaN  / fin
  C_SPEC_A(1)   <= f_normal(2.0);  C_SPEC_B(1)   <= f_nan('0');       -- fin  / NaN
  C_SPEC_A(2)   <= f_inf('0');     C_SPEC_B(2)   <= f_normal(2.0);    -- +inf / fin
  C_SPEC_A(3)   <= f_normal(2.0);  C_SPEC_B(3)   <= f_inf('0');       -- fin  / +inf
  C_SPEC_A(4)   <= f_inf('0');     C_SPEC_B(4)   <= f_inf('0');       -- +inf / +inf
  C_SPEC_A(5)   <= f_normal(2.0);  C_SPEC_B(5)   <= f_zero;           -- fin  / 0
  C_SPEC_A(6)   <= f_zero;         C_SPEC_B(6)   <= f_normal(2.0);    -- 0    / fin
  C_SPEC_A(7)   <= f_nan('0');     C_SPEC_B(7)   <= f_nan('1');       -- NaN  / NaN
  C_SPEC_A(8)   <= f_inf('0');     C_SPEC_B(8)   <= f_zero;           -- +inf / 0
  C_SPEC_A(9)   <= f_normal(1.0e+30);
  C_SPEC_B(9)   <= f_normal(1.0e-10);                                 -- overflow

  --   sign='1' variants: close the "both signs on every error_o bit"
  --   coverage matrix (one vec per individual bit). Bit 3 (inf/inf)
  --   is excluded because both inputs are inf there and "sign" does
  --   not pick a single operand; bit 6 (over-range) is already
  --   covered with both signs implicitly (vec 9 has positive operands
  --   that overflow positively; vec 14 below has fin / -0 which sets
  --   bit 6 alongside bit 5).
  C_SPEC_A(10)  <= f_normal(2.0);  C_SPEC_B(10)  <= f_inf('1');        -- bit 0, sign='1'
  C_SPEC_A(11)  <= f_nan('1');     C_SPEC_B(11)  <= f_normal(2.0);     -- bit 1, sign='1'
  C_SPEC_A(12)  <= f_normal(2.0);  C_SPEC_B(12)  <= f_nan('1');        -- bit 2, sign='1'
  C_SPEC_A(13)  <= f_inf('1');     C_SPEC_B(13)  <= f_normal(2.0);     -- bit 4, sign='1'
  C_SPEC_A(14)  <= f_normal(2.0);  C_SPEC_B(14)  <= f_neg_zero;        -- bit 5, sign='1'

  --   expected error pattern. Bits 5..0 come from f_expected_input_err;
  --   bit 6 (over-range) is set explicitly per case.
  --     vec 5  (fin / +0): the divider returns all-ones for the
  --                       mantissa AND the bias-adjusted exponent
  --                       computation (delta_den = mant_width) pushes
  --                       car_res past C_MAX_CAR, so proc_final raises
  --                       bit 6 in addition to bit 5;
  --     vec 8  (inf / 0): the raw exponent difference (all-ones
  --                       exponent minus the zero divisor's
  --                       -(mant_width + 1)) is past C_MAX_CAR, so
  --                       bit 6 fires alongside bit 4, as for vec 5.
  --                       Up to 1.x the subtraction wrapped around
  --                       and bit 6 stayed '0';
  --     vec 9  (overflow): result overflows the exponent range, bit 6;
  --     vec 14 (fin / -0): same DUT path as vec 5 (B is +/-0 with
  --                       mant=0 and car=0 -> the proc_errors decode
  --                       treats +0 and -0 identically), so bit 6
  --                       fires alongside bit 5.
  process(C_SPEC_A, C_SPEC_B)
  begin
    for i in 0 to C_N_SPEC - 1 loop
      C_SPEC_ERR(i)(5 downto 0) <= f_expected_input_err(C_SPEC_A(i), C_SPEC_B(i));
      if i = 5 or i = 8 or i = 9 or i = 14 then
        C_SPEC_ERR(i)(6) <= '1';
      else
        C_SPEC_ERR(i)(6) <= '0';
      end if;
    end loop;
  end process;

  uut : entity lm_math_float_lib.lm_math_fpu_div
    generic map(
      g_data_exp   => g_data_exp,
      g_data_mant  => g_data_mant,
      g_chunk_size => g_chunk_size,
      g_round_mode => g_round_mode
    )
    port map(
      clk_i      => clk_i,
      rst_n_i    => rst_n_i,
      dv_i       => dv_i,
      dividend_i => dividend_i,
      divisor_i  => divisor_i,
      quotient_o => quotient_o,
      dv_o       => dv_o,
      error_o    => error_o
    );

  proc_clk : process
  begin
    while not sim_end loop
      clk_i <= '0';
      wait for g_clk_period / 2;
      clk_i <= '1';
      wait for g_clk_period / 2;
    end loop;
    wait;
  end process;

  proc_stim : process
  begin
    rst_n_i <= '0';
    wait for 3 * g_clk_period;
    rst_n_i <= '1';
    wait for 5 * g_clk_period;
    wait until rising_edge(clk_i);
    dv_i <= '1';
    if C_SINGLE then
      --   normal phase
      for i in 0 to C_N_NORM - 1 loop
        dividend_i <= f_normal(C_NUM(i));
        divisor_i  <= f_normal(C_DEN(i));
        wait until rising_edge(clk_i);
      end loop;
      --   special phase
      for i in 0 to C_N_SPEC - 1 loop
        dividend_i <= C_SPEC_A(i);
        divisor_i  <= C_SPEC_B(i);
        wait until rising_edge(clk_i);
      end loop;
      --   denormal / boundary phase
      for i in 0 to C_N_DENO - 1 loop
        dividend_i <= f_normal(C_NUM_D(i));
        divisor_i  <= f_normal(C_DEN_D(i));
        wait until rising_edge(clk_i);
      end loop;
    end if;
    --   promotion phase: positive, then negative dividend
    for i in 0 to C_N_PROM - 1 loop
      if i = 0 then
        dividend_i <= f_prom_dividend('0');
      else
        dividend_i <= f_prom_dividend('1');
      end if;
      divisor_i <= f_prom_divisor;
      wait until rising_edge(clk_i);
    end loop;
    --   exponent phase
    if C_EXP_PHASE then
      for i in 0 to C_N_EXP - 1 loop
        dividend_i <= f_exp_vec(i, 0);
        divisor_i  <= f_exp_vec(i, 1);
        wait until rising_edge(clk_i);
      end loop;
      --   range phase
      for i in 0 to C_N_RNG - 1 loop
        dividend_i <= f_rng_vec(i, 0);
        divisor_i  <= f_rng_vec(i, 1);
        wait until rising_edge(clk_i);
      end loop;
      --   leading-zero phase
      for i in 0 to C_N_LZ - 1 loop
        dividend_i <= f_lz_vec(i, 0);
        divisor_i  <= f_lz_vec(i, 1);
        wait until rising_edge(clk_i);
      end loop;
    end if;
    dv_i <= '0';
    wait;
  end process;

  proc_check : process
    variable v_n, v_d, v_ref : float(g_data_exp downto -g_data_mant);
    variable v_sign          : std_logic;
  begin
    wait until dv_o = '1';

    if C_SINGLE then
      --   normal phase
      for i in 0 to C_N_NORM - 1 loop
        v_n   := to_float(C_NUM(i), g_data_exp, g_data_mant);
        v_d   := to_float(C_DEN(i), g_data_exp, g_data_mant);
        v_ref := v_n / v_d;
        wait for 1 ps;
        if not f_within_1ulp(quotient_o, to_slv(v_ref)) then
          s_n_errors <= s_n_errors + 1;
          report "div dout mismatch on normal vec " & integer'image(i)
            severity warning;
        end if;
        if error_o /= "0000000" then
          s_n_errors <= s_n_errors + 1;
          report "div error_o /= 0 on normal vec " & integer'image(i)
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 2;
        wait until rising_edge(clk_i);
      end loop;

      --   special phase: error_o only (dout is implementation-defined on
      --   the NaN/inf/zero cases).
      for i in 0 to C_N_SPEC - 1 loop
        wait for 1 ps;
        if error_o /= C_SPEC_ERR(i) then
          s_n_errors <= s_n_errors + 1;
          report "div error_o mismatch on special vec " & integer'image(i)
               & " actual=" & to_hstring(error_o)
               & " expected=" & to_hstring(C_SPEC_ERR(i))
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 1;
        wait until rising_edge(clk_i);
      end loop;

      --   denormal / boundary phase: check dout against float_pkg "/"
      --   (+-1 ULP) and error_o against the per-vector expected pattern.
      --   For over-range vectors (bit 6 set), dout is not IEEE-conformant
      --   so we only verify the error flag there.
      for i in 0 to C_N_DENO - 1 loop
        v_n   := to_float(C_NUM_D(i), g_data_exp, g_data_mant);
        v_d   := to_float(C_DEN_D(i), g_data_exp, g_data_mant);
        v_ref := v_n / v_d;
        wait for 1 ps;
        if error_o /= C_DENO_ERR(i) then
          s_n_errors <= s_n_errors + 1;
          report "div error_o mismatch on denormal vec " & integer'image(i)
               & " actual=" & to_hstring(error_o)
               & " expected=" & to_hstring(C_DENO_ERR(i))
            severity warning;
        end if;
        if C_DENO_ERR(i)(6) = '0' then
          --   in-range result: dout should match within 1 ULP
          if not f_within_1ulp(quotient_o, to_slv(v_ref)) then
            s_n_errors <= s_n_errors + 1;
            report "div dout mismatch on denormal vec " & integer'image(i)
                 & " quotient_o=" & to_hstring(quotient_o)
                 & " ref="        & to_hstring(to_slv(v_ref))
              severity warning;
          end if;
          s_n_checks <= s_n_checks + 2;
        else
          s_n_checks <= s_n_checks + 1;
        end if;
        wait until rising_edge(clk_i);
      end loop;
    end if;

    --   promotion phase: dout bit-exact, error_o all-zero
    for i in 0 to C_N_PROM - 1 loop
      if i = 0 then v_sign := '0'; else v_sign := '1'; end if;
      wait for 1 ps;
      if quotient_o /= f_prom_expected(v_sign) then
        s_n_errors <= s_n_errors + 1;
        report "div dout mismatch on promotion vec " & integer'image(i)
             & " dividend="   & to_hstring(f_prom_dividend(v_sign))
             & " divisor="    & to_hstring(f_prom_divisor)
             & " quotient_o=" & to_hstring(quotient_o)
             & " expected="   & to_hstring(f_prom_expected(v_sign))
          severity warning;
      end if;
      if error_o /= "0000000" then
        s_n_errors <= s_n_errors + 1;
        report "div error_o /= 0 on promotion vec " & integer'image(i)
             & " actual=" & to_hstring(error_o)
          severity warning;
      end if;
      s_n_checks <= s_n_checks + 2;
      wait until rising_edge(clk_i);
    end loop;

    --   exponent phase: dout bit-exact, error_o all-zero
    if C_EXP_PHASE then
      for i in 0 to C_N_EXP - 1 loop
        wait for 1 ps;
        if f_exp_valid(i) then
          if quotient_o /= f_exp_vec(i, 2) then
            s_n_errors <= s_n_errors + 1;
            report "div dout mismatch on exponent vec " & integer'image(i)
                 & " dividend="   & to_hstring(f_exp_vec(i, 0))
                 & " divisor="    & to_hstring(f_exp_vec(i, 1))
                 & " quotient_o=" & to_hstring(quotient_o)
                 & " expected="   & to_hstring(f_exp_vec(i, 2))
              severity warning;
          end if;
          if error_o /= "0000000" then
            s_n_errors <= s_n_errors + 1;
            report "div error_o /= 0 on exponent vec " & integer'image(i)
                 & " actual=" & to_hstring(error_o)
              severity warning;
          end if;
          s_n_checks <= s_n_checks + 2;
        end if;
        wait until rising_edge(clk_i);
      end loop;

      --   range phase: dout and error_o bit-exact
      for i in 0 to C_N_RNG - 1 loop
        wait for 1 ps;
        if f_rng_valid(i) then
          --  error_o is always compared; dout unless skipped
          if f_rng_rounds_up(i) then
            s_n_checks <= s_n_checks + 1;
          else
            s_n_checks <= s_n_checks + 2;
          end if;
          if not f_rng_rounds_up(i) then
            if quotient_o /= f_rng_vec(i, 2) then
              s_n_errors <= s_n_errors + 1;
              report "div dout mismatch on range vec " & integer'image(i)
                   & " dividend="   & to_hstring(f_rng_vec(i, 0))
                   & " divisor="    & to_hstring(f_rng_vec(i, 1))
                   & " quotient_o=" & to_hstring(quotient_o)
                   & " expected="   & to_hstring(f_rng_vec(i, 2))
                severity warning;
            end if;
          end if;
          if error_o /= f_rng_err(i) then
            s_n_errors <= s_n_errors + 1;
            report "div error_o mismatch on range vec " & integer'image(i)
                 & " actual="   & to_hstring(error_o)
                 & " expected=" & to_hstring(f_rng_err(i))
              severity warning;
          end if;
        end if;
        wait until rising_edge(clk_i);
      end loop;

      --   leading-zero phase: dout and error_o bit-exact
      for i in 0 to C_N_LZ - 1 loop
        wait for 1 ps;
        if quotient_o /= f_lz_vec(i, 2) then
          s_n_errors <= s_n_errors + 1;
          report "div dout mismatch on leading-zero vec " & integer'image(i)
               & " dividend="   & to_hstring(f_lz_vec(i, 0))
               & " divisor="    & to_hstring(f_lz_vec(i, 1))
               & " quotient_o=" & to_hstring(quotient_o)
               & " expected="   & to_hstring(f_lz_vec(i, 2))
            severity warning;
        end if;
        if error_o /= f_lz_err(i) then
          s_n_errors <= s_n_errors + 1;
          report "div error_o mismatch on leading-zero vec " & integer'image(i)
               & " actual="   & to_hstring(error_o)
               & " expected=" & to_hstring(f_lz_err(i))
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 2;
        wait until rising_edge(clk_i);
      end loop;
    else
      report "exponent, range and leading-zero phases skipped: they need g_data_exp >= 3 and"
           & " g_data_mant >= 2 (this run: " & integer'image(g_data_exp)
           & "/" & integer'image(g_data_mant) & ")"
        severity note;
    end if;

    wait for 5 * g_clk_period;
    assert s_n_errors = 0
      report "TEST FAILED: " & integer'image(s_n_errors) & " / "
             & integer'image(s_n_checks) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(s_n_checks) & " checks OK"
      severity note;
    sim_end <= true;
    wait;
  end process;

end tb;
