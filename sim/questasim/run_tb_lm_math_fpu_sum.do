# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_sum
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_sum.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_sum.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format, then the generic override registered in run_all.do and
# scripts/run_ghdl_tests.py:
#   3/7: leading-zero count wider than g_data_exp (phase L only, with the
#        special phase)
foreach generics [list \
    {} \
    {-gg_data_exp=3 -gg_data_mant=7} \
] {
    puts "== Running tb_lm_math_fpu_sum $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_sum
    run -all
    quit -sim
}
