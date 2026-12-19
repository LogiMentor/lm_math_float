# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_div2
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_div2.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_div2.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format, then the generic override registered in run_all.do and
# scripts/run_ghdl_tests.py:
#   11/52 : double precision (default single)
foreach generics [list \
    {} \
    {-gg_data_exp=11 -gg_data_mant=52} \
] {
    puts "== Running tb_lm_math_fpu_div2 $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_div2
    run -all
    quit -sim
}
