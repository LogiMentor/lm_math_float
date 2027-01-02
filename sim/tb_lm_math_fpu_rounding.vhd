--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_rounding
-- Description: Self-checking testbench for lm_math_fpu_rounding. Five DUT
--              instances run in parallel, one per rounding mode
--              (C_LM_FLOAT_ROUND_EVEN, C_LM_FLOAT_ROUND_AWAY,
--              C_LM_FLOAT_CEIL, C_LM_FLOAT_FLOOR, C_LM_FLOAT_TRUNC_ZERO),
--              and all receive the same (sign, car, fraction & G & R,
--              sticky) input on every cycle.
--
--              Timing: a scoreboard of depth f_lm_fpu_rounding_latency
--              (README convention: rising edges from the edge that
--              accepts the input to the edge that produces the result,
--              inclusive). A stimulus driven at a falling edge is checked
--              at the falling edge f_lm_fpu_rounding_latency cycles later,
--              so a latency that differs from the package function fails
--              every check.
--
--              Reference: f_ref, an integer model independent of the DUT.
--              It classifies the dropped part (G, R, S) as zero, below
--              half, a tie or above half, decides the round-up from the
--              mode, the sign and the parity of the kept magnitude, and
--              adds the round-up to the magnitude car & fraction as one
--              unsigned. The IEEE encoding is monotonic, so the carry into
--              the next binade, the subnormal-to-normal step and the step
--              from the largest finite value to infinity need no special
--              case. On top, hand-computed anchors at single precision
--              check the DUT (and the reference) against fixed patterns.
--
--              Coverage, at any format with g_din_exp + g_din_mant > 7:
--                * matrix: car = bias, fraction = L (0 or 1), every sign,
--                  G, R and S: 32 inputs x 5 modes = 160 checks;
--                * carry-out: all-ones fraction at car = 1, the bias and
--                  2**g_din_exp - 2 (the largest finite exponent, where a
--                  round-up gives infinity and the other modes the
--                  largest finite value), every sign, G, R and S:
--                  48 inputs, 240 checks;
--                * subnormal (car = 0): all-ones fraction (a round-up
--                  promotes it to the smallest normal), fraction 1, and
--                  fraction 0 with only G, R or S set (CEIL / FLOOR give
--                  the smallest subnormal), every sign, G, R and S:
--                  48 inputs, 240 checks;
--                * infinity: car all ones, zero fraction, G = R = S = 0,
--                  both signs (rounds to itself in every mode): 2 inputs,
--                  10 checks;
--                * anchors (8/23 only): 6 inputs, 30 checks.
--              At g_din_exp + g_din_mant <= 7 (the regression runs 3/2)
--              the bench drives every input of the rounder's input
--              contract instead: every car up to 2**g_din_exp - 2, every
--              fraction, G, R, S and sign, and the two signed infinities
--              (at 3/2: 450 inputs, 2250 checks).
--              Out of contract and not tested (the rounder's input
--              contract in its header): any other input with car all
--              ones, that is a NaN encoding (nonzero fraction) or an
--              infinity with G, R or S set.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_fpu_rounding is
  generic(
    g_clk_period : time    := 10 ns;
    g_din_exp    : natural := 8;
    g_din_mant   : natural := 23
  );
end tb_lm_math_fpu_rounding;

