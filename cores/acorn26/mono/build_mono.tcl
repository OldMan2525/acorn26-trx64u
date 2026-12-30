# The Acorn Archimedes as a LARGE core (2026-12-16), built like the PET's and the Archimedes's build_mono.tcl (which follow the C264's, T164 WP19b, T164 3a Q1):
# one full bitstream of the XC7A50T, no partition.
# Flow of cores/c264/mono/build_mono.tcl: the host top (mono/host/top.v, a copy) and layer2_acorn26 (as the module "layer2" top.v instantiates) in ONE design: no HD.RECONFIGURABLE,
# no pb_l1 / pb_l2 / pb_cpu pblocks, no ICAP swap. ONE out-of-context checkpoint, the Archimedes machine (archimedes_top): Vivado 2024.1 segfaults in "Cross Boundary and Area
# Optimization" when the machine is flattened with the rest (DECISIONS D17), so cores/acorn26/machine_ooc.tcl synthesises it in a second Vivado process (-flatten_hierarchy none,
# machine.dcp + machine_stub.v), the full build reads the stub (a black box) in place of rtl/src and rtl/trx/acorn26_ram_gen.v, and right after synth_design the netlist
# is linked into the black box with read_checkpoint -cell.
# Pins and timing constraints are the host's own (mono/host/*.xdc) plus the core's cores/acorn26/acorn26.xdc. The sources are the core's (cores/acorn26/rtl, layer2_acorn26.v).
# Nothing under host/ is edited: Vivado's working directory is host/ and this script is read from cores/acorn26/mono/. The cache sizes of the host's RISC-V are the host's.
#
# Environment (all optional):
#   TRX_BUILD     output directory under host/ (default build_mono)
#   TRX_STOP      synth | place | route (default route = also writes the bitstream)
#   TRX_FEATURES  host blocks: a list of uci, jtag, streams (default "jtag": the DFX build's host)
#   TRX_DEFS      extra Verilog defines for the whole design, space separated
# T164 3a Q1 (Alex, 2026-11-01: "Copies instead."): the host files this build reads are this core's OWN COPY in cores/acorn26/mono/host/ ($hd; mono/host/FROM says where they
# come from and what was edited). A change in host/ moves neither this core's cache key nor this build; a host fix gets here only by copying it in on purpose. Vivado's working
# directory stays host/ for the output directory and the ../vendor, ../tools, ../cores paths; no host file is read from it. Where a comment below says host/X, it means mono/host/X.
set part xc7a50tfgg484-1
set bdir build_mono
if {[info exists ::env(TRX_BUILD)] && $::env(TRX_BUILD) ne ""} { set bdir $::env(TRX_BUILD) }
set stop route
if {[info exists ::env(TRX_STOP)] && $::env(TRX_STOP) ne ""} { set stop $::env(TRX_STOP) }
set fpga_type 2
set core ../vendor/icepi
source ../tools/vivado_lib.tcl
set common ../cores/common
set hd     ../cores/acorn26/mono/host

file mkdir $bdir
set ::trx_build $bdir
set ::env(TRX_MONO) 1


# the host's VHDL list (Gideon's blocks, the RISC-V with its caches)
source $hd/gideon_vhdl.tcl
# Defines: the host's switches from TRX_FEATURES (as the reference core derives them) and the variant's
set trx_on {jtag}
if {[info exists ::env(TRX_FEATURES)] && $::env(TRX_FEATURES) ne ""} { set trx_on [split $::env(TRX_FEATURES) ", "] }
set defs {}
if {"uci" ni $trx_on}     { lappend defs NO_UCI }
if {"jtag" ni $trx_on}    { lappend defs NO_JTAG_DBG }
if {"streams" ni $trx_on} { lappend defs NO_STREAMS }
if {[info exists ::env(TRX_DEFS)]} { foreach d $::env(TRX_DEFS) { lappend defs $d } }
set defs [lsort -unique $defs]
set synth_defs {}
foreach d $defs { lappend synth_defs -verilog_define $d }
puts "=== T164 mono: defines $defs"

