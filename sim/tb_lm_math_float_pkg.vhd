--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_float_pkg
-- Description: Self-checking unit test for the rounding constants and the
--              rounding mode validation of lm_math_float_pkg and the
--              helper functions of lm_math_float_internal_pkg. This
--              complements the arithmetic testbenches, which exercise the
--              helpers indirectly through the RTL modules.
--
--              Coverage:
--                * rounding constants: the five C_LM_FLOAT_* values;
--                * f_lm_float_valid_round_mode: true for the five modes,
--                  false for the 1.x literals 1 to 4, the lm_math_fi
--                  values 0 and 8 and the neighbours 100, 105 and 109;
--                * f_lm_float_round_mode_values: the exact message text;
--                * f_round_up (internal): every mode, sign, L, G, R and S
--                  (160 checks) against a truth table written from the
--                  IEEE definitions (tie, above half, inexact, parity);
--                * the width limit constants and the elaboration check
--                  functions on valid generics (an invalid value stops
--                  simulation; the GHDL runner's expected-failure runs of
--                  tb_lm_math_generic_checks cover those);
--                * sizing helpers: f_ceil_log2, f_div_ceil, f_max;
--                * bit helper: f_all_ones;
--                * count/shift helpers: f_count_delta, f_resize_right.
--
--              Contract-violation assertions are not intentionally triggered
--              here because they are expected to stop simulation.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;
use lm_math_float_lib.lm_math_float_internal_pkg.all;

entity tb_lm_math_float_pkg is
end tb_lm_math_float_pkg;

architecture tb of tb_lm_math_float_pkg is
  constant C_U_1111          : unsigned(3 downto 0)  := "1111";
  constant C_U_1011          : unsigned(3 downto 0)  := "1011";
  constant C_U_0             : unsigned(0 downto 0)  := "0";
  constant C_DELTA_SAMPLE    : unsigned(14 downto 0) := "000101100110100";
  constant C_U_0000          : unsigned(3 downto 0)  := "0000";
  constant C_U_1000          : unsigned(3 downto 0)  := "1000";
  constant C_U_1010          : unsigned(3 downto 0)  := "1010";
  constant C_RESIZE_IN       : unsigned(5 downto 0)  := "001101";
  constant C_RESIZE_GROW     : unsigned(9 downto 0)  := "0011010000";
  constant C_RESIZE_SHRINK   : unsigned(3 downto 0)  := "0011";
  constant C_U_1             : unsigned(0 downto 0)  := "1";
  constant C_RESIZE_1_TO_3   : unsigned(2 downto 0)  := "100";
