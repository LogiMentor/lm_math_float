--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Module Name : lm_math_fpu_to_fpu
-- Library     : lm_math_float_lib
-- Project     : LM MATH FLOAT
-- Company     : Logimentor
-- Author      : Logimentor
-------------------------------------------------------------------------------
-- Description : Conversion between two floating point sizes (different
--               exponent and/or mantissa width).
--
--   Supported generic combinations (covered by the two internal
--   generate branches):
--     A. gen_small_to_large : g_din_exp < g_dout_exp AND
--                             g_din_mant < g_dout_mant.
--                             Both fields strictly grow. The
--                             leading-zero count s_shift and the
--                             exponent subtraction are sized from
--                             the generics, so no output width is
--                             tied to a fixed count width.
--     B. gen_large_to_small : g_din_exp > g_dout_exp AND
--                             g_din_mant >= g_dout_mant + 2.
--                             Both fields strictly shrink, mantissa
--                             by at least 2 bits. Rounding itself
--                             only needs one dropped bit (the guard
--                             bit); the 2-bit minimum is kept as the
--                             supported range of this release.
--   Equal sizes and mixed cases (one field grows while the other
--   shrinks) are NOT implemented and trigger an elaboration
--   assertion failure via C_SHAPE_OK.
--   In both branches g_dout_exp must be at most 30: the constant
--   C_MAX_CAR_OUT = 2**g_dout_exp - 2 is a VHDL integer, and
--   g_dout_exp = 31 stops elaboration with an integer overflow.
--
--   Subnormal handling (gen_small_to_large):
--     A denormal input is shifted left until the leading 1 reaches
--     the implicit-MSB position and the exponent is decreased by
--     the shift count; the result is a normal-encoded small-to-
--     large equivalent of the original denormal value. An exact
--     +-0 input is detected before that step by an explicit
--     zero-detect leg, so it does not "normalize" into a tiny
--     non-zero value.
--     Known limit: the normalization assumes the output exponent
--     range can hold the result. A denormal input whose mantissa
--     field has C_DELTA_BIAS or more leading zeros would need a
--     subnormal output, and the result is wrong in one of two
--     ways. With exactly C_DELTA_BIAS leading zeros the exponent
--     becomes 0 and the normalization drops the leading mantissa
--     bit, giving a wrong value (for example 5/49 -> 7/60, where
--     the smallest subnormal input gives +-0). With more than
--     C_DELTA_BIAS leading zeros the exponent wraps (for example
--     5/50 -> 7/60, where the smallest subnormal input gives
--     +-inf). This is possible only when
--     g_din_mant > C_DELTA_BIAS, that is
--     g_din_mant > 2**(g_dout_exp - 1) - 2**(g_din_exp - 1).
--     Single to double (C_DELTA_BIAS 896, 23-bit input mantissa)
--     is not affected.
--     Tracked as "lm_math_fpu_to_fpu: small-to-large wraps the
--     exponent when a subnormal input needs a subnormal output".
--
--   Rounding (gen_large_to_small):
--     Round to nearest, ties away from zero. The guard bit, the
--     first dropped mantissa bit s_mant_in(g_din_mant - g_dout_mant
--     - 1), alone decides the round-up: with ties away from zero
--     the bits below it never change the result, so no sticky bit
--     is kept. A round-up of all-ones kept bits carries into the
--     exponent (proc_make_char_test adds the carry, the mantissa
--     wraps to 0). From the largest finite exponent the carry
--     gives the all-ones exponent with a zero mantissa: +-inf.
--
--   Subnormal handling (gen_large_to_small):
--     Results below the smallest normal are produced as subnormals
--     (gradual underflow), rounded to the nearest subnormal with
--     ties away from zero: proc_make_out shifts the implicit 1 and
--     the kept bits right by s_delta and rounds with the bit
--     shifted out at the result's own LSB position. Values below
--     half the smallest subnormal give signed zero. The largest
--     subnormal can round up to the smallest normal (that carry is
--     decided in proc_make_char_test, one stage early).
--     Known limit: a subnormal input (exponent field 0) is
--     processed as if it had an implicit 1. The result is still
--     correct (+-0) whenever 2**(g_din_exp - 1) - 2**(g_dout_exp -
--     1) > g_dout_mant, which holds for every standard format
--     pair; for smaller exponent pairs (for example 4/8 -> 3/4)
--     the result can be wrong.
--
--   IEEE special inputs (NOT preserved):
--     NaN and +-inf are processed by the same arithmetic data path
--     as normals and lose their IEEE classification:
--       * gen_small_to_large: the exponent is bias-shifted by
--         proc_make_char (s_car_test_1 = s_car_in + C_DELTA_BIAS),
--         so an all-ones input exponent does NOT come out all-ones
--         in the output -- the input infinity / NaN becomes a
--         very-large finite number.
--       * gen_large_to_small: the overflow guard in
--         proc_make_mantissa_test forces the output mantissa to 0
--         when s_car_in exceeds the representable range, so an
--         input NaN (large car, non-zero mantissa) collapses to
--         +-infinity (large car, zero mantissa) in the output.
--     No error_o is exposed. Consumers needing IEEE-strict
--     special-case handling must check for NaN / +-inf BEFORE
--     feeding the value to this module.
--
--   Latency:
--     f_lm_fpu_to_fpu_latency(g_din_exp, g_din_mant, g_dout_exp,
--     g_dout_mant) in lm_math_float_pkg; see the latency convention
--     in README.md ("Modules"). gen_large_to_small is one register
--     longer than gen_small_to_large because of its mantissa-rounding
--     stage.
--
--   Reset semantics:
--     This module has no rst_n_i port. The data path is purely
--     pipelined (no FSM state that survives across operations) and
--     the dv_i / dv_o handshake makes any stale internal state
--     unobservable: a consumer that respects dv_o never reads
--     dout_o while it is stale. Both generate branches carry their
--     own dv pipeline. gen_small_to_large registers dv_i through
--     s_dv -> s_dv_o (both init '0') and drives dv_o via a
--     concurrent assignment from s_dv_o; gen_large_to_small uses
--     s_dv_sr (init (others => '0')) and drives dv_o concurrently
--     from its rightmost stage. Both paths therefore present dv_o
--     = '0' at simulation start without needing an explicit reset
--     (gen_small_to_large registers dv_o through the initialized
--     s_dv_o for this reason). Hardware
--     power-up behaviour matches when the synthesis flow honours
--     register initialization (typical FPGA targets like Xilinx /
--     Intel preserve the init; ASIC flows usually do not and
--     would need an external reset to reach the same state).
--     Modules with FSM state (lm_math_fpu_sqrt) or
--     reset-clearable error pipelines (lm_math_fpu_div) do expose
--     rst_n_i; lm_math_fpu_to_fpu needs neither.
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Revision History:
-- Date  Version  Author      Description
-- 2026  1.0.0    Logimentor  Initial public release.
-- 2026  1.1.0    Logimentor  Rounding, shift width and signal fixes.
-- 2026  2.0.0    Logimentor  Width limits checked at elaboration.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;
use lm_math_float_lib.lm_math_float_internal_pkg.all;

