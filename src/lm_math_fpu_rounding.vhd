--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Module Name : lm_math_fpu_rounding
-- Library     : lm_math_float_lib
-- Project     : LM MATH FLOAT
-- Company     : Logimentor
-- Author      : Logimentor
-------------------------------------------------------------------------------
-- Description : FPU rounding block. Five modes are supported, selected by
--               the g_round_mode generic (no default):
--                 C_LM_FLOAT_ROUND_EVEN  round to nearest, ties to even
--                 C_LM_FLOAT_ROUND_AWAY  round to nearest, ties away
--                                        from zero
--                 C_LM_FLOAT_CEIL        round toward positive infinity
--                 C_LM_FLOAT_FLOOR       round toward negative infinity
--                 C_LM_FLOAT_TRUNC_ZERO  truncate (round toward zero)
--               Any other value stops elaboration (severity failure).
--               The decision is f_round_up of lm_math_float_internal_pkg,
--               the single rounding rule of the library.
--
--   Input contract:
--     sign_i, car_i (biased exponent, 0 for a subnormal) and mantissa_i
--     (fraction & G & R) describe the value before rounding; sticky_i is
--     the OR of every dropped bit below R (tie it to '0' for the 1.x
--     results). car_i is at most 2**g_din_exp - 2: an infinity comes with
--     car_i all ones, a zero fraction and G = R = S = '0', which rounds
--     to itself; any other input with car_i all ones (a NaN encoding,
--     or an infinity with G, R or S set) is out of contract and its
--     output is not specified. A
--     round-up out of the largest finite value gives infinity in every
--     mode that rounds the magnitude up. A producer that overflows before
--     rounding and must give the largest finite value in the modes that
--     do not round toward the overflow can feed car_i = 2**g_din_exp - 2,
--     an all-ones fraction and G = R = S = '1': the result is infinity
--     exactly in the modes that round the magnitude up.
--               Latency: f_lm_fpu_rounding_latency in lm_math_float_pkg;
--               see the latency convention in README.md ("Modules").
--               It equals the register count from the inputs to dout_o
--               (sign and car are delayed internally to match).
--
--   Reset semantics:
--     This module has no rst_n_i port and no dv_i / dv_o handshake.
--     It is a stateless building block (no FSM state, only the
--     internal pipeline registers s_sign_d / s_number /
--     s_car / s_mantissa) consumed by lm_math_fpu_prod,
--     lm_math_fpu_sum and lm_math_fpu_div directly, and by
--     lm_math_fpu_mult_cmplx transitively (via its internal
--     prod / sum instances). The enclosing module manages the
--     dv handshake at its own level, so stale internal state
--     here is unobservable to the user because the enclosing
--     module's dv_o never asserts on stale data. The pipeline
--     regs are 'U' at sim start but reach a defined value
--     after the latency documented above; the enclosing module's dv
--     shift register absorbs that warm-up window. Modules with
--     FSM state (lm_math_fpu_sqrt) or reset-clearable error
--     pipelines (lm_math_fpu_div) do expose rst_n_i.
--     The producers above tie sticky_i to '0' and reject
--     C_LM_FLOAT_ROUND_EVEN until they compute the sticky bit.
--
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Revision History:
-- Date  Version  Author      Description
-- 2026  1.0.0    Logimentor  Initial public release.
-- 2026  1.1.0    Logimentor  Latency documentation in the header.
-- 2026  2.0.0    Logimentor  A subnormal that rounds up to the smallest
--                            normal keeps its fraction bits. Five
--                            rounding modes with ROUND_EVEN, sticky_i,
--                            no default for g_round_mode, unsupported
--                            modes and widths stop elaboration.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;
use lm_math_float_lib.lm_math_float_internal_pkg.all;

entity lm_math_fpu_rounding is
  generic(
    --* exponent width (3 to 30)
    g_din_exp    : natural := 8;
    --* mantissa width (at least 2)
    g_din_mant   : natural := 23;
    --* rounding mode, one of the C_LM_FLOAT_* constants (no default)
    g_round_mode : integer
  );
  port(
    clk_i      : in  std_logic;
    sign_i     : in  std_logic;
    car_i      : in  std_logic_vector(g_din_exp - 1 downto 0);
    --* fraction & G & R
    mantissa_i : in  std_logic_vector((2 + g_din_mant) - 1 downto 0);
    --* OR of every dropped bit below R
    sticky_i   : in  std_logic;
    dout_o     : out std_logic_vector((1 + g_din_exp + g_din_mant) - 1 downto 0)
  );
