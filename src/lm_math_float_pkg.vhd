--=============================================================================
-- SPDX-License-Identifier: Apache-2.0
-- Copyright 2026 Logimentor
-- Module Name : lm_math_float_pkg
-- Library     : lm_math_float_lib
-- Project     : LM MATH FLOAT
-- Company     : Logimentor
-- Author      : Logimentor
-------------------------------------------------------------------------------
-- Description : Public package of the floating point arithmetic library.
--               Provides:
--                 * rounding mode constants
--                 * f_lm_*_latency (per-core latency as a function of the
--                   core generics, for integrators)
--
--               The helper functions used inside the cores are in
--               lm_math_float_internal_pkg, which is not part of the API.
--               No external library dependencies.
--
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Revision History:
-- Date  Version  Author      Description
-- 2026  1.0.0    Logimentor  Initial public release.
-- 2026  1.1.0    Logimentor  Per-core latency functions.
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package lm_math_float_pkg is

  -----------------------------------------------------------------------------
  -- Rounding mode constants
  -----------------------------------------------------------------------------
  --* Default: round to nearest (ties up)
  constant C_LM_ROUND_NEAREST : integer := 1;
  --* Round toward +infinity
  constant C_LM_ROUND_INF     : integer := 2;
  --* Round toward -infinity
  constant C_LM_ROUND_NEGINF  : integer := 3;
  --* Round toward zero (simple truncation)
  constant C_LM_ROUND_ZERO    : integer := 4;

  -----------------------------------------------------------------------------
  -- Core latencies
  --   Latency is the number of rising clock edges from the edge that
  --   accepts the input to the edge that produces the result, inclusive
  --   (README.md, "Modules"). For a fixed valid pipeline this equals the
  --   register depth. Pass the generic values used to instantiate the
  --   core. tb_lm_math_latency checks every function against the latency
  --   measured on the RTL.
  --   lm_math_fpu_sqrt has no function: its latency depends on the input
  --   (g_data_mant + 2 for normal inputs, 1 for special inputs); use done_o.
  -----------------------------------------------------------------------------
  --* lm_math_fpu_sum latency (C_PIPE_LATENCY, independent of the generics)
  function f_lm_fpu_sum_latency return natural;

  --* lm_math_fpu_prod latency: g_pipe_stages + 6 (C_PIPE_LATENCY)
  function f_lm_fpu_prod_latency(pipe_stages_i : natural) return natural;

  --* lm_math_fpu_div latency: ceil((g_data_mant + 2) / g_chunk_size) + 7
  --  (dv_o = s_dv(C_INTDIV_LATENCY + 7))
  function f_lm_fpu_div_latency(data_mant_i  : natural;
                                chunk_size_i : natural) return natural;

  --* lm_math_fpu_div2 latency (C_DV_DEPTH, independent of the generics)
  function f_lm_fpu_div2_latency return natural;

  --* lm_math_fpu_mult_cmplx latency: prod + sum for g_architecture = '1',
  --  sum + prod + sum for g_architecture = '0'
  function f_lm_fpu_mult_cmplx_latency(architecture_i : std_logic;
                                       pipe_stages_i  : natural) return natural;

  --* lm_math_fpu_rounding latency, inputs to dout_o (no handshake)
  function f_lm_fpu_rounding_latency return natural;

  --* lm_math_fix_to_fpu latency (independent of the generics)
  function f_lm_fix_to_fpu_latency return natural;

  --* lm_math_fpu_to_fix latency: depends on the generate branch selected by
  --  g_din_mant and g_fix_bpoint
  function f_lm_fpu_to_fix_latency(din_mant_i   : natural;
                                   fix_bpoint_i : natural) return natural;

  --* lm_math_fpu_to_fpu latency: depends on the generate branch selected by
  --  the input and output widths
  function f_lm_fpu_to_fpu_latency(din_exp_i   : natural;
                                   din_mant_i  : natural;
                                   dout_exp_i  : natural;
                                   dout_mant_i : natural) return natural;

end package lm_math_float_pkg;


library lm_math_float_lib;
use lm_math_float_lib.lm_math_float_internal_pkg.all;

