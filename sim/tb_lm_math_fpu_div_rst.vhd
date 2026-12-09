--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_fpu_div_rst
-- Description: Checks the start-up state of the lm_math_fpu_div valid
--              pipeline, its clearing by rst_n_i, and clean recovery
--              after a mid-stream reset.
--
--              Reset-clearable paths of the module:
--                * gen_dv         -> s_dv(1..N)            (valid pipeline,
--                                                           also initialized)
--                * proc_errors    -> s_error(0)
--                * gen_error      -> s_error(1..N)         (entire pipeline)
--                * proc_final     -> s_car / s_mant / s_error_x(0)
--                * gen_error_x    -> s_error_x(1..M)       (entire pipeline)
--
--              Only the gen_dv clear is checked directly (Phases B and
--              C). For the other paths the bench checks clean recovery:
--              a clean vector after reset has error_o = "0000000" and
--              the right quotient. That does not show those branches
--              clear stale state: the error_o and quotient_o seen at a
--              vector's dv_o are computed from that vector's own
--              operands, so the checks also pass with those reset
--              branches removed.
--
--              Strategy:
--                Phase 0 (start-up)
--                  rst_n_i = '1' and dv_i = '0' from time 0 for
--                  C_LATENCY + 2 clocks, then the initial 5-cycle reset.
--                  dv_o must read '0' at time 0 and after every edge of
--                  that window. dv_o is the s_dv(C_INTDIV_LATENCY + 7)
--                  tap, so the reset-free part observes the initial
--                  value of the valid stages up to that tap; the stages
--                  after the tap do not reach dv_o and are not observed.
--                  (1 check)
--                Phase A (sanity)
--                  Drive an over-range pair (1.0e30 / 1.0e-10) so the
--                  module raises error_o(6) at the head of its 7-bit
--                  error_o vector. Wait the full latency, confirm
--                  dv_o = '1' and error_o(6) = '1'. (2 checks)
--                Phase B (mid-stream rst)
--                  Drive the same over-range pair again, but assert
--                  rst_n_i = '0' just BEFORE its dv_o and its bit-6 '1'
--                  reach the output. Hold rst for 5 cycles, deassert,
--                  hold dv_i = '0' for 2 * C_LATENCY clocks. dv_o must
--                  read '0' from the first edge that samples
--                  rst_n_i = '0' to the end of that window: the
--                  in-flight valid bit is cleared by reset, not
--                  delivered. Then drive a clean pair (2.0 / 1.0) and
--                  wait the latency. Confirm dv_o pulses with
--                  error_o = "0000000" and quotient_o = 2.0 within
--                  1 ULP: clean recovery, not proof that the error and
--                  final-stage reset branches clear stale state (see
--                  above). (4 checks)
--                Phase C (dv_i during rst)
--                  Assert rst_n_i = '0', pulse dv_i = '1' for one clock
--                  while reset is asserted, hold reset 2 more cycles,
--                  deassert, hold dv_i = '0' for 2 * C_LATENCY clocks.
--                  dv_o must read '0' throughout: a dv_i pulse sampled
--                  while rst_n_i = '0' is ignored. (1 check)
--
--              Latency: dv_o = s_dv(C_INTDIV_LATENCY + 7). With
--              g_data_mant = 23 and g_chunk_size = 4, C_INTDIV_LATENCY
--              = ceil(25/4) = 7, so dv_i -> dv_o is 14 clocks.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.float_pkg.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_fpu_div_rst is
  generic(
    g_clk_period : time    := 10 ns;
    g_data_exp   : natural := 8;
    g_data_mant  : natural := 23;
    g_chunk_size : natural := 4;
    g_round_mode : integer := C_LM_ROUND_NEAREST
  );
end tb_lm_math_fpu_div_rst;

