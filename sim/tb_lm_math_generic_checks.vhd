--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_generic_checks
-- Description: Elaboration checks of the core generics (GHDL regression
--              only). g_core selects the core under test:
--                0 every core below with valid generics (the positive run)
--                1 lm_math_fpu_rounding    6 lm_math_fpu_mult_cmplx
--                2 lm_math_fpu_sum         7 lm_math_fpu_sqrt
--                3 lm_math_fpu_prod        8 lm_math_fix_to_fpu
--                4 lm_math_fpu_div         9 lm_math_fpu_to_fix
--                5 lm_math_fpu_div2       10 lm_math_fpu_to_fpu
--              g_exp / g_mant set the floating-point format of the
--              selected core (for lm_math_fpu_to_fpu the input format; its
--              output format is g_exp2 / g_mant2), g_round_mode its
--              rounding mode where it has one.
--
--              The positive run (g_core = 0, default generics) elaborates
--              every core and reports TEST PASSED with the number of cores.
--              The GHDL runner (scripts/run_ghdl_tests.py, ELAB_FAIL_RUNS)
--              also runs this bench with invalid generics and expects the
--              elaboration to stop with the core's message: a 1.x literal,
--              C_LM_FLOAT_ROUND_EVEN on a core that does not support it yet,
--              an exponent width of 2 or 31 and a mantissa width of 1.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_generic_checks is
  generic(
    g_core       : natural := 0;
    g_exp        : natural := 8;
    g_mant       : natural := 23;
    g_exp2       : natural := 11;
    g_mant2      : natural := 52;
    g_round_mode : integer := C_LM_FLOAT_ROUND_AWAY
  );
end tb_lm_math_generic_checks;

architecture tb of tb_lm_math_generic_checks is

  constant C_W  : natural := 1 + g_exp + g_mant;

  signal clk_i : std_logic := '0';
  signal s_din : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal s_fix : std_logic_vector(17 downto 0) := (others => '0');  -- g_fix_length default

  function f_on(k : natural) return boolean is
  begin
    return g_core = 0 or g_core = k;
  end function;

  function f_count return natural is
  begin
    if g_core = 0 then
      return 10;
    else
      return 1;
    end if;
  end function;

begin

  gen_rounding : if f_on(1) generate
    uut : entity lm_math_float_lib.lm_math_fpu_rounding
      generic map(g_din_exp => g_exp, g_din_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, sign_i => '0', car_i => s_din(g_exp - 1 downto 0),
               mantissa_i => s_din(g_mant + 1 downto 0), sticky_i => '0', dout_o => open);
  end generate gen_rounding;

  gen_sum : if f_on(2) generate
    uut : entity lm_math_float_lib.lm_math_fpu_sum
      generic map(g_data_exp => g_exp, g_data_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, dv_i => '0', din_a_i => s_din, din_b_i => s_din,
               dout_o => open, dv_pre_o => open, dv_o => open, error_o => open);
  end generate gen_sum;

  gen_prod : if f_on(3) generate
    uut : entity lm_math_float_lib.lm_math_fpu_prod
      generic map(g_data_exp => g_exp, g_data_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, dv_i => '0', multiplicand_a_i => s_din,
               multiplicand_b_i => s_din, dout_o => open, dv_o => open, error_o => open);
  end generate gen_prod;

  gen_div : if f_on(4) generate
    uut : entity lm_math_float_lib.lm_math_fpu_div
      generic map(g_data_exp => g_exp, g_data_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, rst_n_i => '1', dv_i => '0', dividend_i => s_din,
               divisor_i => s_din, quotient_o => open, dv_o => open, error_o => open);
  end generate gen_div;

  gen_div2 : if f_on(5) generate
    uut : entity lm_math_float_lib.lm_math_fpu_div2
      generic map(g_data_exp => g_exp, g_data_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, dv_i => '0', dividend_i => s_din, quotient_o => open,
               dv_o => open);
  end generate gen_div2;

  gen_mult_cmplx : if f_on(6) generate
    uut : entity lm_math_float_lib.lm_math_fpu_mult_cmplx
      generic map(g_data_exp => g_exp, g_data_mant => g_mant, g_round_mode => g_round_mode)
      port map(clk_i => clk_i, dv_i => '0', data_a_re_i => s_din, data_a_im_i => s_din,
               data_b_re_i => s_din, data_b_im_i => s_din, dout_re_o => open,
               dout_im_o => open, dv_o => open, error_o => open);
  end generate gen_mult_cmplx;

  gen_sqrt : if f_on(7) generate
    uut : entity lm_math_float_lib.lm_math_fpu_sqrt
      generic map(g_data_exp => g_exp, g_data_mant => g_mant)
      port map(clk_i => clk_i, rst_n_i => '1', enable_i => '0', number_i => s_din,
               dout_o => open, done_o => open, error_o => open);
  end generate gen_sqrt;

  gen_fix_to_fpu : if f_on(8) generate
    uut : entity lm_math_float_lib.lm_math_fix_to_fpu
      generic map(g_dout_exp => g_exp, g_dout_mant => g_mant)
      port map(clk_i => clk_i, dv_i => '0', fix_in_i => s_fix, float_out_o => open,
               dv_o => open);
  end generate gen_fix_to_fpu;

  gen_to_fix : if f_on(9) generate
    uut : entity lm_math_float_lib.lm_math_fpu_to_fix
      generic map(g_din_exp => g_exp, g_din_mant => g_mant)
      port map(clk_i => clk_i, dv_i => '0', float_in_i => s_din, fixed_out_o => open,
               dv_o => open);
  end generate gen_to_fix;

  gen_to_fpu : if f_on(10) generate
    uut : entity lm_math_float_lib.lm_math_fpu_to_fpu
      generic map(g_din_exp => g_exp, g_din_mant => g_mant,
                  g_dout_exp => g_exp2, g_dout_mant => g_mant2)
      port map(clk_i => clk_i, dv_i => '0', float_in_i => s_din, float_out_o => open,
               dv_o => open);
  end generate gen_to_fpu;

  proc_report : process
  begin
    wait for 10 ns;
    report "TEST PASSED: " & integer'image(f_count) & " checks OK (cores elaborated)"
      severity note;
    wait;
  end process proc_report;

end tb;
