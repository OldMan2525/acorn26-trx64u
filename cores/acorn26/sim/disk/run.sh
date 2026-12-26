#!/bin/sh
# S5 bench (verilator 5, --timing; the floppies turn at 300 rpm): sim/disk/run.sh
set -e
D=$(cd "$(dirname "$0")" && pwd); C=$D/../..; O=${TMPDIR:-/tmp}/acorn26-disk-sim; mkdir -p "$O"
verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style --x-initial fast --top-module tb_disk --Mdir "$O/v" -o t "$D/tb_disk.v" "$C/rtl/acorn26_disk.v" "$C/rtl/acorn26_eport.v" \
  "$C/rtl/trx/acorn26_mem.v" "$C/rtl/src/podule_ide.sv" "$C/rtl/src/acorn26_ata.v" "$C/rtl/src/fdc/fdc1772.sv" "$C/rtl/src/fdc/floppy.v" > "$O/build.log" 2>&1 || { grep -m5 Error "$O/build.log"; exit 1; }
"$O/v/t" > "$O/log" || true; tail -40 "$O/log"; grep -q "ALL PASS" "$O/log"