architecture tb of tb_lm_math_fpu_div_rst is

  constant C_W       : natural := g_data_exp + g_data_mant + 1;
  --   dv_o latency from a dv_i pulse: gen_dv shifts s_dv(0) -> s_dv(C_INTDIV_LATENCY+7)
  constant C_LATENCY : natural := ((g_data_mant + 2 + g_chunk_size - 1)
                                   / g_chunk_size) + 7;

  signal clk_i      : std_logic := '0';
  signal rst_n_i    : std_logic := '1';
  signal dv_i       : std_logic := '0';
  signal dividend_i : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal divisor_i  : std_logic_vector(C_W - 1 downto 0) := (others => '0');
  signal quotient_o : std_logic_vector(C_W - 1 downto 0);
  signal dv_o       : std_logic;
  signal error_o    : std_logic_vector(6 downto 0);

  signal sim_end    : boolean   := false;

  function f_normal(x : real) return std_logic_vector is
  begin
    return to_slv(to_float(x, g_data_exp, g_data_mant));
  end function;

  --* Symmetric +/-1 ULP compare. Works at any C_W (no to_integer
  --  conversion, so it does not depend on the simulator's integer
  --  range -- safe if the generics are widened to 11/52).
  function f_within_1ulp(a, b : std_logic_vector) return boolean is
    variable va, vb, d : unsigned(a'length - 1 downto 0);
  begin
    va := unsigned(a);
    vb := unsigned(b);
    if va > vb then d := va - vb; else d := vb - va; end if;
    return d <= 1;
  end function;

begin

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

  proc_main : process
    variable v_n_errors : natural := 0;
    variable v_n_checks : natural := 0;
    variable v_timeout  : natural;
    --   quiet-window state: dv_o must read '0' at every sample of the
    --   window; the first offending sample is kept for the report
    variable v_edge     : natural;
    variable v_bad      : boolean;
    variable v_bad_edge : natural;
    variable v_bad_val  : std_logic;

    --* Open a quiet window (sample counter restarts at 0).
    procedure p_quiet_start is
    begin
      v_edge := 0;
      v_bad  := false;
    end procedure;

    --* Sample dv_o for the open quiet window, then count the sample.
    procedure p_quiet_sample is
    begin
      if dv_o /= '0' and not v_bad then
        v_bad      := true;
        v_bad_edge := v_edge;
        v_bad_val  := dv_o;
      end if;
      v_edge := v_edge + 1;
    end procedure;

    --* Advance one rising edge, let dv_o settle, sample it.
    procedure p_quiet_edge is
    begin
      wait until rising_edge(clk_i);
      wait for 1 ps;
      p_quiet_sample;
    end procedure;

    --* Close the quiet window as one check.
    procedure p_quiet_check(constant name : string) is
    begin
      v_n_checks := v_n_checks + 1;
      if v_bad then
        v_n_errors := v_n_errors + 1;
        report name & ": spurious dv_o = '" & std_logic'image(v_bad_val)(2)
               & "' at sample " & integer'image(v_bad_edge)
               & " of " & integer'image(v_edge)
               & " (dv_o must stay '0' while dv_i is held low)"
          severity warning;
      end if;
    end procedure;

  begin
    -- ===================================================================
    -- Phase 0: start-up. No reset and dv_i = '0' for C_LATENCY + 2
    -- clocks, then the initial reset. dv_o must be '0' throughout,
    -- including time 0 (sample 0), before any clock edge.
    -- ===================================================================
    p_quiet_start;
    wait for 1 ps;
    p_quiet_sample;
    for i in 1 to C_LATENCY + 2 loop p_quiet_edge; end loop;

    rst_n_i <= '0';
    for i in 1 to 5 loop p_quiet_edge; end loop;
    rst_n_i <= '1';
    p_quiet_edge;
    p_quiet_check("Phase 0 (start-up)");

    -- ===================================================================
    -- Phase A: sanity. Drive over-range, wait full latency, check
    -- error_o(6) = '1' at dv_o time.
    -- ===================================================================
    dividend_i <= f_normal(1.0e30);
    divisor_i  <= f_normal(1.0e-10);
    dv_i       <= '1';
    wait until rising_edge(clk_i);
    dv_i       <= '0';

    --   wait for dv_o, bounded -- a regression in latency / rst logic
    --   must not hang the TB. The inner "wait for 1 ps" lets dv_o
    --   settle after each clock edge before the loop re-evaluates.
    v_timeout := 0;
    loop
      wait until rising_edge(clk_i);
      wait for 1 ps;
      exit when dv_o = '1';
      v_timeout := v_timeout + 1;
      exit when v_timeout > 2 * C_LATENCY;
    end loop;

    v_n_checks := v_n_checks + 1;
    if dv_o /= '1' then
      v_n_errors := v_n_errors + 1;
      report "Phase A: dv_o never asserted within "
             & integer'image(2 * C_LATENCY) & " cycles"
        severity warning;
    end if;

    v_n_checks := v_n_checks + 1;
    if error_o(6) /= '1' then
      v_n_errors := v_n_errors + 1;
      report "Phase A: over-range vec did not raise error_o(6). error_o="
             & to_string(error_o)
        severity warning;
    end if;

    --   let any residual pulses drain
    for i in 1 to C_LATENCY + 5 loop wait until rising_edge(clk_i); end loop;

    -- ===================================================================
    -- Phase B: mid-stream rst. Drive over-range, then assert rst before
    -- its dv_o and bit-6 '1' have propagated out. The in-flight valid
    -- bit must be cleared (no dv_o through reset and the following
    -- window), then a clean vec must come out with error_o = "0000000".
    -- ===================================================================
    dividend_i <= f_normal(1.0e30);
    divisor_i  <= f_normal(1.0e-10);
    dv_i       <= '1';
    wait until rising_edge(clk_i);
    dv_i       <= '0';

    --   wait a few cycles so the over-range pair has entered the pipeline
    --   but its dv_o has not yet fired
    for i in 1 to C_LATENCY - 3 loop wait until rising_edge(clk_i); end loop;

    --   pulse rst MID-PIPELINE; the quiet window starts at the first
    --   edge that samples rst_n_i = '0' and covers 2 * C_LATENCY clocks
    --   after release, with dv_i held low
    rst_n_i <= '0';
    p_quiet_start;
    for i in 1 to 5 loop p_quiet_edge; end loop;
    rst_n_i <= '1';
    for i in 1 to 2 * C_LATENCY loop p_quiet_edge; end loop;
    p_quiet_check("Phase B (in-flight valid across rst)");

    --   drive the clean vector
    dividend_i <= f_normal(2.0);
    divisor_i  <= f_normal(1.0);
    dv_i       <= '1';
    wait until rising_edge(clk_i);
    dv_i       <= '0';

    --   The dv_i sampling edge above counts as cycle 1 of the dv_i ->
    --   dv_o pipeline. We wait C_LATENCY - 1 more rising edges to land
    --   on the C_LATENCY-th edge (the one where the DUT's gen_dv
    --   produces dv_o = '1' for this vector).
    for i in 1 to C_LATENCY - 1 loop wait until rising_edge(clk_i); end loop;
    wait for 1 ps;

    v_n_checks := v_n_checks + 1;
    if dv_o /= '1' then
      v_n_errors := v_n_errors + 1;
      report "Phase B: dv_o not '1' at expected clean-vec latency"
        severity warning;
    end if;

    v_n_checks := v_n_checks + 1;
    if error_o /= "0000000" then
      v_n_errors := v_n_errors + 1;
      report "Phase B: clean vec produced non-zero error_o after rst. "
             & "error_o=" & to_string(error_o)
             & " (the rst_n_i additions to s_error / s_error_x / "
             & "proc_final are supposed to clear this on rst)"
        severity warning;
    end if;

    --   value check: 2.0 / 1.0 = 2.0 within 1 ULP. Unsigned-vector
    --   compare so it stays valid even if the generics are widened to
    --   double precision (no to_integer overflow).
    v_n_checks := v_n_checks + 1;
    if not f_within_1ulp(quotient_o, f_normal(2.0)) then
      v_n_errors := v_n_errors + 1;
      report "Phase B: clean vec quotient_o not within 1 ULP of 2.0. "
             & "quotient_o=" & to_hstring(quotient_o)
        severity warning;
    end if;

    --   let the clean vector's dv_o pulse end
    for i in 1 to C_LATENCY loop wait until rising_edge(clk_i); end loop;

    -- ===================================================================
    -- Phase C: a dv_i pulse sampled while rst_n_i = '0' is ignored.
    -- ===================================================================
    rst_n_i <= '0';
    p_quiet_start;
    for i in 1 to 2 loop p_quiet_edge; end loop;
    dividend_i <= f_normal(2.0);
    divisor_i  <= f_normal(1.0);
    dv_i       <= '1';
    p_quiet_edge;
    dv_i       <= '0';
    for i in 1 to 2 loop p_quiet_edge; end loop;
    rst_n_i <= '1';
    for i in 1 to 2 * C_LATENCY loop p_quiet_edge; end loop;
    p_quiet_check("Phase C (dv_i during rst)");

    --   ===================================================================
    wait for 5 * g_clk_period;
    assert v_n_errors = 0
      report "TEST FAILED: " & integer'image(v_n_errors) & " / "
             & integer'image(v_n_checks) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(v_n_checks) & " checks OK"
      severity note;
    sim_end <= true;
    wait;
  end process;

end tb;
