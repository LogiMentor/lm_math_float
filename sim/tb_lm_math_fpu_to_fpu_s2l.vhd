--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_to_fpu_s2l
-- Description: Bit-exact self-checking testbench for the small-to-large
--              direction of lm_math_fpu_to_fpu (gen_small_to_large). One
--              DUT, uut_sx, is sized by the g_sx_* generics (default
--              half -> single, 5/10 -> 8/23). The bench is separate from
--              tb_lm_math_fpu_to_fpu so that a failure in one direction
--              cannot hide the checks of the other.
--
--              Small to large is exact: every input is representable in
--              the output format, so no rounding is involved. Each input
--              is built from raw fields and the expected output is built
--              from fields too; dout is compared bit-exact. 22 cases are
--              fed in both signs (44 checks):
--                * normals: smallest normal; mid exponent (the input
--                  bias) with only the mantissa LSB set and with an
--                  all-ones mantissa; largest finite input;
--                * subnormal inputs at leading-zero counts 0, 1,
--                  (g_sx_din_mant - 1) / 2, 2**(N - 1) - 1, 2**(N - 1),
--                  g_sx_din_mant - 2 and g_sx_din_mant - 1, where
--                  N = f_ceil_log2(g_sx_din_mant); each count as a
--                  single 1 bit and as a 1 bit followed by all ones. The
--                  two 2**(N - 1) counts sit where the top bit of the
--                  count changes. A subnormal input with lz leading
--                  zeros gives the output exponent C_DELTA_BIAS - lz and
--                  the bits below its leading 1, left-aligned;
--                * signed zero: the sign is preserved;
--                * all-ones input exponent: +-inf, a quiet NaN and a NaN
--                  with only the mantissa LSB set. Their documented 1.x
--                  behaviour is pinned bit-exact: the exponent is
--                  shifted by C_DELTA_BIAS like any other exponent, so
--                  the output is a large finite value, and the mantissa
--                  is passed through, left-aligned. A change to that
--                  mapping must update these expected values.
--              C_DELTA_BIAS = 2**(g_sx_dout_exp - 1) - 2**(g_sx_din_exp
--              - 1) is the output bias minus the input bias.
--
--              The regression runs this bench at three formats
--              (scripts/run_ghdl_tests.py GENERIC_RUNS, run_all.do and
--              run_tb_lm_math_fpu_to_fpu_s2l.do): the default 5/10 ->
--              8/23; 4/6 -> 5/20, where f_ceil_log2(g_dout_mant) + 1 is
--              wider than g_dout_exp, so the module's exponent
--              subtraction runs wider than the output field; and
--              11/52 -> 15/112, with g_dout_mant > 64.
--
--              Validity range: g_sx_din_exp >= 3, g_sx_din_exp <
--              g_sx_dout_exp <= 30, 2 <= g_sx_din_mant <
--              g_sx_dout_mant, and g_sx_din_mant <= C_DELTA_BIAS. The
--              exponent limits 3 to 30 and the mantissa minimum 2 are the
--              width limits every core checks at elaboration. The last
--              condition keeps every subnormal input inside the normal
--              output range, away from the known limit tracked as
--              "lm_math_fpu_to_fpu: small-to-large wraps the exponent
--              when a subnormal input needs a subnormal output".
--              Outside the range the run stops in one of four ways:
--                * at elaboration with the module's width message, when
--                  an exponent width is below 3 or above 30 or a
--                  mantissa width is below 2 (for example 2/2 -> 5/10,
--                  5/10 -> 31/23 or 5/1 -> 7/6: "lm_math_fpu_to_fpu:
--                  g_din_exp = 2 is out of range; ...");
--                * at elaboration with a bound-check failure in the
--                  bench, when C_DELTA_BIAS would be negative
--                  (g_sx_dout_exp < g_sx_din_exp, for example 5/10 ->
--                  4/23: the bench constant C_D is a natural);
--                * at the start of simulation (time 0) with the module's
--                  C_SHAPE_OK diagnostic, for shapes that elaborate but
--                  are not small-to-large (for example 5/10 -> 8/10 or
--                  5/10 -> 5/23); GHDL reports that assert before the
--                  bench's own;
--                * at the start of simulation (time 0) with the bench's
--                  diagnostic, for small-to-large shapes that pass the
--                  width limits but not the last condition (for example
--                  5/50 -> 7/60).
--              Verified in simulation on a sampled grid,
--              not on every combination: g_sx_din_exp 3 to 11 with
--              g_sx_dout_exp up to 30, g_sx_din_mant 2, 3, 4, 10, 23,
--              31, 32, 33 and 52 with g_sx_dout_mant from
--              g_sx_din_mant + 1 up to 112, plus 15/112 -> 20/120,
--              20/60 -> 30/100 and 29/52 -> 30/60.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;
use lm_math_float_lib.lm_math_float_internal_pkg.all;

entity tb_lm_math_fpu_to_fpu_s2l is
  generic(
    g_clk_period   : time    := 10 ns;
    --* formats of the bit-exact small-to-large DUT (uut_sx)
    g_sx_din_exp   : natural := 5;
    g_sx_din_mant  : natural := 10;
    g_sx_dout_exp  : natural := 8;
    g_sx_dout_mant : natural := 23
  );
end tb_lm_math_fpu_to_fpu_s2l;

architecture tb of tb_lm_math_fpu_to_fpu_s2l is

  constant C_EI    : natural := g_sx_din_exp;
  constant C_MI    : natural := g_sx_din_mant;
  constant C_EO    : natural := g_sx_dout_exp;
  constant C_MO    : natural := g_sx_dout_mant;
  constant C_BI    : natural := 2**(C_EI - 1) - 1;
  constant C_BO    : natural := 2**(C_EO - 1) - 1;
  --* output bias minus input bias (C_DELTA_BIAS in the module)
  constant C_D     : natural := C_BO - C_BI;
  --* all-ones input exponent
  constant C_EINF  : natural := 2**C_EI - 1;
  --* bits of the leading-zero count of an input mantissa
  constant C_N     : natural := f_ceil_log2(C_MI);
  constant C_W_IN  : natural := C_EI + C_MI + 1;
  constant C_W_OUT : natural := C_EO + C_MO + 1;

  --* input exponent field
  type t_sx_iexp is (I_ZERO, I_ONE, I_MID, I_TOP, I_INF);
  --* input mantissa field (subnormal patterns are set by the lz count)
  type t_sx_m    is (M_ZERO, M_ONE, M_MSB, M_ONES, M_SUB_BIT, M_SUB_ONES);
  --* leading-zero count of a subnormal input
  type t_sx_lz   is (L_NA, L_0, L_1, L_HALF, L_POW_M1, L_POW, L_MANT_M2,
                     L_MANT_M1);

  type t_sx_case is record
    iexp : t_sx_iexp;
    m    : t_sx_m;
    lz   : t_sx_lz;
  end record;
  type t_sx_case_array is array (natural range <>) of t_sx_case;

  constant C_CASES : t_sx_case_array(0 to 21) := (
    -- normals
    0  => (I_ONE,  M_ZERO,     L_NA),
    1  => (I_MID,  M_ONE,      L_NA),
    2  => (I_MID,  M_ONES,     L_NA),
    3  => (I_TOP,  M_ONES,     L_NA),
    -- subnormal inputs
    4  => (I_ZERO, M_SUB_BIT,  L_0),
    5  => (I_ZERO, M_SUB_ONES, L_0),
    6  => (I_ZERO, M_SUB_BIT,  L_1),
    7  => (I_ZERO, M_SUB_ONES, L_1),
    8  => (I_ZERO, M_SUB_BIT,  L_HALF),
    9  => (I_ZERO, M_SUB_ONES, L_HALF),
    10 => (I_ZERO, M_SUB_BIT,  L_POW_M1),
    11 => (I_ZERO, M_SUB_ONES, L_POW_M1),
    12 => (I_ZERO, M_SUB_BIT,  L_POW),
    13 => (I_ZERO, M_SUB_ONES, L_POW),
    14 => (I_ZERO, M_SUB_BIT,  L_MANT_M2),
    15 => (I_ZERO, M_SUB_ONES, L_MANT_M2),
    16 => (I_ZERO, M_SUB_BIT,  L_MANT_M1),
    17 => (I_ZERO, M_SUB_ONES, L_MANT_M1),
    -- signed zero
    18 => (I_ZERO, M_ZERO,     L_NA),
    -- all-ones input exponent (documented 1.x mapping)
    19 => (I_INF,  M_ZERO,     L_NA),
    20 => (I_INF,  M_MSB,      L_NA),
    21 => (I_INF,  M_ONE,      L_NA)
  );

  function f_name(i : natural) return string is
  begin
    case i is
      when 0  => return "smallest normal";
      when 1  => return "mid exponent, mantissa LSB";
      when 2  => return "mid exponent, all-ones mantissa";
      when 3  => return "largest finite";
      when 4  => return "subnormal lz 0, single bit";
      when 5  => return "subnormal lz 0, bit and ones";
      when 6  => return "subnormal lz 1, single bit";
      when 7  => return "subnormal lz 1, bit and ones";
      when 8  => return "subnormal lz (mant - 1) / 2, single bit";
      when 9  => return "subnormal lz (mant - 1) / 2, bit and ones";
      when 10 => return "subnormal lz 2**(N - 1) - 1, single bit";
      when 11 => return "subnormal lz 2**(N - 1) - 1, bit and ones";
      when 12 => return "subnormal lz 2**(N - 1), single bit";
      when 13 => return "subnormal lz 2**(N - 1), bit and ones";
      when 14 => return "subnormal lz mant - 2, single bit";
      when 15 => return "subnormal lz mant - 2, bit and ones";
      when 16 => return "subnormal lz mant - 1, single bit";
      when 17 => return "subnormal lz mant - 1, bit and ones";
      when 18 => return "zero";
      when 19 => return "infinity (large finite output)";
      when 20 => return "quiet NaN (large finite output)";
      when 21 => return "NaN, mantissa LSB (large finite output)";
      when others => return "unknown";
    end case;
  end function;

  function f_lz(sel : t_sx_lz) return natural is
  begin
    case sel is
      when L_0       => return 0;
      when L_1       => return 1;
      when L_HALF    => return (C_MI - 1) / 2;
      when L_POW_M1  => return 2**(C_N - 1) - 1;
      when L_POW     => return 2**(C_N - 1);
      when L_MANT_M2 => return C_MI - 2;
      when L_MANT_M1 => return C_MI - 1;
      when L_NA      => return 0;
    end case;
  end function;

  function f_iexp(sel : t_sx_iexp) return natural is
  begin
    case sel is
      when I_ZERO => return 0;
      when I_ONE  => return 1;
      when I_MID  => return C_BI;
      when I_TOP  => return C_EINF - 1;
      when I_INF  => return C_EINF;
    end case;
  end function;

  --* input mantissa field. M_SUB_BIT: a single 1 with lz leading zeros;
  --  M_SUB_ONES: that 1 followed by all ones
  function f_mant_in(c : t_sx_case) return unsigned is
    constant C_ONE : unsigned(C_MI - 1 downto 0) := to_unsigned(1, C_MI);
    variable v_lz  : natural;
  begin
    v_lz := f_lz(c.lz);
    case c.m is
      when M_ZERO     => return to_unsigned(0, C_MI);
      when M_ONE      => return C_ONE;
      when M_MSB      => return shift_left(C_ONE, C_MI - 1);
      when M_ONES     => return not to_unsigned(0, C_MI);
      when M_SUB_BIT  => return shift_left(C_ONE, C_MI - 1 - v_lz);
      when M_SUB_ONES => return shift_right(not to_unsigned(0, C_MI), v_lz);
    end case;
  end function;

  function f_in(c : t_sx_case; sign : std_logic) return std_logic_vector is
  begin
    return sign
           & std_logic_vector(to_unsigned(f_iexp(c.iexp), C_EI))
           & std_logic_vector(f_mant_in(c));
  end function;

  --* expected output. A normal or all-ones input keeps its mantissa,
  --  left-aligned, and its exponent is shifted by C_D. A subnormal input
  --  with lz leading zeros drops its leading 1: the bits below it are
  --  shifted lz + 1 places up, and the exponent is C_D - lz.
  function f_exp(c : t_sx_case; sign : std_logic) return std_logic_vector is
    variable v_m   : unsigned(C_MO - 1 downto 0);
    variable v_e   : natural;
    variable v_lz  : natural;
  begin
    v_m := shift_left(resize(f_mant_in(c), C_MO), C_MO - C_MI);
    if c.iexp /= I_ZERO then
      v_e := f_iexp(c.iexp) + C_D;
    elsif c.m = M_ZERO then
      v_e := 0;
    else
      v_lz := f_lz(c.lz);
      v_e  := C_D - v_lz;
      v_m  := shift_left(v_m, v_lz + 1);
    end if;
    return sign & std_logic_vector(to_unsigned(v_e, C_EO))
           & std_logic_vector(v_m);
  end function;

  signal clk_i      : std_logic := '0';
  signal dv_i       : std_logic := '0';
  signal din        : std_logic_vector(C_W_IN - 1 downto 0) := (others => '0');
  signal dout       : std_logic_vector(C_W_OUT - 1 downto 0);
  signal dv_o       : std_logic;
  signal s_n_errors : natural := 0;
  signal s_n_checks : natural := 0;
  signal s_done     : boolean := false;
  signal sim_end    : boolean := false;

begin

  -- validity range (see the header). This assert stops the run at the
  -- start of simulation (time 0); formats outside the width limits (exponent
  -- 3 to 30, mantissa at least 2) stop earlier, at elaboration, with the
  -- module's width message.
  assert C_EI >= 3 and C_EI < C_EO and C_EO <= 30
         and C_MI >= 2 and C_MI < C_MO
         and C_MI <= 2**(C_EO - 1) - 2**(C_EI - 1)
    report "tb_lm_math_fpu_to_fpu_s2l: g_sx_* generics outside the "
         & "validity range (see the header)."
    severity failure;

  uut_sx : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => C_EI,
      g_din_mant  => C_MI,
      g_dout_exp  => C_EO,
      g_dout_mant => C_MO
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => din,
      float_out_o => dout,
      dv_o        => dv_o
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

  --* one sample per clock, each case with sign '0' then sign '1'
  proc_stim : process
  begin
    wait for 5 * g_clk_period;
    wait until rising_edge(clk_i);
    dv_i <= '1';
    for i in C_CASES'range loop
      for s in 0 to 1 loop
        if s = 0 then
          din <= f_in(C_CASES(i), '0');
        else
          din <= f_in(C_CASES(i), '1');
        end if;
        wait until rising_edge(clk_i);
      end loop;
    end loop;
    dv_i <= '0';
    wait;
  end process;

  proc_check : process
    variable v_sign : std_logic;
    variable v_exp  : std_logic_vector(C_W_OUT - 1 downto 0);
  begin
    for i in C_CASES'range loop
      for s in 0 to 1 loop
        if s = 0 then v_sign := '0'; else v_sign := '1'; end if;
        --   sampled on the edge where dv_o is high: dout still holds
        --   the value registered together with dv_o
        wait until rising_edge(clk_i) and dv_o = '1';
        v_exp := f_exp(C_CASES(i), v_sign);
        if dout /= v_exp then
          s_n_errors <= s_n_errors + 1;
          report "sx mismatch case " & integer'image(i) & " ("
               & f_name(i) & ", sign " & std_logic'image(v_sign)
               & ")  in=" & to_hstring(f_in(C_CASES(i), v_sign))
               & "  got=" & to_hstring(dout)
               & "  expected=" & to_hstring(v_exp)
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 1;
      end loop;
    end loop;
    s_done <= true;
    wait;
  end process;

  proc_finish : process
  begin
    wait until s_done;
    wait for 5 * g_clk_period;
    assert s_n_errors = 0
      report "TEST FAILED: " & integer'image(s_n_errors) & " / "
             & integer'image(s_n_checks) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(s_n_checks) & " comparisons OK"
      severity note;
    sim_end <= true;
    wait;
  end process;

end tb;
