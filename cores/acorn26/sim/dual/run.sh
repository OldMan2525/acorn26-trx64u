#!/bin/bash
# HDMI and the A/V port together in mode 23 (tb_dual.v). bash sim/dual/run.sh <MultiCore tree>    verilator 5.x, about ten minutes. OLD=1: with the PET copy's own line fetcher (control: lines MUST be missing)
set -e
D=$(cd "$(dirname "$0")" && pwd); T=$(cd "${1:?tree}" && pwd); H=$D/../../mono/host; O=${TMPDIR:-/tmp}/acorn26-dual; mkdir -p "$O"
python3 -I "$D/mk_lean.py" "$H/ddr2_lean.v" "$O/lean.v"
verilator --binary --timing -O3 --x-assign fast --no-assert -j 2 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-WIDTH -CFLAGS -O2 --top-module tb_dual --Mdir "$O/v" -o t \
  "$D/tb_dual.v" "$O/lean.v" "${PORT:-$H/ddr2_port.v}" "${PIX:-$H/pix_layer.v}" "$H/av_rgb.v" "$T/cores/common/av_port.v" "$D/../../rtl/acorn26_fbw.v" > "$O/build.log" 2>&1 || { grep -m8 Error "$O/build.log"; exit 1; }
bad=0
while read -r a; do printf '%-34s' "${a:-(plain)}"; "$O/v/t" $a | grep -v finish > "$O/r.txt"; tr '\n' ' ' < "$O/r.txt"; echo; grep -q PASS "$O/r.txt" || bad=1; done <<< "${CASES:-+av=0 +frames=2
+av=2 +std=2 +mach
+av=1 +std=1 +mach +cpu
+av=2 +std=2 +mach +cpu +h50
+av=2 +canvas +mach
+av=2 +menu +mach
+av=2 +stall}"
[ $bad = 0 ] && echo "ALL PASS" || { echo FAIL; exit 1; }
