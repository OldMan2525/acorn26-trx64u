# Out-of-context synth of the picture path (D41) for xc7a50tfgg484-1: do the line RAMs map to block RAM, and is any path far too long? A few minutes.
# Run (VM):  vivado -mode batch -nojournal -nolog -source cores/acorn26/tools/video_synth.tcl
# Expected: acorn26_fbw RAMB36 2, FF under 1,000; av_rgb RAMB36 4, LUTRAM 0; pix_layer RAMB36 2 or more, a small LUTRAM (the reads in flight); no WNS under -1.0
# (an estimate before placement; the build decides). 2026-12-23: two write statements once made Vivado build the writer's buffer from 65,536 flip-flops.
set here [file dirname [file normalize [info script]]]
set hd [file join $here .. mono host]
set res {}
foreach {top files gen clocks} [list \
  acorn26_fbw [list [file join $here .. rtl acorn26_fbw.v]] {} {clk 10.317 ui_clk 13.333} \
  av_rgb      [list [file join $hd av_rgb.v]] {-generic PORT=0 -generic AW=8} {clk 30.5 ui_clk 13.333 cpu_clk 10.0} \
  pix_layer   [list [file join $hd pix_layer.v]] {} {clk 6.734 ui_clk 13.333 clk_sys 10.0 vclk 30.5}] {
  create_project -in_memory -part xc7a50tfgg484-1
  read_verilog -sv $files
  synth_design -top $top {*}$gen -part xc7a50tfgg484-1 -mode out_of_context
  foreach {c p} $clocks { create_clock -name $c -period $p [get_ports $c] }
  set_clock_groups -asynchronous {*}[concat {*}[lmap {c p} $clocks { list -group [get_clocks $c] }]]
  set wns [get_property SLACK [get_timing_paths -max_paths 1]]
  set r36 [llength [get_cells -quiet -hier -filter {REF_NAME == RAMB36E1}]]
  set r18 [llength [get_cells -quiet -hier -filter {REF_NAME == RAMB18E1}]]
  set lr  [llength [get_cells -quiet -hier -filter {REF_NAME =~ RAM32* || REF_NAME =~ RAM64* || REF_NAME =~ RAMD* || REF_NAME =~ RAMS* || REF_NAME =~ RAM128* || REF_NAME =~ RAM256*}]]
  set ff  [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]
  set lut [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == LUT}]]
  lappend res "=== $top RAMB36 $r36 RAMB18 $r18 LUTRAM $lr LUT $lut FF $ff WNS(estimate) $wns"
  close_project
}
foreach r $res { puts $r }
