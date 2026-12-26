# S1: out-of-context synth of archimedes_top for xc7a50tfgg484-1 (utilization only).
# Run from anywhere:  vivado -mode batch -source /w/cores/acorn26/synth_check.tcl
set here [file dirname [file normalize [info script]]]
set src  $here/rtl/src
set out  /tmp/acorn26-synth-out
if {![file isdirectory /w]} { set out [file normalize $here/../../acorn26-synth-out] }
file mkdir $out/rtl
cd $out

set skip [list sram_byte_en.v sram_line_en.v a23_barrel_shift_fpga.v a23_decompile.v debug_functions.v memory_configuration.v a23_config_defines.v a23_localparams.v a23_functions.v]
set files {}
foreach f [glob -nocomplain $src/*.v $src/*.sv $src/amber/*.v $src/vidc/*.v $src/fdc/*.v $src/fdc/*.sv] {
    if {[lsearch $skip [file tail $f]] >= 0} continue
    lappend files $f
}
lappend files $here/rtl/trx/acorn26_ram_gen.v $here/rtl/trx/acorn26_mem.v $here/rtl/trx/acorn26_clocks.v
foreach f $files {
    read_verilog -sv $f   ;# all as SystemVerilog: upstream relies on Quartus leniency (parameter without default, declarations in unnamed blocks)
}
puts "=== files read: [llength $files]"
# A26_TOP (environment) picks the top: the whole machine by default, or one block (a23_core, memc, vidc, ioc, fdc1772, podule_ide), each in its
# own Vivado run so a crash in one leaves the others' numbers (2026-12-15: the whole machine crashed Vivado in Cross Boundary optimisation);
# also acorn26_mem (S2). A26_FLAT (environment) sets -flatten_hierarchy (default rebuilt; none to test the a23 segfault).
set top archimedes_top
if {[info exists ::env(A26_TOP)] && $::env(A26_TOP) ne ""} { set top $::env(A26_TOP) }
set gen {}
if {$top eq "archimedes_top" || $top eq "vidc"} { set gen [list -generic CLKCPU=42000000] }
puts "=== top: $top"
set flat rebuilt
if {[info exists ::env(A26_FLAT)] && $::env(A26_FLAT) ne ""} { set flat $::env(A26_FLAT) }
puts "=== flatten: $flat"
synth_design -top $top -part xc7a50tfgg484-1 -mode out_of_context {*}$gen -include_dirs $src/amber -flatten_hierarchy $flat
puts "=== utilization (hierarchical, depth 3)"
report_utilization -hierarchical -hierarchical_depth 3
report_utilization -file $out/util_hier.rpt -hierarchical -hierarchical_depth 3
puts "=== done"
