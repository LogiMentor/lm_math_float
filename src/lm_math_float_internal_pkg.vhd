--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Module Name : lm_math_float_internal_pkg
-- Library     : lm_math_float_lib
-- Project     : LM MATH FLOAT
-- Company     : Logimentor
-- Author      : Logimentor
-------------------------------------------------------------------------------
-- Description : Helper functions used inside the cores of the library:
--                 * f_ceil_log2 / f_div_ceil / f_max  (sizing helpers)
--                 * f_all_ones                        (bit-pattern helper)
--                 * f_count_delta, f_resize_right     (count / shift helpers)
--                 * rounding mode values, f_round_up and the mode
--                   validation (the single rounding rule of the library)
--                 * the elaboration checks of the core generics
--                   (floating-point width limits, rounding mode)
--
--               INTERNAL: this package is not part of the library API.
--               Its contents may change in any release without notice.
--               Designs should not use it; the public API is
--               lm_math_float_pkg.
--
--               The helpers live here and not in lm_math_float_pkg so
--               that a design can use lm_math_float_pkg together with
--               other packages that declare functions with the same
--               names and signatures (for example f_ceil_log2,
--               f_div_ceil and f_max of lm_util_pkg) without one hiding
--               the other. No external library dependencies.
--
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Revision History:
-- Date  Version  Author      Description
-- 2026  2.0.0    Logimentor  Core-internal helpers moved out of
--                            lm_math_float_pkg. Rounding mode values,
--                            rounding rule and generic checks.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package lm_math_float_internal_pkg is

  -----------------------------------------------------------------------------
  -- Sizing helpers
  -----------------------------------------------------------------------------
  --* Ceiling of log2(n). f_ceil_log2(1)=1, f_ceil_log2(2)=1, f_ceil_log2(3)=2,
  --  f_ceil_log2(4)=2, f_ceil_log2(5)=3, ...
  function f_ceil_log2(n : natural) return natural;

  --* Ceiling of a/b. Contract: a >= 0 (non-negative dividend),
  --  b > 0 (positive divisor). a = 0 is allowed and returns 0
  --  for any valid b. Earlier documentation said "positive
  --  integers" but this was confirmed: the formula is correct
  --  on non-negative a (and zero-dividend has a well-defined result),
  --  so 0 is admitted explicitly.
  function f_div_ceil(a : integer; b : integer) return integer;

  --* Maximum of two integers
  function f_max(l, r : integer) return integer;

  -----------------------------------------------------------------------------
  -- Bit-pattern helpers
  -----------------------------------------------------------------------------
  --* Returns '1' when all the bits of the vector are '1', '0' otherwise
  function f_all_ones(vector_i : unsigned) return std_logic;

  -----------------------------------------------------------------------------
  -- Counting / shifting helpers used by the FPU normalization paths
  -----------------------------------------------------------------------------
  --* Counts the leading zeros (from the left): "000101100110100" -> 3
  function f_count_delta(vector_i : unsigned) return unsigned;

  --* Like numeric_std.resize, but the zero padding is applied on the right
  --  instead of on the left: "001101" -> "0011010000" (ten bits)
  function f_resize_right(vector_in : unsigned; length_out : natural) return unsigned;

  -----------------------------------------------------------------------------
  -- Rounding modes
  --   The values of the public C_LM_FLOAT_* constants of lm_math_float_pkg,
  --   which are declared from these. The values are the lm_math_fi values
  --   of the same modes plus 100, so that a 1.x literal (1 to 4) or an
  --   lm_math_fi constant passed to a float core fails validation.
  -----------------------------------------------------------------------------
  --* round to nearest, ties to even
  constant C_ROUND_EVEN_VALUE       : integer := 101;
  --* round toward +infinity
  constant C_ROUND_CEIL_VALUE       : integer := 102;
  --* round toward zero (truncation)
  constant C_ROUND_TRUNC_ZERO_VALUE : integer := 103;
  --* round toward -infinity
  constant C_ROUND_FLOOR_VALUE      : integer := 104;
  --* round to nearest, ties away from zero
  constant C_ROUND_AWAY_VALUE       : integer := 108;

  --* True for the five rounding mode values above
  function f_valid_round_mode(mode_i : integer) return boolean;

  --* The five rounding mode constants with their values, for messages
  function f_round_mode_values return string;

  --* The rounding rule of the library: '1' when the magnitude is rounded up
  --  by one unit in the last kept place. sign_i: sign of the result;
  --  lsb_i: least significant kept bit (L); guard_i: first dropped bit (G);
  --  round_i: second dropped bit (R); sticky_i: OR of every dropped bit
  --  below R (S). mode_i must be valid (f_valid_round_mode); an invalid
  --  value returns '0'.
  --    C_ROUND_EVEN_VALUE       : G and (R or S or L)
  --    C_ROUND_AWAY_VALUE       : G
  --    C_ROUND_CEIL_VALUE       : (G or R or S) and not sign
  --    C_ROUND_FLOOR_VALUE      : (G or R or S) and sign
  --    C_ROUND_TRUNC_ZERO_VALUE : never
  function f_round_up(mode_i   : integer;
                      sign_i   : std_logic;
                      lsb_i    : std_logic;
                      guard_i  : std_logic;
                      round_i  : std_logic;
                      sticky_i : std_logic) return std_logic;

  -----------------------------------------------------------------------------
  -- Elaboration checks of the core generics
  --   Each function asserts with severity failure when the check fails and
  --   returns true otherwise. A core calls them in the first constant of
  --   its architecture, so the message comes before any expression that
  --   the bad value would break (2**31 overflows an integer).
  -----------------------------------------------------------------------------
  --* Floating-point width limits: exponent 3 to 30, mantissa at least 2
  constant C_FLOAT_EXP_MIN  : natural := 3;
  constant C_FLOAT_EXP_MAX  : natural := 30;
  constant C_FLOAT_MANT_MIN : natural := 2;

  --* Checks one floating-point format of a core: exp_name / mant_name are
  --  the generic names for the message, exp_i / mant_i their values
  function f_check_float_format(core_i    : string;
                                exp_name  : string;
                                exp_i     : integer;
                                mant_name : string;
                                mant_i    : integer) return boolean;

  --* Checks g_round_mode of a core against the five modes. With
  --  even_ok_i = false the core does not support C_LM_FLOAT_ROUND_EVEN yet
  --  (it does not compute the sticky bit) and rejects it as well.
  function f_check_round_mode(core_i    : string;
                              mode_i    : integer;
                              even_ok_i : boolean) return boolean;

