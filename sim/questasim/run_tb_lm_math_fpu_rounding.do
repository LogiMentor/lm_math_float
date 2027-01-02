# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_rounding
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_rounding.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_rounding.vhd]

# keep the script going across the "severity failure" assertions
onerror {resume}
onbreak {resume}

# default format, then the generic overrides registered in run_all.do and
# scripts/run_ghdl_tests.py:
#   3/2  : every input (car, fraction, G, R, S, sign) in all five modes
#   11/52: double precision
foreach generics [list \
    {} \
    {-gg_din_exp=3 -gg_din_mant=2} \
    {-gg_din_exp=11 -gg_din_mant=52} \
] {
    puts "== Running tb_lm_math_fpu_rounding $generics"
    eval vsim -t ps {-voptargs=+acc} $generics work.tb_lm_math_fpu_rounding
    run -all
    quit -sim
}