begin

  proc_check : process
    variable v_n_checks : natural := 0;
    variable v_n_errors : natural := 0;

    procedure check_int(desc : string; actual : integer; expected : integer) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected " & integer'image(expected)
               & ", got " & integer'image(actual)
          severity warning;
      end if;
    end procedure;

    procedure check_sl(desc : string; actual : std_logic; expected : std_logic) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected " & std_logic'image(expected)
               & ", got " & std_logic'image(actual)
          severity warning;
      end if;
    end procedure;

    procedure check_bool(desc : string; actual : boolean; expected : boolean) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected " & boolean'image(expected)
               & ", got " & boolean'image(actual)
          severity warning;
      end if;
    end procedure;

    procedure check_str(desc : string; actual : string; expected : string) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected <" & expected & ">, got <" & actual & ">"
          severity warning;
      end if;
    end procedure;

    --* f_round_up truth table: '1' when the magnitude rounds up
    function f_expect_up(mode : integer; sign, l, g, r, s : std_logic) return std_logic is
      constant C_TIE     : boolean := g = '1' and r = '0' and s = '0';
      constant C_ABOVE   : boolean := g = '1' and (r = '1' or s = '1');
      constant C_INEXACT : boolean := g = '1' or r = '1' or s = '1';
      variable v_up      : boolean;
    begin
      if mode = C_LM_FLOAT_ROUND_EVEN then
        v_up := C_ABOVE or (C_TIE and l = '1');
      elsif mode = C_LM_FLOAT_ROUND_AWAY then
        v_up := C_ABOVE or C_TIE;
      elsif mode = C_LM_FLOAT_CEIL then
        v_up := C_INEXACT and sign = '0';
      elsif mode = C_LM_FLOAT_FLOOR then
        v_up := C_INEXACT and sign = '1';
      else
        v_up := false;
      end if;
      if v_up then
        return '1';
      else
        return '0';
      end if;
    end function;

    type t_modes is array (0 to 4) of integer;
    constant C_MODES : t_modes := (C_LM_FLOAT_ROUND_EVEN, C_LM_FLOAT_ROUND_AWAY,
                                   C_LM_FLOAT_CEIL, C_LM_FLOAT_FLOOR,
                                   C_LM_FLOAT_TRUNC_ZERO);
    type t_invalid is array (0 to 8) of integer;
    constant C_INVALID : t_invalid := (1, 2, 3, 4, 0, 8, 100, 105, 109);
    variable v_bits : unsigned(4 downto 0);

    procedure check_unsigned(desc : string; actual : unsigned; expected : unsigned) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual'length /= expected'length or actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected 0x" & to_hstring(std_logic_vector(expected))
               & " (" & integer'image(expected'length) & " bits), got 0x"
               & to_hstring(std_logic_vector(actual)) & " ("
               & integer'image(actual'length) & " bits)"
          severity warning;
      end if;
    end procedure;
  begin
    check_int("C_LM_FLOAT_ROUND_EVEN", C_LM_FLOAT_ROUND_EVEN, 101);
    check_int("C_LM_FLOAT_ROUND_AWAY", C_LM_FLOAT_ROUND_AWAY, 108);
    check_int("C_LM_FLOAT_CEIL", C_LM_FLOAT_CEIL, 102);
    check_int("C_LM_FLOAT_FLOOR", C_LM_FLOAT_FLOOR, 104);
    check_int("C_LM_FLOAT_TRUNC_ZERO", C_LM_FLOAT_TRUNC_ZERO, 103);

    for k in C_MODES'range loop
      check_bool("f_lm_float_valid_round_mode(" & integer'image(C_MODES(k)) & ")",
                 f_lm_float_valid_round_mode(C_MODES(k)), true);
    end loop;
    for k in C_INVALID'range loop
      check_bool("f_lm_float_valid_round_mode(" & integer'image(C_INVALID(k)) & ")",
                 f_lm_float_valid_round_mode(C_INVALID(k)), false);
    end loop;
    check_str("f_lm_float_round_mode_values", f_lm_float_round_mode_values,
              "C_LM_FLOAT_ROUND_EVEN (101), C_LM_FLOAT_ROUND_AWAY (108), "
              & "C_LM_FLOAT_CEIL (102), C_LM_FLOAT_FLOOR (104) or "
              & "C_LM_FLOAT_TRUNC_ZERO (103)");

    --   f_round_up: every mode, sign, L, G, R and S
    for k in C_MODES'range loop
      for b in 0 to 31 loop
        v_bits := to_unsigned(b, 5);
        check_sl("f_round_up(" & integer'image(C_MODES(k)) & ", sign L G R S = "
                 & integer'image(b) & ")",
                 f_round_up(C_MODES(k), v_bits(4), v_bits(3), v_bits(2), v_bits(1), v_bits(0)),
                 f_expect_up(C_MODES(k), v_bits(4), v_bits(3), v_bits(2), v_bits(1), v_bits(0)));
      end loop;
    end loop;

    --   width limits and the elaboration checks on valid generics
    check_int("C_FLOAT_EXP_MIN", C_FLOAT_EXP_MIN, 3);
    check_int("C_FLOAT_EXP_MAX", C_FLOAT_EXP_MAX, 30);
    check_int("C_FLOAT_MANT_MIN", C_FLOAT_MANT_MIN, 2);
    check_bool("f_check_float_format(3, 2)",
               f_check_float_format("tb", "e", 3, "m", 2), true);
    check_bool("f_check_float_format(30, 112)",
               f_check_float_format("tb", "e", 30, "m", 112), true);
    check_bool("f_check_round_mode(ROUND_EVEN, even allowed)",
               f_check_round_mode("tb", C_LM_FLOAT_ROUND_EVEN, true), true);
    check_bool("f_check_round_mode(TRUNC_ZERO, no even)",
               f_check_round_mode("tb", C_LM_FLOAT_TRUNC_ZERO, false), true);

    check_int("f_ceil_log2(1)", f_ceil_log2(1), 1);
    check_int("f_ceil_log2(2)", f_ceil_log2(2), 1);
    check_int("f_ceil_log2(3)", f_ceil_log2(3), 2);
    check_int("f_ceil_log2(4)", f_ceil_log2(4), 2);
    check_int("f_ceil_log2(5)", f_ceil_log2(5), 3);
    check_int("f_ceil_log2(16)", f_ceil_log2(16), 4);
    check_int("f_ceil_log2(17)", f_ceil_log2(17), 5);

    check_int("f_div_ceil(0,4)", f_div_ceil(0, 4), 0);
    check_int("f_div_ceil(1,4)", f_div_ceil(1, 4), 1);
    check_int("f_div_ceil(4,4)", f_div_ceil(4, 4), 1);
    check_int("f_div_ceil(5,4)", f_div_ceil(5, 4), 2);
    check_int("f_div_ceil(17,8)", f_div_ceil(17, 8), 3);

    check_int("f_max(-1,2)", f_max(-1, 2), 2);
    check_int("f_max(5,5)", f_max(5, 5), 5);
    check_int("f_max(9,3)", f_max(9, 3), 9);

    check_sl("f_all_ones(1111)", f_all_ones(C_U_1111), '1');
    check_sl("f_all_ones(1011)", f_all_ones(C_U_1011), '0');
    check_sl("f_all_ones(0)", f_all_ones(C_U_0), '0');

    check_int("f_count_delta(sample)",
              to_integer(f_count_delta(C_DELTA_SAMPLE)), 3);
    check_int("f_count_delta(all zero)",
              to_integer(f_count_delta(C_U_0000)), 4);
    check_int("f_count_delta(msb one)",
              to_integer(f_count_delta(C_U_1000)), 0);

    check_unsigned("f_resize_right(grow)",
                   f_resize_right(C_RESIZE_IN, 10),
                   C_RESIZE_GROW);
    check_unsigned("f_resize_right(shrink)",
                   f_resize_right(C_RESIZE_IN, 4),
                   C_RESIZE_SHRINK);
    check_unsigned("f_resize_right(equal)",
                   f_resize_right(C_U_1010, 4),
                   C_U_1010);
    check_unsigned("f_resize_right(one bit grow)",
                   f_resize_right(C_U_1, 3),
                   C_RESIZE_1_TO_3);

    assert v_n_errors = 0
      report "TEST FAILED: " & integer'image(v_n_errors) & " / "
             & integer'image(v_n_checks) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(v_n_checks) & " checks OK"
      severity note;
    wait;
  end process proc_check;

end tb;
