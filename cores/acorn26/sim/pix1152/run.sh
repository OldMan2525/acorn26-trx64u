#!/bin/sh
# Pixel layer bench for the acorn26 copy (W <= 1152): Alex's tb_pixlayer.v (FMT2=0) + the 1152 phases of mk_tb.py.   sh run.sh <tree>
# One run is ~30+ min (iverilog, niced). Output in /tmp/pix1152.*; the last line is PASS or FAIL.
set -e
tree=$(cd "${1:?usage: sh run.sh <MultiCore tree>}" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
pix=$here/../../mono/host/pix_layer.v
out=$(mktemp -d /tmp/pix1152.XXXXXX)
S=$tree/host/sim/pixlayer
python3 -I "$here/mk_tb.py" "$tree" "$out/tb.v"
nice -n 15 iverilog -g2012 -Ptb.FMT2=0 -o "$out/tb.vvp" -s tb "$out/tb.v" "$S/tgl_client.v" "$pix" \
  "$tree/cores/common/trx_io.v" "$tree/host/ddr2_port.v" "$tree/host/sim/mig_ui_model.v"
nice -n 15 vvp -n "$out/tb.vvp" | grep -v finish | tee "$out/sim.log"
if grep -q '^FAIL' "$out/sim.log" || ! grep -q '^PASS' "$out/sim.log"; then echo FAIL; exit 1; fi
echo PASS
