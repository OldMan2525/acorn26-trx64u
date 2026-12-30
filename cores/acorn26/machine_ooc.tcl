# SPDX-License-Identifier: GPL-3.0-or-later
# acorn26: the Archimedes machine (archimedes_top) synthesised out of context with -flatten_hierarchy none, for the full build (mono/build_mono.tcl).
# Why: Vivado 2024.1 segfaults in "Cross Boundary and Area Optimization" when the machine is flattened with the rest (OOC archimedes_top,
# OOC a23_core, the full build; keep_hierarchy attributes on the a23 did not help); the a23 alone synthesises with the hierarchy kept (DECISIONS D17).
# Run by mono/build_mono.tcl in its own Vivado process:  vivado -mode batch -source <this file>, with A26_OOC_OUT = the build's output directory.
# Writes $out/machine.dcp (the netlist) and $out/machine_stub.v (the black box the full build reads in place of the sources).
# Paths: the sources are found from this file's own place (cores/acorn26/), so the working directory does not matter; the script then changes into $out,
# so nothing is written into the tree's host/ folder. (S5: podule_ide.sv reads no ROM file any more, the application writes the podule's ROM.)
set here [file dirname [file normalize [info script]]]
set out  [file normalize $::env(A26_OOC_OUT)]
set src  $here/rtl/src
# the chip: build_mono.tcl hands over its own (A26_OOC_PART), so the machine's netlist is always for the chip of the full build; default the XC7A50T
set part xc7a50tfgg484-1
if {[info exists ::env(A26_OOC_PART)] && $::env(A26_OOC_PART) ne ""} { set part $::env(A26_OOC_PART) }
puts "=== machine OOC: part $part"
file mkdir $out/rtl
cd $out
set skip [list sram_byte_en.v sram_line_en.v a23_barrel_shift_fpga.v a23_decompile.v debug_functions.v memory_configuration.v a23_config_defines.v a23_localparams.v a23_functions.v]
set files {}
foreach f [glob -nocomplain $src/*.v $src/*.sv $src/amber/*.v $src/vidc/*.v $src/fdc/*.v $src/fdc/*.sv] {
    if {[lsearch $skip [file tail $f]] >= 0} continue
    lappend files $f
}
lappend files $here/rtl/trx/acorn26_ram_gen.v
foreach f $files { read_verilog -sv $f }
puts "=== machine OOC: [llength $files] files"
# the two clocks for synthesis' timing-driven choices (acorn26_clocks: 42 MHz, 96.923 MHz)
set fh [open $out/machine_ooc.xdc w]
puts $fh "create_clock -name a26_sys -period 23.810 \[get_ports CLKCPU_I\]"
puts $fh "create_clock -name a26_pix -period 10.317 \[get_ports CLKPIX_I\]"
puts $fh "set_clock_groups -asynchronous -group a26_sys -group a26_pix"
close $fh
read_xdc -mode out_of_context $out/machine_ooc.xdc
synth_design -top archimedes_top -part $part -mode out_of_context -flatten_hierarchy none -include_dirs [list $src/amber]
write_checkpoint -force $out/machine.dcp
write_verilog -force -mode synth_stub $out/machine_stub.v
report_utilization -hierarchical -hierarchical_depth 3 -file $out/machine_util.rpt
puts "=== machine OOC done"
