#!/bin/sh
# The video FIFO: 8 words (upstream) must fail, the depth vidc.v asks for must pass. Usage: sim/vfifo/run.sh
D=$(cd "$(dirname "$0")" && pwd); S=$D/../../rtl/src/vidc; O=${TMPDIR:-/tmp}/acorn26-vfifo; mkdir -p "$O"
sz=$(sed -n 's/^vidc_dmachannel #(\.FIFO_SIZE(\([0-9]\))) VIDEODMA.*/\1/p' "$S/vidc.v"); sz=${sz:-3}
for a in "3 1000" "3 2000" "3 3000" "$sz 3000" "$sz 6000"; do set -- $a
  iverilog -g2012 -Ptb_vfifo.SZ=$1 -Ptb_vfifo.WORST=$2 -o "$O/t.vvp" "$D/tb_vfifo.v" "$S/vidc_dmachannel.v" "$S/vidc_async_fifo.v" && vvp -n "$O/t.vvp" | grep FIFO; done | tee "$O/log"
[ "$(tail -2 "$O/log" | grep -c ': 0 of')" = 2 ] && sed -n 3p "$O/log" | grep -qv ': 0 of' && echo "ALL PASS" || { echo "SOME FAIL"; exit 1; }
