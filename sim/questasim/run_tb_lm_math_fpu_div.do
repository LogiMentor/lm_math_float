# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_div
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_div.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_div.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format, then the generic overrides registered in run_all.do and
# scripts/run_ghdl_tests.py:
#   4/3      : the width-generic phases only (P, E, R, L)
#   3/2, c4  : single-stage integer divider (g_chunk_size >= g_data_mant + 2)
#   8/23, c25: single-stage integer divider at single precision
#   3/9      : leading-zero count wider than g_data_exp
foreach generics [list \
    {} \
    {-gg_data_exp=4 -gg_data_mant=3} \
    {-gg_data_exp=3 -gg_data_mant=2 -gg_chunk_size=4} \
    {-gg_chunk_size=25} \
    {-gg_data_exp=3 -gg_data_mant=9} \
] {
    puts "== Running tb_lm_math_fpu_div $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_div
    run -all
    quit -sim
}
