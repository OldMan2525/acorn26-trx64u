#!/bin/sh
# S2 system bench: Archimedes (archimedes_top) + acorn26_mem + DDR2 model, running boot.S from the ROM. Usage: sim/sys/run.sh
set -e
D=$(cd "$(dirname "$0")" && pwd); C=$D/../..; S=$C/rtl/src; O=${TMPDIR:-/tmp}/acorn26-sys-sim
mkdir -p "$O/rtl"; cd "$O"
# boot.S from smoke.S: first vector jumps to the ROM's high alias; RAM addresses (stack, results, signature, scratch) +0x2000000
sed -e 's/^\(\s*\)b       start$/\1ldr     pc, =start/' \
    -e 's/mov\(\s\+\)\(sp\|r[0-9]\+\), #0x\(6[0-9a-f]\{3\}\|8000\)\b/ldr\1\2, =0x200\3/' \
    -e 's/ldr\(\s\+\)r2, =0x7000/ldr\1r2, =0x2007000/' "$D/../cpu/smoke.S" > "$O/boot.S"
arm-none-eabi-as -march=armv2a -o boot.o "$O/boot.S"
arm-none-eabi-ld -Ttext=0x3800000 -o boot.elf boot.o
arm-none-eabi-objcopy -O binary boot.elf boot.bin
python3 -I -c "
import struct,sys
d=open(sys.argv[1],'rb').read(); d+=b'\0'*(-len(d)%4)
open(sys.argv[2],'w').write(''.join('%08x\n'%w for w in struct.unpack('<%dI'%(len(d)//4),d)))" boot.bin rom.hex
SKIP=" sram_byte_en.v sram_line_en.v a23_barrel_shift_fpga.v a23_decompile.v debug_functions.v memory_configuration.v a23_config_defines.v a23_localparams.v a23_functions.v "
F=""
for f in $S/*.v $S/*.sv $S/amber/*.v $S/vidc/*.v $S/fdc/*.v $S/fdc/*.sv; do
  case "$SKIP" in *" $(basename $f) "*) continue;; esac
  case "$f" in */fdc1772.sv) mkdir -p fix; sed 's/^always begin$/always @* begin/' "$f" > fix/fdc1772.sv; f=$O/fix/fdc1772.sv;; esac   # iverilog: sensitivity-less comb always (bench-local copy)
  F="$F $f"
done
ok=1
for CW in 0 4; do
  iverilog -g2012 -DACORN26_SIM_CLOCKS -I$S/amber -Ptb_sys.CW=$CW -o sys$CW.vvp "$D/tb_sys.v" $F $C/rtl/trx/acorn26_ram_gen.v $C/rtl/trx/acorn26_mem.v $C/rtl/trx/acorn26_clocks.v $D/../cpu/cpu_export_stub.v
  vvp -n sys$CW.vvp $RUNARGS | tee log$CW.txt | grep -E "^(PASS|FAIL|STATS|DMA|  mismatch|  signature|T )" || true
  grep -q "^PASS" log$CW.txt || ok=0
done
[ $ok = 1 ] && echo "ALL PASS" || { echo "SOME FAIL"; exit 1; }
