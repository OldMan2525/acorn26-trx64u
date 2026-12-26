# Out-of-context synth of the S4 and S5 blocks (keyboard controller, CMOS RAM, sound; disks, IDE card) for xc7a50tfgg484-1: do their memories map to RAM?
# Run (VM):  vivado -mode batch -nojournal -nolog -source cores/acorn26/tools/s4_synth.tcl
# S5: acorn26_disk no block RAM, LUTRAM > 0, FF under 1200; podule_ide (the IDE card: drives, sector buffer, 16 KB ROM) RAMB36 4, RAMB18 1, FF under 600.
# Expected: acorn26_cmos RAMB18 2 (or RAMB36 1); acorn26_kart no block RAM, some LUT RAM (LUTRAM > 0), under 500 flip-flops; acorn26_audio under 300 flip-flops.
set here [file dirname [file normalize [info script]]]
set res {}
foreach top {acorn26_kart acorn26_cmos acorn26_audio acorn26_disk podule_ide} {
  create_project -in_memory -part xc7a50tfgg484-1
  read_verilog -sv [file join $here .. rtl src EEPROM_24C0x.sv]
  if {$top eq "podule_ide"} {
    read_verilog -sv [list [file join $here .. rtl src podule_ide.sv] [file join $here .. rtl src acorn26_ata.v]]
  } else {
    read_verilog [file join $here .. rtl $top.v]
  }
  if {$top eq "acorn26_disk"} { read_verilog [file join $here .. rtl trx acorn26_mem.v] }   ;# acorn26_afifo
  synth_design -top $top -part xc7a50tfgg484-1 -mode out_of_context
  set r36 [llength [get_cells -quiet -hier -filter {REF_NAME == RAMB36E1}]]
  set r18 [llength [get_cells -quiet -hier -filter {REF_NAME == RAMB18E1}]]
  set lr  [llength [get_cells -quiet -hier -filter {REF_NAME =~ RAM32* || REF_NAME =~ RAM64* || REF_NAME =~ RAMD* || REF_NAME =~ RAMS*}]]
  set ff  [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]
  set lut [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == LUT}]]
  lappend res "=== $top RAMB36 $r36 RAMB18 $r18 LUTRAM $lr LUT $lut FF $ff"
  close_project
}
# the VIDC's video FIFO at 32 words (rtl/src/vidc/vidc.v, 2026-12-23): LUT RAM, under 100 flip-flops
create_project -in_memory -part xc7a50tfgg484-1
read_verilog -sv [file join $here .. rtl src vidc vidc_async_fifo.v]
synth_design -top vidc_async_fifo -generic ADDR_WIDTH=5 -part xc7a50tfgg484-1 -mode out_of_context
lappend res "=== vidc_async_fifo LUTRAM [llength [get_cells -quiet -hier -filter {REF_NAME =~ RAM*}]] LUT [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == LUT}]] FF [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]"
close_project
# the floppy controller (D34): the drives' motors must be alive. With a motor net that nothing drives, `rate` never counts and Vivado removes it: rate_reg 0. Expected: over 30.
create_project -in_memory -part xc7a50tfgg484-1
read_verilog -sv [list [file join $here .. rtl src fdc fdc1772.sv] [file join $here .. rtl src fdc floppy.v]]
synth_design -top fdc1772 -generic EXT_MOTOR=1'b1 -generic CLK_EN=16'd7000 -part xc7a50tfgg484-1 -mode out_of_context
lappend res "=== fdc1772 rate_reg [llength [get_cells -quiet -hier -filter {NAME =~ *rate_reg*}]] current_track_reg [llength [get_cells -quiet -hier -filter {NAME =~ *current_track_reg*}]] LUT [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == LUT}]] FF [llength [get_cells -quiet -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]"
close_project
foreach r $res { puts $r }