entity lm_math_fpu_to_fpu is
  generic(
    --* exponent width of input
    g_din_exp   : natural := 10;
    --* mantissa width of input
    g_din_mant  : natural := 30;
    --* exponent width of output
    g_dout_exp  : natural := 8;
    --* mantissa width of output
    g_dout_mant : natural := 23
  );
  port(
    clk_i       : in  std_logic;
    dv_i        : in  std_logic;
    float_in_i  : in  std_logic_vector(g_din_exp + g_din_mant downto 0);
    float_out_o : out std_logic_vector(g_dout_exp + g_dout_mant downto 0);
    dv_o        : out std_logic
  );
end lm_math_fpu_to_fpu;

architecture a_rtl of lm_math_fpu_to_fpu is

  --  elaboration checks of the generics, first so that they come before
  --  any expression a bad value would break
  constant C_GENERICS_OK : boolean :=
    f_check_float_format("lm_math_fpu_to_fpu", "g_din_exp", g_din_exp,
                         "g_din_mant", g_din_mant)
    and f_check_float_format("lm_math_fpu_to_fpu", "g_dout_exp", g_dout_exp,
                             "g_dout_mant", g_dout_mant);

  -- supported configurations: both input fields strictly grow, or both
  -- strictly shrink. In the large-to-small direction the mantissa must
  -- shrink by at least 2 bits; the rounding only reads the guard bit
  -- s_mant_in(g_din_mant - g_dout_mant - 1), but the 2-bit minimum is
  -- kept as the supported range of this release. Equal sizes and mixed
  -- cases (one grows, the other shrinks) are NOT implemented and would
  -- leave the data path undriven.
  constant C_SHAPE_OK : boolean :=
    (g_din_exp < g_dout_exp and g_din_mant < g_dout_mant)
    or (g_din_exp > g_dout_exp and g_din_mant >= g_dout_mant + 2);

  constant C_BIAS_IN     : natural := 2**(g_din_exp - 1) - 1;
  constant C_BIAS_OUT    : natural := 2**(g_dout_exp - 1) - 1;
  constant C_DELTA_BIAS  : integer := C_BIAS_OUT - C_BIAS_IN;
  constant C_MAX_CAR_OUT : integer := 2**g_dout_exp - 2;

  -- signals used by both generate branches; a signal used by one branch
  -- only is declared in that branch
  signal s_sign_in    : std_logic;
  signal s_car_in     : unsigned(g_din_exp - 1 downto 0);
  signal s_mant_in    : unsigned(g_din_mant - 1 downto 0);
  signal s_sign_out   : std_logic;
  signal s_car_out    : unsigned(g_dout_exp - 1 downto 0);
  signal s_mant_test  : unsigned(g_dout_mant - 1 downto 0);
  signal s_mant_out   : unsigned(g_dout_mant - 1 downto 0);