end package lm_math_float_internal_pkg;


package body lm_math_float_internal_pkg is

  -----------------------------------------------------------------------------
  -- Sizing helpers
  -----------------------------------------------------------------------------
  function f_ceil_log2(n : natural) return natural is
    variable v_i, v_bitcount : natural;
  begin
    assert n >= 1
      report "lm_math_float_internal_pkg.f_ceil_log2: n must be >= 1 (log2(0) is "
             & "undefined)."
      severity failure;
    if n = 1 then
      return 1;
    end if;
    v_i        := n - 1;
    v_bitcount := 0;
    while (v_i > 0) loop
      v_bitcount := v_bitcount + 1;
      v_i        := to_integer(shift_right(to_unsigned(v_i, 32), 1));
    end loop;
    return v_bitcount;
  end function;

  function f_div_ceil(a : integer; b : integer) return integer is
    variable v_div_res : integer := 0;
    variable v_div_mod : integer := 0;
  begin
    --   Contract (see the function declaration comment): a >= 0 and
    --   b > 0. a = 0 is allowed and returns 0 for any valid b. The
    --   ceiling formula below is correct on non-negative dividends
    --   thanks to VHDL `mod` semantics; a negative dividend would
    --   silently return mathematically-wrong results. b = 0 is
    --   undefined; b < 0 would flip the ceiling direction.
    assert a >= 0
      report "lm_math_float_internal_pkg.f_div_ceil: dividend a must be >= 0, got "
             & integer'image(a) & "."
      severity failure;
    assert b > 0
      report "lm_math_float_internal_pkg.f_div_ceil: divisor b must be > 0, got "
             & integer'image(b) & "."
      severity failure;
    v_div_res := a / b;
    v_div_mod := a mod b;
    if v_div_mod = 0 then
      return v_div_res;
    else
      return v_div_res + 1;
    end if;
  end function;

  function f_max(l, r : integer) return integer is
  begin
    if l > r then
      return l;
    else
      return r;
    end if;
  end function;

  -----------------------------------------------------------------------------
  -- Bit-pattern helpers
  -----------------------------------------------------------------------------
  function f_all_ones(vector_i : unsigned) return std_logic is
    constant C_ALL_ONES : unsigned(vector_i'range) := (others => '1');
  begin
    if vector_i = C_ALL_ONES then
      return '1';
    else
      return '0';
    end if;
  end function;

  -----------------------------------------------------------------------------
  -- Counting / shifting helpers
  -----------------------------------------------------------------------------
  function f_count_delta(vector_i : unsigned) return unsigned is
    --   declarative-region sizes use f_max(..., 1) so f_ceil_log2 is
    --   never called with 0 (which would fire f_ceil_log2's own assert
    --   first and mask the more specific f_count_delta diagnostic
    --   below).
    constant C_SAFE_LEN  : natural := f_max(vector_i'length, 1);
    constant C_BITS      : natural := f_ceil_log2(C_SAFE_LEN);
    variable v_vector : unsigned(f_max(vector_i'left, 0) downto 0);
    variable v_delta  : unsigned(C_BITS downto 0)
                        := to_unsigned(C_SAFE_LEN, C_BITS + 1);
  begin
    assert vector_i'length >= 1
      report "lm_math_float_internal_pkg.f_count_delta: input vector must be "
             & "non-empty."
      severity failure;
    v_vector := vector_i;
    for i in 0 to v_vector'left loop
      if v_vector(v_vector'left - i) = '1' then
        v_delta := to_unsigned(i, v_delta'length);
        exit;
      end if;
    end loop;
    return v_delta;
  end function;

  function f_resize_right(vector_in : unsigned; length_out : natural) return unsigned is
    --   sizing uses f_max(length_out, 1) so the declaration is always
    --   valid; the assert below catches the real precondition.
    constant C_SAFE_LEN_OUT : natural := f_max(length_out, 1);
    variable v_vector_out : unsigned(C_SAFE_LEN_OUT - 1 downto 0);
  begin
    assert length_out >= 1
      report "lm_math_float_internal_pkg.f_resize_right: length_out must be >= 1 "
             & "(the output vector range would be invalid otherwise)."
      severity failure;
    assert vector_in'length >= 1
      report "lm_math_float_internal_pkg.f_resize_right: vector_in must be "
             & "non-empty."
      severity failure;
    if vector_in'length <= length_out then
      for i in 0 to vector_in'left loop
        v_vector_out(v_vector_out'left - i) := vector_in(vector_in'left - i);
      end loop;
      v_vector_out(v_vector_out'left - vector_in'length downto 0) := (others => '0');
    else
      v_vector_out(v_vector_out'left downto 0) :=
        vector_in(vector_in'left downto vector_in'left - v_vector_out'left);
    end if;
    return v_vector_out;
  end function;

  -----------------------------------------------------------------------------
  -- Rounding modes
  -----------------------------------------------------------------------------
  function f_valid_round_mode(mode_i : integer) return boolean is
  begin
    return mode_i = C_ROUND_EVEN_VALUE or mode_i = C_ROUND_AWAY_VALUE
        or mode_i = C_ROUND_CEIL_VALUE or mode_i = C_ROUND_FLOOR_VALUE
        or mode_i = C_ROUND_TRUNC_ZERO_VALUE;
  end function;

  function f_round_mode_values return string is
  begin
    return "C_LM_FLOAT_ROUND_EVEN (" & integer'image(C_ROUND_EVEN_VALUE)
         & "), C_LM_FLOAT_ROUND_AWAY (" & integer'image(C_ROUND_AWAY_VALUE)
         & "), C_LM_FLOAT_CEIL (" & integer'image(C_ROUND_CEIL_VALUE)
         & "), C_LM_FLOAT_FLOOR (" & integer'image(C_ROUND_FLOOR_VALUE)
         & ") or C_LM_FLOAT_TRUNC_ZERO (" & integer'image(C_ROUND_TRUNC_ZERO_VALUE)
         & ")";
  end function;

  function f_round_up(mode_i   : integer;
                      sign_i   : std_logic;
                      lsb_i    : std_logic;
                      guard_i  : std_logic;
                      round_i  : std_logic;
                      sticky_i : std_logic) return std_logic is
  begin
    if mode_i = C_ROUND_EVEN_VALUE then
      return guard_i and (round_i or sticky_i or lsb_i);
    elsif mode_i = C_ROUND_AWAY_VALUE then
      return guard_i;
    elsif mode_i = C_ROUND_CEIL_VALUE then
      return (guard_i or round_i or sticky_i) and not sign_i;
    elsif mode_i = C_ROUND_FLOOR_VALUE then
      return (guard_i or round_i or sticky_i) and sign_i;
    else
      --   C_ROUND_TRUNC_ZERO_VALUE (and any invalid value, which the
      --   core's elaboration check rejects)
      return '0';
    end if;
  end function;

  -----------------------------------------------------------------------------
  -- Elaboration checks of the core generics
  -----------------------------------------------------------------------------
  function f_check_float_format(core_i    : string;
                                exp_name  : string;
                                exp_i     : integer;
                                mant_name : string;
                                mant_i    : integer) return boolean is
  begin
    assert exp_i >= C_FLOAT_EXP_MIN and exp_i <= C_FLOAT_EXP_MAX
      report core_i & ": " & exp_name & " = " & integer'image(exp_i)
             & " is out of range; a floating-point exponent width must be "
             & integer'image(C_FLOAT_EXP_MIN) & " to "
             & integer'image(C_FLOAT_EXP_MAX) & "."
      severity failure;
    assert mant_i >= C_FLOAT_MANT_MIN
      report core_i & ": " & mant_name & " = " & integer'image(mant_i)
             & " is out of range; a floating-point mantissa width must be at least "
             & integer'image(C_FLOAT_MANT_MIN) & "."
      severity failure;
    return true;
  end function;

  function f_check_round_mode(core_i    : string;
                              mode_i    : integer;
                              even_ok_i : boolean) return boolean is
  begin
    assert f_valid_round_mode(mode_i)
      report core_i & ": g_round_mode = " & integer'image(mode_i)
             & " is not a rounding mode; use " & f_round_mode_values
             & " from lm_math_float_pkg."
      severity failure;
    assert even_ok_i or mode_i /= C_ROUND_EVEN_VALUE
      report core_i & ": C_LM_FLOAT_ROUND_EVEN is not supported by this core yet;"
             & " use C_LM_FLOAT_ROUND_AWAY, C_LM_FLOAT_CEIL, C_LM_FLOAT_FLOOR"
             & " or C_LM_FLOAT_TRUNC_ZERO."
      severity failure;
    return true;
  end function;

end package body lm_math_float_internal_pkg;
