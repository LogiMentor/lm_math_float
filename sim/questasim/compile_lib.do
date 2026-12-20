# =============================================================================
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Logimentor
# Compile script for the lm_math_float_lib library
# Usage   : do compile_lib.do
# Sources : ../../src/*.vhd
# =============================================================================

# Locate this script from QuestaSim's "status file", the path of the running
# .do file. [info script] does not name a .do file run with "do" (it returns
# the tool's own startup script), so it cannot be used here.
if {[catch {status file} LM_THIS_DO] || $LM_THIS_DO eq ""} {
    error "compile_lib.do: cannot find its own path; run it with 'do' from QuestaSim or ModelSim"
}
set SCRIPT_DIR [file normalize [file dirname $LM_THIS_DO]]
set REPO_ROOT  [file normalize [file join $SCRIPT_DIR ../..]]
set SRC        [file join $REPO_ROOT src]
set SIM_TB_DIR [file join $REPO_ROOT sim]
set BUILD_DIR  [file join $REPO_ROOT build questasim]

# Every build product (libraries, modelsim.ini, vsim.wlf, transcript) goes
# under build/questasim. Redirect the transcript there unless vsim already
# writes it there (vsim -l build/questasim/transcript, as
# scripts/run_questa_tests.py does): re-targeting the current file would
# truncate it. vsim writes the first lines of a transcript started without
# -l into the folder it was started in.
file mkdir $BUILD_DIR
set LM_TRANSCRIPT [file join $BUILD_DIR transcript]
set LM_CURRENT_TRANSCRIPT [transcript file]
if {$LM_CURRENT_TRANSCRIPT ne ""
    && [file normalize $LM_CURRENT_TRANSCRIPT] ne [file normalize $LM_TRANSCRIPT]} {
    transcript file $LM_TRANSCRIPT
}
cd $BUILD_DIR

# wipe previous compilation if present
if {[file exists lm_math_float_lib]} { vdel -all -lib lm_math_float_lib }
if {[file exists work]}              { vdel -all -lib work }

vlib lm_math_float_lib
vmap lm_math_float_lib lm_math_float_lib
vlib work

# 1) support packages -- no external dependencies; the public package body
#    uses the internal package
vcom -2008 -work lm_math_float_lib $SRC/lm_math_float_internal_pkg.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_float_pkg.vhd

# 2) leaf modules that depend only on the package
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fi_mult.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_int_div.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_rounding.vhd

# 3) intermediate modules
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_sum.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_prod.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_div.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_div2.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_sqrt.vhd

# 4) top-level conversions / composite modules
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fix_to_fpu.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_to_fix.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_to_fpu.vhd
vcom -2008 -work lm_math_float_lib $SRC/lm_math_fpu_mult_cmplx.vhd

puts "compile_lib.do: lm_math_float_lib compiled."