architecture tb of tb_lm_math_fpu_rounding is

  constant C_E          : natural := g_din_exp;
  constant C_M          : natural := g_din_mant;
  constant C_W          : natural := 1 + C_E + C_M;
  constant C_LATENCY    : natural := f_lm_fpu_rounding_latency;
  constant C_BIAS       : natural := 2**(C_E - 1) - 1;
  constant C_MAX_CAR    : natural := 2**C_E - 2;
  constant C_INF_CAR    : natural := 2**C_E - 1;  -- infinity (in contract
                                                  -- with G = R = S = 0)
  constant C_EXHAUSTIVE : boolean := C_E + C_M <= 7;
  constant C_SP         : boolean := (C_E = 8) and (C_M = 23);

  constant C_N_MODES : natural := 5;
  type t_mode_array is array (0 to C_N_MODES - 1) of integer;
  constant C_MODES   : t_mode_array := (C_LM_FLOAT_ROUND_EVEN, C_LM_FLOAT_ROUND_AWAY,
                                        C_LM_FLOAT_CEIL, C_LM_FLOAT_FLOOR,
                                        C_LM_FLOAT_TRUNC_ZERO);
  type t_name_array is array (0 to C_N_MODES - 1) of string(1 to 10);
  constant C_NAMES   : t_name_array := ("ROUND_EVEN", "ROUND_AWAY", "CEIL      ",
                                        "FLOOR     ", "TRUNC_ZERO");

  type t_dout_array is array (0 to C_N_MODES - 1) of std_logic_vector(C_W - 1 downto 0);

  --* one input of the rounder
  type t_stim is record
    sign : std_logic;
    car  : unsigned(C_E - 1 downto 0);
    frac : unsigned(C_M - 1 downto 0);
    g    : std_logic;
    r    : std_logic;
    s    : std_logic;
  end record;

  --* one scoreboard entry: the input and the expected output of each DUT
  type t_entry is record
    valid : boolean;
    stim  : t_stim;
    exp   : t_dout_array;
    tag   : natural;   -- 0: from f_ref, k > 0: anchor k
  end record;
  type t_queue is array (0 to C_LATENCY - 1) of t_entry;

  signal clk_i      : std_logic := '0';
  signal sign_i     : std_logic := '0';
  signal car_i      : std_logic_vector(C_E - 1 downto 0)       := (others => '0');
  signal mantissa_i : std_logic_vector((2 + C_M) - 1 downto 0) := (others => '0');
  signal sticky_i   : std_logic := '0';
  signal s_dout     : t_dout_array;
  signal sim_end    : boolean := false;

  --* Reference: the rounded result of st under mode, from the class of the
  --  dropped part and the parity of the kept magnitude
  function f_ref(mode : integer; st : t_stim) return std_logic_vector is
    variable v_mag     : unsigned(C_E + C_M - 1 downto 0);
    variable v_inexact : boolean;  -- the dropped part is not zero
    variable v_tie     : boolean;  -- exactly half a unit in the last place
    variable v_above   : boolean;  -- more than half
    variable v_odd     : boolean;  -- the kept magnitude is odd
    variable v_up      : boolean;
  begin
    v_mag     := st.car & st.frac;
    v_inexact := st.g = '1' or st.r = '1' or st.s = '1';
    v_tie     := st.g = '1' and st.r = '0' and st.s = '0';
    v_above   := st.g = '1' and not v_tie;
    v_odd     := v_mag(0) = '1';
    if mode = C_LM_FLOAT_ROUND_EVEN then
      v_up := v_above or (v_tie and v_odd);
    elsif mode = C_LM_FLOAT_ROUND_AWAY then
      v_up := v_above or v_tie;
    elsif mode = C_LM_FLOAT_CEIL then
      v_up := v_inexact and st.sign = '0';
    elsif mode = C_LM_FLOAT_FLOOR then
      v_up := v_inexact and st.sign = '1';
    else
      v_up := false;
    end if;
    if v_up then
      v_mag := v_mag + 1;
    end if;
    return st.sign & std_logic_vector(v_mag);
  end function;

  --* an input from its sign, biased exponent, fraction and G R S (bits 2..0)
  function f_stim(sign : std_logic; car : natural; frac : unsigned;
                  grs : natural) return t_stim is
    variable v   : t_stim;
    variable v_b : unsigned(2 downto 0);
  begin
    v_b    := to_unsigned(grs, 3);
    v.sign := sign;
    v.car  := to_unsigned(car, C_E);
    v.frac := resize(frac, C_M);
    v.g    := v_b(2);
    v.r    := v_b(1);
    v.s    := v_b(0);
    return v;
  end function;

  function f_ones return unsigned is
    variable v : unsigned(C_M - 1 downto 0) := (others => '1');
  begin
    return v;
  end function;

  function f_sign(k : natural) return std_logic is
  begin
    if k = 0 then
      return '0';
    else
      return '1';
    end if;
  end function;

  --* Anchors (8/23): input (sign, car, fraction, G R S) and the expected
  --  result in the mode order of C_MODES (EVEN, AWAY, CEIL, FLOOR, TRUNC)
  constant C_N_ANCHORS : natural := 6;
  type t_anchor is record
    sign : std_logic;
    car  : natural;
    frac : natural;
    grs  : natural;
    exp  : t_dout_array;
  end record;
  type t_anchor_array is array (1 to C_N_ANCHORS) of t_anchor;

  --* a single-precision pattern (zero at other formats, where the anchors
  --  do not run)
  function f_x(h : std_logic_vector(31 downto 0)) return std_logic_vector is
    variable v : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  begin
    if C_SP then
      v := h(C_W - 1 downto 0);
    end if;
    return v;
  end function;

  function f_anchors return t_anchor_array is
    variable v : t_anchor_array;
  begin
    --   1.0 with a tie (G only): ties to even stays, ties away rounds up
    v(1) := ('0', 16#7F#, 16#000000#, 4,
             (f_x(x"3F800000"), f_x(x"3F800001"), f_x(x"3F800001"),
              f_x(x"3F800000"), f_x(x"3F800000")));
    --   1.0 + 1 ulp with a tie: odd, so ties to even rounds up as well
    v(2) := ('0', 16#7F#, 16#000001#, 4,
             (f_x(x"3F800002"), f_x(x"3F800002"), f_x(x"3F800002"),
              f_x(x"3F800001"), f_x(x"3F800001")));
    --   -1.0 with only the sticky bit: only FLOOR rounds the magnitude up
    v(3) := ('1', 16#7F#, 16#000000#, 1,
             (f_x(x"BF800000"), f_x(x"BF800000"), f_x(x"BF800000"),
              f_x(x"BF800001"), f_x(x"BF800000")));
    --   largest finite with a tie: odd, rounds to infinity in EVEN, AWAY
    --   and CEIL; FLOOR and TRUNC_ZERO keep the largest finite value
    v(4) := ('0', 16#FE#, 16#7FFFFF#, 4,
             (f_x(x"7F800000"), f_x(x"7F800000"), f_x(x"7F800000"),
              f_x(x"7F7FFFFF"), f_x(x"7F7FFFFF")));
    --   -largest finite with only R: below half, only FLOOR goes to -inf
    v(5) := ('1', 16#FE#, 16#7FFFFF#, 2,
             (f_x(x"FF7FFFFF"), f_x(x"FF7FFFFF"), f_x(x"FF7FFFFF"),
              f_x(x"FF800000"), f_x(x"FF7FFFFF")));
    --   largest subnormal with a tie: promoted to the smallest normal
    v(6) := ('0', 16#00#, 16#7FFFFF#, 4,
             (f_x(x"00800000"), f_x(x"00800000"), f_x(x"00800000"),
              f_x(x"007FFFFF"), f_x(x"007FFFFF")));
    return v;
  end function;

  constant C_ANCHORS : t_anchor_array := f_anchors;

