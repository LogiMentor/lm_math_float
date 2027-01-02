--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Testbench  : tb_lm_math_latency
-- Description: Self-checking latency regression. Measures the latency on
--              the RTL. It checks the nine cores with a latency function
--              against their f_lm_*_latency functions of
--              lm_math_float_pkg and lm_math_fpu_sqrt (no function)
--              against the values documented in the README, so the
--              published latencies cannot drift from the RTL. It does
--              not cover lm_math_fi_mult and lm_math_int_div.
--
--              Latency convention (README.md, "Modules"): the number of
--              rising clock edges from the edge that accepts the input
--              to the edge that produces the result, inclusive. For a
--              handshake core the accepting edge samples dv_i = '1'
--              (enable_i for sqrt), so a latency of N means dv_o
--              (done_o for sqrt) is asserted by edge N.
--
--              Method:
--                * Handshake cores: after a warm-up with dv_i = '0' and
--                  enable_i = '0', a single one-cycle dv_i pulse is
--                  applied to the 23 dv_i-driven DUTs at once; on the
--                  same edge enable_i rises and is held for the 2
--                  lm_math_fpu_sqrt DUTs. For each DUT the latency is
--                  the first edge after which dv_o (done_o for sqrt)
--                  reads '1'.
--                * lm_math_fpu_rounding (no handshake): the inputs are
--                  switched from one settled vector to another; the
--                  latency is the first edge after which dout_o equals
--                  the settled output of the new vector.
--
--              Coverage (26 checks: 24 against the package latency
--              functions, 2 sqrt checks against the README values):
--                * sum: 2 width sets;
--                * prod: g_pipe_stages = 2, 3, 5, 8;
--                * div: 5 width / g_chunk_size combinations, including
--                  g_chunk_size = 1 and g_chunk_size > g_data_mant;
--                * div2: 1;
--                * mult_cmplx: both architectures, 2 g_pipe_stages each;
--                * fix_to_fpu: 2 generic sets;
--                * to_fix: all three generate branches;
--                * to_fpu: both generate branches;
--                * rounding: 1;
--                * sqrt (no package function, input-dependent): normal
--                  input (g_data_mant + 2) and special input (1), the
--                  values documented in the README.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_pkg.all;

entity tb_lm_math_latency is
end tb_lm_math_latency;

architecture tb of tb_lm_math_latency is

  constant C_CLK_PERIOD : time    := 10 ns;
  constant C_WARMUP     : natural := 100;
  constant C_MAX_EDGES  : natural := 120;

  type t_nat_array is array (natural range <>) of natural;

  --   one valid output per handshake DUT; index map below
  constant C_N_DV      : natural := 25;
  constant C_IDX_SUM   : natural := 0;   -- 2 DUTs
  constant C_IDX_PROD  : natural := 2;   -- 4 DUTs
  constant C_IDX_DIV   : natural := 6;   -- 5 DUTs
  constant C_IDX_DIV2  : natural := 11;  -- 1 DUT
  constant C_IDX_CMPLX : natural := 12;  -- 4 DUTs
  constant C_IDX_F2F   : natural := 16;  -- 2 DUTs
  constant C_IDX_TOFIX : natural := 18;  -- 3 DUTs
  constant C_IDX_TOFPU : natural := 21;  -- 2 DUTs
  constant C_IDX_SQRT  : natural := 23;  -- 2 DUTs

  --   generic sets
  constant C_SUM_EXP     : t_nat_array(0 to 1) := (8, 11);
  constant C_SUM_MANT    : t_nat_array(0 to 1) := (23, 52);
  constant C_PROD_PIPE   : t_nat_array(0 to 3) := (2, 3, 5, 8);
  constant C_DIV_EXP     : t_nat_array(0 to 4) := (8, 8, 8, 11, 5);
  constant C_DIV_MANT    : t_nat_array(0 to 4) := (23, 23, 23, 52, 10);
  constant C_DIV_CHUNK   : t_nat_array(0 to 4) := (4, 1, 25, 8, 3);
  constant C_CMPLX_ARCH  : std_logic_vector(0 to 3) := "1100";
  constant C_CMPLX_PIPE  : t_nat_array(0 to 3) := (3, 5, 3, 2);
  constant C_SQRT_EXP    : natural := 8;
  constant C_SQRT_MANT   : natural := 23;

  --   1.0 in the [sign | exp | mant] layout
  function f_one(exp_w : natural; mant_w : natural) return std_logic_vector is
    variable v_word : std_logic_vector(exp_w + mant_w downto 0) := (others => '0');
  begin
    v_word(exp_w + mant_w - 1 downto mant_w) :=
      std_logic_vector(to_unsigned(2**(exp_w - 1) - 1, exp_w));
    return v_word;
  end function;

  signal clk_i   : std_logic := '0';
  signal dv_i    : std_logic := '0';
  signal en_i    : std_logic := '0';
  signal sim_end : boolean   := false;
  signal dv_o    : std_logic_vector(0 to C_N_DV - 1);

  --   rounding DUT (no handshake)
  signal rnd_sign_i : std_logic                     := '0';
  signal rnd_car_i  : std_logic_vector(7 downto 0)  := (others => '0');
  signal rnd_mant_i : std_logic_vector(24 downto 0) := (others => '0');
  signal rnd_dout_o : std_logic_vector(31 downto 0);

