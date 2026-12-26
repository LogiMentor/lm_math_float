--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_sum
-- Description: Self-checking testbench for lm_math_fpu_sum. Two DUT
--              instances run in parallel with the same operands but
--              different g_operation settings:
--                * uut_add (g_operation = 1) -> dout = a + b
--                * uut_sub (g_operation = 0) -> dout = a - b
--
--              Coverage:
--                * 18 normal vectors checked against ieee.float_pkg
--                  (+-1 ULP), error_o = "0000". Includes exact
--                  cancellation on the add path (vec 16: 1.0 + -1.0)
--                  and alignment-shift saturation (vec 17:
--                  1e+30 + 1e-30, the smaller operand is shifted out
--                  entirely);
--                * 10 special bit-pattern vectors exercising every
--                  error_o bit on both signs of the special inputs:
--                    +NaN-A, +NaN-B, +inf-A, +inf-B, +NaN + +inf,
--                    -inf-A (sign='1' on bit 2),
--                    +inf + -inf (both inf flags fire; result is
--                    IEEE NaN but the module flags inputs, not
--                    outputs),
--                    -NaN-A (sign='1' on bit 0),
--                    -NaN-B (sign='1' on bit 1),
--                    -inf-B (sign='1' on bit 3).
--                  dout is documented as not IEEE-conformant for
--                  these inputs and is not checked;
--                * 7 denormal-arithmetic vectors:
--                    denormal + denormal (stays denormal),
--                    denormal + denormal (crosses into normal),
--                    denormal - denormal (zero result, exact match),
--                    denormal - denormal (stays denormal),
--                    normal + denormal (denormal absorbed),
--                    denormal + zero,
--                    negative denormal + negative denormal (locks
--                    down sign propagation through the subnormal
--                    add/sub path; sub flips to opposite-sign
--                    subnormal),
--                  all compared against ieee.float_pkg (+-1 ULP) with
--                  error_o asserted to be "0000";
--                * 8 leading-zero vectors (phase L), built from raw
--                  fields at any format: for four binades e (1, 2,
--                  the bias and 2**g_data_exp - 4), the largest value
--                  of binade e and the smallest value of binade
--                  e + 1 with opposite effective signs, so that one
--                  DUT cancels to minus or plus one ULP of binade e
--                  (a subnormal when e <= g_data_mant). The sum before
--                  normalization then has g_data_mant + 2 leading
--                  zeros. The cancelling DUT (add for even vectors,
--                  sub for odd ones) is compared bit-exact; the other
--                  DUT adds the magnitudes and is compared against
--                  ieee.float_pkg (+-1 ULP) when g_data_mant >= 3
--                  (float_pkg rejects narrower fractions); error_o =
--                  "0000" on both.
--                  The result is exact, so the same in every rounding
--                  mode. The phase runs when g_data_exp >= 3 and
--                  g_data_mant >= 2;
--                * 8 cancellation vectors (phase C), built from raw
--                  fields at any format: operands of opposite effective
--                  sign whose exact sum is a subnormal with its top
--                  fraction bit set, i.e. the normalization shift
--                  equals the larger exponent. Vectors 0 to 4 are the
--                  single-precision reproductions of "lm_math_fpu_sum:
--                  a sum that cancels into the subnormal range is up to
--                  4 ULP off (00800000 + 80400000 gives 0)" for any
--                  format, vectors 5 and 6 cancel from exponent 2 and
--                  from exponent min(g_data_mant, 2**g_data_exp - 2),
--                  and vector 7 is a control with a smaller subnormal
--                  result. The cancelling DUT (add for even vectors,
--                  sub for odd ones) is compared bit-exact; the other
--                  DUT is compared against ieee.float_pkg (+-1 ULP)
--                  when g_data_mant >= 3 (float_pkg rejects narrower
--                  fractions); error_o = "0000" on both. Same width
--                  condition as phase L;
--                * dv_pre_o leads dv_o by exactly one clock (one-shot
--                  invariant check throughout simulation).
--              The normal and denormal phases use real-valued stimuli
--              chosen for single precision and run only at
--              g_data_exp = 8, g_data_mant = 23; the special phase and
--              phases L and C run at any format. The regression also
--              runs the bench at 3/7, where the leading-zero count of
--              phase L (g_data_mant + 1 after the minus one) is
--              2**g_data_exp.
--
--              error_o layout (per lm_math_fpu_sum):
--                bit 0: A is NaN (car=all-ones, mant /= 0)
--                bit 1: B is NaN
--                bit 2: A is +/-inf (car=all-ones, mant = 0)
--                bit 3: B is +/-inf
--              Normal-vector phase asserts error_o = "0000"; the special
--              phase asserts the per-vector expected pattern.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.float_pkg.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_fpu_sum is
  generic(
    g_clk_period : time    := 10 ns;
    g_data_exp   : natural := 8;
    g_data_mant  : natural := 23;
    g_round_mode : integer := C_LM_FLOAT_ROUND_AWAY
  );