create_project -in_memory -part $part
set_property target_language Verilog [current_project]
set_msg_config -id {Project 1-486} -new_severity INFO

trx_ip gt_hdmi xilinx.com:ip:gtwizard [list \
  CONFIG.identical_val_tx_line_rate {1.5} \
  CONFIG.identical_val_tx_reference_clock {150.000} \
  CONFIG.identical_val_rx_line_rate {1.5} \
  CONFIG.identical_val_rx_reference_clock {150.000} \
  CONFIG.identical_val_no_rx {true} \
  CONFIG.gt0_val {true} CONFIG.gt1_val {true} CONFIG.gt2_val {true} CONFIG.gt3_val {true} \
  CONFIG.gt0_val_tx_refclk {REFCLK0_Q0} CONFIG.gt1_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt2_val_tx_refclk {REFCLK0_Q0} CONFIG.gt3_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt0_val_encoding {None} CONFIG.gt0_val_tx_data_width {20} CONFIG.gt0_val_tx_int_datawidth {20} \
  CONFIG.gt0_val_txbuf_en {true} CONFIG.gt0_usesharedlogic {1} CONFIG.gt_val_drp {false} \
]

# host (the file list of host/build.tcl as in cores/amiga1200/mono/build_mono.tcl)
read_verilog -sv $hd/hdmi_gtp.v
# T164 G4: the encoder is mono/host/hdmi_enc (six forked files); the three unforked ones come from the vendor tree
read_verilog -sv [list {*}[glob $hd/hdmi_enc/*.sv] $hd/hdmi_enc/hdmi.v $core/hdmi/audio_sample_packet.sv $core/hdmi/audio_info_frame.sv \
  $core/hdmi/source_product_description_info_frame.sv]
read_verilog [list $hd/top.v $hd/vic_scaler.v $hd/pal_ram.v $hd/hdmi_out.v $hd/hdmi_timing.v $hd/mode_req.v $hd/cdce_mode.v $hd/tmds_rep.v $hd/mode_ctl.v $hd/c64u_keyboard.v $hd/bling_keyboard.v $hd/jtag_dbg.v $hd/ddr2_port.v $hd/ddr2_ctrl.v $hd/ddr2_lean.v $hd/cal_seq.v $hd/i2s_out.v $hd/trx_gain.v $hd/trx_tone.v $hd/portlock_clk.v $hd/esp_ctl.v $hd/ui_buttons.v \
  $hd/con_ring.v $hd/pktport_host.v $hd/app_i2c.v $hd/overlay.v $hd/usb_phy.v $common/iec_bus.v \
  $hd/cart_fill.v $common/trx_io.v $common/trx_sys.v $common/dma_win.v $hd/pix_layer.v $hd/c64_text.v $common/trx_engine.v \
  $common/drv_dbg.v $hd/app_input.v $hd/rv_dbg.v $hd/bling_io.v $hd/case_leds.v $hd/reu_ddr_map.v $hd/dfx_decouple.v]
read_vhdl -library work $gvhdl

# layer 2: layer2_acorn26.v becomes the module "layer2" that top.v instantiates (top.v passes no parameters)
set fh [open ../cores/acorn26/layer2_acorn26.v]; set txt [read $fh]; close $fh
set n [regsub {module layer2_acorn26 } $txt {module layer2 } txt]
if {$n != 1} { error "layer2_acorn26.v: 'module layer2_acorn26 ' not found exactly once" }
set fh [open $bdir/layer2_mono.v w]; puts -nonewline $fh $txt; close $fh

# the machine (Archie_MiSTer's archimedes_top with the Amber a23, MEMC, VIDC, IOC, WD1772 and IDE, rtl/src + rtl/trx/acorn26_ram_gen.v) out of context, in a second Vivado process:
# bdir/machine.dcp and bdir/machine_stub.v
set ac ../cores/acorn26
set a26_out [file normalize $bdir]
set ::env(A26_OOC_OUT) $a26_out
set ::env(A26_OOC_PART) $part   ;# the chip of this build (tools/mono_part.py exchanges it for the XC7A100T)
puts "=== acorn26: machine out of context (log $a26_out/machine_ooc.log)"
if {[catch {exec vivado -mode batch -nojournal -log $a26_out/machine_ooc.log -source $ac/machine_ooc.tcl >@ stdout 2>@ stderr} a26_err]} {
  if {![file exists $a26_out/machine.dcp]} { error "acorn26: the machine's out-of-context synthesis failed ($a26_err); see $a26_out/machine_ooc.log" }
}
if {![file exists $a26_out/machine.dcp] || ![file exists $a26_out/machine_stub.v]} { error "acorn26: no machine.dcp / machine_stub.v in $a26_out" }

# our glue (rtl/*.v: the register block, frame writer, dummy raster, clock load, test picture; rtl/trx: the clocks and the DDR2 memory controller, not acorn26_ram_gen.v, which is the machine's),
# layer 2, and the machine's black-box stub
set glue [lsort [glob $ac/rtl/*.v]]
foreach f [lsort [glob $ac/rtl/trx/*.v]] { if {[file tail $f] ne "acorn26_ram_gen.v"} { lappend glue $f } }
read_verilog -sv $ac/rtl/src/EEPROM_24C0x.sv      ;# S4: the I2C slave in acorn26_cmos.v (upstream's; in the glue, not in the machine)
read_verilog [concat $glue [list $bdir/layer2_mono.v $a26_out/machine_stub.v]]

# T259 P6: the A/V port - the Archimedes' video is not connected yet (a test picture in a frame buffer), so the analogue picture is the host's scan-out of the frame buffer
# (mono/host/av_rgb.v in hdmi_out.v) with the foundation block
read_verilog [list $hd/av_rgb.v $common/av_port.v]

read_xdc $hd/ddr2_pins.xdc
read_xdc $hd/pins.xdc
read_xdc $hd/gtp_pins.xdc
read_xdc $hd/usb_pins.xdc
read_xdc ../cores/acorn26/mono/avid_pins.xdc
read_xdc ../cores/acorn26/acorn26.xdc

set incs [list $core $hd]
synth_design -top top -part $part -generic FPGA_TYPE=$fpga_type -include_dirs $incs {*}$synth_defs
# link the machine's netlist into the black box (the stub's archimedes_top, one cell in layer2)
set a26_c [get_cells -hier -filter {REF_NAME == archimedes_top}]
if {[llength $a26_c] != 1} { error "acorn26: [llength $a26_c] cells of archimedes_top after synthesis (want 1)" }
puts "=== acorn26: linking $a26_out/machine.dcp into $a26_c"
read_checkpoint -cell $a26_c $a26_out/machine.dcp
report_utilization -file $bdir/utilization_synth.rpt
report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier_synth.rpt
# into the log (the output directory does not outlive the build): the totals, and the Archimedes' modules with LUTs, LUT RAM, RAMB36, RAMB18, DSP
set fh [open $bdir/utilization_synth.rpt]
foreach ln [split [read $fh] "\n"] {
  if {[regexp {^\| (Slice LUTs\*?|LUT as Memory|LUT as Distributed RAM|Slice Registers|Block RAM Tile|DSPs) } $ln]} { puts "=== acorn26 synth $ln" }
}
close $fh
set fh [open $bdir/utilization_hier_synth.rpt]
foreach ln [split [read $fh] "\n"] {
  if {[regexp {^\|\s*(top|l2|archimedes_top|acorn26\w*|a23\w*|memc|vidc|ioc|fdc\w*|podule\w*)\s+\|} $ln]} { puts "=== acorn26 hier $ln" }
}
close $fh
write_checkpoint -force $bdir/synth.dcp
puts "=== T164 mono: synthesis done"
if {$stop eq "synth"} { return }

opt_design
opt_design -control_set_merge
trx_mtim_static   ;# T259 D31: tools/vivado_lib.tcl
write_checkpoint -force $bdir/opt.dcp
report_utilization -file $bdir/utilization_opt.rpt

proc impl_pass {place_dir} {
  place_design -directive $place_dir
  phys_opt_design -directive AggressiveExplore
  if {$::stop eq "place"} { return 1000.0 }
  route_design -directive Explore
  phys_opt_design -directive AggressiveExplore
  set p [get_timing_paths -setup -max_paths 1]
  if {[llength $p] == 0} { return 1000.0 }
  foreach d {AlternateReplication AggressiveFanoutOpt} {
    if {[get_property SLACK $p] >= 0} break
    phys_opt_design -directive $d
    set p [get_timing_paths -setup -max_paths 1]
    puts "=== post-route phys_opt $d: WNS [get_property SLACK $p] ns"
  }
  return [get_property SLACK $p]
}
# pass 1 is the C128's flat flow
set wns [impl_pass ExtraTimingOpt]
puts "=== impl pass 1 (ExtraTimingOpt): WNS $wns ns"
if {$wns < 0 && $stop eq "route"} {
  write_checkpoint -force $bdir/routed_pass1.dcp
  set best $wns; set best_dcp $bdir/routed_pass1.dcp
  foreach dir {AltSpreadLogic_high ExtraNetDelay_high ExtraPostPlacementOpt} {   ;# the same list as the PET's, the Vectrex's and the A1200's (T259 P7)
    open_checkpoint $bdir/opt.dcp
    set w [impl_pass $dir]
    puts "=== impl pass ($dir): WNS $w ns"
    if {$w > $best} { set best $w; write_checkpoint -force $bdir/routed_alt.dcp; set best_dcp $bdir/routed_alt.dcp }
  }
  open_checkpoint $best_dcp
  puts "=== kept: $best_dcp (WNS $best ns)"
}
write_checkpoint -force $bdir/routed.dcp
report_utilization -file $bdir/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier.rpt
# into the log too (the build's output directory does not outlive the build): the whole design, and the machine's share (layer2, the core)
set fh [open $bdir/utilization.rpt]
foreach ln [split [read $fh] "\n"] {
  if {[regexp {^\| (Slice LUTs\*?|Slice Registers|Block RAM Tile|DSPs) } $ln]} { puts "=== acorn26 mono $ln" }
}
close $fh
set fh [open $bdir/utilization_hier.rpt]
foreach ln [split [read $fh] "\n"] {
  if {[regexp {^\|\s+(layer2|archimedes_top|acorn26\w*|a23\w*|memc|vidc|ioc)\s} $ln]} { puts "=== acorn26 hier $ln" }
}
close $fh
report_timing_summary -max_paths 5 -file $bdir/timing.rpt
# the worst paths into the log too: the timing of this design is tight (D40)
foreach p [get_timing_paths -setup -max_paths 6 -nworst 1 -unique_pins] {
  puts "=== acorn26 path [get_property SLACK $p] ns [get_property ENDPOINT_CLOCK $p] levels [get_property LOGIC_LEVELS $p]: [get_property STARTPOINT_PIN $p] -> [get_property ENDPOINT_PIN $p]"
}
report_route_status -file $bdir/route_status.rpt
report_design_analysis -congestion -file $bdir/congestion.rpt
puts "=== T164 mono: reports written"
if {$stop eq "route"} {
  write_bitstream -force $bdir/acorn26_mono.bit
  puts "=== bitstream: $bdir/acorn26_mono.bit [file size $bdir/acorn26_mono.bit] bytes"
}