package body lm_math_float_pkg is

  -----------------------------------------------------------------------------
  -- Core latencies
  --   Each value is the named core's latency under the README convention.
  --   For a core with a fixed valid pipeline this equals the register
  --   depth of that pipeline. lm_math_fpu_rounding has no valid pipeline:
  --   its value counts the register stages from the inputs to dout_o.
  --   lm_math_fpu_sqrt has no function (see the declarations above).
  --   Changing a core's pipeline requires updating its function here;
  --   tb_lm_math_latency fails otherwise.
  -----------------------------------------------------------------------------
  function f_lm_fpu_sum_latency return natural is
    --   lm_math_fpu_sum: C_PIPE_LATENCY (9 shift stages + registered dv_o)
    constant C_SUM_LATENCY : natural := 10;
  begin
    return C_SUM_LATENCY;
  end function;

  function f_lm_fpu_prod_latency(pipe_stages_i : natural) return natural is
    --   lm_math_fpu_prod: C_PIPE_LATENCY = 1 load + g_pipe_stages
    --   multiplier + 5 post-processing and rounding stages
    constant C_FIXED_STAGES : natural := 6;
  begin
    assert pipe_stages_i >= 2
      report "lm_math_float_pkg.f_lm_fpu_prod_latency: pipe_stages_i must "
             & "be >= 2 (lm_math_fpu_prod rejects smaller values)."
      severity failure;
    return pipe_stages_i + C_FIXED_STAGES;
  end function;

  function f_lm_fpu_div_latency(data_mant_i  : natural;
                                chunk_size_i : natural) return natural is
    --   lm_math_fpu_div: dv_o = s_dv(C_INTDIV_LATENCY + 7), where
    --   C_INTDIV_LATENCY = f_div_ceil(C_DATA_W + 1, g_chunk_size) and
    --   C_DATA_W = g_data_mant + 1
    constant C_FIXED_STAGES : natural := 7;
  begin
    return f_div_ceil(data_mant_i + 2, chunk_size_i) + C_FIXED_STAGES;
  end function;

  function f_lm_fpu_div2_latency return natural is
    --   lm_math_fpu_div2: C_DV_DEPTH
    constant C_DIV2_LATENCY : natural := 2;
  begin
    return C_DIV2_LATENCY;
  end function;

  function f_lm_fpu_mult_cmplx_latency(architecture_i : std_logic;
                                       pipe_stages_i  : natural) return natural is
    variable v_latency : natural;
  begin
    assert architecture_i = '0' or architecture_i = '1'
      report "lm_math_float_pkg.f_lm_fpu_mult_cmplx_latency: architecture_i "
             & "must be '0' (3 multipliers) or '1' (4 multipliers)."
      severity failure;
    if architecture_i = '1' then
      --   gen_4_mult_struct: prod -> sum
      v_latency := f_lm_fpu_prod_latency(pipe_stages_i) + f_lm_fpu_sum_latency;
    else
      --   gen_3_mult_struct: sum -> prod -> sum
      v_latency := f_lm_fpu_sum_latency + f_lm_fpu_prod_latency(pipe_stages_i)
                   + f_lm_fpu_sum_latency;
    end if;
    return v_latency;
  end function;

  function f_lm_fpu_rounding_latency return natural is
    --   lm_math_fpu_rounding: proc_rounding + proc_go_out
    constant C_ROUNDING_LATENCY : natural := 2;
  begin
    return C_ROUNDING_LATENCY;
  end function;

  function f_lm_fix_to_fpu_latency return natural is
    --   lm_math_fix_to_fpu: s_dv_d depth
    constant C_FIX_TO_FPU_LATENCY : natural := 4;
  begin
    return C_FIX_TO_FPU_LATENCY;
  end function;

  function f_lm_fpu_to_fix_latency(din_mant_i   : natural;
                                   fix_bpoint_i : natural) return natural is
    --   lm_math_fpu_to_fix: s_dv_sr depth of the selected generate branch
    constant C_EQUAL_MANTISSA_LATENCY : natural := 4;  -- gen_fixbpoint_equal_mantissa
    constant C_OTHER_LATENCY          : natural := 5;  -- gen_large_mantissa, gen_large_fixbpoint
    variable v_latency                : natural;
  begin
    --   mirrors C_SHAPE_OK of lm_math_fpu_to_fix
    assert (din_mant_i >= fix_bpoint_i + 3) or (fix_bpoint_i >= din_mant_i)
      report "lm_math_float_pkg.f_lm_fpu_to_fix_latency: unsupported "
             & "combination (din_mant_i = fix_bpoint_i + 1 or + 2)."
      severity failure;
    if fix_bpoint_i = din_mant_i then
      v_latency := C_EQUAL_MANTISSA_LATENCY;
    else
      v_latency := C_OTHER_LATENCY;
    end if;
    return v_latency;
  end function;

  function f_lm_fpu_to_fpu_latency(din_exp_i   : natural;
                                   din_mant_i  : natural;
                                   dout_exp_i  : natural;
                                   dout_mant_i : natural) return natural is
    --   lm_math_fpu_to_fpu: dv register depth of the selected generate branch
    constant C_SMALL_TO_LARGE_LATENCY : natural := 2;  -- s_dv -> s_dv_o
    constant C_LARGE_TO_SMALL_LATENCY : natural := 3;  -- s_dv_sr
    constant C_SMALL_TO_LARGE         : boolean :=
      din_exp_i < dout_exp_i and din_mant_i < dout_mant_i;
    constant C_LARGE_TO_SMALL         : boolean :=
      din_exp_i > dout_exp_i and din_mant_i >= dout_mant_i + 2;
    variable v_latency                : natural;
  begin
    --   mirrors C_SHAPE_OK of lm_math_fpu_to_fpu
    assert C_SMALL_TO_LARGE or C_LARGE_TO_SMALL
      report "lm_math_float_pkg.f_lm_fpu_to_fpu_latency: unsupported "
             & "combination (equal sizes or mixed grow/shrink)."
      severity failure;
    if C_SMALL_TO_LARGE then
      v_latency := C_SMALL_TO_LARGE_LATENCY;
    else
      v_latency := C_LARGE_TO_SMALL_LATENCY;
    end if;
    return v_latency;
  end function;

end package body lm_math_float_pkg;