begin

  clk_i <= not clk_i after C_CLK_PERIOD / 2 when not sim_end;

  -----------------------------------------------------------------------------
  -- DUTs with a dv_i / dv_o (or enable_i / done_o) handshake
  -----------------------------------------------------------------------------
  gen_sum : for i in 0 to 1 generate
    inst_dut : entity lm_math_float_lib.lm_math_fpu_sum
      generic map(
        g_data_exp   => C_SUM_EXP(i),
        g_data_mant  => C_SUM_MANT(i),
        g_round_mode => C_LM_FLOAT_ROUND_AWAY
      )
      port map(
        clk_i    => clk_i,
        dv_i     => dv_i,
        din_a_i  => f_one(C_SUM_EXP(i), C_SUM_MANT(i)),
        din_b_i  => f_one(C_SUM_EXP(i), C_SUM_MANT(i)),
        dout_o   => open,
        dv_pre_o => open,
        dv_o     => dv_o(C_IDX_SUM + i),
        error_o  => open
      );
  end generate gen_sum;

  gen_prod : for i in 0 to 3 generate
    inst_dut : entity lm_math_float_lib.lm_math_fpu_prod
      generic map(
        g_data_exp    => 8,
        g_data_mant   => 23,
        g_round_mode  => C_LM_FLOAT_ROUND_AWAY,
        g_pipe_stages => C_PROD_PIPE(i)
      )
      port map(
        clk_i            => clk_i,
        dv_i             => dv_i,
        multiplicand_a_i => f_one(8, 23),
        multiplicand_b_i => f_one(8, 23),
        dout_o           => open,
        dv_o             => dv_o(C_IDX_PROD + i),
        error_o          => open
      );
  end generate gen_prod;

  gen_div : for i in 0 to 4 generate
    inst_dut : entity lm_math_float_lib.lm_math_fpu_div
      generic map(
        g_data_exp   => C_DIV_EXP(i),
        g_data_mant  => C_DIV_MANT(i),
        g_chunk_size => C_DIV_CHUNK(i),
        g_round_mode => C_LM_FLOAT_ROUND_AWAY
      )
      port map(
        clk_i      => clk_i,
        rst_n_i    => '1',
        dv_i       => dv_i,
        dividend_i => f_one(C_DIV_EXP(i), C_DIV_MANT(i)),
        divisor_i  => f_one(C_DIV_EXP(i), C_DIV_MANT(i)),
        quotient_o => open,
        dv_o       => dv_o(C_IDX_DIV + i),
        error_o    => open
      );
  end generate gen_div;

  inst_div2 : entity lm_math_float_lib.lm_math_fpu_div2
    generic map(
      g_data_exp   => 8,
      g_data_mant  => 23,
      g_round_mode => C_LM_FLOAT_ROUND_AWAY
    )
    port map(
      clk_i      => clk_i,
      dv_i       => dv_i,
      dividend_i => f_one(8, 23),
      quotient_o => open,
      dv_o       => dv_o(C_IDX_DIV2)
    );

  gen_cmplx : for i in 0 to 3 generate
    inst_dut : entity lm_math_float_lib.lm_math_fpu_mult_cmplx
      generic map(
        g_data_exp     => 8,
        g_data_mant    => 23,
        g_round_mode   => C_LM_FLOAT_ROUND_AWAY,
        g_architecture => C_CMPLX_ARCH(i),
        g_pipe_stages  => C_CMPLX_PIPE(i)
      )
      port map(
        clk_i       => clk_i,
        dv_i        => dv_i,
        data_a_re_i => f_one(8, 23),
        data_a_im_i => f_one(8, 23),
        data_b_re_i => f_one(8, 23),
        data_b_im_i => f_one(8, 23),
        dout_re_o   => open,
        dout_im_o   => open,
        dv_o        => dv_o(C_IDX_CMPLX + i),
        error_o     => open
      );
  end generate gen_cmplx;

  inst_fix_to_fpu_0 : entity lm_math_float_lib.lm_math_fix_to_fpu
    generic map(
      g_dout_exp   => 8,
      g_dout_mant  => 23,
      g_fix_length => 18,
      g_fix_bpoint => 9,
      g_is_signed  => '1'
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      fix_in_i    => std_logic_vector(to_unsigned(2**9, 18)),
      float_out_o => open,
      dv_o        => dv_o(C_IDX_F2F)
    );

  inst_fix_to_fpu_1 : entity lm_math_float_lib.lm_math_fix_to_fpu
    generic map(
      g_dout_exp   => 11,
      g_dout_mant  => 52,
      g_fix_length => 32,
      g_fix_bpoint => 16,
      g_is_signed  => '0'
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      fix_in_i    => std_logic_vector(to_unsigned(2**16, 32)),
      float_out_o => open,
      dv_o        => dv_o(C_IDX_F2F + 1)
    );

  --   gen_large_mantissa (g_din_mant >= g_fix_bpoint + 3)
  inst_to_fix_0 : entity lm_math_float_lib.lm_math_fpu_to_fix
    generic map(
      g_din_exp    => 8,
      g_din_mant   => 23,
      g_fix_length => 16,
      g_fix_bpoint => 13
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => f_one(8, 23),
      fixed_out_o => open,
      dv_o        => dv_o(C_IDX_TOFIX)
    );

  --   gen_fixbpoint_equal_mantissa (g_fix_bpoint = g_din_mant)
  inst_to_fix_1 : entity lm_math_float_lib.lm_math_fpu_to_fix
    generic map(
      g_din_exp    => 8,
      g_din_mant   => 23,
      g_fix_length => 32,
      g_fix_bpoint => 23
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => f_one(8, 23),
      fixed_out_o => open,
      dv_o        => dv_o(C_IDX_TOFIX + 1)
    );

  --   gen_large_fixbpoint (g_fix_bpoint > g_din_mant)
  inst_to_fix_2 : entity lm_math_float_lib.lm_math_fpu_to_fix
    generic map(
      g_din_exp    => 5,
      g_din_mant   => 10,
      g_fix_length => 16,
      g_fix_bpoint => 13
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => f_one(5, 10),
      fixed_out_o => open,
      dv_o        => dv_o(C_IDX_TOFIX + 2)
    );

  --   gen_small_to_large
  inst_to_fpu_0 : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => 8,
      g_din_mant  => 23,
      g_dout_exp  => 11,
      g_dout_mant => 52
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => f_one(8, 23),
      float_out_o => open,
      dv_o        => dv_o(C_IDX_TOFPU)
    );

  --   gen_large_to_small
  inst_to_fpu_1 : entity lm_math_float_lib.lm_math_fpu_to_fpu
    generic map(
      g_din_exp   => 10,
      g_din_mant  => 30,
      g_dout_exp  => 8,
      g_dout_mant => 23
    )
    port map(
      clk_i       => clk_i,
      dv_i        => dv_i,
      float_in_i  => f_one(10, 30),
      float_out_o => open,
      dv_o        => dv_o(C_IDX_TOFPU + 1)
    );

  --   sqrt, normal input (1.0)
  inst_sqrt_0 : entity lm_math_float_lib.lm_math_fpu_sqrt
    generic map(
      g_data_exp  => C_SQRT_EXP,
      g_data_mant => C_SQRT_MANT
    )
    port map(
      clk_i    => clk_i,
      rst_n_i  => '1',
      enable_i => en_i,
      number_i => f_one(C_SQRT_EXP, C_SQRT_MANT),
      dout_o   => open,
      done_o   => dv_o(C_IDX_SQRT),
      error_o  => open
    );

  --   sqrt, special input (+0)
  inst_sqrt_1 : entity lm_math_float_lib.lm_math_fpu_sqrt
    generic map(
      g_data_exp  => C_SQRT_EXP,
      g_data_mant => C_SQRT_MANT
    )
    port map(
      clk_i    => clk_i,
      rst_n_i  => '1',
      enable_i => en_i,
      number_i => (C_SQRT_EXP + C_SQRT_MANT downto 0 => '0'),
      dout_o   => open,
      done_o   => dv_o(C_IDX_SQRT + 1),
      error_o  => open
    );

  -----------------------------------------------------------------------------
  -- Rounding DUT (no handshake)
  -----------------------------------------------------------------------------
  inst_rounding : entity lm_math_float_lib.lm_math_fpu_rounding
    generic map(
      g_din_exp    => 8,
      g_din_mant   => 23,
      g_round_mode => C_LM_FLOAT_ROUND_AWAY
    )
    port map(
      clk_i      => clk_i,
      sign_i     => rnd_sign_i,
      car_i      => rnd_car_i,
      mantissa_i => rnd_mant_i,
      sticky_i   => '0',
      dout_o     => rnd_dout_o
    );

  -----------------------------------------------------------------------------
  -- Stimulus and checks
  -----------------------------------------------------------------------------
  proc_check : process
    variable v_n_checks : natural := 0;
    variable v_n_errors : natural := 0;
    variable v_lat      : t_nat_array(0 to C_N_DV - 1) := (others => 0);
    variable v_dout_x   : std_logic_vector(31 downto 0);
    variable v_dout_y   : std_logic_vector(31 downto 0);
    variable v_rnd_lat  : natural := 0;

    procedure check_lat(desc : string; actual : natural; expected : natural) is
    begin
      v_n_checks := v_n_checks + 1;
      if actual /= expected then
        v_n_errors := v_n_errors + 1;
        report desc & ": expected latency " & integer'image(expected)
               & ", measured " & integer'image(actual)
               & " (0 = no valid pulse within "
               & integer'image(C_MAX_EDGES) & " edges)"
          severity error;
      end if;
    end procedure;

    --   rounding input vectors: X and Y differ in sign, exponent and
    --   mantissa so every output field changes
    procedure drive_rnd_x is
    begin
      rnd_sign_i <= '0';
      rnd_car_i  <= std_logic_vector(to_unsigned(100, 8));
      rnd_mant_i <= (others => '0');
    end procedure;

    procedure drive_rnd_y is
    begin
      rnd_sign_i <= '1';
      rnd_car_i  <= std_logic_vector(to_unsigned(120, 8));
      rnd_mant_i <= "0101010101010101010101010";
    end procedure;
  begin
    -- Phase 1: handshake cores ------------------------------------------------
    --   warm-up with dv_i = '0' / enable_i = '0'
    for i in 1 to C_WARMUP loop
      wait until rising_edge(clk_i);
    end loop;
    wait for 1 ns;
    dv_i <= '1';
    en_i <= '1';  -- held: sqrt stays in s_done while enable_i = '1'
    wait until rising_edge(clk_i);  -- edge 1: samples dv_i = '1'
    for k in 1 to C_MAX_EDGES loop
      wait for 1 ns;
      dv_i <= '0';
      for d in 0 to C_N_DV - 1 loop
        if v_lat(d) = 0 and dv_o(d) = '1' then
          v_lat(d) := k;
        end if;
      end loop;
      wait until rising_edge(clk_i);
    end loop;
    wait for 1 ns;
    en_i <= '0';

    for i in 0 to 1 loop
      check_lat("lm_math_fpu_sum (" & integer'image(C_SUM_EXP(i)) & ", "
                & integer'image(C_SUM_MANT(i)) & ")",
                v_lat(C_IDX_SUM + i), f_lm_fpu_sum_latency);
    end loop;
    for i in 0 to 3 loop
      check_lat("lm_math_fpu_prod g_pipe_stages=" & integer'image(C_PROD_PIPE(i)),
                v_lat(C_IDX_PROD + i), f_lm_fpu_prod_latency(C_PROD_PIPE(i)));
    end loop;
    for i in 0 to 4 loop
      check_lat("lm_math_fpu_div (" & integer'image(C_DIV_EXP(i)) & ", "
                & integer'image(C_DIV_MANT(i)) & ") g_chunk_size="
                & integer'image(C_DIV_CHUNK(i)),
                v_lat(C_IDX_DIV + i),
                f_lm_fpu_div_latency(C_DIV_MANT(i), C_DIV_CHUNK(i)));
    end loop;
    check_lat("lm_math_fpu_div2", v_lat(C_IDX_DIV2), f_lm_fpu_div2_latency);
    for i in 0 to 3 loop
      check_lat("lm_math_fpu_mult_cmplx g_architecture="
                & std_logic'image(C_CMPLX_ARCH(i)) & " g_pipe_stages="
                & integer'image(C_CMPLX_PIPE(i)),
                v_lat(C_IDX_CMPLX + i),
                f_lm_fpu_mult_cmplx_latency(C_CMPLX_ARCH(i), C_CMPLX_PIPE(i)));
    end loop;
    check_lat("lm_math_fix_to_fpu Q9.9 signed", v_lat(C_IDX_F2F),
              f_lm_fix_to_fpu_latency);
    check_lat("lm_math_fix_to_fpu UQ16.16", v_lat(C_IDX_F2F + 1),
              f_lm_fix_to_fpu_latency);
    check_lat("lm_math_fpu_to_fix gen_large_mantissa", v_lat(C_IDX_TOFIX),
              f_lm_fpu_to_fix_latency(23, 13));
    check_lat("lm_math_fpu_to_fix gen_fixbpoint_equal_mantissa",
              v_lat(C_IDX_TOFIX + 1), f_lm_fpu_to_fix_latency(23, 23));
    check_lat("lm_math_fpu_to_fix gen_large_fixbpoint", v_lat(C_IDX_TOFIX + 2),
              f_lm_fpu_to_fix_latency(10, 13));
    check_lat("lm_math_fpu_to_fpu gen_small_to_large", v_lat(C_IDX_TOFPU),
              f_lm_fpu_to_fpu_latency(8, 23, 11, 52));
    check_lat("lm_math_fpu_to_fpu gen_large_to_small", v_lat(C_IDX_TOFPU + 1),
              f_lm_fpu_to_fpu_latency(10, 30, 8, 23));
    --   sqrt: README-documented values, no package function
    check_lat("lm_math_fpu_sqrt normal input", v_lat(C_IDX_SQRT),
              C_SQRT_MANT + 2);
    check_lat("lm_math_fpu_sqrt special input", v_lat(C_IDX_SQRT + 1), 1);

    -- Phase 2: rounding -------------------------------------------------------
    --   settled output for Y, then for X
    drive_rnd_y;
    for i in 1 to 10 loop
      wait until rising_edge(clk_i);
    end loop;
    wait for 1 ns;
    v_dout_y := rnd_dout_o;
    drive_rnd_x;
    for i in 1 to 10 loop
      wait until rising_edge(clk_i);
    end loop;
    wait for 1 ns;
    v_dout_x := rnd_dout_o;
    assert v_dout_x /= v_dout_y
      report "rounding stimulus error: X and Y produce the same dout_o"
      severity failure;
    --   switch to Y; edge 1 samples it
    drive_rnd_y;
    wait until rising_edge(clk_i);
    for k in 1 to C_MAX_EDGES loop
      wait for 1 ns;
      if v_rnd_lat = 0 and rnd_dout_o = v_dout_y then
        v_rnd_lat := k;
      end if;
      wait until rising_edge(clk_i);
    end loop;
    check_lat("lm_math_fpu_rounding", v_rnd_lat, f_lm_fpu_rounding_latency);

    assert v_n_errors = 0
      report "TEST FAILED: " & integer'image(v_n_errors) & " / "
             & integer'image(v_n_checks) & " mismatches"
      severity failure;
    report "TEST PASSED: " & integer'image(v_n_checks) & " checks OK"
      severity note;
    sim_end <= true;
    wait;
  end process proc_check;

end tb;
