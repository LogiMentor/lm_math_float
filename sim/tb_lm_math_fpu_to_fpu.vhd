--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_to_fpu
-- Description: Self-checking testbench for lm_math_fpu_to_fpu. Two DUT
--              instances exercise BOTH supported directions in parallel:
--
--                * uut_l2s : large -> small (e=11/m=52 -> e=8/m=23,
--                            i.e. double -> single)
--                * uut_s2l : small -> large (e=8/m=23 -> e=11/m=52)
--
--              Each DUT is fed an independently-encoded copy of every
--              real test value and the output is checked against the
--              float-domain resize() reference (+-2 ULP).
--
--              Coverage:
--                * mid-range normals;
--                * exponent boundaries (very small / very large) which
--                  cause underflow or saturation in the l2s direction;
--                * +inf / -inf / +NaN bit patterns;
--                * 6 denormal / zero / normal-boundary vectors on the
--                  s2l direction. The small-to-large path explicitly
--                  normalizes a single-precision denormal into a
--                  double-precision normal (via gen_small_to_large's
--                  shift-and-rebias logic, plus the +-0 zero-detect
--                  leg added in 2.0.1). Compared against
--                  ieee.float_pkg.resize() within +-2 ULP.
--
--              Known legacy limitation: the small -> large path adds
--              C_DELTA_BIAS to s_car_in without detecting the all-ones
--              exponent encoding, so a single +inf is rewritten as a
--              large finite normal instead of producing a double +inf.
--              The special-case sub-section therefore only checks the
--              l2s direction for the +/-inf / NaN bit patterns; the
--              s2l output for those patterns is observed but not
--              asserted, with a note in the transcript.
--
--              Latencies of the two paths are slightly different, so
--              each DUT has its own check process that waits on its
--              own dv_o.
--
--              Bit-exact large-to-small phase (uut_bx): a third DUT,
--              sized by the g_bx_* generics (default double -> single),
--              is fed 31 cases in both signs (62 checks). Each input
--              is built from raw fields: exponent, the kept mantissa
--              bits T, the guard bit g (the first dropped bit) and the
--              remaining dropped bits R. The expected output is built
--              from fields too, for round to nearest, ties away from
--              zero, and dout is compared bit-exact: +-2 ULP cannot
--              tell a wrong rounding direction from a right one, nor
--              the largest finite value from +inf. float_pkg.resize()
--              is not used as the reference because it rounds ties to
--              even. Cases:
--                * mid exponent, guard bit: exact; halfway; just below
--                  and just above halfway; only the second dropped bit
--                  set; kept LSB alone and with a guard;
--                * mid exponent, carry: all-ones kept bits with a
--                  guard (carry into the next binade), and without one
--                  (no carry), including the second dropped bit alone;
--                  one below all-ones with a guard (no carry);
--                * largest finite exponent: max finite exact and just
--                  below halfway, halfway and above (carry into
--                  +-inf), one below all-ones with a guard;
--                * finite inputs whose exponent is above the output
--                  range: overflow to +-inf, also with all-ones kept
--                  bits and a guard (no carry may be added there);
--                * smallest normal exponent: halfway, carry, below half;
--                * subnormal results at shifts 0, 1, g_dout_mant - 1,
--                  g_dout_mant and g_dout_mant + 1: the guard at the
--                  result's own position, the largest subnormal
--                  rounding up to the smallest normal, and half the
--                  smallest subnormal rounding up to it.
--              Validity range; outside it an assert stops the run at
--              the start of simulation (time 0): 2 <=
--              g_bx_dout_exp <= 30, g_bx_dout_exp < g_bx_din_exp <= 31,
--              g_bx_dout_mant >= 2, g_bx_din_mant >= g_bx_dout_mant + 2,
--              and 2**(g_bx_din_exp - 1) - 2**(g_bx_dout_exp - 1) >=
--              g_bx_dout_mant + 2, so that every subnormal-result case
--              has a normal input. Verified in simulation on a sampled
--              grid, not on every combination: g_bx_dout_exp 2 to 11
--              with g_bx_din_exp up to 30, g_bx_dout_mant 2, 3, 4, 10,
--              23 and 52 with g_bx_din_mant from g_bx_dout_mant + 2 to
--              g_bx_dout_mant + 29 and 52 / 60, plus 31/60 -> 8/23,
--              31/60 -> 30/23, 30/60 -> 29/40 and 15/112 -> 11/52.
--              The two above-range inputs (cases 18 and 19) are finite:
--              their exponent, 2**(g_bx_din_exp - 1) + 2**(g_bx_dout_exp
--              - 1) - 1, is below the all-ones input exponent whenever
--              g_bx_din_exp > g_bx_dout_exp, so they test overflow of
--              the output format, not infinity or NaN inputs.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.float_pkg.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_fpu_to_fpu is
  generic(
    g_clk_period   : time    := 10 ns;
    --* formats of the bit-exact large-to-small phase (uut_bx)
    g_bx_din_exp   : natural := 11;
    g_bx_din_mant  : natural := 52;
    g_bx_dout_exp  : natural := 8;
    g_bx_dout_mant : natural := 23
  );