begin

  assert C_SHAPE_OK
    report "lm_math_fpu_to_fpu: unsupported generic combination. "
         & "Either both g_din_exp / g_din_mant must grow, or g_din_exp "
         & "must shrink AND g_din_mant must shrink by at least 2 bits. "
         & "Equal sizes and mixed cases are not implemented."
    severity failure;

  proc_load_data : process(clk_i)
  begin
    if rising_edge(clk_i) then
      if dv_i = '1' then
        s_sign_in <= float_in_i(float_in_i'left);
        s_car_in  <= unsigned(float_in_i(float_in_i'left - 1
                                         downto float_in_i'left - g_din_exp));
        s_mant_in <= unsigned(float_in_i(float_in_i'left - g_din_exp - 1 downto 0));
      end if;
    end if;
  end process proc_load_data;

  gen_small_to_large : if (g_din_exp < g_dout_exp and g_din_mant < g_dout_mant) generate
    --* Pipelined copy of s_car_in aligned with s_car_test_1 / s_mant_test.
    --  proc_make_char / proc_make_mantissa each register their results so
    --  s_car_test_1 and s_mant_test reflect the input from one cycle ago.
    --  The "is this a denormal input" check must use the same vintage of
    --  s_car_in, otherwise a normal sample N is misclassified when the
    --  following sample N+1 happens to be a denormal/zero.
    signal s_car_in_d1 : unsigned(g_din_exp - 1 downto 0)
                         := (others => '0');
    signal s_dv        : std_logic := '0';
    --* registered dv_o output, initialized so the port reads '0'
    --  at sim start (before the first rising_edge of clk_i). Same
    --  pattern used by lm_math_fpu_sum.
    signal s_dv_o      : std_logic := '0';
    --* leading-zero count of s_mant_test: f_count_delta returns
    --  f_ceil_log2(g_dout_mant) + 1 bits (the extra bit holds the
    --  all-zero count, which the zero-detect leg overrides)
    constant C_SHIFT_W : natural := f_ceil_log2(g_dout_mant) + 1;
    --* width of the exponent subtraction: wide enough for both operands,
    --  so g_dout_exp may be narrower than the count
    constant C_CAR_W   : natural := f_max(g_dout_exp, C_SHIFT_W);
    signal s_shift     : unsigned(C_SHIFT_W - 1 downto 0);
    signal s_car_test_1 : unsigned(g_dout_exp - 1 downto 0);
  begin
    proc_align_car_in : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_car_in_d1 <= s_car_in;
      end if;
    end process proc_align_car_in;

    proc_make_char : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_car_test_1 <= resize(s_car_in, s_car_test_1'length) + C_DELTA_BIAS;
      end if;
    end process proc_make_char;

    proc_make_mantissa : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_mant_test <= f_resize_right(s_mant_in, s_mant_test'length);
      end if;
    end process proc_make_mantissa;

    s_shift <= f_count_delta(s_mant_test);

    --* Three output cases:
    --    1) input is +/-0          -> output +/-0 (both fields zero, the
    --                                 sign is passed through)
    --    2) input is denormal      -> shift mantissa left to normalize and
    --                                 subtract the shift count from the
    --                                 (already bias-corrected) exponent
    --    3) input is a normal      -> straight bias correction
    --  The denormal-normalization path used to "normalize" an all-zero
    --  input too, producing a tiny but non-zero result for +/-0; the
    --  zero-detect leg below guards against that.
    s_car_out  <= (others => '0')
                  when (s_car_in_d1 = 0) and (s_mant_test = 0)
                  else resize(resize(s_car_test_1, C_CAR_W)
                              - resize(s_shift, C_CAR_W), g_dout_exp)
                  when s_car_in_d1 = 0
                  else s_car_test_1;
    s_mant_out <= (others => '0')
                  when (s_car_in_d1 = 0) and (s_mant_test = 0)
                  else resize(shift_left(s_mant_test, to_integer(s_shift) + 1),
                              g_dout_mant)
                  when s_car_in_d1 = 0
                  else s_mant_test;

    proc_sign_delay : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_sign_out <= s_sign_in;
      end if;
    end process proc_sign_delay;

    proc_dv_delay : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_dv   <= dv_i;
        s_dv_o <= s_dv;
      end if;
    end process proc_dv_delay;

    dv_o <= s_dv_o;
  end generate gen_small_to_large;

  gen_large_to_small : if (g_din_exp > g_dout_exp and g_din_mant >= g_dout_mant + 2) generate
    -- in this branch the input bias is larger than the output bias, so the
    -- bias-correction term -C_DELTA_BIAS = C_BIAS_IN - C_BIAS_OUT is a strictly
    -- positive natural and can be used directly with unsigned arithmetic.
    constant C_BIAS_DOWN : natural := C_BIAS_IN - C_BIAS_OUT;
    --* guard bit: the first mantissa bit dropped by the narrowing
    constant C_GUARD     : natural := g_din_mant - g_dout_mant - 1;
    constant C_KEPT_ONES : unsigned(g_dout_mant - 1 downto 0) := (others => '1');
    -- 3-cycle dv shift register, initialized to avoid 'U' propagation
    signal s_dv_sr : std_logic_vector(2 downto 0) := (others => '0');
    --* the kept mantissa bits are all ones: a round-up wraps them to 0
    signal s_kept_ones : std_logic;
    --* round-up of a normal result carries into the exponent
    signal s_rnd_carry : std_logic;
    signal s_car_in_d   : unsigned(g_din_exp - 1 downto 0);
    signal s_sign_d     : std_logic;
    signal s_car_test_2 : unsigned(g_din_exp - 1 downto 0);
    signal s_delta      : unsigned(g_din_exp - 1 downto 0);
  begin
    s_kept_ones <= '1' when f_resize_right(s_mant_in, g_dout_mant) = C_KEPT_ONES
                   else '0';
    s_rnd_carry <= s_mant_in(C_GUARD) and s_kept_ones;

    proc_make_char_test : process(clk_i)
    begin
      if rising_edge(clk_i) then
        if to_integer(s_car_in) > C_MAX_CAR_OUT + C_BIAS_DOWN then
          -- overflow: s_delta is not consumed in this case, but drive it
          -- explicitly so synthesis does not infer a latch. The rounding
          -- carry is not added here: the exponent is already all ones.
          s_car_test_2 <= (others => '1');
          s_delta      <= (others => '0');
        elsif C_BIAS_DOWN < to_integer(s_car_in) then
          -- normal result. The carry of a round-up moves it to the next
          -- binade; from C_MAX_CAR_OUT it gives the all-ones exponent,
          -- and with the wrapped zero mantissa that is +-inf.
          s_car_test_2 <= s_car_in - C_BIAS_DOWN + unsigned'("" & s_rnd_carry);
          s_delta      <= (others => '0');
        else
          -- subnormal result. At shift 0 (s_car_in = C_BIAS_DOWN) the
          -- result is '1' & kept bits without their LSB, and that LSB is
          -- the bit rounded with in proc_make_out: all-ones kept bits
          -- round up to the smallest normal. Deciding that carry here
          -- keeps it off the proc_make_out shifter path.
          if to_integer(s_car_in) = C_BIAS_DOWN then
            s_car_test_2 <= resize(unsigned'("" & s_kept_ones), g_din_exp);
          else
            s_car_test_2 <= (others => '0');
          end if;
          s_delta      <= resize(to_unsigned(C_BIAS_DOWN, g_din_exp) - s_car_in,
                                 s_delta'length);
        end if;
      end if;
    end process proc_make_char_test;

    proc_make_mantissa_test : process(clk_i)
    begin
      if rising_edge(clk_i) then
        if to_integer(s_car_in) > C_MAX_CAR_OUT + C_BIAS_IN - C_BIAS_OUT then
          s_mant_test <= (others => '0');
        elsif -C_DELTA_BIAS < to_integer(s_car_in) then
          -- round to nearest, ties away from zero: the guard bit decides.
          -- All-ones kept bits wrap to 0; proc_make_char_test adds the
          -- carry to the exponent.
          if s_mant_in(C_GUARD) = '0' then
            s_mant_test <= f_resize_right(s_mant_in, g_dout_mant);
          else
            s_mant_test <= f_resize_right(s_mant_in, g_dout_mant) + 1;
          end if;
        else
          s_mant_test <= f_resize_right(s_mant_in, g_dout_mant);
        end if;
      end if;
    end process proc_make_mantissa_test;

    proc_make_out : process(clk_i)
      --* implicit 1 and kept bits shifted into the subnormal position;
      --  bit 0 is the guard bit of the subnormal result
      variable v_sub : unsigned(g_dout_mant downto 0);
    begin
      if rising_edge(clk_i) then
        s_sign_out <= s_sign_d;
        s_car_out  <= resize(s_car_test_2, g_dout_exp);
        if -C_DELTA_BIAS < to_integer(s_car_in_d) then
          s_mant_out <= s_mant_test;
        elsif to_integer(s_delta) <= g_dout_mant then
          -- subnormal result, rounded to nearest, ties away from zero.
          -- At s_delta = g_dout_mant only the implicit 1 is left, as the
          -- guard bit: half the smallest subnormal rounds up to it. The
          -- largest subnormal wraps to 0 here and proc_make_char_test
          -- has already set the exponent of the smallest normal.
          v_sub      := shift_right('1' & s_mant_test, to_integer(s_delta));
          s_mant_out <= v_sub(g_dout_mant downto 1) + unsigned'("" & v_sub(0));
        else
          s_mant_out <= (others => '0');
        end if;
      end if;
    end process proc_make_out;

    proc_sign_delay : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_sign_d <= s_sign_in;
      end if;
    end process proc_sign_delay;

    proc_car_delay : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_car_in_d <= s_car_in;
      end if;
    end process proc_car_delay;

    -- inline 3-cycle delay for dv (formerly an external delay primitive with g_delay=3)
    proc_dv_delay : process(clk_i)
    begin
      if rising_edge(clk_i) then
        s_dv_sr <= s_dv_sr(1 downto 0) & dv_i;
      end if;
    end process proc_dv_delay;

    dv_o <= s_dv_sr(2);
  end generate gen_large_to_small;

  float_out_o <= std_logic_vector(s_sign_out & s_car_out & s_mant_out);

end a_rtl;
