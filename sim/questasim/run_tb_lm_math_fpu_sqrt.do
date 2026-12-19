# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_sqrt
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_sqrt.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_sqrt.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format, then the generic override registered in run_all.do and
# scripts/run_ghdl_tests.py:
#   8/23 : single precision (default double)
foreach generics [list \
    {} \
    {-gg_data_exp=8 -gg_data_mant=23} \
] {
    puts "== Running tb_lm_math_fpu_sqrt $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_sqrt
    run -all
    quit -sim
}
