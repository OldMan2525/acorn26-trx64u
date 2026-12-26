# Out-of-context synth of the frame writer alone (rtl/acorn26_fbw.v) for xc7a50tfgg484-1: does its line buffer map to block RAM?
# (2026-12-23: two write statements made Vivado build it from 65,536 flip-flops and the 0.3.7 build ran out of the chip.)
# Run (VM, from a clone of this repo):  vivado -mode batch -nojournal -nolog -source cores/acorn26/tools/fbw_synth.tcl
# Expected: "=== fbw RAMB36 2 RAMB18 0" and a few hundred LUTs / under 1,000 flip-flops.
set here [file dirname [file normalize [info script]]]
read_verilog -sv [file join $here .. rtl acorn26_fbw.v]
synth_design -top acorn26_fbw -part xc7a50tfgg484-1 -mode out_of_context
set r36 [llength [get_cells -hier -filter {REF_NAME == RAMB36E1}]]
set r18 [llength [get_cells -hier -filter {REF_NAME == RAMB18E1}]]
set ff  [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]
set lut [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]]
puts "=== fbw RAMB36 $r36 RAMB18 $r18"
puts "=== fbw LUT $lut FF $ff"