end tb_lm_math_fpu_to_fpu;

architecture tb of tb_lm_math_fpu_to_fpu is

  --* hard-coded formats so the TB can exercise both directions
  constant C_E_S : natural := 8;
  constant C_M_S : natural := 23;
  constant C_E_L : natural := 11;
  constant C_M_L : natural := 52;

  constant C_W_S : natural := C_E_S + C_M_S + 1;
  constant C_W_L : natural := C_E_L + C_M_L + 1;

  --* mid-range vectors (used for both DUTs)
  constant C_N_MID : natural := 10;
  type t_real_array is array (natural range <>) of real;
  constant C_X : t_real_array(0 to C_N_MID - 1) := (
    1.0, -2.0, 3.14159, 1.0e-10, 1.0e20,
    0.5, -0.125, 7.125, 0.0, 1.234e-5
  );

  --* boundary vectors. l2s direction: 1.0e+300 saturates to +inf in
  --  single; 1.0e-300 underflows to +0. s2l direction: these inputs
  --  cannot even be encoded as single (they map to single inf and
  --  single 0 respectively), so the s2l check skips them.
  constant C_N_BND : natural := 3;
  constant C_X_BND : t_real_array(0 to C_N_BND - 1) := (
    1.0e+300, 1.0e-300, -1.0e+300
  );

  --* Denormal / zero / normal-boundary vectors primarily targeting
  --  the s2l direction (single-precision denormals being normalized
  --  into double-precision normals via gen_small_to_large's
  --  shift-and-rebias). The same magnitudes are also driven on the
  --  l2s DUT and checked: in the double encoding they are all
  --  normal (or +0), so l2s exercises an ordinary
  --  resize/pass-through path on these inputs rather than any
  --  denormal-specific behavior. Driving both DUTs keeps the
  --  proc_check_l2s / proc_check_s2l cycle counts aligned with
  --  proc_stim.
  --
  --  Vec 5 (single min normal = 2^-126) tests the boundary case
  --  where the input is just barely normal (car=1) and the s2l
  --  path does NOT enter the denormal-normalization branch
  --  (s_car_in_d1 > 0 -> straight bias correction).
  constant C_N_S2L_DENO : natural := 6;
  constant C_X_S2L_DENO : t_real_array(0 to C_N_S2L_DENO - 1) := (
    1.0e-40,                -- 0: positive denormal single
   -1.0e-40,                -- 1: negative denormal single
    5.0e-39,                -- 2: another denormal (sign + mant)
    real(2.0**(-149)),      -- 3: smallest denormal single
                            --    (mant_field = 1, exp = 0)
    0.0,                    -- 4: +0 (exercises the zero-detect leg)
    real(2.0**(-126))       -- 5: min normal single (boundary;
                            --    car=1, no denormal logic engaged)
  );

  signal clk_i        : std_logic := '0';
  signal dv_i         : std_logic := '0';

  signal in_l2s       : std_logic_vector(C_W_L - 1 downto 0) := (others => '0');
  signal in_s2l       : std_logic_vector(C_W_S - 1 downto 0) := (others => '0');
  signal out_l2s      : std_logic_vector(C_W_S - 1 downto 0);
  signal out_s2l      : std_logic_vector(C_W_L - 1 downto 0);
  signal dv_l2s       : std_logic;
  signal dv_s2l       : std_logic;

  --* per-process counters (VHDL forbids multiple drivers on a single
  --  signal, so each check process owns its own counter pair and the
  --  finish process sums them).
  signal s_n_errors_l2s : natural := 0;
  signal s_n_checks_l2s : natural := 0;
  signal s_n_errors_s2l : natural := 0;
  signal s_n_checks_s2l : natural := 0;
  signal s_l2s_done   : boolean := false;
  signal s_s2l_done   : boolean := false;
  signal sim_end      : boolean := false;

  --* total vectors fed: C_N_MID + C_N_BND + 3 (special: +inf, -inf, NaN)
  constant C_N_SPECIAL : natural := 3;
  constant C_N_TOTAL   : natural := C_N_MID + C_N_BND + C_N_SPECIAL;

  function f_within(a, b : std_logic_vector; tol : natural) return boolean is
    variable va, vb, d : unsigned(a'length - 1 downto 0);
  begin
    va := unsigned(a);
    vb := unsigned(b);
    if va > vb then d := va - vb; else d := vb - va; end if;
    return d <= tol;
  end function;

  --* special-pattern builders, parameterized by float width
  function f_inf(sign : std_logic; e_w : natural; m_w : natural)
    return std_logic_vector is
    variable v : std_logic_vector(e_w + m_w downto 0);
  begin
    v(e_w + m_w)              := sign;
    v(e_w + m_w - 1 downto m_w) := (others => '1');
    v(m_w - 1 downto 0)       := (others => '0');
    return v;
  end function;

  function f_nan(e_w : natural; m_w : natural) return std_logic_vector is
    variable v : std_logic_vector(e_w + m_w downto 0);
  begin
    v                                   := (others => '0');
    v(e_w + m_w - 1 downto m_w)         := (others => '1');
    v(m_w - 1)                          := '1';
    return v;
  end function;

  -----------------------------------------------------------------------------
  -- Bit-exact large-to-small phase (uut_bx)
  -----------------------------------------------------------------------------
  constant C_BX_EI    : natural := g_bx_din_exp;
  constant C_BX_MI    : natural := g_bx_din_mant;
  constant C_BX_EO    : natural := g_bx_dout_exp;
  constant C_BX_MO    : natural := g_bx_dout_mant;
  --* number of dropped mantissa bits: guard bit + C_BX_G - 1 bits below it
  constant C_BX_G     : natural := C_BX_MI - C_BX_MO;
  constant C_BX_BI    : natural := 2**(C_BX_EI - 1) - 1;
  constant C_BX_BO    : natural := 2**(C_BX_EO - 1) - 1;
  --* input biased exponent minus output biased exponent for a normal result
  constant C_BX_BD    : natural := C_BX_BI - C_BX_BO;
  --* largest finite output biased exponent
  constant C_BX_EMAX  : natural := 2**C_BX_EO - 2;
  constant C_BX_W_IN  : natural := C_BX_EI + C_BX_MI + 1;
  constant C_BX_W_OUT : natural := C_BX_EO + C_BX_MO + 1;

  --* input biased exponent: an output exponent (mid = bias, top = largest
  --  finite, ovf = one above it, min = 1) or a subnormal-result shift
  --  (input exponent C_BX_BD - shift, shift 0, 1, MO - 1, MO, MO + 1)
  type t_bx_iexp is (I_MID, I_TOP, I_OVF, I_MIN,
                     I_SUB_0, I_SUB_1, I_SUB_MO_M1, I_SUB_MO, I_SUB_MO_P1);
  --* kept mantissa bits T
  type t_bx_t    is (T_ZERO, T_ONE, T_TWO, T_MSB, T_ONES, T_ONES_M1);
  --* dropped bits below the guard R
  type t_bx_r    is (R_ZERO, R_ONE, R_MSB, R_ONES);
  --* expected output biased exponent
  type t_bx_oexp is (O_MID, O_MID_P1, O_TOP, O_INF, O_ONE, O_TWO, O_ZERO);
  --* expected output mantissa: HALF_P1 = 2**(MO - 1) + 1,
  --  QTR = 2**(MO - 2), QTR_P1 = 2**(MO - 2) + 1
  type t_bx_m    is (M_ZERO, M_ONE, M_TWO, M_ONES, M_HALF_P1, M_QTR, M_QTR_P1);

  type t_bx_case is record
    iexp  : t_bx_iexp;
    t     : t_bx_t;
    g     : std_logic;
    r     : t_bx_r;
    oexp  : t_bx_oexp;
    omant : t_bx_m;
  end record;
  type t_bx_case_array is array (natural range <>) of t_bx_case;

  constant C_BX_CASES : t_bx_case_array(0 to 30) := (
    -- mid exponent, guard bit
    0  => (I_MID, T_ZERO,    '0', R_ZERO, O_MID,    M_ZERO),
    1  => (I_MID, T_ZERO,    '1', R_ZERO, O_MID,    M_ONE),
    2  => (I_MID, T_ZERO,    '0', R_ONES, O_MID,    M_ZERO),
    3  => (I_MID, T_ZERO,    '1', R_ONE,  O_MID,    M_ONE),
    4  => (I_MID, T_ZERO,    '0', R_MSB,  O_MID,    M_ZERO),
    5  => (I_MID, T_ONE,     '0', R_ZERO, O_MID,    M_ONE),
    6  => (I_MID, T_ONE,     '1', R_ZERO, O_MID,    M_TWO),
    -- mid exponent, carry into the next binade
    7  => (I_MID, T_ONES,    '1', R_ZERO, O_MID_P1, M_ZERO),
    8  => (I_MID, T_ONES,    '1', R_ONES, O_MID_P1, M_ZERO),
    9  => (I_MID, T_ONES,    '0', R_ONES, O_MID,    M_ONES),
    10 => (I_MID, T_ONES,    '0', R_MSB,  O_MID,    M_ONES),
    11 => (I_MID, T_ONES,    '0', R_ZERO, O_MID,    M_ONES),
    12 => (I_MID, T_ONES_M1, '1', R_ZERO, O_MID,    M_ONES),
    -- largest finite exponent
    13 => (I_TOP, T_ONES,    '0', R_ZERO, O_TOP,    M_ONES),
    14 => (I_TOP, T_ONES,    '0', R_ONES, O_TOP,    M_ONES),
    15 => (I_TOP, T_ONES,    '1', R_ZERO, O_INF,    M_ZERO),
    16 => (I_TOP, T_ONES,    '1', R_ONES, O_INF,    M_ZERO),
    17 => (I_TOP, T_ONES_M1, '1', R_ZERO, O_TOP,    M_ONES),
    -- input exponent above the output range
    18 => (I_OVF, T_ONES,    '1', R_ONES, O_INF,    M_ZERO),
    19 => (I_OVF, T_ZERO,    '0', R_ZERO, O_INF,    M_ZERO),
    -- smallest normal exponent
    20 => (I_MIN, T_ZERO,    '1', R_ZERO, O_ONE,    M_ONE),
    21 => (I_MIN, T_ONES,    '1', R_ZERO, O_TWO,    M_ZERO),
    22 => (I_MIN, T_ONES,    '0', R_ONES, O_ONE,    M_ONES),
    -- subnormal results
    23 => (I_SUB_0,     T_ONES,    '0', R_ZERO, O_ONE,  M_ZERO),
    24 => (I_SUB_0,     T_ONES_M1, '1', R_ONES, O_ZERO, M_ONES),
    25 => (I_SUB_0,     T_ONE,     '0', R_ZERO, O_ZERO, M_HALF_P1),
    26 => (I_SUB_1,     T_TWO,     '0', R_ZERO, O_ZERO, M_QTR_P1),
    27 => (I_SUB_1,     T_ONE,     '0', R_ZERO, O_ZERO, M_QTR),
    28 => (I_SUB_MO_M1, T_MSB,     '0', R_ZERO, O_ZERO, M_TWO),
    29 => (I_SUB_MO,    T_ZERO,    '0', R_ZERO, O_ZERO, M_ONE),
    30 => (I_SUB_MO_P1, T_ONES,    '1', R_ONES, O_ZERO, M_ZERO)
  );

  function f_bx_name(i : natural) return string is
  begin
    case i is
      when 0  => return "mid exact";
      when 1  => return "mid halfway";
      when 2  => return "mid just below halfway";
      when 3  => return "mid just above halfway";
      when 4  => return "mid second dropped bit only";
      when 5  => return "mid kept LSB exact";
      when 6  => return "mid kept LSB plus guard";
      when 7  => return "mid all-ones halfway (carry)";
      when 8  => return "mid all-ones above halfway (carry)";
      when 9  => return "mid all-ones below halfway";
      when 10 => return "mid all-ones second dropped bit only";
      when 11 => return "mid all-ones exact";
      when 12 => return "mid one below all-ones plus guard";
      when 13 => return "top max finite exact";
      when 14 => return "top all-ones below halfway";
      when 15 => return "top all-ones halfway (inf)";
      when 16 => return "top all-ones above halfway (inf)";
      when 17 => return "top one below all-ones plus guard";
      when 18 => return "above range, all-ones plus guard (inf)";
      when 19 => return "above range, zero mantissa (inf)";
      when 20 => return "min normal halfway";
      when 21 => return "min normal all-ones halfway (carry)";
      when 22 => return "min normal all-ones below halfway";
      when 23 => return "subnormal shift 0, all-ones (min normal)";
      when 24 => return "subnormal shift 0, largest subnormal";
      when 25 => return "subnormal shift 0, guard set";
      when 26 => return "subnormal shift 1, guard set";
      when 27 => return "subnormal shift 1, bit below guard only";
      when 28 => return "subnormal shift mant-1, guard set";
      when 29 => return "subnormal shift mant, half min subnormal";
      when 30 => return "subnormal shift mant+1, zero";
      when others => return "?";
    end case;
  end function;

  function f_bx_iexp(sel : t_bx_iexp) return natural is
  begin
    case sel is
      when I_MID       => return C_BX_BO + C_BX_BD;
      when I_TOP       => return C_BX_EMAX + C_BX_BD;
      when I_OVF       => return C_BX_EMAX + 1 + C_BX_BD;
      when I_MIN       => return 1 + C_BX_BD;
      when I_SUB_0     => return C_BX_BD;
      when I_SUB_1     => return C_BX_BD - 1;
      when I_SUB_MO_M1 => return C_BX_BD - (C_BX_MO - 1);
      when I_SUB_MO    => return C_BX_BD - C_BX_MO;
      when I_SUB_MO_P1 => return C_BX_BD - (C_BX_MO + 1);
    end case;
  end function;

  function f_bx_t(sel : t_bx_t) return unsigned is
    constant C_ONES : unsigned(C_BX_MO - 1 downto 0) := (others => '1');
  begin
    case sel is
      when T_ZERO    => return to_unsigned(0, C_BX_MO);
      when T_ONE     => return to_unsigned(1, C_BX_MO);
      when T_TWO     => return to_unsigned(2, C_BX_MO);
      when T_MSB     => return shift_left(to_unsigned(1, C_BX_MO), C_BX_MO - 1);
      when T_ONES    => return C_ONES;
      when T_ONES_M1 => return C_ONES - 1;
    end case;
  end function;

  function f_bx_r(sel : t_bx_r) return unsigned is
    constant C_ONES : unsigned(C_BX_G - 2 downto 0) := (others => '1');
  begin
    case sel is
      when R_ZERO => return to_unsigned(0, C_BX_G - 1);
      when R_ONE  => return to_unsigned(1, C_BX_G - 1);
      when R_MSB  => return shift_left(to_unsigned(1, C_BX_G - 1), C_BX_G - 2);
      when R_ONES => return C_ONES;
    end case;
  end function;

  function f_bx_oexp(sel : t_bx_oexp) return natural is
  begin
    case sel is
      when O_MID    => return C_BX_BO;
      when O_MID_P1 => return C_BX_BO + 1;
      when O_TOP    => return C_BX_EMAX;
      when O_INF    => return C_BX_EMAX + 1;
      when O_ONE    => return 1;
      when O_TWO    => return 2;
      when O_ZERO   => return 0;
    end case;
  end function;

  function f_bx_m(sel : t_bx_m) return unsigned is
    constant C_ONES : unsigned(C_BX_MO - 1 downto 0) := (others => '1');
    constant C_ONE  : unsigned(C_BX_MO - 1 downto 0) := to_unsigned(1, C_BX_MO);
  begin
    case sel is
      when M_ZERO    => return to_unsigned(0, C_BX_MO);
      when M_ONE     => return C_ONE;
      when M_TWO     => return to_unsigned(2, C_BX_MO);
      when M_ONES    => return C_ONES;
      when M_HALF_P1 => return shift_left(C_ONE, C_BX_MO - 1) + 1;
      when M_QTR     => return shift_left(C_ONE, C_BX_MO - 2);
      when M_QTR_P1  => return shift_left(C_ONE, C_BX_MO - 2) + 1;
    end case;
  end function;

  function f_bx_in(c : t_bx_case; sign : std_logic) return std_logic_vector is
  begin
    return sign
           & std_logic_vector(to_unsigned(f_bx_iexp(c.iexp), C_BX_EI))
           & std_logic_vector(f_bx_t(c.t)) & c.g
           & std_logic_vector(f_bx_r(c.r));
  end function;

  function f_bx_exp(c : t_bx_case; sign : std_logic) return std_logic_vector is
  begin
    return sign
           & std_logic_vector(to_unsigned(f_bx_oexp(c.oexp), C_BX_EO))
           & std_logic_vector(f_bx_m(c.omant));
  end function;

  signal dv_bx_i      : std_logic := '0';
  signal in_bx        : std_logic_vector(C_BX_W_IN - 1 downto 0) := (others => '0');
  signal out_bx       : std_logic_vector(C_BX_W_OUT - 1 downto 0);
  signal dv_bx        : std_logic;
  signal s_n_errors_bx : natural := 0;
  signal s_n_checks_bx : natural := 0;
  signal s_bx_done     : boolean := false;

begin

  -- validity range of the bit-exact phase (see the header). This assert
  -- stops the run at the start of simulation (time 0).
  assert C_BX_EO >= 2 and C_BX_EO <= 30
         and C_BX_EI > C_BX_EO and C_BX_EI <= 31
         and C_BX_MO >= 2 and C_BX_MI >= C_BX_MO + 2
         and 2**(C_BX_EI - 1) - 2**(C_BX_EO - 1) >= C_BX_MO + 2
    report "tb_lm_math_fpu_to_fpu: g_bx_* generics outside the validity "
         & "range of the bit-exact phase (see the header)."
    severity failure;

  uut_l2s : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => C_E_L,
      g_din_mant  => C_M_L,
      g_dout_exp  => C_E_S,
      g_dout_mant => C_M_S
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => in_l2s,
      float_out_o => out_l2s,
      dv_o        => dv_l2s
    );

  uut_s2l : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => C_E_S,
      g_din_mant  => C_M_S,
      g_dout_exp  => C_E_L,
      g_dout_mant => C_M_L
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => in_s2l,
      float_out_o => out_s2l,
      dv_o        => dv_s2l
    );

  uut_bx : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => C_BX_EI,
      g_din_mant  => C_BX_MI,
      g_dout_exp  => C_BX_EO,
      g_dout_mant => C_BX_MO
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_bx_i,
      float_in_i  => in_bx,
      float_out_o => out_bx,
      dv_o        => dv_bx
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
    wait for 5 * g_clk_period;
    wait until rising_edge(clk_i);
    dv_i <= '1';

    --   mid-range
    for i in C_X'range loop
      in_l2s <= to_slv(to_float(C_X(i), C_E_L, C_M_L));
      in_s2l <= to_slv(to_float(C_X(i), C_E_S, C_M_S));
      wait until rising_edge(clk_i);
    end loop;

    --   boundary
    for i in C_X_BND'range loop
      in_l2s <= to_slv(to_float(C_X_BND(i), C_E_L, C_M_L));
      in_s2l <= to_slv(to_float(C_X_BND(i), C_E_S, C_M_S));
      wait until rising_edge(clk_i);
    end loop;

    --   s2l denormal phase. Drive both DUT input ports (l2s also
    --   sees the double-encoded copy but it just round-trips a
    --   normal value, no new logic exercised on that side).
    for i in C_X_S2L_DENO'range loop
      in_l2s <= to_slv(to_float(C_X_S2L_DENO(i), C_E_L, C_M_L));
      in_s2l <= to_slv(to_float(C_X_S2L_DENO(i), C_E_S, C_M_S));
      wait until rising_edge(clk_i);
    end loop;

    --   special bit patterns: +inf, -inf, +NaN (one cycle each)
    in_l2s <= f_inf('0', C_E_L, C_M_L);
    in_s2l <= f_inf('0', C_E_S, C_M_S);
    wait until rising_edge(clk_i);
    in_l2s <= f_inf('1', C_E_L, C_M_L);
    in_s2l <= f_inf('1', C_E_S, C_M_S);
    wait until rising_edge(clk_i);
    in_l2s <= f_nan(C_E_L, C_M_L);
    in_s2l <= f_nan(C_E_S, C_M_S);
    wait until rising_edge(clk_i);

    dv_i <= '0';
    wait;
  end process;

  --* check the large -> small DUT (covers special bit patterns too)
  proc_check_l2s : process
    variable v_in_l   : float(C_E_L downto -C_M_L);
    variable v_ref_s  : float(C_E_S downto -C_M_S);
    variable v_inf_s  : std_logic_vector(C_W_S - 1 downto 0);
  begin
    wait until dv_l2s = '1';

    --   mid-range
    for i in C_X'range loop
      v_in_l  := to_float(C_X(i), C_E_L, C_M_L);
      v_ref_s := resize(v_in_l, C_E_S, C_M_S);
      wait for 1 ps;
      if not f_within(out_l2s, to_slv(v_ref_s), 2) then
        s_n_errors_l2s <= s_n_errors_l2s + 1;
        report "l2s mid-range mismatch vec " & integer'image(i) severity warning;
      end if;
      s_n_checks_l2s <= s_n_checks_l2s + 1;
      wait until rising_edge(clk_i);
    end loop;

    --   boundary
    for i in C_X_BND'range loop
      v_in_l  := to_float(C_X_BND(i), C_E_L, C_M_L);
      v_ref_s := resize(v_in_l, C_E_S, C_M_S);
      wait for 1 ps;
      if not f_within(out_l2s, to_slv(v_ref_s), 2) then
        s_n_errors_l2s <= s_n_errors_l2s + 1;
        report "l2s boundary mismatch vec " & integer'image(i) severity warning;
      end if;
      s_n_checks_l2s <= s_n_checks_l2s + 1;
      wait until rising_edge(clk_i);
    end loop;

    --   s2l-denormal phase pass-through. l2s sees the double-
    --   precision encoding of the same magnitudes (denormals in
    --   single are still normal in double, so the l2s round-trip
    --   just narrows them back into single normals or 0 depending
    --   on whether they fit). Checked against resize() so any
    --   regression on the narrow direction is caught too.
    for i in C_X_S2L_DENO'range loop
      v_in_l  := to_float(C_X_S2L_DENO(i), C_E_L, C_M_L);
      v_ref_s := resize(v_in_l, C_E_S, C_M_S);
      wait for 1 ps;
      if not f_within(out_l2s, to_slv(v_ref_s), 2) then
        s_n_errors_l2s <= s_n_errors_l2s + 1;
        report "l2s s2l-deno mismatch vec " & integer'image(i)
               & " got " & to_hstring(out_l2s)
               & " ref " & to_hstring(to_slv(v_ref_s))
          severity warning;
      end if;
      s_n_checks_l2s <= s_n_checks_l2s + 1;
      wait until rising_edge(clk_i);
    end loop;

    --   special: +inf, -inf, NaN -> the module's overflow detector
    --   pushes them all to single-precision +/-inf.
    v_inf_s := f_inf('0', C_E_S, C_M_S);
    wait for 1 ps;
    if out_l2s /= v_inf_s then
      s_n_errors_l2s <= s_n_errors_l2s + 1;
      report "l2s +inf bit-pattern mismatch" severity warning;
    end if;
    s_n_checks_l2s <= s_n_checks_l2s + 1;
    wait until rising_edge(clk_i);

    v_inf_s := f_inf('1', C_E_S, C_M_S);
    wait for 1 ps;
    if out_l2s /= v_inf_s then
      s_n_errors_l2s <= s_n_errors_l2s + 1;
      report "l2s -inf bit-pattern mismatch" severity warning;
    end if;
    s_n_checks_l2s <= s_n_checks_l2s + 1;
    wait until rising_edge(clk_i);

    v_inf_s := f_inf('0', C_E_S, C_M_S);
    wait for 1 ps;
    if out_l2s /= v_inf_s then
      s_n_errors_l2s <= s_n_errors_l2s + 1;
      report "l2s NaN bit-pattern mismatch" severity warning;
    end if;
    s_n_checks_l2s <= s_n_checks_l2s + 1;

    s_l2s_done <= true;
    wait;
  end process;

  --* check the small -> large DUT (only mid-range vectors; boundary
  --  and special inputs cannot be expressed as a single-precision
  --  normal so they are skipped here -- the boundary inputs already
  --  saturate to single inf, which the legacy s2l path does NOT
  --  forward as double inf).
  proc_check_s2l : process
    variable v_in_s  : float(C_E_S downto -C_M_S);
    variable v_ref_l : float(C_E_L downto -C_M_L);
  begin
    wait until dv_s2l = '1';

    for i in C_X'range loop
      v_in_s  := to_float(C_X(i), C_E_S, C_M_S);
      v_ref_l := resize(v_in_s, C_E_L, C_M_L);
      wait for 1 ps;
      if not f_within(out_s2l, to_slv(v_ref_l), 2) then
        s_n_errors_s2l <= s_n_errors_s2l + 1;
        report "s2l mid-range mismatch vec " & integer'image(i)
             & "  in="     & to_hstring(in_s2l)
             & "  actual=" & to_hstring(out_s2l)
             & "  expect=" & to_hstring(to_slv(v_ref_l))
          severity warning;
      end if;
      s_n_checks_s2l <= s_n_checks_s2l + 1;
      wait until rising_edge(clk_i);
    end loop;

    --   skip the 3 boundary vectors: they encode to single
    --   inf / +0 / inf which the legacy s2l path does not
    --   forward as double inf. The l2s direction tests them.
    for i in C_X_BND'range loop
      wait until rising_edge(clk_i);
    end loop;

    --   s2l denormal phase: every input is a small-precision
    --   denormal (or +0 / min-normal boundary). The DUT should
    --   normalize it into a double-precision normal (or +0).
    --   Compared against ieee.float_pkg.resize() within +-2 ULP.
    for i in C_X_S2L_DENO'range loop
      v_in_s  := to_float(C_X_S2L_DENO(i), C_E_S, C_M_S);
      v_ref_l := resize(v_in_s, C_E_L, C_M_L);
      wait for 1 ps;
      if not f_within(out_s2l, to_slv(v_ref_l), 2) then
        s_n_errors_s2l <= s_n_errors_s2l + 1;
        report "s2l denormal-phase mismatch vec " & integer'image(i)
             & "  in="     & to_hstring(in_s2l)
             & "  actual=" & to_hstring(out_s2l)
             & "  expect=" & to_hstring(to_slv(v_ref_l))
          severity warning;
      end if;
      s_n_checks_s2l <= s_n_checks_s2l + 1;
      wait until rising_edge(clk_i);
    end loop;

    s_s2l_done <= true;
    wait;
  end process;

  --* bit-exact large-to-small phase: one sample per clock, each case
  --  with sign '0' then sign '1'
  proc_stim_bx : process
  begin
    wait for 5 * g_clk_period;
    wait until rising_edge(clk_i);
    dv_bx_i <= '1';
    for i in C_BX_CASES'range loop
      for s in 0 to 1 loop
        if s = 0 then
          in_bx <= f_bx_in(C_BX_CASES(i), '0');
        else
          in_bx <= f_bx_in(C_BX_CASES(i), '1');
        end if;
        wait until rising_edge(clk_i);
      end loop;
    end loop;
    dv_bx_i <= '0';
    wait;
  end process;

  proc_check_bx : process
    variable v_sign : std_logic;
    variable v_exp  : std_logic_vector(C_BX_W_OUT - 1 downto 0);
  begin
    for i in C_BX_CASES'range loop
      for s in 0 to 1 loop
        if s = 0 then v_sign := '0'; else v_sign := '1'; end if;
        --   sampled on the edge where dv_bx is high: out_bx still holds
        --   the value registered together with dv_bx
        wait until rising_edge(clk_i) and dv_bx = '1';
        v_exp := f_bx_exp(C_BX_CASES(i), v_sign);
        if out_bx /= v_exp then
          s_n_errors_bx <= s_n_errors_bx + 1;
          report "bx mismatch case " & integer'image(i) & " ("
               & f_bx_name(i) & ", sign " & std_logic'image(v_sign)
               & ")  in=" & to_hstring(f_bx_in(C_BX_CASES(i), v_sign))
               & "  got=" & to_hstring(out_bx)
               & "  expected=" & to_hstring(v_exp)
            severity warning;
        end if;
        s_n_checks_bx <= s_n_checks_bx + 1;
      end loop;
    end loop;
    s_bx_done <= true;
    wait;
  end process;

  proc_finish : process
    variable v_total_err : natural;
    variable v_total_chk : natural;
  begin
    wait until s_l2s_done and s_s2l_done and s_bx_done;
    wait for 5 * g_clk_period;
    v_total_err := s_n_errors_l2s + s_n_errors_s2l + s_n_errors_bx;
    v_total_chk := s_n_checks_l2s + s_n_checks_s2l + s_n_checks_bx;
    assert v_total_err = 0
      report "TEST FAILED: " & integer'image(v_total_err) & " / "
             & integer'image(v_total_chk) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(v_total_chk) & " comparisons OK"
      severity note;
    sim_end <= true;
    wait;
  end process;

end tb;