end lm_math_fpu_rounding;

architecture a_rtl of lm_math_fpu_rounding is

  --  elaboration checks of the generics, first so that they come before
  --  any expression a bad value would break
  constant C_GENERICS_OK : boolean :=
    f_check_float_format("lm_math_fpu_rounding", "g_din_exp", g_din_exp,
                         "g_din_mant", g_din_mant)
    and f_check_round_mode("lm_math_fpu_rounding", g_round_mode, true);

  constant C_MAX_CAR : natural := 2**g_din_exp - 2;  -- max representable exponent

  signal s_number_in : unsigned((4 + g_din_mant) - 1 downto 0);
  signal s_number    : unsigned((2 + g_din_mant) - 1 downto 0);
  signal s_car_i_d   : unsigned(g_din_exp - 1 downto 0);
  signal s_car       : unsigned(g_din_exp - 1 downto 0);
  signal s_mantissa  : unsigned(g_din_mant - 1 downto 0);
  signal s_sign_d    : std_logic_vector(1 downto 0);  -- 2-cycle delay line for sign

begin

  -- restore the implicit MSB of the mantissa, with one extra '0' guard bit on top
  s_number_in <= '0' & '1' & unsigned(mantissa_i) when unsigned(car_i) > 0
                 else '0' & '0' & unsigned(mantissa_i);

  -- rounding step: bit 2 of s_number_in is the least significant kept bit
  -- (L), bit 1 the guard bit (G) and bit 0 the round bit (R)
  proc_rounding : process(clk_i)
  begin
    if rising_edge(clk_i) then
      if f_round_up(g_round_mode, sign_i, s_number_in(2), s_number_in(1),
                    s_number_in(0), sticky_i) = '1' then
        s_number <= s_number_in(s_number_in'left downto 2) + 1;
      else
        s_number <= s_number_in(s_number_in'left downto 2);
      end if;
    end if;
  end process proc_rounding;

  -- overflow check after rounding: bump exponent if the rounding produced a
  -- carry out of the mantissa.
  -- Note: C_MAX_CAR = 2**g_din_exp - 2 is the largest finite exponent code.
  -- When s_car_i_d already holds C_MAX_CAR and the rounding overflows, the
  -- +1 below pushes the exponent to 2**g_din_exp - 1 (all-ones, the IEEE-754
  -- reserved encoding for infinity) and the mantissa is forced to zero --
  -- producing the canonical infinity representation, not an off-by-one.
  proc_go_out : process(clk_i)
  begin
    if rising_edge(clk_i) then
      if (s_number(s_number'left) = '1') and (s_car_i_d > 0) then
        -- overflow on a normalized number
        if s_car_i_d = C_MAX_CAR then
          s_mantissa <= (others => '0');             -- infinity
        else
          s_mantissa <= s_number(s_number'left - 1 downto 1);
        end if;
        s_car <= s_car_i_d + 1;
      elsif (s_number(s_number'left - 1) = '1') and (s_car_i_d = 0) then
        -- a subnormal that rounded up into the hidden bit: the result is in
        -- the lowest normal binade, so the exponent becomes 1 and the
        -- fraction bits keep their position (no shift)
        s_car      <= s_car_i_d + 1;
        s_mantissa <= s_number(s_number'left - 2 downto 0);
      else
        s_car      <= s_car_i_d;
        s_mantissa <= s_number(s_number'left - 2 downto 0);
      end if;
    end if;
  end process proc_go_out;

  -- 2-cycle delay line for the sign, inlined (formerly an external delay primitive)
  proc_dly_sign : process(clk_i)
  begin
    if rising_edge(clk_i) then
      s_sign_d <= s_sign_d(0) & sign_i;
    end if;
  end process proc_dly_sign;

  -- 1-cycle delay on the exponent in
  proc_delay_car : process(clk_i)
  begin
    if rising_edge(clk_i) then
      s_car_i_d <= unsigned(car_i);
    end if;
  end process proc_delay_car;

  dout_o <= s_sign_d(1) & std_logic_vector(s_car) & std_logic_vector(s_mantissa);

end a_rtl;