end tb_lm_math_fpu_sum;

architecture tb of tb_lm_math_fpu_sum is

  constant C_W       : natural := g_data_exp + g_data_mant + 1;
  constant C_N_NORM  : natural := 18;
  constant C_N_SPEC  : natural := 10;
  constant C_N_DENO  : natural := 7;
  constant C_N_LZ    : natural := 8;
  constant C_N_CS    : natural := 8;
  --* the real-valued normal and denormal phases run only at 8/23
  constant C_SP      : boolean := (g_data_exp = 8) and (g_data_mant = 23);
  --* phase L needs four distinct binades below the largest finite one
  constant C_LZ_PHASE : boolean := (g_data_exp >= 3) and (g_data_mant >= 2);
  --* ieee.float_pkg arithmetic needs a fraction of at least 3 bits
  --* (phases L and C)
  constant C_CS_REF  : boolean := g_data_mant >= 3;
  constant C_BIAS    : natural := 2**(g_data_exp - 1) - 1;
  constant C_MAXC    : natural := 2**g_data_exp - 2;

  --* Normal-phase operands.
  --    vec 16: exact cancellation on the add DUT (1.0 + -1.0 = +0).
  --            The sub DUT computes 1.0 - (-1.0) = 2.0. vec 2 already
  --            covered cancellation on the sub side (a = b = -3.75
  --            -> sub = 0, add = -7.5), but the add-side cancellation
  --            path was previously unexercised.
  --    vec 17: alignment-shift saturation. 1e+30 and 1e-30 differ by
  --            ~199 bits of exponent, far more than the 23+guard
  --            mantissa width, so the smaller operand is shifted out
  --            entirely and the result equals the larger one. Locks
  --            down the alignment shifter on a magnitude difference
  --            that the previous set did not approach.
  type t_real_array is array (0 to C_N_NORM - 1) of real;
  constant C_A : t_real_array := (
    0.75, -0.05, -3.75,  2.3412e-38,  0.05,
    1.25e+38, 1.0,   1.3824e-10, -4.1546e-9, -9.1336e-13,
    11.1336e13, 0.0, -6.4319e-9, 1.2988e-9, 3.2160e-9, 0.3412e-38,
    1.0,    1.0e+30
  );
  constant C_B : t_real_array := (
    0.75,  0.18750, -3.75, -1.9397e-38, -0.18750,
    0.375e+37, 1.0,  -4.3656e-11,  1.2915e-9, 22.2916e-13,
    32.488e13, -1.5280e-9, 4.3219e-9, 6.1118e-10, 4.2164e-9, -0.9397e-38,
   -1.0,    1.0e-30
  );

  --* Denormal-arithmetic vectors (float32 has min normal = 2^-126 ~=
  --  1.18e-38; min denormal = 2^-149 ~= 1.40e-45; max denormal ~=
  --  5.88e-39). All values below are intentionally chosen to exercise
  --  the s_*_is_denorm code paths.
  type t_real_array_d is array (0 to C_N_DENO - 1) of real;
  constant C_AD : t_real_array_d := (
    1.0e-40,    -- 0: both denormal, sum stays denormal
    5.0e-39,    -- 1: both denormal, sum becomes normal (crosses boundary)
    1.0e-40,    -- 2: same value -> sub gives 0
    2.0e-40,    -- 3: subtraction stays denormal
    1.0,        -- 4: normal + denormal (denormal absorbed by ULP)
    1.0e-40,    -- 5: denormal + 0
   -1.0e-40     -- 6: both negative denormal; add stays subnormal-magnitude
                --    with sign='1'; sub crosses to opposite-sign subnormal
                --    (-1e-40 - (-2e-40) = +1e-40). Locks down negative-
                --    sign propagation through the denormal add/sub path.
  );
  constant C_BD : t_real_array_d := (
    2.0e-40,    -- 0
    6.0e-39,    -- 1
    1.0e-40,    -- 2
    1.0e-40,    -- 3
    1.0e-40,    -- 4
    0.0,        -- 5
   -2.0e-40     -- 6
  );

  --* Special bit-pattern builders
  function f_inf(sign : std_logic) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v(C_W - 1)                       := sign;
    v(C_W - 2 downto g_data_mant)    := (others => '1');
    v(g_data_mant - 1 downto 0)      := (others => '0');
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

  --* Phase L: binade of vector pair k (vectors 2k and 2k + 1)
  function f_lz_binade(k : natural) return natural is
  begin
    case k is
      when 0      => return 1;
      when 1      => return 2;
      when 2      => return C_BIAS;
      when others => return C_MAXC - 2;
    end case;
  end function;

  --* Phase L: a value from its sign and biased exponent, with the
  --  fraction all ones (largest of the binade) or zero (smallest)
  function f_lz_fld(sign : std_logic; car : natural; all_ones : boolean)
    return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0);
  begin
    v := sign & std_logic_vector(to_unsigned(car, g_data_exp))
              & std_logic_vector(to_unsigned(0, g_data_mant));
    if all_ones then
      v(g_data_mant - 1 downto 0) := (others => '1');
    end if;
    return v;
  end function;

  --* Phase L operands: sel = 0 gives A, sel = 1 gives B. Even vectors:
  --  A = +largest(e), B = -smallest(e + 1), the add DUT cancels to
  --  -ulp(e). Odd vectors: A = -largest(e), B = -smallest(e + 1), the
  --  sub DUT cancels to +ulp(e).
  function f_lz_op(i : natural; sel : natural) return std_logic_vector is
    constant C_E : natural := f_lz_binade(i / 2);
  begin
    if sel = 0 then
      if i mod 2 = 0 then
        return f_lz_fld('0', C_E, true);
      end if;
      return f_lz_fld('1', C_E, true);
    end if;
    return f_lz_fld('1', C_E + 1, false);
  end function;

  --* Phase L: exact result of the cancelling DUT, one ULP of binade e
  --  (2**(e - bias - g_data_mant)), negative for even vectors
  function f_lz_exact(i : natural) return std_logic_vector is
    constant C_E : natural := f_lz_binade(i / 2);
    variable v : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    if i mod 2 = 0 then
      v(C_W - 1) := '1';
    end if;
    if C_E >= g_data_mant + 1 then
      v(C_W - 2 downto g_data_mant) := std_logic_vector(to_unsigned(C_E - g_data_mant, g_data_exp));
    else
      v(C_E - 1) := '1';
    end if;
    return v;
  end function;

  --* Phase C: a value from its sign, biased exponent and fraction
  function f_cs_fld(sign : std_logic; car : natural; frac : unsigned)
    return std_logic_vector is
  begin
    return sign & std_logic_vector(to_unsigned(car, g_data_exp))
                & std_logic_vector(resize(frac, g_data_mant));
  end function;

  --* Phase C: the smaller of two naturals
  function f_min(l, r : natural) return natural is
  begin
    if l < r then
      return l;
    end if;
    return r;
  end function;

  --* Phase C: fraction patterns. k = 0: zero, 1: one, 2: the top bit
  --  only (half the smallest normal as a subnormal), 3: all ones, 4: all
  --  ones minus one, 5: all ones minus 2**(g_data_mant - C_CS_DEEP)
  constant C_CS_DEEP : natural := f_min(g_data_mant, C_MAXC);
  function f_cs_frac(k : natural) return unsigned is
    variable v : unsigned(g_data_mant - 1 downto 0) := (others => '0');
  begin
    case k is
      when 0 => null;
      when 1 => v(0) := '1';
      when 2 => v(g_data_mant - 1) := '1';
      when 3 => v := (others => '1');
      when 4 => v := (others => '1'); v(0) := '0';
      when others =>
        v := (others => '1');
        v := v - shift_left(to_unsigned(1, g_data_mant),
                            g_data_mant - C_CS_DEEP);
    end case;
    return v;
  end function;

  --* Phase C table, one row per vector: A (sign, exponent, fraction
  --  pattern), B's exponent and fraction pattern (its sign depends on
  --  the vector, see f_cs_op), and the exact result (sign, exponent,
  --  fraction pattern). Rows 0 to 4 are the single-precision
  --  reproductions of "lm_math_fpu_sum: a sum that cancels into the
  --  subnormal range is up to 4 ULP off (00800000 + 80400000 gives 0)"
  --  written for any format; row 5 cancels from exponent 2, row 6 from
  --  exponent min(g_data_mant, 2**g_data_exp - 2) (the longest
  --  normalization shift that still lands on a subnormal with its top
  --  fraction bit set); row 7 is a control whose result is below half
  --  the smallest normal.
  type t_cs_row is array (0 to 7) of natural;
  type t_cs_tab is array (0 to C_N_CS - 1) of t_cs_row;
  constant C_CS_TAB : t_cs_tab := (
    --  A: s  e          f    B: e          f    exact: s  e  f
    0 => (0, 1,         0,     0,         2,     0, 0, 2),  -- 00800000 + 80400000
    1 => (0, 1,         0,     1,         2,     1, 0, 2),  -- 00800000 + 80C00000
    2 => (0, 2,         0,     1,         2,     0, 0, 2),  -- 01000000 + 80C00000
    3 => (0, 1,         3,     1,         1,     0, 0, 4),  -- 00FFFFFF + 80800001
    4 => (0, 0,         1,     1,         0,     1, 0, 3),  -- 00000001 + 80800000
    5 => (0, 2,         0,     1,         1,     0, 0, 3),
    6 => (0, C_CS_DEEP, 3,     C_CS_DEEP, 5,     0, 0, 2),
    7 => (0, 1,         1,     1,         0,     0, 0, 1)
  );

  --* Phase C operands: sel = 0 gives A, sel = 1 gives B. Even vectors
  --  feed B negative, so the add DUT cancels; odd vectors feed it
  --  positive, so the sub DUT cancels.
  function f_cs_op(i : natural; sel : natural) return std_logic_vector is
    constant C_R : t_cs_row := C_CS_TAB(i);
    variable v_sb : std_logic;
  begin
    if sel = 0 then
      return f_cs_fld(std_logic'val(2 + C_R(0)), C_R(1), f_cs_frac(C_R(2)));
    end if;
    if i mod 2 = 0 then
      v_sb := '1';
    else
      v_sb := '0';
    end if;
    return f_cs_fld(v_sb, C_R(3), f_cs_frac(C_R(4)));
  end function;

  --* Phase C: exact result of the cancelling DUT
  function f_cs_exact(i : natural) return std_logic_vector is
    constant C_R : t_cs_row := C_CS_TAB(i);
  begin
    return f_cs_fld(std_logic'val(2 + C_R(5)), C_R(6), f_cs_frac(C_R(7)));
  end function;

  type t_slv_w  is array (natural range <>) of std_logic_vector(C_W - 1 downto 0);
  type t_slv_4  is array (natural range <>) of std_logic_vector(3 downto 0);

  --* Special-phase A operands
  signal C_SPEC_A : t_slv_w(0 to C_N_SPEC - 1);
  --* Special-phase B operands
  signal C_SPEC_B : t_slv_w(0 to C_N_SPEC - 1);
  --* Expected error_o per special vector.
  --  bit 0 = NaN-A, bit 1 = NaN-B, bit 2 = inf-A, bit 3 = inf-B.
  --  The inf bits fire on either sign of infinity, the NaN bits on
  --  either sign of NaN.
  signal C_SPEC_E : t_slv_4(0 to C_N_SPEC - 1) := (
    "0001",  -- 0: +NaN + finite -> NaN-A
    "0010",  -- 1: fin  + +NaN   -> NaN-B
    "0100",  -- 2: +inf + finite -> inf-A
    "1000",  -- 3: fin  + +inf   -> inf-B
    "1001",  -- 4: +NaN + +inf   -> NaN-A | inf-B
    "0100",  -- 5: -inf + finite -> inf-A (sign='1' still trips bit 2)
    "1100",  -- 6: +inf + -inf   -> inf-A | inf-B (both inputs are inf,
             --    so both inf flags fire; the result is IEEE NaN but
             --    the module's error_o decodes INPUT classes, not the
             --    output, so no NaN bit fires here)
    "0001",  -- 7: -NaN + finite -> NaN-A (sign='1' trips bit 0)
    "0010",  -- 8: fin  + -NaN   -> NaN-B (sign='1' trips bit 1)
    "1000"   -- 9: fin  + -inf   -> inf-B (sign='1' trips bit 3).
             --    Together with vec 5 / 7 / 8 / 9, the set now
             --    covers sign='1' on every individual error_o bit
             --    (5 -> inf-A, 7 -> NaN-A, 8 -> NaN-B, 9 -> inf-B).
  );

  signal clk_i      : std_logic := '0';
  signal dv_i       : std_logic := '0';
  signal din_a_i    : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal din_b_i    : std_logic_vector(C_W - 1 downto 0) := (others => '0');

  signal dout_add   : std_logic_vector(C_W - 1 downto 0);
  signal dout_sub   : std_logic_vector(C_W - 1 downto 0);
  signal dv_pre_add : std_logic;
  signal dv_pre_sub : std_logic;
  signal dv_add     : std_logic;
  signal dv_sub     : std_logic;
  signal err_add    : std_logic_vector(3 downto 0);
  signal err_sub    : std_logic_vector(3 downto 0);

  signal s_n_errors    : natural := 0;
  signal s_n_checks    : natural := 0;
  signal s_n_inv_err   : natural := 0;  -- dv_pre invariant violations
  signal sim_end       : boolean := false;

  function f_within_1ulp(a, b : std_logic_vector) return boolean is
    variable va, vb, d : unsigned(a'length - 1 downto 0);
  begin
    va := unsigned(a);
    vb := unsigned(b);
    if va > vb then d := va - vb; else d := vb - va; end if;
    return d <= 1;
  end function;

begin

  --* Build the special-phase operand list. The "+" subtraction would
  --  flip B's sign; the error flag is on the original operand though,
  --  so the expected error_o is the same for the add and sub DUTs (the
  --  sub module inverts B's sign for the data path but not for the
  --  error decode).
  C_SPEC_A(0) <= f_nan('0');                                           -- NaN
  C_SPEC_B(0) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));        -- 1.0
  C_SPEC_A(1) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  C_SPEC_B(1) <= f_nan('0');
  C_SPEC_A(2) <= f_inf('0');                                            -- +inf
  C_SPEC_B(2) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  C_SPEC_A(3) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  C_SPEC_B(3) <= f_inf('0');
  C_SPEC_A(4) <= f_nan('0');                                            -- NaN + +inf
  C_SPEC_B(4) <= f_inf('0');
  -- vec 5: -inf in A, normal B. The inf-A flag (bit 2) must fire
  -- regardless of the inf's sign.
  C_SPEC_A(5) <= f_inf('1');
  C_SPEC_B(5) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  -- vec 6: +inf in A, -inf in B. Both inf flags fire (bits 2 + 3).
  -- The IEEE result is NaN but the module's error_o flags INPUTS, not
  -- the output, so no NaN bit is expected.
  C_SPEC_A(6) <= f_inf('0');
  C_SPEC_B(6) <= f_inf('1');
  -- vec 7: -NaN in A, normal B. The NaN-A flag (bit 0) must fire
  -- regardless of the NaN's sign.
  C_SPEC_A(7) <= f_nan('1');
  C_SPEC_B(7) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  -- vec 8: normal A, -NaN in B. The NaN-B flag (bit 1) must fire
  -- regardless of the NaN's sign.
  C_SPEC_A(8) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  C_SPEC_B(8) <= f_nan('1');
  -- vec 9: normal A, -inf in B. The inf-B flag (bit 3) must fire
  -- regardless of the inf's sign. With vec 5/7/8 this completes
  -- the "both signs on every error_o bit" coverage claim.
  C_SPEC_A(9) <= to_slv(to_float(1.0, g_data_exp, g_data_mant));
  C_SPEC_B(9) <= f_inf('1');

  uut_add : entity lm_math_float_lib.lm_math_fpu_sum
    generic map(
      g_data_exp   => g_data_exp,
      g_data_mant  => g_data_mant,
      g_round_mode => g_round_mode,
      g_operation  => 1
    )
    port map(
      clk_i    => clk_i,
      dv_i     => dv_i,
      din_a_i  => din_a_i,
      din_b_i  => din_b_i,
      dout_o   => dout_add,
      dv_pre_o => dv_pre_add,
      dv_o     => dv_add,
      error_o  => err_add
    );

  uut_sub : entity lm_math_float_lib.lm_math_fpu_sum
    generic map(
      g_data_exp   => g_data_exp,
      g_data_mant  => g_data_mant,
      g_round_mode => g_round_mode,
      g_operation  => 0
    )
    port map(
      clk_i    => clk_i,
      dv_i     => dv_i,
      din_a_i  => din_a_i,
      din_b_i  => din_b_i,
      dout_o   => dout_sub,
      dv_pre_o => dv_pre_sub,
      dv_o     => dv_sub,
      error_o  => err_sub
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

  --* Invariant: every cycle in which dv_pre_add was '1' must be
  --  followed by dv_add = '1' on the next clock. Runs continuously
  --  throughout the simulation and catches any drift between the two
  --  outputs.
  proc_dv_pre_invariant : process(clk_i)
    variable v_prev_dv_pre : std_logic := '0';
  begin
    if rising_edge(clk_i) then
      if v_prev_dv_pre = '1' and dv_add /= '1' then
        s_n_inv_err <= s_n_inv_err + 1;
        report "sum: dv_pre_o was '1' but dv_o did not follow on the next clock"
          severity warning;
      end if;
      v_prev_dv_pre := dv_pre_add;
    end if;
  end process;

  proc_stim : process
  begin
    wait for 5 * g_clk_period;
    wait until rising_edge(clk_i);
    dv_i <= '1';
    --   normal vectors
    if C_SP then
      for i in 0 to C_N_NORM - 1 loop
        din_a_i <= to_slv(to_float(C_A(i), g_data_exp, g_data_mant));
        din_b_i <= to_slv(to_float(C_B(i), g_data_exp, g_data_mant));
        wait until rising_edge(clk_i);
      end loop;
    end if;
    --   special bit-pattern vectors
    for i in 0 to C_N_SPEC - 1 loop
      din_a_i <= C_SPEC_A(i);
      din_b_i <= C_SPEC_B(i);
      wait until rising_edge(clk_i);
    end loop;
    --   denormal-arithmetic vectors
    if C_SP then
      for i in 0 to C_N_DENO - 1 loop
        din_a_i <= to_slv(to_float(C_AD(i), g_data_exp, g_data_mant));
        din_b_i <= to_slv(to_float(C_BD(i), g_data_exp, g_data_mant));
        wait until rising_edge(clk_i);
      end loop;
    end if;
    --   leading-zero vectors
    if C_LZ_PHASE then
      for i in 0 to C_N_LZ - 1 loop
        din_a_i <= f_lz_op(i, 0);
        din_b_i <= f_lz_op(i, 1);
        wait until rising_edge(clk_i);
      end loop;
      --   cancellation vectors
      for i in 0 to C_N_CS - 1 loop
        din_a_i <= f_cs_op(i, 0);
        din_b_i <= f_cs_op(i, 1);
        wait until rising_edge(clk_i);
      end loop;
    end if;
    dv_i <= '0';
    wait;
  end process;

  proc_check : process
    variable v_a, v_b           : float(g_data_exp downto -g_data_mant);
    variable v_ref_add, v_ref_sub : float(g_data_exp downto -g_data_mant);
  begin
    wait until dv_add = '1';  -- add and sub have the same latency

    --   ---- normal phase (8/23 only) ----
    for i in 0 to C_N_NORM - 1 loop
      exit when not C_SP;
      v_a       := to_float(C_A(i), g_data_exp, g_data_mant);
      v_b       := to_float(C_B(i), g_data_exp, g_data_mant);
      v_ref_add := v_a + v_b;
      v_ref_sub := v_a - v_b;
      wait for 1 ps;
      if not f_within_1ulp(dout_add, to_slv(v_ref_add)) then
        s_n_errors <= s_n_errors + 1;
        report "sum(add) mismatch on vec " & integer'image(i) severity warning;
      end if;
      if not f_within_1ulp(dout_sub, to_slv(v_ref_sub)) then
        s_n_errors <= s_n_errors + 1;
        report "sum(sub) mismatch on vec " & integer'image(i) severity warning;
      end if;
      if err_add /= "0000" then
        s_n_errors <= s_n_errors + 1;
        report "sum(add) error_o /= 0 on normal vec " & integer'image(i)
          severity warning;
      end if;
      if err_sub /= "0000" then
        s_n_errors <= s_n_errors + 1;
        report "sum(sub) error_o /= 0 on normal vec " & integer'image(i)
          severity warning;
      end if;
      s_n_checks <= s_n_checks + 4;
      wait until rising_edge(clk_i);
    end loop;

    --   ---- special phase: only check error_o (dout is documented as
    --   not IEEE-conformant for NaN/inf inputs -- the module header
    --   tells users to read error_o before using dout in those cases)
    for i in 0 to C_N_SPEC - 1 loop
      wait for 1 ps;
      if err_add /= C_SPEC_E(i) then
        s_n_errors <= s_n_errors + 1;
        report "sum(add) error_o mismatch on special vec " & integer'image(i)
          severity warning;
      end if;
      if err_sub /= C_SPEC_E(i) then
        s_n_errors <= s_n_errors + 1;
        report "sum(sub) error_o mismatch on special vec " & integer'image(i)
          severity warning;
      end if;
      s_n_checks <= s_n_checks + 2;
      wait until rising_edge(clk_i);
    end loop;

    --   ---- denormal phase (8/23 only): check dout (1 ULP vs. float_pkg
    --   reference) and assert error_o = "0000" (denormals are not errors)
    for i in 0 to C_N_DENO - 1 loop
      exit when not C_SP;
      v_a       := to_float(C_AD(i), g_data_exp, g_data_mant);
      v_b       := to_float(C_BD(i), g_data_exp, g_data_mant);
      v_ref_add := v_a + v_b;
      v_ref_sub := v_a - v_b;
      wait for 1 ps;
      if not f_within_1ulp(dout_add, to_slv(v_ref_add)) then
        s_n_errors <= s_n_errors + 1;
        report "sum(add) mismatch on denormal vec " & integer'image(i)
               & " dout=" & to_hstring(dout_add)
               & " ref="  & to_hstring(to_slv(v_ref_add))
          severity warning;
      end if;
      if not f_within_1ulp(dout_sub, to_slv(v_ref_sub)) then
        s_n_errors <= s_n_errors + 1;
        report "sum(sub) mismatch on denormal vec " & integer'image(i)
               & " dout=" & to_hstring(dout_sub)
               & " ref="  & to_hstring(to_slv(v_ref_sub))
          severity warning;
      end if;
      if err_add /= "0000" then
        s_n_errors <= s_n_errors + 1;
        report "sum(add) error_o /= 0 on denormal vec " & integer'image(i)
          severity warning;
      end if;
      if err_sub /= "0000" then
        s_n_errors <= s_n_errors + 1;
        report "sum(sub) error_o /= 0 on denormal vec " & integer'image(i)
          severity warning;
      end if;
      s_n_checks <= s_n_checks + 4;
      wait until rising_edge(clk_i);
    end loop;

    --   ---- leading-zero phase: the cancelling DUT bit-exact, the other
    --   within 1 ULP of float_pkg (only when C_CS_REF), error_o = "0000"
    --   on both
    if C_LZ_PHASE then
      if not C_CS_REF then
        report "leading-zero and cancellation phases: the float_pkg check of the"
             & " non-cancelling DUT is skipped, it needs g_data_mant >= 3 (this run: "
             & integer'image(g_data_exp) & "/" & integer'image(g_data_mant) & ")"
          severity note;
      end if;
      for i in 0 to C_N_LZ - 1 loop
        if C_CS_REF then
          v_a := to_float(f_lz_op(i, 0), g_data_exp, g_data_mant);
          v_b := to_float(f_lz_op(i, 1), g_data_exp, g_data_mant);
          v_ref_add := v_a + v_b;
          v_ref_sub := v_a - v_b;
        end if;
        wait for 1 ps;
        if i mod 2 = 0 then
          if dout_add /= f_lz_exact(i) then
            s_n_errors <= s_n_errors + 1;
            report "sum(add) mismatch on leading-zero vec " & integer'image(i)
                   & " a=" & to_hstring(f_lz_op(i, 0)) & " b=" & to_hstring(f_lz_op(i, 1))
                   & " dout=" & to_hstring(dout_add) & " expected=" & to_hstring(f_lz_exact(i))
              severity warning;
          end if;
          if C_CS_REF and not f_within_1ulp(dout_sub, to_slv(v_ref_sub)) then
            s_n_errors <= s_n_errors + 1;
            report "sum(sub) mismatch on leading-zero vec " & integer'image(i)
                   & " dout=" & to_hstring(dout_sub) & " ref=" & to_hstring(to_slv(v_ref_sub))
              severity warning;
          end if;
        else
          if dout_sub /= f_lz_exact(i) then
            s_n_errors <= s_n_errors + 1;
            report "sum(sub) mismatch on leading-zero vec " & integer'image(i)
                   & " a=" & to_hstring(f_lz_op(i, 0)) & " b=" & to_hstring(f_lz_op(i, 1))
                   & " dout=" & to_hstring(dout_sub) & " expected=" & to_hstring(f_lz_exact(i))
              severity warning;
          end if;
          if C_CS_REF and not f_within_1ulp(dout_add, to_slv(v_ref_add)) then
            s_n_errors <= s_n_errors + 1;
            report "sum(add) mismatch on leading-zero vec " & integer'image(i)
                   & " dout=" & to_hstring(dout_add) & " ref=" & to_hstring(to_slv(v_ref_add))
              severity warning;
          end if;
        end if;
        if err_add /= "0000" or err_sub /= "0000" then
          s_n_errors <= s_n_errors + 1;
          report "sum error_o /= 0 on leading-zero vec " & integer'image(i)
                 & " add=" & to_hstring(err_add) & " sub=" & to_hstring(err_sub)
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 4 when C_CS_REF else s_n_checks + 3;
        wait until rising_edge(clk_i);
      end loop;
      --   ---- cancellation phase: the cancelling DUT bit-exact, the other
      --   within 1 ULP of float_pkg (only when C_CS_REF), error_o = "0000"
      --   on both
      for i in 0 to C_N_CS - 1 loop
        if C_CS_REF then
          v_a := to_float(f_cs_op(i, 0), g_data_exp, g_data_mant);
          v_b := to_float(f_cs_op(i, 1), g_data_exp, g_data_mant);
          v_ref_add := v_a + v_b;
          v_ref_sub := v_a - v_b;
        end if;
        wait for 1 ps;
        if i mod 2 = 0 then
          if dout_add /= f_cs_exact(i) then
            s_n_errors <= s_n_errors + 1;
            report "sum(add) mismatch on cancellation vec " & integer'image(i)
                   & " a=" & to_hstring(f_cs_op(i, 0)) & " b=" & to_hstring(f_cs_op(i, 1))
                   & " dout=" & to_hstring(dout_add) & " expected=" & to_hstring(f_cs_exact(i))
              severity warning;
          end if;
          if C_CS_REF and not f_within_1ulp(dout_sub, to_slv(v_ref_sub)) then
            s_n_errors <= s_n_errors + 1;
            report "sum(sub) mismatch on cancellation vec " & integer'image(i)
                   & " dout=" & to_hstring(dout_sub) & " ref=" & to_hstring(to_slv(v_ref_sub))
              severity warning;
          end if;
        else
          if dout_sub /= f_cs_exact(i) then
            s_n_errors <= s_n_errors + 1;
            report "sum(sub) mismatch on cancellation vec " & integer'image(i)
                   & " a=" & to_hstring(f_cs_op(i, 0)) & " b=" & to_hstring(f_cs_op(i, 1))
                   & " dout=" & to_hstring(dout_sub) & " expected=" & to_hstring(f_cs_exact(i))
              severity warning;
          end if;
          if C_CS_REF and not f_within_1ulp(dout_add, to_slv(v_ref_add)) then
            s_n_errors <= s_n_errors + 1;
            report "sum(add) mismatch on cancellation vec " & integer'image(i)
                   & " dout=" & to_hstring(dout_add) & " ref=" & to_hstring(to_slv(v_ref_add))
              severity warning;
          end if;
        end if;
        if err_add /= "0000" or err_sub /= "0000" then
          s_n_errors <= s_n_errors + 1;
          report "sum error_o /= 0 on cancellation vec " & integer'image(i)
                 & " add=" & to_hstring(err_add) & " sub=" & to_hstring(err_sub)
            severity warning;
        end if;
        s_n_checks <= s_n_checks + 4 when C_CS_REF else s_n_checks + 3;
        wait until rising_edge(clk_i);
      end loop;
    else
      report "leading-zero and cancellation phases skipped: it needs g_data_exp >= 3 and"
           & " g_data_mant >= 2 (this run: " & integer'image(g_data_exp)
           & "/" & integer'image(g_data_mant) & ")"
        severity note;
    end if;

    wait for 5 * g_clk_period;
    assert s_n_errors = 0 and s_n_inv_err = 0
      report "TEST FAILED: " & integer'image(s_n_errors + s_n_inv_err)
             & " errors (" & integer'image(s_n_inv_err)
             & " dv_pre/dv_o invariant violations) / "
             & integer'image(s_n_checks) & " comparisons"
      severity failure;
    report "TEST PASSED: " & integer'image(s_n_checks) & " checks OK"
      severity note;
    sim_end <= true;
    wait;
  end process;

end tb;
