# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile and run tb_lm_math_fpu_mult_cmplx
# Usage, from build/questasim (create it first; vsim writes its transcript
# in the folder it starts in): vsim -do ../../sim/questasim/run_tb_lm_math_fpu_mult_cmplx.do
# =============================================================================
do [file join [file dirname [status file]] compile_lib.do]
vcom -2008 -work work [file join $SIM_TB_DIR tb_lm_math_fpu_mult_cmplx.vhd]
vsim -t ps -voptargs="+acc" work.tb_lm_math_fpu_mult_cmplx
run -all
