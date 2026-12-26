#!/bin/bash
# S5: ARM code on the whole core (layer2 + machine) reads a floppy sector by FIQ and hard disk sectors by polling. Needs verilator 5 and arm-none-eabi-as.
set -e
D=$(cd "$(dirname "$0")" && pwd); C=$D/../..; O=${TMPDIR:-/tmp}/acorn26-full-sim; mkdir -p "$O"
arm-none-eabi-as -march=armv2a -o "$O/f.o" "$D/full.S"; arm-none-eabi-ld -Ttext=0x3800000 -o "$O/f.elf" "$O/f.o" 2>/dev/null; arm-none-eabi-objcopy -O binary "$O/f.elf" "$O/f.bin"
python3 -I - "$C/app/gateware.toml" > "$O/regs.h" <<'PY'
import sys, tomllib
for b in tomllib.load(open(sys.argv[1], "rb"))["block"]:
    for p in b.get("property", []): print(f'#define R_{b["name"].upper()}_{p["name"].upper()} 0x{b["address"] - 0x101A0000 + p["offset"]:03X}u')
PY
printf '#pragma once\n#include "Vlayer2_acorn26.h"\n#define VTOP Vlayer2_acorn26\n#define FB_W 640u\n#define FB_H 512u\n#define DESC_FB_BASE 0x01800000u\n#define DESC_FB_STRIDE 0x00100000u\n' > "$O/l2top.h"
F=()
for f in "$C"/rtl/*.v "$C"/rtl/trx/*.v "$C"/rtl/src/*.v "$C"/rtl/src/*.sv "$C"/rtl/src/{amber,vidc,fdc}/*.v "$C"/rtl/src/fdc/*.sv; do
  case " sram_byte_en.v sram_line_en.v a23_barrel_shift_fpga.v a23_decompile.v debug_functions.v memory_configuration.v a23_config_defines.v a23_localparams.v a23_functions.v " in *" $(basename "$f") "*) ;; *) F+=("$f");; esac
done
verilator --cc --exe --build -O3 --x-assign fast --x-initial fast -Wno-fatal -Wno-lint -Wno-style --top-module layer2_acorn26 -I"$C/rtl/src/amber" -Mdir "$O/v" "$C/layer2_acorn26.v" "${F[@]}" \
  "$C/sim/l2/unisim.v" "$C/sim/cpu/cpu_export_stub.v" "$D/tb_full.cpp" -CFLAGS "-O2 -I$O" -j 2 > "$O/build.log" 2>&1 || { grep -m8 -i error "$O/build.log"; exit 1; }
"$O/v/Vlayer2_acorn26" "$O/f.bin"
