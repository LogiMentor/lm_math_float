# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_to_fpu_s2l
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_to_fpu_s2l.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_to_fpu_s2l.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format (half to single), then the generic overrides registered in
# run_all.do and scripts/run_ghdl_tests.py:
#   4/6 -> 5/20     : C_CAR_W > g_dout_exp in gen_small_to_large
#   11/52 -> 15/112 : g_dout_mant > 64 (double to quad)
foreach generics [list \
    {} \
    {-gg_sx_din_exp=4 -gg_sx_din_mant=6 -gg_sx_dout_exp=5 -gg_sx_dout_mant=20} \
    {-gg_sx_din_exp=11 -gg_sx_din_mant=52 -gg_sx_dout_exp=15 -gg_sx_dout_mant=112} \
] {
    puts "== Running tb_lm_math_fpu_to_fpu_s2l $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_to_fpu_s2l
    run -all
    quit -sim
}