begin

  gen_dut : for k in 0 to C_N_MODES - 1 generate
    uut : entity lm_math_float_lib.lm_math_fpu_rounding
      generic map(
        g_din_exp    => g_din_exp,
        g_din_mant   => g_din_mant,
        g_round_mode => C_MODES(k)
      )
      port map(
        clk_i      => clk_i,
        sign_i     => sign_i,
        car_i      => car_i,
        mantissa_i => mantissa_i,
        sticky_i   => sticky_i,
        dout_o     => s_dout(k)
      );
  end generate gen_dut;

  clk_i <= not clk_i after g_clk_period / 2 when not sim_end;

  proc_stim : process
    variable v_q     : t_queue;
    variable v_n_err : natural := 0;
    variable v_n_chk : natural := 0;
    variable v_idle  : t_entry;

    --* At a falling edge: check the oldest entry, then drive st (when valid)
    --  and push it with its expected outputs.
    procedure step(valid : in boolean; st : in t_stim; exp : in t_dout_array;
                   tag : in natural) is
      variable v_old : t_entry;
    begin
      wait until falling_edge(clk_i);
      v_old := v_q(C_LATENCY - 1);
      if v_old.valid then
        for k in 0 to C_N_MODES - 1 loop
          if s_dout(k) /= v_old.exp(k) then
            v_n_err := v_n_err + 1;
            report "rounding(" & C_NAMES(k) & ") mismatch: sign=" & std_logic'image(v_old.stim.sign)
                   & " car=" & to_hstring(v_old.stim.car) & " frac=" & to_hstring(v_old.stim.frac)
                   & " G=" & std_logic'image(v_old.stim.g) & " R=" & std_logic'image(v_old.stim.r)
                   & " S=" & std_logic'image(v_old.stim.s) & " anchor=" & integer'image(v_old.tag)
                   & " dout=" & to_hstring(s_dout(k)) & " expected=" & to_hstring(v_old.exp(k))
              severity warning;
          end if;
          v_n_chk := v_n_chk + 1;
        end loop;
      end if;
      for i in C_LATENCY - 1 downto 1 loop
        v_q(i) := v_q(i - 1);
      end loop;
      v_q(0).valid := valid;
      v_q(0).stim  := st;
      v_q(0).exp   := exp;
      v_q(0).tag   := tag;
      if valid then
        sign_i     <= st.sign;
        car_i      <= std_logic_vector(st.car);
        mantissa_i <= std_logic_vector(st.frac) & st.g & st.r;
        sticky_i   <= st.s;
      end if;
    end procedure;

    --* one input with the expected outputs from f_ref
    procedure drive_ref(st : in t_stim) is
      variable v_exp : t_dout_array;
    begin
      for k in 0 to C_N_MODES - 1 loop
        v_exp(k) := f_ref(C_MODES(k), st);
      end loop;
      step(true, st, v_exp, 0);
    end procedure;

    --* every sign, G, R and S for one (car, fraction)
    procedure drive_grs(car : in natural; frac : in unsigned) is
    begin
      for sg in 0 to 1 loop
        for grs in 0 to 7 loop
          drive_ref(f_stim(f_sign(sg), car, frac, grs));
        end loop;
      end loop;
    end procedure;

  begin
    v_idle.valid := false;
    v_idle.stim  := f_stim('0', 0, to_unsigned(0, C_M), 0);
    v_idle.exp   := (others => (others => '0'));
    v_idle.tag   := 0;
    for i in 0 to C_LATENCY - 1 loop
      v_q(i) := v_idle;
    end loop;

    --   the reference against the anchors (a reference defect would hide
    --   behind a DUT with the same defect)
    if C_SP then
      for a in 1 to C_N_ANCHORS loop
        for k in 0 to C_N_MODES - 1 loop
          if f_ref(C_MODES(k), f_stim(C_ANCHORS(a).sign, C_ANCHORS(a).car,
                                      to_unsigned(C_ANCHORS(a).frac, C_M),
                                      C_ANCHORS(a).grs)) /= C_ANCHORS(a).exp(k) then
            v_n_err := v_n_err + 1;
            report "reference disagrees with anchor " & integer'image(a)
                   & " in mode " & C_NAMES(k)
              severity warning;
          end if;
        end loop;
      end loop;
    end if;

    --   infinity: both signs, zero fraction, G = R = S = 0
    for sg in 0 to 1 loop
      drive_ref(f_stim(f_sign(sg), C_INF_CAR, to_unsigned(0, C_M), 0));
    end loop;

    if C_EXHAUSTIVE then
      for car in 0 to C_MAX_CAR loop
        for f in 0 to 2**C_M - 1 loop
          drive_grs(car, to_unsigned(f, C_M));
        end loop;
      end loop;
    else
      --   matrix: car = bias, fraction = L
      for l in 0 to 1 loop
        drive_grs(C_BIAS, to_unsigned(l, C_M));
      end loop;
      --   carry-out: all-ones fraction
      drive_grs(1, f_ones);
      drive_grs(C_BIAS, f_ones);
      drive_grs(C_MAX_CAR, f_ones);
      --   subnormal: all-ones fraction, fraction 1, fraction 0
      drive_grs(0, f_ones);
      drive_grs(0, to_unsigned(1, C_M));
      drive_grs(0, to_unsigned(0, C_M));
      --   anchors
      if C_SP then
        for a in 1 to C_N_ANCHORS loop
          step(true, f_stim(C_ANCHORS(a).sign, C_ANCHORS(a).car,
                            to_unsigned(C_ANCHORS(a).frac, C_M), C_ANCHORS(a).grs),
               C_ANCHORS(a).exp, a);
        end loop;
      end if;
    end if;

    --   drain the scoreboard
    for i in 0 to C_LATENCY - 1 loop
      step(false, v_idle.stim, v_idle.exp, 0);
    end loop;

    wait for 5 * g_clk_period;
    assert v_n_err = 0
      report "TEST FAILED: " & integer'image(v_n_err) & " errors / "
             & integer'image(v_n_chk) & " checks"
      severity failure;
    report "TEST PASSED: " & integer'image(v_n_chk) & " checks OK"
      severity note;
    sim_end <= true;
    wait;
  end process proc_stim;

end tb;
