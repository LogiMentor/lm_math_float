# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Run every testbench in sequence. Every TB is self-checking and ends with
# "TEST PASSED" (severity note) or stops simulation with "TEST FAILED"
# (severity failure). Inspect the transcript and grep for those markers to
# see the per-TB outcome. See TESTPLAN.md for the coverage matrix.
#
# Usage: python3 scripts/run_questa_tests.py (the gating run: counts every
# run and exits non-zero unless all pass). By hand, from build/questasim
# (create it first; vsim writes its transcript in the folder it starts in):
#   vsim -c -do ../../sim/questasim/run_all.do -do "quit -f"
# =============================================================================

set TB_LIST [list \
    tb_lm_math_float_pkg      \
    tb_lm_math_fi_mult        \
    tb_lm_math_int_div        \
    tb_lm_math_fpu_rounding   \
    tb_lm_math_fpu_sum        \
    tb_lm_math_fpu_prod       \
    tb_lm_math_fpu_div        \
    tb_lm_math_fpu_div_rst    \
    tb_lm_math_fpu_div2       \
    tb_lm_math_fpu_sqrt       \
    tb_lm_math_fpu_sqrt_rst   \
    tb_lm_math_fpu_mult_cmplx \
    tb_lm_math_fix_to_fpu     \
    tb_lm_math_fpu_to_fix     \
    tb_lm_math_fpu_to_fpu     \
    tb_lm_math_fpu_to_fpu_s2l \
    tb_lm_math_latency        \
]

# Extra runs with generic overrides, after the default runs (keep in step
# with GENERIC_RUNS in scripts/run_ghdl_tests.py): each entry is a
# testbench and its -g options.
#   4/6 -> 5/20     : C_CAR_W > g_dout_exp in gen_small_to_large
#   11/52 -> 15/112 : g_dout_mant > 64 (double to quad)
#   div2 11/52      : lm_math_fpu_div2 at double precision
#   sqrt 8/23       : lm_math_fpu_sqrt at single precision
#   div 4/3         : lm_math_fpu_div width-generic phases at a small format
#   div 3/2 c4      : lm_math_fpu_div with a single-stage integer divider
#   div 8/23 c25    : lm_math_fpu_div with a single-stage integer divider
#   div 3/9         : lm_math_fpu_div, leading-zero count wider than g_data_exp
#   sum 3/7         : lm_math_fpu_sum, leading-zero count wider than g_data_exp
#   rounding 3/2    : lm_math_fpu_rounding, every input in all five modes
#   rounding 11/52  : lm_math_fpu_rounding at double precision
set GENERIC_RUNS [list \
    [list tb_lm_math_fpu_to_fpu_s2l {-gg_sx_din_exp=4 -gg_sx_din_mant=6 -gg_sx_dout_exp=5 -gg_sx_dout_mant=20}] \
    [list tb_lm_math_fpu_to_fpu_s2l {-gg_sx_din_exp=11 -gg_sx_din_mant=52 -gg_sx_dout_exp=15 -gg_sx_dout_mant=112}] \
    [list tb_lm_math_fpu_div2 {-gg_data_exp=11 -gg_data_mant=52}] \
    [list tb_lm_math_fpu_sqrt {-gg_data_exp=8 -gg_data_mant=23}] \
    [list tb_lm_math_fpu_div {-gg_data_exp=4 -gg_data_mant=3}] \
    [list tb_lm_math_fpu_div {-gg_data_exp=3 -gg_data_mant=2 -gg_chunk_size=4}] \
    [list tb_lm_math_fpu_div {-gg_chunk_size=25}] \
    [list tb_lm_math_fpu_div {-gg_data_exp=3 -gg_data_mant=9}] \
    [list tb_lm_math_fpu_sum {-gg_data_exp=3 -gg_data_mant=7}] \
    [list tb_lm_math_fpu_rounding {-gg_din_exp=3 -gg_din_mant=2}] \
    [list tb_lm_math_fpu_rounding {-gg_din_exp=11 -gg_din_mant=52}] \
]

# From this file's own folder: vsim looks for a relative name in its working
# directory first.
do [file join [file dirname [status file]] compile_lib.do]

# keep the script going across the per-TB "severity failure" assertions
onerror {resume}
onbreak {resume}

# Testbench that failed to compile, or empty. The regression stops there: the
# work library can still hold a copy from an earlier compile, and simulating
# it would report a result for code that is not the current source.
set LM_COMPILE_FAILED ""

foreach tb $TB_LIST {
    puts "==================================================================="
    puts "== Running $tb"
    puts "==================================================================="
    if {[catch {vcom -2008 -work work [file join $SIM_TB_DIR $tb.vhd]}]} {
        set LM_COMPILE_FAILED $tb.vhd
        break
    }
    vsim -t ps -voptargs="+acc" work.$tb
    run -all
    quit -sim
}

foreach run $GENERIC_RUNS {
    if {$LM_COMPILE_FAILED ne ""} { break }
    set tb       [lindex $run 0]
    set generics [lindex $run 1]
    puts "==================================================================="
    puts "== Running $tb $generics"
    puts "==================================================================="
    if {[catch {vcom -2008 -work work [file join $SIM_TB_DIR $tb.vhd]}]} {
        set LM_COMPILE_FAILED $tb.vhd
        break
    }
    eval vsim -t ps {-voptargs=+acc} $generics work.$tb
    run -all
    quit -sim
}

puts "==================================================================="
if {$LM_COMPILE_FAILED ne ""} {
    puts "run_all.do: stopped. $LM_COMPILE_FAILED failed to compile."
} else {
    puts "run_all.do: finished. Search the transcript for 'TEST PASSED' /"
    puts "                       'TEST FAILED' to see per-TB results."
}
puts "==================================================================="
