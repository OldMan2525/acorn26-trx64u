#!/bin/sh
# a23 CPU smoke bench: iverilog -g2012. Usage: sim/cpu/run.sh  (runs LAT=0 and LAT=3)
set -e
D=$(cd "$(dirname "$0")" && pwd); R=$D/../../rtl/src/amber; O=${TMPDIR:-/tmp}/acorn26-cpu-sim
mkdir -p "$O"
# assemble if a toolchain is present, else use the committed smoke.hex (rebuilt from smoke.S)
if command -v arm-none-eabi-as >/dev/null 2>&1; then
  arm-none-eabi-as -march=armv2a -o "$O/smoke.o" "$D/smoke.S"
  arm-none-eabi-objcopy -O binary "$O/smoke.o" "$O/smoke.bin"
  python3 -I -c "
import struct,sys
d=open(sys.argv[1],'rb').read(); d+=b'\0'*(-len(d)%4)
open(sys.argv[2],'w').write(''.join('%08x\n'%w for w in struct.unpack('<%dI'%(len(d)//4),d)))" "$O/smoke.bin" "$D/smoke.hex"
fi
cp "$D/smoke.hex" "$O/smoke.hex"
CACHE=${CACHE:-}
SRC="$R/a23_core.v $R/a23_fetch.v $R/a23_decode.v $R/a23_execute.v $R/a23_alu.v $R/a23_barrel_shift.v $R/a23_multiply.v $R/a23_coprocessor.v $R/a23_cache.v $R/a23_wishbone.v $R/a23_register_bank.v $R/a23_ram_register_bank.v $D/../../rtl/trx/acorn26_ram_gen.v $D/cpu_export_stub.v"
ok=1
# Upstream memory_configuration.v has in_cachable_mem = 0 (a23 cache permanently off). Run both: as-is, and with a bench-local
# copy that makes addresses < 32 MB cacheable (never touches rtl/src).
mkdir -p "$O/cache"
sed "s/in_cachable_mem = 0;/in_cachable_mem = (address < 32'h0200_0000);/" "$R/memory_configuration.v" > "$O/cache/memory_configuration.v"
for V in nocache cache; do
for L in 0 3; do
  INC="-I$R"; [ $V = cache ] && INC="-I$O/cache -I$R"
  iverilog -g2012 $INC -DVARIANT_$V -Ptb_cpu.LAT=$L -Ptb_cpu.CACHEON=$([ $V = cache ] && echo 1 || echo 0) -o "$O/tb$V$L.vvp" "$D/tb_cpu.v" $SRC
  (cd "$O" && echo "== $V"; vvp -n tb$V$L.vvp | grep -E "PASS|FAIL|STATS|mismatch|signature|cache|burst") | tee "$O/log$V$L.txt"
  grep -q "^PASS" "$O/log$V$L.txt" || ok=0
done
done
[ $ok = 1 ] && echo "ALL PASS" || { echo "SOME FAIL"; exit 1; }
