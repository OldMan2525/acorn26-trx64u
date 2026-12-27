#!/bin/bash
# D35: boots a RISC OS ROM of yours on this core's RTL (Verilator). Usage: sim/riscos/run.sh <rom> <work dir>; <rom> is never copied into the repo.
# In the work dir, all optional: fd0.adf, fd1.adf (written to!), hd0.hdf, ide.rom (16384 bytes), ram.bin (4 MB: the RAM at power up, else random), cmos.hex (256 bytes; made from the app's defaults when missing).
# Commands go to <work dir>/cmd.fifo, one per line; progress is in e.txt, the floppy commands and sectors in log.txt. About 60 s per second of machine time (80 with a hard disk); the desktop is there after 10 to 14 s.
#   mount | mount0 | eject | reset (10 ms) | ms:N | F12 | type:cat :0~ (~ = RETURN) | keys:a,b (C64 matrix numbers) | mouse:dx,dy,n (dy > 0 = down) | btn:1 / 4 / 0 (Select, Menu, up) | dump:file (the RAM) | shot:file.ppm (what the frame writer put into the DDR2) | fork:dir | quit
# fork:dir goes on in <work dir>/dir (needs its own cmd.fifo and images): boot once, try many things. Example: printf 'mount\nms:14000\nF12\nms:400\ntype:cat :0~\nms:2500\ndump:a.bin\n' > cmd.fifo; screen.py a.bin a.png
# SLOW=60 run.sh ...: the DDR2 answers after 12 to 72 clocks instead of 8. log.txt: "STALE" = a cached read that was not the last value written there.
set -e
D=$(cd "$(dirname "$0")" && pwd); C=$D/../..; R=$(realpath "${1:?rom}"); W=${2:?work dir}; O=${TMPDIR:-/tmp}/acorn26-riscos-sim; mkdir -p "$O" "$W"
sed 's/initial for (i = 0; i < 256; i = i + 1) begin ram_m\[i\] = 8.d0; ram_a\[i\] = 8.d0; end/initial begin $readmemh("cmos.hex", ram_m); $readmemh("cmos.hex", ram_a); end/' "$C/rtl/acorn26_cmos.v" > "$O/cmos_sim.v"
grep -q readmemh "$O/cmos_sim.v" || { echo "acorn26_cmos.v changed: fix the sed line"; exit 1; }
F=()
for f in "$C"/rtl/*.v "$C"/rtl/trx/*.v "$C"/rtl/src/*.v "$C"/rtl/src/*.sv "$C"/rtl/src/{amber,vidc,fdc}/*.v "$C"/rtl/src/fdc/*.sv; do
  case " acorn26_cmos.v sram_byte_en.v sram_line_en.v a23_barrel_shift_fpga.v a23_decompile.v debug_functions.v memory_configuration.v a23_config_defines.v a23_localparams.v a23_functions.v " in *" $(basename "$f") "*) ;; *) F+=("$f");; esac
done
verilator --cc --exe --build -O3 --x-assign fast --x-initial fast --noassert -Wno-fatal -Wno-lint -Wno-style --top-module rostop -I"$C/rtl/src/amber" -Mdir "$O/v" "$D/rostop.v" "$O/cmos_sim.v" "${F[@]}" \
  "$C/sim/l2/unisim.v" "$C/sim/cpu/cpu_export_stub.v" "$D/tb_riscos.cpp" -CFLAGS "-O3 -march=native" -j 2 > "$O/build.log" 2>&1 || { grep -m8 -i error "$O/build.log"; exit 1; }
cd "$W"
[ -f cmos.hex ] || python3 -I - "$C/app/lib/acorn26.cc" > cmos.hex <<'P'
import re, sys
s = open(sys.argv[1]).read(); i = s.index("cmos_default[CMOS_N] = {"); b = [int(x, 16) for x in re.findall(r"0x[0-9A-F]{2}", s[i:s.index("};", i)])]
b[0xC0], b[0xC1] = 26, 20; b[0x3F] = 1 + sum(b[n + 0x40 if n < 0xC0 else n - 0xB0] for n in range(239)) & 255
print("\n".join("%02x" % x for x in b))
P
rm -f cmd.fifo; mkfifo cmd.fifo; setsid nohup "$O/v/Vrostop" "$R" > /dev/null 2> e.txt &
echo "running; commands to $W/cmd.fifo"
