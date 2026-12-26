#!/bin/sh
# S4 benches (iverilog, seconds): keyboard controller + CMOS behind the real IOC, and the sound. Usage: sim/input/run.sh
set -e
D=$(cd "$(dirname "$0")" && pwd); C=$D/../..; O=${TMPDIR:-/tmp}/acorn26-input-sim; mkdir -p "$O"
iverilog -g2012 -o "$O/in.vvp" "$D/tb_input.v" "$C/rtl/acorn26_kart.v" "$C/rtl/acorn26_cmos.v" "$C/rtl/src/EEPROM_24C0x.sv" "$C/rtl/src/ioc.v" "$C/rtl/src/ioc_irq.v"
iverilog -g2012 -o "$O/au.vvp" "$D/tb_audio.v" "$C/rtl/acorn26_audio.v"
vvp -n "$O/in.vvp" | tee "$O/in.log"; vvp -n "$O/au.vvp" | tee "$O/au.log"
grep -q "ALL PASS" "$O/in.log" && grep -q "ALL PASS" "$O/au.log" && echo "ALL PASS" || { echo "SOME FAIL"; exit 1; }
